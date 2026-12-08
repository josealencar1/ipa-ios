import SwiftUI

/// Converte tempo <-> pixels na área das trilhas.
struct TimeMapping: Equatable {
    var origin: Double
    var pxPerSec: CGFloat

    func x(_ t: Double) -> CGFloat { CGFloat(t - origin) * pxPerSec }
    func t(_ x: CGFloat) -> Double { origin + Double(x / max(pxPerSec, 0.001)) }
}

/// Timeline estilo After Effects: régua, navegador, barras de camada (mover/aparar),
/// propriedades com cronômetro e keyframes arrastáveis, curvas.
struct TimelinePanel: View {
    @ObservedObject var model: EditorModel
    @State private var pxPerSec: CGFloat = 80
    @State private var origin: Double = 0
    @State private var trackWidth: CGFloat = 250
    @State private var animatedOnly = false
    @State private var expanded: Set<UUID> = []
    @State private var zoomStart: CGFloat?
    @State private var curveTarget: KeyRef?
    @State private var didFit = false

    static let labelWidth: CGFloat = 118
    static let rowHeight: CGFloat = 30

    private var mapping: TimeMapping { TimeMapping(origin: origin, pxPerSec: pxPerSec) }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            GeometryReader { geo in
                let w = max(geo.size.width - Self.labelWidth, 50)
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        Color.clear.frame(width: Self.labelWidth, height: 12)
                        NavigatorBar(origin: $origin, visible: Double(w / pxPerSec), duration: model.duration)
                            .frame(width: w, height: 12)
                    }
                    HStack(spacing: 0) {
                        Color.clear.frame(width: Self.labelWidth, height: 24)
                        RulerView(model: model, mapping: mapping, fps: model.fps, duration: model.duration)
                            .frame(width: w, height: 24)
                    }
                    ZStack(alignment: .topLeading) {
                        ScrollView(.vertical) {
                            LazyVStack(spacing: 0) {
                                ForEach(Array(model.project.layers.reversed())) { layer in
                                    layerSection(layer, width: w)
                                }
                                Color.clear.frame(height: 40)
                            }
                        }
                        PlayheadOverlay(clock: model.clock, mapping: mapping, width: w, origin: $origin)
                            .allowsHitTesting(false)
                    }
                    .simultaneousGesture(zoomGesture)
                }
                .onAppear {
                    trackWidth = w
                    if !didFit { fit(); didFit = true }
                    if let id = model.selectedLayerID { expanded.insert(id) }
                }
                .onChange(of: w) { _, nw in trackWidth = nw }
            }
        }
        .sheet(item: $curveTarget) { ref in
            CurveEditorView(model: model, ref: ref)
        }
    }

    // MARK: Barra de ferramentas

    private var toolbar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                Button { model.addTextLayer() } label: { Image(systemName: "plus.rectangle") }
                Menu {
                    Button { model.splitSelected() } label: { Label("Dividir no cursor", systemImage: "scissors") }
                    Button { model.setInPointToPlayhead() } label: { Label("Entrada no cursor", systemImage: "arrow.right.to.line") }
                    Button { model.setOutPointToPlayhead() } label: { Label("Saída no cursor", systemImage: "arrow.left.to.line") }
                    Button { model.duplicateSelected() } label: { Label("Duplicar", systemImage: "plus.square.on.square") }
                    Button { model.moveSelected(up: true) } label: { Label("Trazer para frente", systemImage: "arrow.up.square") }
                    Button { model.moveSelected(up: false) } label: { Label("Enviar para trás", systemImage: "arrow.down.square") }
                    Button { model.clearAnimation() } label: { Label("Limpar animação", systemImage: "eraser") }
                    Button(role: .destructive) { model.deleteSelected() } label: { Label("Apagar camada", systemImage: "trash") }
                } label: {
                    Image(systemName: "rectangle.stack")
                }
                .disabled(model.selectedLayer == nil)

                Divider().frame(height: 20)

                Button { model.jumpToKey(forward: false, propID: model.focusPropID) } label: { Image(systemName: "chevron.left") }
                Button {
                    if let l = model.selectedLayer {
                        model.toggleKey(l.id, model.focusPropID ?? "position")
                    }
                } label: { Image(systemName: "diamond") }
                .disabled(model.selectedLayer == nil)
                Button { model.jumpToKey(forward: true, propID: model.focusPropID) } label: { Image(systemName: "chevron.right") }

                Menu {
                    ForEach(EasePreset.allCases) { e in
                        Button(e.label) { model.applyEaseToSelected(e) }
                    }
                } label: {
                    Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                }
                .disabled(model.selectedKeys.isEmpty)
                Button { curveTarget = model.focusKey } label: { Image(systemName: "chart.xyaxis.line") }
                    .disabled(model.focusKey == nil)
                Menu {
                    Button { model.copySelectedKeys() } label: { Label("Copiar keyframes", systemImage: "doc.on.doc") }
                        .disabled(model.selectedKeys.isEmpty)
                    Button { model.cutSelectedKeys() } label: { Label("Recortar keyframes", systemImage: "scissors") }
                        .disabled(model.selectedKeys.isEmpty)
                    Button { model.pasteKeys() } label: {
                        Label(model.keyClipboard.map { "Colar \($0.totalKeys) no cursor" } ?? "Colar no cursor",
                              systemImage: "doc.on.clipboard")
                    }
                    .disabled(model.keyClipboard == nil || model.selectedLayer == nil)
                } label: {
                    Image(systemName: model.keyClipboard == nil ? "doc.on.doc" : "doc.on.clipboard")
                }
                Button(role: .destructive) { model.deleteSelectedKeys() } label: { Image(systemName: "trash") }
                    .disabled(model.selectedKeys.isEmpty)

                Divider().frame(height: 20)

                Button { animatedOnly.toggle() } label: {
                    Image(systemName: animatedOnly ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
                Button { zoom(by: 1 / 1.5) } label: { Image(systemName: "minus.magnifyingglass") }
                Button { zoom(by: 1.5) } label: { Image(systemName: "plus.magnifyingglass") }
                Button { fit() } label: { Image(systemName: "arrow.left.and.right") }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .padding(.horizontal, 8)
        }
        .padding(.bottom, 4)
    }

    // MARK: Linhas

    @ViewBuilder
    private func layerSection(_ layer: Layer, width: CGFloat) -> some View {
        let isSel = layer.id == model.selectedLayerID
        let isOpen = expanded.contains(layer.id)
        HStack(spacing: 0) {
            HStack(spacing: 4) {
                Button {
                    if isOpen { expanded.remove(layer.id) } else { expanded.insert(layer.id) }
                } label: {
                    Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                        .font(.caption2.weight(.bold))
                        .frame(width: 18, height: 26)
                }
                Button { model.toggleVisibility(layer.id) } label: {
                    Image(systemName: layer.visible ? "eye" : "eye.slash")
                        .font(.caption2)
                        .frame(width: 20, height: 26)
                }
                Text(layer.name)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .buttonStyle(.borderless)
            .padding(.leading, 4)
            .frame(width: Self.labelWidth, height: Self.rowHeight + 4)
            .background(isSel ? Color.accentColor.opacity(0.28) : Color.white.opacity(0.05))
            .contentShape(Rectangle())
            .onTapGesture { model.selectedLayerID = layer.id }

            LayerBar(model: model, layer: layer, selected: isSel, mapping: mapping,
                     width: width, height: Self.rowHeight + 4)
                .frame(width: width, height: Self.rowHeight + 4)
                .background(Color.white.opacity(0.03))
                .clipped()
        }
        .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5) }

        if isOpen {
            ForEach(groups(for: layer), id: \.name) { group in
                Text(group.name)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 26)
                    .frame(height: 18)
                ForEach(group.items) { desc in
                    PropTimelineRow(model: model, layer: layer, desc: desc, mapping: mapping, width: width,
                                    height: Self.rowHeight, labelWidth: Self.labelWidth,
                                    onCurve: { curveTarget = $0 })
                }
            }
        }
    }

    private struct PropGroup {
        var name: String
        var items: [PropDescriptor]
    }

    private func groups(for layer: Layer) -> [PropGroup] {
        var result: [PropGroup] = []
        for d in PropertyRegistry.descriptors(for: layer) {
            if animatedOnly && !d.track(in: layer).isAnimated { continue }
            if let i = result.firstIndex(where: { $0.name == d.group }) {
                result[i].items.append(d)
            } else {
                result.append(PropGroup(name: d.group, items: [d]))
            }
        }
        return result
    }

    // MARK: Zoom

    private var zoomGesture: some Gesture {
        MagnifyGesture()
            .onChanged { v in
                if zoomStart == nil { zoomStart = pxPerSec }
                setZoom((zoomStart ?? pxPerSec) * v.magnification)
            }
            .onEnded { _ in zoomStart = nil }
    }

    private func zoom(by f: CGFloat) { setZoom(pxPerSec * f) }

    /// Zoom mantendo o cursor no mesmo lugar da tela.
    private func setZoom(_ newPx: CGFloat) {
        let px = min(max(newPx, 8), 900)
        let t = model.clock.time
        let screenX = CGFloat(t - origin) * pxPerSec
        pxPerSec = px
        origin = max(0, t - Double(screenX / px))
    }

    private func fit() {
        let d = max(model.duration, 0.5)
        pxPerSec = max(trackWidth - 12, 40) / CGFloat(d)
        origin = 0
    }
}

