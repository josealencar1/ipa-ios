import Foundation
import SwiftUI
import simd

/// Relógio separado para a barra de tempo: atualiza 30x/s sem redesenhar o editor inteiro.
final class PlaybackClock: ObservableObject {
    @Published var time: Double = 0
    @Published var isPlaying = false
}

/// Referência a um keyframe específico.
struct KeyRef: Equatable, Identifiable {
    var layerID: UUID
    var propID: String
    var keyID: UUID
    var id: UUID { keyID }
}

/// Estado do editor: projeto (valor), seleção, desfazer/refazer ilimitado, autosave.
final class EditorModel: ObservableObject {
    @Published private(set) var project: Project
    @Published var selectedLayerID: UUID? {
        didSet {
            if oldValue != selectedLayerID { selectedKeys.removeAll(); focusKey = nil }
            if selectedLayerID != nil { selectedCaptionID = nil }
        }
    }
    /// Bloco de legenda selecionado na timeline.
    @Published var selectedCaptionID: UUID? {
        didSet { if selectedCaptionID != nil && selectedLayerID != nil { selectedLayerID = nil } }
    }
    /// Gerando legendas: progresso (0...1) e texto; nil = parado.
    @Published var captionProgress: Double?
    @Published var captionStatus = ""
    @Published var captionError: String?
    /// Keyframes selecionados na timeline (da camada selecionada).
    @Published var selectedKeys: Set<UUID> = []
    @Published var focusKey: KeyRef?
    /// Keyframes copiados (vale entre camadas e projetos abertos nesta sessão).
    @Published var keyClipboard: KeyClipboard?
    /// Propriedade em foco (para "adicionar keyframe" na barra da timeline).
    @Published var focusPropID: String?

    let clock = PlaybackClock()
    let playback: PlaybackController?

    // Rastreamento / oclusão
    @Published var masks: MaskStore?
    /// Miniaturas do vídeo para a timeline.
    @Published var filmstrip: [FilmFrame] = []
    @Published var editingSurface = false
    @Published var showTrackOverlay = true
    @Published var surfaceQuad: [SIMD2<Float>] = EditorModel.defaultQuad
    @Published var analysisTitle: String?
    @Published var analysisProgress: Double = 0
    @Published var analysisMessage: String?
    var analysisCancelled = false
    static let defaultQuad: [SIMD2<Float>] = [
        SIMD2<Float>(0.25, 0.55), SIMD2<Float>(0.75, 0.55), SIMD2<Float>(0.8, 0.8), SIMD2<Float>(0.2, 0.8),
    ]

    private var undoStack: [Project] = []
    private var redoStack: [Project] = []
    private var lastCoalesceKey: String?
    private var lastEditDate = Date.distantPast
    private var saveWork: DispatchWorkItem?

    init(project: Project) {
        self.project = project
        self.selectedLayerID = nil
        if let url = ProjectStore.videoURL(for: project), FileManager.default.fileExists(atPath: url.path) {
            playback = PlaybackController(url: url)
        } else {
            playback = nil
        }
        masks = MaskStore.load(for: project)
        if let q = project.cameraTrack?.quad, q.count == 4 { surfaceQuad = q }
        playback?.onTime = { [weak self] t in
            guard let self = self else { return }
            self.clock.time = t
            let playing = self.playback?.isPlaying ?? false
            if self.clock.isPlaying != playing { self.clock.isPlaying = playing }
        }
    }

    // MARK: Tempo

    var duration: Double { project.video?.duration ?? 0 }
    var fps: Double { max(project.video?.frameRate ?? 30, 1) }
    var frameDuration: Double { 1 / fps }

    var currentTime: Double { playback?.currentSeconds ?? clock.time }

    /// Arredonda para o quadro mais próximo (keyframes sempre caem em quadros, como no AE).
    func snap(_ t: Double) -> Double {
        let s = (t * fps).rounded() / fps
        return min(max(s, 0), max(duration, 0))
    }

    /// Tempo usado para criar/editar keyframes.
    var keyTime: Double { snap(currentTime) }

    func togglePlay() {
        guard let p = playback else { return }
        if p.isPlaying { p.pause() } else { p.play() }
        clock.isPlaying = p.isPlaying
    }

    func pause() {
        playback?.pause()
        clock.isPlaying = false
    }

    func seek(to seconds: Double) {
        let t = min(max(seconds, 0), max(duration, 0))
        clock.time = t
        playback?.seek(to: t)
    }

    func stepFrame(_ n: Int) {
        pause()
        seek(to: snap(currentTime) + Double(n) * frameDuration)
    }

