import SwiftUI

/// Editor de curva do trecho entre dois keyframes (equivalente ao Graph Editor do AE,
/// em forma normalizada: x = tempo do trecho, y = progresso do valor; acima de 1 = overshoot).
struct CurveEditorView: View {
    @ObservedObject var model: EditorModel
    let ref: KeyRef
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            content
                .padding()
                .navigationTitle("Curva")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } }
                }
        }
        .presentationDetents([.medium, .large])
    }

    private struct SegmentInfo {
        var a: KeyInfo
        var b: KeyInfo
        var refA: KeyRef
        var refB: KeyRef
        var propLabel: String
    }

    private var segment: SegmentInfo? {
        guard let layer = model.layer(ref.layerID),
              let d = PropertyRegistry.descriptor(id: ref.propID, in: layer) else { return nil }
        let infos = d.track(in: layer).keyInfos
        guard infos.count >= 2, let i = infos.firstIndex(where: { $0.id == ref.keyID }) else { return nil }
        let ia = i == infos.count - 1 ? i - 1 : i
        let a = infos[ia]
        let b = infos[ia + 1]
        return SegmentInfo(a: a, b: b,
                           refA: KeyRef(layerID: ref.layerID, propID: ref.propID, keyID: a.id),
                           refB: KeyRef(layerID: ref.layerID, propID: ref.propID, keyID: b.id),
                           propLabel: "\(d.group) › \(d.label)")
    }

    @ViewBuilder
    private var content: some View {
        if let s = segment {
            VStack(alignment: .leading, spacing: 12) {
                Text("\(s.propLabel)  ·  \(String(format: "%.2fs → %.2fs", s.a.time, s.b.time))")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                CurveCanvas(x1: s.a.easeOut, y1: s.a.easeOutY, x2: 1 - s.b.easeIn, y2: 1 - s.b.easeInY,
                            hold: s.a.hold,
                            onP1: { x, y in
                                var a = s.a
                                a.hold = false
                                a.easeOut = x
                                a.easeOutY = y
                                model.setKeyInfo(s.refA, a)
                            },
                            onP2: { x, y in
                                var b = s.b
                                b.easeIn = 1 - x
                                b.easeInY = 1 - y
                                model.setKeyInfo(s.refB, b)
                                if s.a.hold {
                                    var a = s.a
                                    a.hold = false
                                    model.setKeyInfo(s.refA, a)
                                }
                            })
                    .frame(height: 220)

                Text(String(format: "cubic-bezier(%.2f, %.2f, %.2f, %.2f)",
                            s.a.easeOut, s.a.easeOutY, 1 - s.b.easeIn, 1 - s.b.easeInY))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)

                Toggle("Congelar (hold) até o próximo keyframe", isOn: Binding(
                    get: { s.a.hold },
                    set: { v in
                        var a = s.a
                        a.hold = v
                        model.setKeyInfo(s.refA, a)
                    }
                ))
                .font(.callout)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                    ForEach(CurvePreset.allCases) { p in
                        Button {
                            var a = s.a
                            var b = s.b
                            a.hold = false
                            a.easeOut = p.points.0
                            a.easeOutY = p.points.1
                            b.easeIn = 1 - p.points.2
                            b.easeInY = 1 - p.points.3
                            model.setKeyInfo(s.refA, a)
                            model.setKeyInfo(s.refB, b)
                        } label: {
                            VStack(spacing: 4) {
                                CurveThumb(points: p.points).frame(height: 28)
                                Text(p.label).font(.caption2)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        } else {
            Text("Este keyframe precisa de um vizinho para formar um trecho de curva.")
                .foregroundStyle(.secondary)
        }
    }
}

enum CurvePreset: String, CaseIterable, Identifiable {
    case linear, easy, easeIn, easeOut, strong, overshoot, anticipate, backAndForth

    var id: String { rawValue }

    var label: String {
        switch self {
        case .linear: return "Linear"
        case .easy: return "Suave"
        case .easeIn: return "Acelera"
        case .easeOut: return "Desacelera"
        case .strong: return "Forte"
        case .overshoot: return "Passa e volta"
        case .anticipate: return "Antecipa"
        case .backAndForth: return "Antecipa + passa"
        }
    }

    /// (x1, y1, x2, y2) no formato cubic-bezier.
    var points: (Double, Double, Double, Double) {
        switch self {
        case .linear: return (0, 0, 1, 1)
        case .easy: return (1.0 / 3.0, 0, 2.0 / 3.0, 1)
        case .easeIn: return (0.55, 0, 1, 1)
        case .easeOut: return (0, 0, 0.45, 1)
        case .strong: return (0.8, 0, 0.2, 1)
        case .overshoot: return (0.34, 1.56, 0.64, 1)
        case .anticipate: return (0.6, -0.28, 0.735, 0.045)
        case .backAndForth: return (0.68, -0.55, 0.265, 1.55)
        }
    }
}

struct CurveThumb: View {
    let points: (Double, Double, Double, Double)

    var body: some View {
        Canvas { ctx, size in
            let lo = -0.6, hi = 1.6
            func pt(_ x: Double, _ y: Double) -> CGPoint {
                CGPoint(x: x * size.width, y: size.height * (1 - (y - lo) / (hi - lo)))
            }
            var p = Path()
            for i in 0...24 {
                let x = Double(i) / 24
                let y = CubicBezier.solve(x1: points.0, y1: points.1, x2: points.2, y2: points.3, x: x)
                if i == 0 { p.move(to: pt(x, y)) } else { p.addLine(to: pt(x, y)) }
            }
            ctx.stroke(p, with: .color(.accentColor), lineWidth: 1.5)
        }
    }
}

struct CurveCanvas: View {
    let x1: Double
    let y1: Double
    let x2: Double
    let y2: Double
    let hold: Bool
    let onP1: (Double, Double) -> Void
    let onP2: (Double, Double) -> Void

    private let lo = -0.6
    private let hi = 1.6

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack(alignment: .topLeading) {
                Canvas { ctx, sz in
                    func pt(_ x: Double, _ y: Double) -> CGPoint {
                        CGPoint(x: x * sz.width, y: sz.height * (1 - (y - lo) / (hi - lo)))
                    }
                    // grade
                    for y in [0.0, 0.5, 1.0] {
                        var g = Path()
                        g.move(to: pt(0, y))
                        g.addLine(to: pt(1, y))
                        ctx.stroke(g, with: .color(.white.opacity(y == 0.5 ? 0.08 : 0.25)), lineWidth: 1)
                    }
                    for x in [0.25, 0.5, 0.75] {
                        var g = Path()
                        g.move(to: pt(x, lo))
                        g.addLine(to: pt(x, hi))
                        ctx.stroke(g, with: .color(.white.opacity(0.06)), lineWidth: 1)
                    }
                    // curva
                    var c = Path()
                    if hold {
                        c.move(to: pt(0, 0))
                        c.addLine(to: pt(1, 0))
                        c.addLine(to: pt(1, 1))
                    } else {
                        for i in 0...80 {
                            let x = Double(i) / 80
                            let y = CubicBezier.solve(x1: x1, y1: y1, x2: x2, y2: y2, x: x)
                            if i == 0 { c.move(to: pt(x, y)) } else { c.addLine(to: pt(x, y)) }
                        }
                    }
                    ctx.stroke(c, with: .color(.accentColor), lineWidth: 2.5)
                    if !hold {
                        var h = Path()
                        h.move(to: pt(0, 0))
                        h.addLine(to: pt(x1, y1))
                        h.move(to: pt(1, 1))
                        h.addLine(to: pt(x2, y2))
                        ctx.stroke(h, with: .color(.yellow.opacity(0.7)), lineWidth: 1)
                    }
                }
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.05)))

                handle(x: x1, y: y1, size: size, color: .yellow, onChange: onP1)
                handle(x: x2, y: y2, size: size, color: .orange, onChange: onP2)
            }
            .coordinateSpace(name: "curve")
        }
    }

    private func toView(_ x: Double, _ y: Double, _ size: CGSize) -> CGPoint {
        CGPoint(x: x * size.width, y: size.height * (1 - (y - lo) / (hi - lo)))
    }

    private func handle(x: Double, y: Double, size: CGSize, color: Color,
                        onChange: @escaping (Double, Double) -> Void) -> some View {
        let p = toView(x, y, size)
        return Circle()
            .fill(color)
            .frame(width: 18, height: 18)
            .overlay(Circle().stroke(Color.black.opacity(0.5), lineWidth: 1))
            .frame(width: 44, height: 44)
            .contentShape(Circle())
            .position(p)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("curve"))
                    .onChanged { v in
                        let nx = min(max(Double(v.location.x / max(size.width, 1)), 0), 1)
                        let ny = lo + (1 - Double(v.location.y / max(size.height, 1))) * (hi - lo)
                        onChange(nx, min(max(ny, -1), 2))
                    }
            )
    }
}
