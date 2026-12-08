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
                } else if model.showTrackOverlay, let tr = model.project.cameraTrack, tr.enabled,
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

/// Aba "Rastrear": pessoas na frente do texto + câmera rastreada por superfície.
struct TrackingPanel: View {
    @ObservedObject var model: EditorModel
    @State private var lens: Float = 26

    var body: some View {
        VStack(spacing: 10) {
            if let title = model.analysisTitle {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(.subheadline.weight(.semibold))
                    HStack {
                        ProgressView(value: model.analysisProgress)
                        Text("\(Int((model.analysisProgress * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                        Button("Cancelar") { model.cancelAnalysis() }
                            .font(.caption)
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.15)))
            }
            if let msg = model.analysisMessage {
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            peopleSection
            cameraSection
        }
        .onAppear { lens = model.project.camera.focalLength35mm }
    }

    private var peopleSection: some View {
        VStack(spacing: 8) {
            SectionTitle(text: "PESSOAS NA FRENTE DO TEXTO")
            Text("Analisa o vídeo inteiro e recorta as pessoas. Camadas marcadas ficam atrás delas, no preview e no export.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack {
                Button(model.masks == nil ? "Detectar pessoas" : "Detectar de novo") { model.detectPeople() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isAnalyzing)
                if let m = model.masks {
                    Text("\(m.count) quadros")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(role: .destructive) { model.deleteMasks() } label: { Image(systemName: "trash") }
                } else {
                    Spacer()
                }
            }
            if model.selectedLayer != nil {
                Toggle("Camada selecionada fica atrás das pessoas",
                       isOn: model.binding(\.occludedByPeople, default: false, key: "occlusion"))
                    .font(.callout)
            }
        }
    }

    private var cameraSection: some View {
        VStack(spacing: 8) {
            SectionTitle(text: "RASTREAR CÂMERA (SUPERFÍCIE)")
            Text("1. Vá até um quadro onde a superfície aparece bem.\n2. Toque em Definir superfície e arraste os 4 cantos sobre um piso, parede ou mesa com textura (de preferência seguindo linhas retas reais).\n3. Toque em Rastrear. O texto passa a ficar preso na cena.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack {
                Button(model.editingSurface ? "Pronto" : "Definir superfície") {
                    model.pause()
                    model.editingSurface.toggle()
                }
                .buttonStyle(.bordered)
                Button("Rastrear") { model.trackCamera() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isAnalyzing)
                Spacer()
            }
            if let tr = model.project.cameraTrack {
                trackDetails(tr)
            }
        }
    }

    @ViewBuilder
    private func trackDetails(_ tr: CameraTrack) -> some View {
        let pct = Int((tr.trackedFraction * 100).rounded())
        Text("Rastreado em \(pct)% dos quadros · referência em \(TransportBar.format(tr.referenceTime))")
            .font(.caption)
            .frame(maxWidth: .infinity, alignment: .leading)
        Toggle("Usar câmera rastreada", isOn: Binding(get: { tr.enabled }, set: { model.setTrackEnabled($0) }))
            .font(.callout)
        Toggle("Mostrar superfície rastreada", isOn: $model.showTrackOverlay)
            .font(.callout)
        ValueSlider(title: "Distância", value: Binding(
            get: { tr.distance },
            set: { model.setTrackDistance($0) }
        ), range: 0.3...30, format: "%.1f m")
        HStack {
            ValueSlider(title: "Lente", value: $lens, range: 13...120, format: "%.0f mm")
            Button("Aplicar") { model.resolveTrack(focal: lens) }
                .font(.caption)
                .buttonStyle(.bordered)
        }
        Text("Lente: 26 mm é a principal do iPhone; 13 mm a ultra-angular; 77–120 mm a teleobjetiva. Se o texto escorregar, teste outra lente.")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
        HStack {
            Button("Deitar na superfície") { model.placeSelectedOnSurface() }
            Button("Em pé na superfície") { model.standSelectedOnSurface() }
        }
        .buttonStyle(.bordered)
        .font(.caption)
        .disabled(model.selectedLayer == nil)
        Button(role: .destructive) { model.deleteTrack() } label: {
            Label("Apagar rastreamento", systemImage: "trash")
        }
        .font(.caption)
    }
}