    // MARK: Edição com desfazer

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    /// Aplica uma mudança. Mudanças seguidas com a mesma `key` (ex.: arrastar um slider)
    /// viram um único passo de desfazer.
    func update(_ key: String? = nil, _ change: (inout Project) -> Void) {
        var next = project
        change(&next)
        guard next != project else { return }
        let now = Date()
        let coalesce = key != nil && key == lastCoalesceKey && now.timeIntervalSince(lastEditDate) < 0.8
        if !coalesce {
            undoStack.append(project)
            if undoStack.count > 300 { undoStack.removeFirst() }
            redoStack.removeAll()
        }
        lastCoalesceKey = key
        lastEditDate = now
        next.modifiedAt = now
        project = next
        scheduleSave()
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(project)
        project = previous
        lastCoalesceKey = nil
        fixSelection()
        scheduleSave()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(project)
        project = next
        lastCoalesceKey = nil
        fixSelection()
        scheduleSave()
    }

    private func fixSelection() {
        if let id = selectedLayerID, !project.layers.contains(where: { $0.id == id }) {
            selectedLayerID = project.layers.first?.id
        }
        if let c = selectedCaptionID, project.captions?.index(of: c) == nil { selectedCaptionID = nil }
    }

    // MARK: Salvar

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    func saveNow() {
        saveWork?.cancel()
        saveWork = nil
        do { try ProjectStore.save(project) } catch { print("Autosave falhou: \(error)") }
    }

    // MARK: Acesso a camadas

    var selectedLayer: Layer? {
        guard let id = selectedLayerID else { return nil }
        return layer(id)
    }

    func layer(_ id: UUID) -> Layer? {
        project.layers.first { $0.id == id }
    }

    func updateLayer(_ id: UUID, key: String?, _ change: (inout Layer) -> Void) {
        update(key.map { "\($0)-\(id.uuidString)" }) { p in
            if let i = p.layers.firstIndex(where: { $0.id == id }) { change(&p.layers[i]) }
        }
    }

    func updateSelected(_ key: String, _ change: (inout Layer) -> Void) {
        guard let id = selectedLayerID else { return }
        updateLayer(id, key: key, change)
    }

    func replaceLayer(_ layer: Layer, key: String) {
        updateLayer(layer.id, key: key) { $0 = layer }
    }

    func binding<T>(_ keyPath: WritableKeyPath<Layer, T>, default fallback: T, key: String) -> Binding<T> {
        Binding(
            get: { [weak self] in self?.selectedLayer?[keyPath: keyPath] ?? fallback },
            set: { [weak self] value in self?.updateSelected(key) { $0[keyPath: keyPath] = value } }
        )
    }

    // MARK: Propriedades animáveis (semântica do After Effects)

    /// Muda o valor no tempo atual: cria/atualiza keyframe se o cronômetro estiver ligado.
    func setValue<V: Interpolatable>(_ layerID: UUID, _ kp: WritableKeyPath<Layer, Track<V>>, _ v: V, key: String) {
        let t = keyTime
        updateLayer(layerID, key: key) { $0[keyPath: kp].setValue(v, at: t) }
    }

    func editProp(_ layerID: UUID, _ propID: String, key: String? = nil, _ body: (inout TrackEditing) -> Void) {
        updateLayer(layerID, key: key) { l in
            guard let d = PropertyRegistry.descriptor(id: propID, in: l) else { return }
            d.edit(&l, body)
        }
    }

    func toggleStopwatch(_ layerID: UUID, _ propID: String) {
        let t = keyTime
        focusPropID = propID
        editProp(layerID, propID) { $0.toggleAnimation(at: t) }
    }

    func toggleKey(_ layerID: UUID, _ propID: String) {
        let t = keyTime
        focusPropID = propID
        editProp(layerID, propID) { $0.toggleKey(at: t) }
    }

    func hasKey(_ layer: Layer, _ desc: PropDescriptor, at t: Double) -> Bool {
        desc.track(in: layer).keyInfos.contains { abs($0.time - t) < 1.0 / 240.0 }
    }

    func moveKey(_ ref: KeyRef, to t: Double) {
        let s = snap(t)
        editProp(ref.layerID, ref.propID, key: "movekey-\(ref.keyID.uuidString)") { $0.moveKey(id: ref.keyID, to: s) }
    }

    func setKeyInfo(_ ref: KeyRef, _ info: KeyInfo) {
        editProp(ref.layerID, ref.propID, key: "curve-\(info.id.uuidString)") { $0.setKeyInfo(info) }
    }

    func selectKey(_ ref: KeyRef, additive: Bool) {
        if selectedLayerID != ref.layerID { selectedLayerID = ref.layerID }
        if additive {
            if selectedKeys.contains(ref.keyID) { selectedKeys.remove(ref.keyID) } else { selectedKeys.insert(ref.keyID) }
        } else {
            selectedKeys = [ref.keyID]
        }
        focusKey = ref
        focusPropID = ref.propID
    }

