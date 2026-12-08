import SwiftUI
import simd

enum PanelTab: String, CaseIterable, Identifiable {
    case layers, text, transform, look
    var id: String { rawValue }
    var label: String {
        switch self {
        case .layers: return "Camadas"
        case .text: return "Texto"
        case .transform: return "Posição"
        case .look: return "Aparência"
        }
    }
}

struct EditorView: View {
    @StateObject private var model: EditorModel
    @State private var tab: PanelTab = .text
    @State private var showExport = false
    @State private var dragStart: Transform3D?
    @State private var pinchStart: Transform3D?
    @State private var rotateStart: Transform3D?

    init(project: Project) {
        _model = StateObject(wrappedValue: EditorModel(project: project))
    }

    private var videoAspect: CGFloat {
        CGFloat(model.project.video?.aspect ?? (9.0 / 16.0))
    }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                let fittedHeight = min(geo.size.height, geo.size.width / videoAspect)
                PreviewView(model: model)
                    .aspectRatio(videoAspect, contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(manipulation(previewHeight: fittedHeight))
            }
            .background(Color.black)

            TransportBar(model: model, clock: model.clock)

            VStack(spacing: 8) {
                Picker("Painel", selection: $tab) {
                    ForEach(PanelTab.allCases) { t in Text(t.label).tag(t) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)

                ScrollView {
                    Group {
                        switch tab {
                        case .layers: LayersPanel(model: model)
                        case .text: TextPanel(model: model)
                        case .transform: TransformPanel(model: model)
                        case .look: LookPanel(model: model)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 12)
                }
            }
            .padding(.top, 8)
            .frame(height: 330)
            .background(.ultraThinMaterial)
        }
        .navigationTitle(model.project.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(!model.canUndo)
                Button { model.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                    .disabled(!model.canRedo)
                Button {
                    model.pause()
                    model.saveNow()
                    showExport = true
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
            }
        }
        .sheet(isPresented: $showExport) {
            ExportView(project: model.project)
        }
        .onDisappear {
            model.pause()
            model.saveNow()
        }
    }

    // MARK: Gestos no viewport (1 dedo move, pinça escala, 2 dedos giram)

    private func manipulation(previewHeight: CGFloat) -> some Gesture {
        let drag = DragGesture(minimumDistance: 4)
            .onChanged { value in
                guard let layer = model.selectedLayer else { return }
                if dragStart == nil { dragStart = layer.transform }
                guard let start = dragStart else { return }
                let fov = model.project.camera.fovY(aspect: Float(videoAspect))
                let depth = max(-start.position.z, 0.05)
                let perPoint = 2 * depth * tan(fov / 2) / Float(max(previewHeight, 1))
                model.updateSelected("move") { l in
                    l.transform.position.x = start.position.x + Float(value.translation.width) * perPoint
                    l.transform.position.y = start.position.y - Float(value.translation.height) * perPoint
                }
            }
            .onEnded { _ in dragStart = nil }

        let pinch = MagnifyGesture()
            .onChanged { value in
                guard let layer = model.selectedLayer else { return }
                if pinchStart == nil { pinchStart = layer.transform }
                guard let start = pinchStart else { return }
                let f = Float(value.magnification)
                model.updateSelected("scale") { l in
                    l.transform.scale = simd_clamp(start.scale * f, SIMD3<Float>(repeating: 0.02), SIMD3<Float>(repeating: 50))
                }
            }
            .onEnded { _ in pinchStart = nil }

        let rotate = RotateGesture()
            .onChanged { value in
                guard let layer = model.selectedLayer else { return }
                if rotateStart == nil { rotateStart = layer.transform }
                guard let start = rotateStart else { return }
                model.updateSelected("rotate") { l in
                    l.transform.rotation.z = start.rotation.z - Float(value.rotation.degrees)
                }
            }
            .onEnded { _ in rotateStart = nil }

        return SimultaneousGesture(drag, SimultaneousGesture(pinch, rotate))
    }
}

struct TransportBar: View {
    let model: EditorModel
    @ObservedObject var clock: PlaybackClock

    var body: some View {
        HStack(spacing: 12) {
            Button { model.togglePlay() } label: {
                Image(systemName: clock.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3)
                    .frame(width: 36, height: 36)
            }
            Slider(value: Binding(get: { clock.time }, set: { model.seek(to: $0) }),
                   in: 0...max(model.duration, 0.01))
            Text(Self.format(clock.time))
                .font(.caption.monospacedDigit())
                .frame(width: 54, alignment: .trailing)
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
    }

    static func format(_ t: Double) -> String {
        let total = max(t, 0)
        let m = Int(total) / 60
        let s = total - Double(m * 60)
        return String(format: "%d:%05.2f", m, s)
    }
}