// MARK: - Régua (tocar/arrastar = mover o cursor)

struct RulerView: View {
    let model: EditorModel
    let mapping: TimeMapping
    let fps: Double
    let duration: Double

    var body: some View {
        Canvas { ctx, size in
            let steps: [Double] = [1 / fps, 2 / fps, 5 / fps, 0.5, 1, 2, 5, 10, 30, 60]
            let major = steps.first { CGFloat($0) * mapping.pxPerSec >= 56 } ?? 60
            let minor = steps.last { $0 < major && CGFloat($0) * mapping.pxPerSec >= 8 } ?? major
            let endX = mapping.x(duration)
            ctx.fill(Path(CGRect(x: 0, y: 0, width: max(0, min(endX, size.width)), height: size.height)),
                     with: .color(.white.opacity(0.06)))
            let t0 = max(0, mapping.t(0))
            let t1 = min(duration, mapping.t(size.width))
            var i = Int((t0 / minor).rounded(.down))
            var t = Double(i) * minor
            var guardCount = 0
            while t <= t1 + 1e-9 && guardCount < 2000 {
                let x = mapping.x(t)
                let ratio = t / major
                let isMajor = abs(ratio.rounded() - ratio) < 1e-4
                var p = Path()
                p.move(to: CGPoint(x: x, y: size.height))
                p.addLine(to: CGPoint(x: x, y: size.height - (isMajor ? 10 : 5)))
                ctx.stroke(p, with: .color(.white.opacity(isMajor ? 0.7 : 0.35)), lineWidth: 1)
                if isMajor {
                    let label = Text(Self.label(t, fps: fps, step: major))
                        .font(.system(size: 9).monospacedDigit())
                        .foregroundColor(.white.opacity(0.75))
                    ctx.draw(label, at: CGPoint(x: x + 2, y: 7), anchor: .leading)
                }
                i += 1
                t = Double(i) * minor
                guardCount += 1
            }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { v in
                    model.pause()
                    model.seek(to: model.snap(mapping.t(v.location.x)))
                }
        )
    }