    func selectAllKeys(_ layerID: UUID, _ propID: String) {
        guard let l = layer(layerID), let d = PropertyRegistry.descriptor(id: propID, in: l) else { return }
        if selectedLayerID != layerID { selectedLayerID = layerID }
        selectedKeys = Set(d.track(in: l).keyInfos.map { $0.id })
        focusPropID = propID
    }

    // MARK: Copiar / colar keyframes (Ctrl+C / Ctrl+V do AE)

    func copySelectedKeys() {
        guard let l = selectedLayer, !selectedKeys.isEmpty,
              let clip = KeyClipboardOps.copy(from: l, ids: selectedKeys) else { return }
        keyClipboard = clip
    }

    func cutSelectedKeys() {
        copySelectedKeys()
        if keyClipboard != nil { deleteSelectedKeys() }
    }

    /// Cola na camada selecionada: o keyframe mais cedo cai no cursor. Os colados ficam selecionados.
    func pasteKeys() {
        guard let clip = keyClipboard, let id = selectedLayerID else { return }
        let t = keyTime
        let focus = focusPropID
        var newIDs: [UUID] = []
        updateLayer(id, key: nil) { l in
            newIDs = KeyClipboardOps.paste(clip, into: &l, at: t, focusPropID: focus)
        }
        if !newIDs.isEmpty {
            selectedKeys = Set(newIDs)
            focusKey = nil
        }
    }

    func deleteSelectedKeys() {
        guard let id = selectedLayerID, !selectedKeys.isEmpty else { return }
        let keys = selectedKeys
        updateLayer(id, key: nil) { l in
            l.editAllTracks { tr in for k in keys { tr.removeKey(id: k) } }
        }
        selectedKeys.removeAll()
        focusKey = nil
    }

    func applyEaseToSelected(_ preset: EasePreset) {
        guard let id = selectedLayerID, !selectedKeys.isEmpty else { return }
        let keys = selectedKeys
        updateLayer(id, key: nil) { l in
            l.editAllTracks { tr in for k in keys { tr.applyEase(preset, keyID: k) } }
        }
    }

    /// Pula para o keyframe anterior/seguinte (de uma propriedade ou de toda a camada).
    func jumpToKey(forward: Bool, layerID: UUID? = nil, propID: String? = nil) {
        guard let l = layerID.flatMap({ layer($0) }) ?? selectedLayer else { return }
        var times: [Double]
        if let pid = propID, let d = PropertyRegistry.descriptor(id: pid, in: l) {
            times = d.track(in: l).keyInfos.map { $0.time }
        } else {
            times = l.allKeyTimes()
            times.append(l.startTime)
            times.append(l.outPoint(duration: duration))
        }
        let now = keyTime
        let eps = frameDuration / 2
        let target = forward ? times.filter { $0 > now + eps }.min() : times.filter { $0 < now - eps }.max()
        if let t = target {
            pause()
            seek(to: t)
        }
    }

    // MARK: Tempo das camadas (barras da timeline)

    /// Move a camada inteira no tempo (com todos os keyframes), a partir do estado original do arraste.
    func shiftLayer(_ original: Layer, by rawDelta: Double) {
        let newStart = snap(original.startTime + rawDelta)
        let dt = newStart - original.startTime
        var l = original
        l.startTime = newStart
        if let end = original.endTime {
            l.endTime = end + dt
        } else if dt < 0 {
            l.endTime = duration + dt
        }
        l.editAllTracks { $0.shiftAll(by: dt) }
        replaceLayer(l, key: "moveLayer")
    }

    func trimIn(_ original: Layer, to t: Double) {
        let out = original.outPoint(duration: duration)
        let v = min(max(snap(t), 0), max(out - frameDuration, 0))
        updateLayer(original.id, key: "trimIn") { $0.startTime = v }
    }

    func trimOut(_ original: Layer, to t: Double) {
        let v = min(max(snap(t), original.startTime + frameDuration), duration)
        updateLayer(original.id, key: "trimOut") { l in
            l.endTime = v >= duration - frameDuration / 2 ? nil : v
        }
    }

    func setInPointToPlayhead() {
        guard let l = selectedLayer else { return }
        trimIn(l, to: keyTime)
    }

    func setOutPointToPlayhead() {
        guard let l = selectedLayer else { return }
        trimOut(l, to: keyTime)
    }

    /// Divide a camada no cursor (Ctrl+Shift+D do After Effects).
    func splitSelected() {
        guard let l = selectedLayer else { return }
        let t = keyTime
        guard t > l.startTime + frameDuration / 2, t < l.outPoint(duration: duration) - frameDuration / 2 else { return }
        var second = l
        second.id = UUID()
        second.name = l.name + " (2)"
        second.startTime = t
        update { p in
            guard let i = p.layers.firstIndex(where: { $0.id == l.id }) else { return }
            p.layers[i].endTime = t
            p.layers.insert(second, at: i + 1)
        }
        selectedLayerID = second.id
    }

