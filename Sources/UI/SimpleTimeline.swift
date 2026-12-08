import SwiftUI

/// Timeline principal, no estilo dos editores de celular: a linha branca do "agora" fica parada no meio
/// e o conteúdo desliza com o dedo. Faixa de miniaturas do vídeo + uma barra por texto.
struct SimpleTimeline: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var clock: PlaybackClock
    var onAddText: () -> Void
    var onEditText: () -> Void
    var onEditCaption: () -> Void = {}

    @State private var pxPerSec: CGFloat = 60
    @State private var scrubStart: Double?
    @State private var zoomStart: CGFloat?
    @State private var didFit = false

    static let rulerHeight: CGFloat = 18
    static let stripHeight: CGFloat = 46
    static let gap: CGFloat = 6
    static let captionHeight: CGFloat = 30

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let center = w / 2
            let now = clock.time
            let pps = pxPerSec
            let map: (Double) -> CGFloat = { center + CGFloat($0 - now) * pps }
            let layers = Array(model.project.layers.reversed())
            let hasCaps = model.hasCaptions
            let fixed = Self.rulerHeight + Self.stripHeight + Self.gap * 3 + 34 + (hasCaps ? Self.captionHeight + Self.gap : 0)
            let rowH = layers.isEmpty ? 34 : min(max((geo.size.height - fixed) / CGFloat(layers.count) - Self.gap, 22), 36)

            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: Self.gap) {
                    TimelineRuler(map: map, width: w, duration: model.duration, pxPerSec: pps)
                        .frame(height: Self.rulerHeight)
                    filmstrip(map: map, width: w)
                        .frame(height: Self.stripHeight)
                    if hasCaps, let track = model.project.captions {
                        CaptionLane(model: model, track: track, map: map, width: w, pxPerSec: pps,
                                    onEdit: onEditCaption)
                            .frame(width: w, height: Self.captionHeight, alignment: .leading)
                    }
                    if layers.isEmpty {
                        HStack {
                            Spacer()
                            HintLabel(icon: "hand.tap", text: "Toque em Texto aqui embaixo para começar")
                            Spacer()
                        }
                        .frame(height: 34)
                    } else {
                        ForEach(layers) { layer in
                            TimelineClip(model: model, layer: layer, selected: layer.id == model.selectedLayerID,
                                         map: map, width: w, height: rowH, pxPerSec: pps,
                                         onEditText: onEditText)
                                .frame(width: w, height: rowH, alignment: .leading)
                        }
                    }
                    Button(action: onAddText) {
                        Label("Adicionar texto", systemImage: "plus")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.secondary)
                            .padding(.horizontal, 12)
                            .frame(height: 28)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(Theme.muted, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            )
                    }
                    .buttonStyle(PressableStyle())
                    .padding(.leading, 12)
                    Spacer(minLength: 0)
                }
                // Linha do "agora"
                VStack(spacing: 0) {
                    Circle().fill(Color.white).frame(width: 9, height: 9)
                    Rectangle().fill(Color.white).frame(width: 2)
                }
                .frame(maxHeight: .infinity)
                .shadow(color: .black.opacity(0.5), radius: 2)
                .offset(x: center - 4.5)
                .allowsHitTesting(false)
            }
            .frame(width: w, height: geo.size.height, alignment: .topLeading)
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture { model.selectedLayerID = nil; model.selectedCaptionID = nil }
            .gesture(scrubGesture)
            .simultaneousGesture(zoomGesture)
            .onAppear {
                guard !didFit else { return }
                didFit = true
                let d = max(model.duration, 0.5)
                pxPerSec = min(max(w * 0.9 / CGFloat(d), 24), 120)
            }
        }
    }

    // MARK: Miniaturas do vídeo

    @ViewBuilder
    private func filmstrip(map: @escaping (Double) -> CGFloat, width: CGFloat) -> some View {
        let x0 = map(0)
        let x1 = map(model.duration)
        let frames = model.filmstrip
        let step = frames.count > 1 ? frames[1].time - frames[0].time : max(model.duration, 0.01)
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Theme.surface2)
                .frame(width: max(x1 - x0, 1))
                .offset(x: x0)
            ForEach(frames) { f in
                let fx = map(f.time)
                let fw = CGFloat(step) * pxPerSec + 0.5
                if fx + fw > -10 && fx < width + 10 {
                    Image(uiImage: f.image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: max(fw, 1), height: Self.stripHeight)
                        .clipped()
                        .offset(x: fx)
                }
            }
        }
        .frame(width: width, height: Self.stripHeight, alignment: .leading)
        .mask(alignment: .leading) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .frame(width: max(x1 - x0, 1), height: Self.stripHeight)
                .offset(x: x0)
        }
        .allowsHitTesting(false)
    }

    // MARK: Gestos

    private var scrubGesture: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { v in
                if scrubStart == nil {
                    model.pause()
                    scrubStart = clock.time
                }
                let t = (scrubStart ?? 0) - Double(v.translation.width / max(pxPerSec, 1))
                model.seek(to: min(max(t, 0), model.duration))
            }
            .onEnded { _ in
                scrubStart = nil
                model.seek(to: model.snap(clock.time))
            }
    }

    private var zoomGesture: some Gesture {
        MagnifyGesture()
            .onChanged { v in
                if zoomStart == nil { zoomStart = pxPerSec }
                pxPerSec = min(max((zoomStart ?? pxPerSec) * v.magnification, 8), 600)
            }
            .onEnded { _ in zoomStart = nil }
    }
}

