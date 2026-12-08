import Foundation
import SwiftUI

/// Relógio separado para a barra de tempo: atualiza 30x/s sem redesenhar o editor inteiro.
final class PlaybackClock: ObservableObject {
    @Published var time: Double = 0
    @Published var isPlaying = false
}

/// Estado do editor: projeto (valor), seleção, desfazer/refazer ilimitado, autosave.
final class EditorModel: ObservableObject {
    @Published private(set) var project: Project
    @Published var selectedLayerID: UUID?

    let clock = PlaybackClock()
    let playback: PlaybackController?

    private var undoStack: [Project] = []
    private var redoStack: [Project] = []
    private var lastCoalesceKey: String?
    private var lastEditDate = Date.distantPast
    private var saveWork: DispatchWorkItem?

    init(project: Project) {
        self.project = project
        self.selectedLayerID = project.layers.first?.id
        if let url = ProjectStore.videoURL(for: project), FileManager.default.fileExists(atPath: url.path) {
            playback = PlaybackController(url: url)
        } else {
            playback = nil
        }
        playback?.onTime = { [weak self] t in
            guard let self = self else { return }
            self.clock.time = t
            let playing = self.playback?.isPlaying ?? false
            if self.clock.isPlaying != playing { self.clock.isPlaying = playing }
        }
    }

    // MARK: Tempo

    var duration: Double { project.video?.duration ?? 0 }

    var currentTime: Double { playback?.currentSeconds ?? clock.time }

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
        clock.time = seconds
        playback?.seek(to: seconds)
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

    // MARK: Camadas

    var selectedLayer: Layer? {
        guard let id = selectedLayerID else { return nil }
        return project.layers.first { $0.id == id }
    }

    func updateSelected(_ key: String, _ change: (inout Layer) -> Void) {
        guard let id = selectedLayerID else { return }
        update("\(key)-\(id.uuidString)") { p in
            if let i = p.layers.firstIndex(where: { $0.id == id }) { change(&p.layers[i]) }
        }
    }

    func binding<T>(_ keyPath: WritableKeyPath<Layer, T>, default fallback: T, key: String) -> Binding<T> {
        Binding(
            get: { [weak self] in self?.selectedLayer?[keyPath: keyPath] ?? fallback },
            set: { [weak self] value in self?.updateSelected(key) { $0[keyPath: keyPath] = value } }
        )
    }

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
        copy.transform.position.y -= current.text.size * 1.2
        update { p in
            let i = p.layers.firstIndex(where: { $0.id == current.id }) ?? (p.layers.count - 1)
            p.layers.insert(copy, at: i + 1)
        }
        selectedLayerID = copy.id
    }

    func deleteSelected() {
        guard let id = selectedLayerID else { return }
        update { $0.layers.removeAll { $0.id == id } }
        selectedLayerID = project.layers.last?.id
    }

    func toggleVisibility(_ id: UUID) {
        update { p in
            if let i = p.layers.firstIndex(where: { $0.id == id }) { p.layers[i].visible.toggle() }
        }
    }

    func moveLayers(from source: IndexSet, to destination: Int) {
        update { $0.layers.move(fromOffsets: source, toOffset: destination) }
    }
}