    // MARK: Camadas

    func addTextLayer() {
        var layer = Layer()
        layer.name = "Texto \(project.layers.count + 1)"
        update { $0.layers.append(layer) }
        selectedLayerID = layer.id
    }

    func duplicateSelected() {
        guard let current = selectedLayer else { return }
        var copy = current
        copy.id = UUID()
        copy.name = current.name + " cópia"
        let dy = current.text.size * 1.2
        copy.transform.position.base.y -= dy
        for i in copy.transform.position.keys.indices {
            copy.transform.position.keys[i].value.y -= dy
            copy.transform.position.keys[i].id = UUID()
        }
        update { p in
            let i = p.layers.firstIndex(where: { $0.id == current.id }) ?? (p.layers.count - 1)
            p.layers.insert(copy, at: i + 1)
        }
        selectedLayerID = copy.id
    }

    func deleteSelected() {
        guard let id = selectedLayerID else { return }
        update { $0.layers.removeAll { $0.id == id } }
        selectedLayerID = nil
    }

    func toggleVisibility(_ id: UUID) {
        update { p in
            if let i = p.layers.firstIndex(where: { $0.id == id }) { p.layers[i].visible.toggle() }
        }
    }

    /// Sobe/desce na pilha (camadas de cima desenham por último).
    func moveSelected(up: Bool) {
        guard let id = selectedLayerID else { return }
        update { p in
            guard let i = p.layers.firstIndex(where: { $0.id == id }) else { return }
            let j = up ? i + 1 : i - 1
            guard p.layers.indices.contains(j) else { return }
            p.layers.swapAt(i, j)
        }
    }

    // MARK: Animadores e presets

    func addAnimator(_ template: AnimatorTemplate) {
        guard let id = selectedLayerID else { return }
        var a = TextAnimator()
        a.name = template.label
        switch template {
        case .opacity: a.opacity = Track(0)
        case .position: a.position = Track(SIMD3<Float>(0, -0.3, 0))
        case .scale: a.scale = Track(SIMD3<Float>(repeating: 0))
        case .rotation: a.rotation = Track(SIMD3<Float>(0, 90, 0))
        case .fill: a.useFillColor = true
        case .tracking: a.tracking = Track(200)
        case .blank: break
        }
        updateLayer(id, key: nil) { $0.animators.append(a) }
    }

    func updateAnimator(_ animatorID: UUID, key: String?, _ change: (inout TextAnimator) -> Void) {
        guard let id = selectedLayerID else { return }
        updateLayer(id, key: key.map { "\($0)-\(animatorID.uuidString)" }) { l in
            if let i = l.animators.firstIndex(where: { $0.id == animatorID }) { change(&l.animators[i]) }
        }
    }

    func removeAnimator(_ animatorID: UUID) {
        guard let id = selectedLayerID else { return }
        updateLayer(id, key: nil) { $0.animators.removeAll { $0.id == animatorID } }
    }

    func applyPreset(_ preset: AnimationPreset, duration d: Double) {
        guard let id = selectedLayerID else { return }
        let now = keyTime
        let total = duration
        updateLayer(id, key: nil) { l in
            preset.apply(to: &l, duration: d, currentTime: now, videoDuration: total)
        }
    }

    /// Remove todos os keyframes e animadores da camada (mantém o valor atual).
    func clearAnimation() {
        guard let id = selectedLayerID else { return }
        let t = keyTime
        updateLayer(id, key: nil) { l in
            l.editAllTracks { tr in if tr.isAnimated { tr.toggleAnimation(at: t) } }
            l.animators.removeAll()
        }
        selectedKeys.removeAll()
        focusKey = nil
    }
}

enum AnimatorTemplate: String, CaseIterable, Identifiable {
    case opacity, position, scale, rotation, fill, tracking, blank
    var id: String { rawValue }
    var label: String {
        switch self {
        case .opacity: return "Opacidade"
        case .position: return "Posição"
        case .scale: return "Escala"
        case .rotation: return "Giro"
        case .fill: return "Cor"
        case .tracking: return "Espaçamento"
        case .blank: return "Vazio"
        }
    }
}

extension Layer {
    /// Aplica uma edição genérica em todas as trilhas animáveis da camada.
    mutating func editAllTracks(_ body: (inout TrackEditing) -> Void) {
        for d in PropertyRegistry.descriptors(for: self) {
            d.edit(&self, body)
        }
    }

    func allKeyTimes() -> [Double] {
        PropertyRegistry.descriptors(for: self).flatMap { $0.track(in: self).keyInfos.map { $0.time } }
    }
}