    static func label(_ t: Double, fps: Double, step: Double) -> String {
        if step < 0.5 {
            let s = Int(t + 1e-6)
            let f = Int(((t - Double(s)) * fps).rounded())
            return f > 0 ? "\(s)s:\(f)" : "\(s)s"
        }
        return step < 1 ? String(format: "%.1fs", t) : "\(Int(t.rounded()))s"
    }
}

// MARK: - Navegador (janela visível sobre a duração inteira, arraste para rolar)

struct NavigatorBar: View {
    @Binding var origin: Double
    let visible: Double
    let duration: Double
    @State private var startOrigin: Double?

    var body: some View {
        GeometryReader { geo in
            let d = max(duration, 0.01)
            let w = geo.size.width
            let x0 = CGFloat(origin / d) * w
            let ww = max(CGFloat(min(visible, d) / d) * w, 14)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08))
                Capsule().fill(Color.accentColor.opacity(0.6))
                    .frame(width: min(ww, w))
                    .offset(x: min(x0, max(w - ww, 0)))
            }
            .frame(height: 6)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        if startOrigin == nil { startOrigin = origin }
                        let dt = Double(v.translation.width / max(w, 1)) * d
                        origin = min(max((startOrigin ?? 0) + dt, 0), max(d - visible * 0.5, 0))
                    }
                    .onEnded { _ in startOrigin = nil }
            )
        }
    }
}

// MARK: - Cursor (linha vermelha) + seguir durante o play

struct PlayheadOverlay: View {
    @ObservedObject var clock: PlaybackClock
    let mapping: TimeMapping
    let width: CGFloat
    @Binding var origin: Double