// MARK: - Régua

struct TimelineRuler: View {
    let map: (Double) -> CGFloat
    let width: CGFloat
    let duration: Double
    let pxPerSec: CGFloat

    var body: some View {
        Canvas { ctx, size in
            let steps: [Double] = [0.25, 0.5, 1, 2, 5, 10, 30, 60]
            let major = steps.first { CGFloat($0) * pxPerSec >= 64 } ?? 60
            let minor = major / 4
            var t = 0.0
            var guardCount = 0
            while t <= duration + 1e-6 && guardCount < 4000 {
                let x = map(t)
                if x > -30 && x < size.width + 30 {
                    let ratio = t / major
                    if abs(ratio.rounded() - ratio) < 1e-4 {
                        let label = Text(Self.label(t, step: major))
                            .font(.system(size: 10, weight: .medium).monospacedDigit())
                            .foregroundColor(Theme.muted)
                        ctx.draw(label, at: CGPoint(x: x, y: size.height / 2), anchor: .center)
                    } else {
                        let dot = Path(ellipseIn: CGRect(x: x - 1.25, y: size.height / 2 - 1.25, width: 2.5, height: 2.5))
                        ctx.fill(dot, with: .color(Theme.muted.opacity(0.7)))
                    }
                }
                t += minor
                guardCount += 1
            }
        }
        .allowsHitTesting(false)
    }

    static func label(_ t: Double, step: Double) -> String {
        if t >= 60 {
            let m = Int(t) / 60
            let s = Int(t) % 60
            return String(format: "%d:%02d", m, s)
        }
        if step < 1 { return String(format: "%.1fs", t) }
        return "\(Int(t.rounded()))s"
    }
}

// MARK: - Barra de um texto

struct TimelineClip: View {
    @ObservedObject var model: EditorModel
    let layer: Layer
    let selected: Bool
    let map: (Double) -> CGFloat
    let width: CGFloat
    let height: CGFloat
    let pxPerSec: CGFloat
    let onEditText: () -> Void

    @State private var original: Layer?
    @State private var scrubStart: Double?

