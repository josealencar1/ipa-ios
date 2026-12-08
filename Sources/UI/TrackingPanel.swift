import SwiftUI
import simd

/// Desenha sobre o preview: os 4 cantos editáveis da superfície, ou a superfície rastreada no tempo atual.
struct SurfaceOverlay: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var clock: PlaybackClock

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                if model.editingSurface {
                    quadPath(model.surfaceQuad, size)
                        .fill(Color.yellow.opacity(0.15))
                    quadPath(model.surfaceQuad, size)
                        .stroke(Color.yellow, lineWidth: 2)
                    ForEach(0..<4, id: \.self) { i in
                        Circle()
                            .fill(Color.yellow)
                            .frame(width: 18, height: 18)
                            .overlay(Circle().stroke(Color.black.opacity(0.6), lineWidth: 1))
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                            .position(point(model.surfaceQuad[i], size))
                            .gesture(
                                DragGesture(minimumDistance: 0, coordinateSpace: .named("surface"))
                                    .onChanged { v in
                                        let x = Float(min(max(v.location.x / max(size.width, 1), 0), 1))
                                        let y = Float(min(max(v.location.y / max(size.height, 1), 0), 1))
                                        model.surfaceQuad[i] = SIMD2<Float>(x, y)
                                    }
                            )
                    }
                } else if model.showTrackOverlay, let tr = model.project.cameraTrack, tr.enabled, !tr.isFree,
                          let q = tr.projectedQuad(at: clock.time) {
                    quadPath(q, size)
                        .stroke(Color.green.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                }
            }
            .frame(width: size.width, height: size.height)
        }
        .coordinateSpace(name: "surface")
        .allowsHitTesting(model.editingSurface)
    }

    private func point(_ p: SIMD2<Float>, _ size: CGSize) -> CGPoint {
        CGPoint(x: CGFloat(p.x) * size.width, y: CGFloat(p.y) * size.height)
    }

    private func quadPath(_ q: [SIMD2<Float>], _ size: CGSize) -> Path {
        var path = Path()
        guard let first = q.first else { return path }
        path.move(to: point(first, size))
        for p in q.dropFirst() { path.addLine(to: point(p, size)) }
        path.closeSubpath()
        return path
    }
}

enum TrackingSection { case people, camera }

/// Painéis "Rastrear" (câmera) e "Pessoas" (texto atrás de quem passa na frente).
struct TrackingPanel: View {
    @ObservedObject var model: EditorModel
    var section: TrackingSection = .camera
    @State private var lens: Float = 26
    @State private var showSurface = false