    var body: some View {
        let x = mapping.x(clock.time)
        Rectangle()
            .fill(Color.red)
            .frame(width: 1.5)
            .frame(maxHeight: .infinity)
            .offset(x: TimelinePanel.labelWidth + x - 0.75)
            .opacity(x >= 0 && x <= width ? 1 : 0)
            .onChange(of: clock.time) { _, t in
                guard clock.isPlaying else { return }
                let visible = Double(width / max(mapping.pxPerSec, 0.001))
                if t > mapping.origin + visible * 0.92 || t < mapping.origin {
                    origin = max(0, t - visible * 0.08)
                }
            }
    }
}

// MARK: - Barra da camada (arrastar o meio = mover; pontas = aparar entrada/saída)

struct LayerBar: View {
    @ObservedObject var model: EditorModel
    let layer: Layer
    let selected: Bool
    let mapping: TimeMapping
    let width: CGFloat
    let height: CGFloat
    @State private var original: Layer?

    var body: some View {
        let inX = mapping.x(layer.startTime)
        let outX = mapping.x(layer.outPoint(duration: model.duration))
        let x0 = max(inX, -20)
        let x1 = min(outX, width + 20)
        let barW = max(x1 - x0, 8)
        let keyTimes = Array(Set(layer.allKeyTimes().map { ($0 * 1000).rounded() / 1000 })).sorted()

        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 5)
                .fill(selected ? Color.accentColor.opacity(0.75) : Color.accentColor.opacity(0.4))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.white.opacity(selected ? 0.8 : 0.2), lineWidth: 1))
                .frame(width: barW, height: height - 10)
                .offset(x: x0)
                .onTapGesture { model.selectedLayerID = layer.id }
                .gesture(moveGesture)

            ForEach(keyTimes, id: \.self) { t in
                let kx = mapping.x(t)
                Circle().fill(Color.white.opacity(0.85))
                    .frame(width: 4, height: 4)
                    .offset(x: kx - 2)
                    .opacity(kx > -4 && kx < width + 4 ? 1 : 0)
                    .allowsHitTesting(false)
            }

            trimHandle(isIn: true).offset(x: inX - 11)
            trimHandle(isIn: false).offset(x: outX - 11)
        }
        .frame(width: width, height: height, alignment: .leading)
    }

    private func trimHandle(isIn: Bool) -> some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(Color.white.opacity(selected ? 0.95 : 0.5))
            .frame(width: 4, height: height - 14)
            .frame(width: 22, height: height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { v in
                        if original == nil { original = layer; model.selectedLayerID = layer.id }
                        guard let o = original else { return }
                        let base = isIn ? o.startTime : o.outPoint(duration: model.duration)
                        let t = base + Double(v.translation.width / mapping.pxPerSec)
                        if isIn { model.trimIn(o, to: t) } else { model.trimOut(o, to: t) }
                    }
                    .onEnded { _ in original = nil }
            )
    }

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { v in
                if original == nil { original = layer; model.selectedLayerID = layer.id }
                guard let o = original else { return }
                model.shiftLayer(o, by: Double(v.translation.width / mapping.pxPerSec))
            }
            .onEnded { _ in original = nil }
    }
}

// MARK: - Linha de propriedade (cronômetro + keyframes)

struct PropTimelineRow: View {
    @ObservedObject var model: EditorModel
    let layer: Layer
    let desc: PropDescriptor
    let mapping: TimeMapping
    let width: CGFloat
    let height: CGFloat
    let labelWidth: CGFloat
    let onCurve: (KeyRef) -> Void