    var body: some View {
        let inX = map(layer.startTime)
        let outX = map(layer.outPoint(duration: model.duration))
        let x0 = max(inX, -14)
        let x1 = min(outX, width + 14)
        let barW = max(x1 - x0, 8)
        let keyTimes = Array(Set(layer.allKeyTimes().map { ($0 * 100).rounded() / 100 })).sorted()

        ZStack(alignment: .leading) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? Theme.accent : Theme.accent.opacity(0.24))
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(selected ? Color.white : Theme.accent.opacity(0.7), lineWidth: selected ? 2 : 1)
                HStack(spacing: 6) {
                    Image(systemName: layer.visible ? "textformat" : "eye.slash")
                        .font(.system(size: 11, weight: .bold))
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    if layer.effects.needsOffscreen {
                        Image(systemName: "wand.and.stars").font(.system(size: 10))
                    }
                    if layer.occludedByPeople {
                        Image(systemName: "person.fill").font(.system(size: 10))
                    }
                }
                .foregroundStyle(.white)
                .padding(.leading, max(10, 10 - x0 + max(x0, 0)))
                .padding(.trailing, 6)
                ForEach(keyTimes, id: \.self) { kt in
                    let kx = map(kt) - x0
                    if kx > -6 && kx < barW + 6 {
                        Image(systemName: "diamond.fill")
                            .font(.system(size: 7))
                            .foregroundStyle(Theme.key)
                            .shadow(color: .black.opacity(0.6), radius: 1)
                            .offset(x: kx - 3.5, y: height / 2 - 6)
                    }
                }
            }
            .frame(width: barW, height: height)
            .opacity(layer.visible ? 1 : 0.45)
            .offset(x: x0)
            .onTapGesture {
                Theme.haptic()
                if selected { onEditText() } else { model.selectedLayerID = layer.id }
            }
            .gesture(bodyDrag)
            .contextMenu {
                Button { model.selectedLayerID = layer.id; onEditText() } label: { Label("Editar texto", systemImage: "pencil") }
                Button { model.selectedLayerID = layer.id; model.duplicateSelected() } label: { Label("Duplicar", systemImage: "plus.square.on.square") }
                Button { model.selectedLayerID = layer.id; model.splitSelected() } label: { Label("Dividir no cursor", systemImage: "scissors") }
                Button { model.toggleVisibility(layer.id) } label: {
                    Label(layer.visible ? "Ocultar" : "Mostrar", systemImage: layer.visible ? "eye.slash" : "eye")
                }
                Divider()
                Button(role: .destructive) { model.deleteLayer(layer.id) } label: { Label("Apagar texto", systemImage: "trash") }
            }

            if selected {
                trimHandle(isIn: true).offset(x: inX - 26)
                trimHandle(isIn: false).offset(x: outX - 4)
            }
        }
        .frame(width: width, height: height, alignment: .leading)
    }

    private var title: String {
        let first = layer.text.string.split(separator: "\n").first.map(String.init) ?? ""
        return first.trimmingCharacters(in: .whitespaces).isEmpty ? layer.name : first
    }

    /// Barra selecionada: arrastar move no tempo. Não selecionada: arrastar desliza a timeline.
    private var bodyDrag: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { v in
                if selected {
                    if original == nil { original = layer; model.pause() }
                    if let o = original { model.shiftLayer(o, by: Double(v.translation.width / max(pxPerSec, 1))) }
                } else {
                    if scrubStart == nil { scrubStart = model.clock.time; model.pause() }
                    let t = (scrubStart ?? 0) - Double(v.translation.width / max(pxPerSec, 1))
                    model.seek(to: min(max(t, 0), model.duration))
                }
            }
            .onEnded { _ in
                original = nil
                if scrubStart != nil {
                    scrubStart = nil
                    model.seek(to: model.snap(model.clock.time))
                }
            }
    }

    /// Alça branca (fora da barra, área de toque larga) para escolher quando o texto entra e sai.
    private func trimHandle(isIn: Bool) -> some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(Color.white)
            .frame(width: 10, height: height)
            .overlay(
                Image(systemName: isIn ? "chevron.compact.left" : "chevron.compact.right")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(Theme.accent)
            )
            .frame(width: 30, height: height + 8)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { v in
                        if original == nil { original = layer; model.pause() }
                        guard let o = original else { return }
                        let base = isIn ? o.startTime : o.outPoint(duration: model.duration)
                        let t = base + Double(v.translation.width / max(pxPerSec, 1))
                        // o cursor não anda durante o corte (a timeline deslizaria sob o dedo)
                        if isIn { model.trimIn(o, to: t) } else { model.trimOut(o, to: t) }
                    }
                    .onEnded { _ in original = nil; Theme.haptic() }
            )
    }
}

// MARK: - Faixa das legendas

/// Uma faixa com um bloco por legenda. Toque seleciona (de novo: corrigir), arrastar a selecionada
/// move no tempo, as alças brancas mudam início e fim.
struct CaptionLane: View {
    @ObservedObject var model: EditorModel
    let track: CaptionTrack
    let map: (Double) -> CGFloat
    let width: CGFloat
    let pxPerSec: CGFloat
    let onEdit: () -> Void