    var body: some View {
        VStack(spacing: 12) {
            if let title = model.analysisTitle {
                Card {
                    Text(title).font(.subheadline.weight(.semibold))
                    HStack {
                        ProgressView(value: model.analysisProgress).tint(Theme.accent)
                        Text("\(Int((model.analysisProgress * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                        Button("Cancelar") { model.cancelAnalysis() }
                            .font(.caption)
                    }
                }
            }
            if let msg = model.analysisMessage {
                HintLabel(icon: "info.circle", text: msg)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            switch section {
            case .people: peopleSection
            case .camera: cameraSection
            }
        }
        .onAppear { lens = model.project.camera.focalLength35mm }
    }

    // MARK: Pessoas

    private var peopleSection: some View {
        VStack(spacing: 12) {
            Button {
                model.detectPeople()
            } label: {
                Label(model.masks == nil ? "Detectar pessoas no vídeo" : "Detectar de novo", systemImage: "person.crop.rectangle")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(model.isAnalyzing)

            if let m = model.masks {
                Card {
                    HStack {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        Text("Pessoas recortadas em \(m.count) quadros")
                        Spacer()
                        Button(role: .destructive) { model.deleteMasks() } label: { Image(systemName: "trash") }
                    }
                    .font(.subheadline)
                    if model.selectedLayer != nil {
                        Toggle("Este texto fica atrás das pessoas",
                               isOn: model.binding(\.occludedByPeople, default: false, key: "occlusion"))
                            .font(.subheadline)
                    } else {
                        Text("Selecione um texto para escolher se ele fica atrás das pessoas.")
                            .font(.footnote).foregroundStyle(Theme.secondary)
                    }
                }
            }
        }
    }

    // MARK: Câmera

    private var cameraSection: some View {
        VStack(spacing: 12) {
            Button {
                model.trackCamera(onSurface: false)
            } label: {
                Label(model.project.cameraTrack == nil ? "Rastrear câmera" : "Rastrear de novo", systemImage: "scope")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(model.isAnalyzing)

            if let tr = model.project.cameraTrack {
                trackDetails(tr)
            }

            DisclosureGroup(isExpanded: $showSurface) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Use quando quiser o texto deitado num piso, mesa ou parede. Vá até um quadro onde a superfície aparece bem, toque em Desenhar e arraste os 4 cantos amarelos sobre ela.")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondary)
                    HStack {
                        Button(model.editingSurface ? "Pronto" : "Desenhar superfície") {
                            model.pause()
                            model.editingSurface.toggle()
                        }
                        .buttonStyle(.bordered)
                        Button("Rastrear pela superfície") { model.trackCamera(onSurface: true) }
                            .buttonStyle(.bordered)
                            .disabled(model.isAnalyzing)
                    }
                    .font(.subheadline)
                    if let tr = model.project.cameraTrack, !tr.isFree {
                        HStack {
                            Button("Deitar na superfície") { model.placeSelectedOnSurface() }
                            Button("Em pé na superfície") { model.standSelectedOnSurface() }
                        }
                        .buttonStyle(.bordered)
                        .font(.caption)
                        .disabled(model.selectedLayer == nil)
                        Toggle("Mostrar contorno da superfície", isOn: $model.showTrackOverlay)
                            .font(.subheadline)
                    }
                }
                .padding(.top, 8)
            } label: {
                Label("Prender numa superfície (opcional)", systemImage: "square.on.square.dashed")
                    .font(.subheadline.weight(.semibold))
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
        }
    }

    @ViewBuilder
    private func trackDetails(_ tr: CameraTrack) -> some View {
        let pct = Int((tr.trackedFraction * 100).rounded())
        Card {
            HStack {
                Image(systemName: pct >= 80 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(pct >= 80 ? .green : .yellow)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr.isFree ? "Câmera rastreada · texto flutuando" : "Câmera rastreada · presa na superfície")
                        .font(.subheadline.weight(.semibold))
                    Text("\(pct)% dos quadros")
                        .font(.caption).foregroundStyle(Theme.secondary)
                }
                Spacer()
                Button(role: .destructive) { model.deleteTrack() } label: { Image(systemName: "trash") }
            }
            Toggle("Usar câmera rastreada", isOn: Binding(get: { tr.enabled }, set: { model.setTrackEnabled($0) }))
                .font(.subheadline)
            ValueSlider(title: "Profundidade", value: Binding(
                get: { tr.distance },
                set: { model.setTrackDistance($0) }
            ), range: 0.3...30, format: "%.1f m")
            Text("Se o texto parecer \"escorregar\" no vídeo, ajuste a Profundidade até ele ficar parado no lugar.")
                .font(.caption2).foregroundStyle(Theme.secondary)
            HStack {
                ValueSlider(title: "Lente", value: $lens, range: 13...120, format: "%.0f mm")
                Button("Aplicar") { model.resolveTrack(focal: lens) }
                    .font(.caption)
                    .buttonStyle(.bordered)
            }
            Text("26 mm = lente normal do iPhone, 13 mm = ultra-angular (0,5x), 77–120 mm = zoom.")
                .font(.caption2).foregroundStyle(Theme.secondary)
        }
    }
}