    var body: some View {
        let track = desc.track(in: layer)
        let infos = track.keyInfos
        let focused = model.focusPropID == desc.id && model.selectedLayerID == layer.id
        HStack(spacing: 0) {
            HStack(spacing: 4) {
                Button { model.toggleStopwatch(layer.id, desc.id) } label: {
                    Image(systemName: track.isAnimated ? "stopwatch.fill" : "stopwatch")
                        .font(.caption)
                        .foregroundStyle(track.isAnimated ? Color.accentColor : Color.secondary)
                        .frame(width: 22, height: height)
                }
                .buttonStyle(.borderless)
                Text(desc.label)
                    .font(.caption2)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.leading, 18)
            .frame(width: labelWidth, height: height)
            .background(focused ? Color.white.opacity(0.12) : Color.clear)
            .contentShape(Rectangle())
            .onTapGesture {
                model.selectedLayerID = layer.id
                model.focusPropID = desc.id
            }

            ZStack(alignment: .leading) {
                ForEach(segments(infos), id: \.id) { seg in
                    Rectangle()
                        .fill(Color.white.opacity(seg.hold ? 0.12 : 0.25))
                        .frame(width: max(seg.x1 - seg.x0, 0), height: seg.hold ? 1 : 2)
                        .offset(x: seg.x0)
                        .allowsHitTesting(false)
                }
                ForEach(infos) { k in
                    diamond(k)
                }
            }
            .frame(width: width, height: height, alignment: .leading)
            .clipped()
        }
        .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.05)).frame(height: 0.5) }
    }

    private struct Segment {
        var id: UUID
        var x0: CGFloat
        var x1: CGFloat
        var hold: Bool
    }

    private func segments(_ infos: [KeyInfo]) -> [Segment] {
        guard infos.count > 1 else { return [] }
        return (0..<(infos.count - 1)).map { i in
            Segment(id: infos[i].id, x0: mapping.x(infos[i].time), x1: mapping.x(infos[i + 1].time), hold: infos[i].hold)
        }
    }

    private func diamond(_ k: KeyInfo) -> some View {
        let kx = mapping.x(k.time)
        let ref = KeyRef(layerID: layer.id, propID: desc.id, keyID: k.id)
        let m = model
        return KeyDiamond(info: k, selected: model.selectedKeys.contains(k.id), mapping: mapping,
                          onSelect: { m.selectKey(ref, additive: false) },
                          onMove: { m.moveKey(ref, to: $0) },
                          onEase: { e in
                              m.selectKey(ref, additive: false)
                              m.applyEaseToSelected(e)
                          },
                          onAddToSelection: { m.selectKey(ref, additive: true) },
                          onSelectAll: { m.selectAllKeys(ref.layerID, ref.propID) },
                          onCurve: {
                              m.selectKey(ref, additive: false)
                              onCurve(ref)
                          },
                          onGoTo: {
                              m.pause()
                              m.seek(to: k.time)
                          },
                          onDelete: {
                              m.selectKey(ref, additive: false)
                              m.deleteSelectedKeys()
                          })
            .offset(x: kx - 13)
            .opacity(kx > -14 && kx < width + 14 ? 1 : 0)
    }
}

struct KeyDiamond: View {
    let info: KeyInfo
    let selected: Bool
    let mapping: TimeMapping
    let onSelect: () -> Void
    let onMove: (Double) -> Void
    let onEase: (EasePreset) -> Void
    let onAddToSelection: () -> Void
    let onSelectAll: () -> Void
    let onCurve: () -> Void
    let onGoTo: () -> Void
    let onDelete: () -> Void
    @State private var startTime: Double?

    /// Losango = linear, círculo = suavizado, quadrado = congelado (como os ícones do AE).
    private var symbol: String {
        if info.hold { return "square.fill" }
        if info.easeIn > 0.01 || info.easeOut > 0.01 { return "circle.fill" }
        return "diamond.fill"
    }

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: info.hold ? 9 : 11))
            .foregroundStyle(selected ? Color.yellow : Color.white.opacity(0.9))
            .shadow(color: .black.opacity(0.6), radius: 1)
            .frame(width: 26, height: 26)
            .contentShape(Rectangle())
            .onTapGesture(perform: onSelect)
            .gesture(
                DragGesture(minimumDistance: 3)
                    .onChanged { v in
                        if startTime == nil {
                            startTime = info.time
                            onSelect()
                        }
                        onMove((startTime ?? info.time) + Double(v.translation.width / mapping.pxPerSec))
                    }
                    .onEnded { _ in startTime = nil }
            )
            .contextMenu {
                Button { onCurve() } label: { Label("Editor de curva", systemImage: "chart.xyaxis.line") }
                ForEach(EasePreset.allCases) { e in
                    Button(e.label) { onEase(e) }
                }
                Button { onGoTo() } label: { Label("Ir para o keyframe", systemImage: "scope") }
                Button { onAddToSelection() } label: { Label("Adicionar à seleção", systemImage: "plus.circle") }
                Button { onSelectAll() } label: { Label("Selecionar todos desta propriedade", systemImage: "checklist") }
                Button(role: .destructive) { onDelete() } label: { Label("Apagar", systemImage: "trash") }
            }
    }
}