    @State private var original: CaptionTrack?
    @State private var scrubStart: Double?

    var body: some View {
        let selected = model.selectedCaptionID
        ZStack(alignment: .leading) {
            ForEach(track.segments) { seg in
                let x0 = map(seg.start), x1 = map(seg.end)
                if x1 > -40 && x0 < width + 40 {
                    block(seg, x0: x0, x1: x1, isSelected: seg.id == selected)
                }
            }
            if let id = selected, let seg = track.segments.first(where: { $0.id == id }) {
                handle(seg, isIn: true).offset(x: map(seg.start) - 26)
                handle(seg, isIn: false).offset(x: map(seg.end) - 4)
            }
        }
        .frame(width: width, height: SimpleTimeline.captionHeight, alignment: .leading)
        .opacity(track.enabled ? 1 : 0.4)
    }

    private func block(_ seg: CaptionSegment, x0: CGFloat, x1: CGFloat, isSelected: Bool) -> some View {
        let w = max(x1 - x0 - 1.5, 4)
        let color = Color(red: 1.0, green: 0.62, blue: 0.04)
        return ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isSelected ? color : color.opacity(0.26))
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(isSelected ? Color.white : color.opacity(0.7), lineWidth: isSelected ? 2 : 1)
            if w > 22 {
                Text(track.style.uppercase ? seg.text.uppercased() : seg.text)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
            }
        }
        .frame(width: w, height: SimpleTimeline.captionHeight)
        .offset(x: x0)
        .onTapGesture {
            Theme.haptic()
            if isSelected { onEdit() } else {
                model.selectedCaptionID = seg.id
                if model.clock.time < seg.start || model.clock.time >= seg.end { model.seek(to: seg.start) }
            }
        }
        .gesture(drag(seg, isSelected: isSelected))
        .contextMenu {
            Button { model.selectedCaptionID = seg.id; onEdit() } label: { Label("Corrigir", systemImage: "text.cursor") }
            Button { model.selectedCaptionID = seg.id; model.splitCaptionAtPlayhead() } label: { Label("Dividir no cursor", systemImage: "scissors") }
            Button { model.selectedCaptionID = seg.id; model.mergeCaptionWithNext() } label: { Label("Juntar com a próxima", systemImage: "arrow.merge") }
            Divider()
            Button(role: .destructive) { model.deleteCaption(seg.id) } label: { Label("Apagar legenda", systemImage: "trash") }
        }
    }

    private func drag(_ seg: CaptionSegment, isSelected: Bool) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { v in
                let dt = Double(v.translation.width / max(pxPerSec, 1))
                if isSelected {
                    if original == nil { original = model.project.captions; model.pause() }
                    if let o = original { model.shiftCaption(o, id: seg.id, by: dt) }
                } else {
                    if scrubStart == nil { scrubStart = model.clock.time; model.pause() }
                    model.seek(to: min(max((scrubStart ?? 0) - dt, 0), model.duration))
                }
            }
            .onEnded { _ in
                original = nil
                if scrubStart != nil {
                    scrubStart = nil
                    model.seek(to: model.snap(model.clock.time))
                }
            }
    }

    private func handle(_ seg: CaptionSegment, isIn: Bool) -> some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(Color.white)
            .frame(width: 10, height: SimpleTimeline.captionHeight)
            .overlay(
                Image(systemName: isIn ? "chevron.compact.left" : "chevron.compact.right")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(Color(red: 1.0, green: 0.62, blue: 0.04))
            )
            .frame(width: 30, height: SimpleTimeline.captionHeight + 6)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { v in
                        if original == nil { original = model.project.captions; model.pause() }
                        guard let o = original, let os = o.segments.first(where: { $0.id == seg.id }) else { return }
                        let dt = Double(v.translation.width / max(pxPerSec, 1))
                        if isIn { model.trimCaption(o, id: seg.id, start: os.start + dt) }
                        else { model.trimCaption(o, id: seg.id, end: os.end + dt) }
                    }
                    .onEnded { _ in original = nil; Theme.haptic() }
            )
    }
}
