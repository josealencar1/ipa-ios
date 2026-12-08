import SwiftUI
import simd

enum PanelTab: String, CaseIterable, Identifiable {
    case timeline, properties, text, animate, track
    var id: String { rawValue }
    var label: String {
        switch self {
        case .timeline: return "Timeline"
        case .properties: return "Ajustes"
        case .text: return "Texto"
        case .animate: return "Animar"
        case .track: return "Rastrear"
        }
    }
}

struct EditorView: View {
    @StateObject private var model: EditorModel
    @State private var tab: PanelTab = .timeline
    @State private var tallPanel = false
    @State private var showExport = false
    @State private var dragStart: SIMD3<Float>?
    @State private var pinchStart: SIMD3<Float>?
    @State private var rotateStart: SIMD3<Float>?

    init(project: Project) {
        _model = StateObject(wrappedValue: EditorModel(project: project))
    }

    private var videoAspect: CGFloat {
        CGFloat(model.project.video?.aspect ?? (9.0 / 16.0))
    }

    var body: some View {
        GeometryReader { outer in
            VStack(spacing: 0) {
                GeometryReader { geo in
                    let fittedHeight = min(geo.size.height, geo.size.width / videoAspect)
                    PreviewView(model: model)
                        .aspectRatio(videoAspect, contentMode: .fit)
                        .overlay(SurfaceOverlay(model: model, clock: model.clock))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .gesture(manipulation(previewHeight: fittedHeight))
                }
                .background(Color.black)

                TransportBar(model: model, clock: model.clock)

                VStack(spacing: 6) {
                    HStack(spacing: 8) {
                        Picker("Painel", selection: $tab) {
                            ForEach(PanelTab.allCases) { t in Text(t.label).tag(t) }
                        }
                        .pickerStyle(.segmented)
                        Button { withAnimation(.easeInOut(duration: 0.2)) { tallPanel.toggle() } } label: {
                            Image(systemName: tallPanel ? "chevron.down" : "chevron.up")
                                .frame(width: 28, height: 28)
                        }
                    }
                    .padding(.horizontal, 10)

                    Group {
                        switch tab {
                        case .timeline:
                            TimelinePanel(model: model)
                        case .properties:
                            ScrollView { PropertiesPanel(model: model).padding(.horizontal).padding(.bottom, 12) }
                        case .text:
                            ScrollView { TextPanel(model: model).padding(.horizontal).padding(.bottom, 12) }
                        case .animate:
                            ScrollView { AnimatePanel(model: model).padding(.horizontal).padding(.bottom, 12) }
                        case .track:
                            ScrollView { TrackingPanel(model: model).padding(.horizontal).padding(.bottom, 12) }
                        }
                    }
                    .frame(maxHeight: .infinity)
                }
                .padding(.top, 6)
                .frame(height: tallPanel ? outer.size.height * 0.62 : max(300, outer.size.height * 0.42))
                .background(.ultraThinMaterial)
            }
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
    // Seguem a regra do AE: com cronômetro ligado, o gesto grava keyframe no tempo atual.

    private func manipulation(previewHeight: CGFloat) -> some Gesture {
        let drag = DragGesture(minimumDistance: 4)
            .onChanged { value in
                guard !model.editingSurface, let layer = model.selectedLayer else { return }
                let t = model.keyTime
                if dragStart == nil { dragStart = layer.transform.position.value(at: t) }
                guard let start = dragStart else { return }
                let fov = model.project.camera.fovY(aspect: Float(videoAspect))
                let depth = max(-start.z, 0.05)
                let perPoint = 2 * depth * tan(fov / 2) / Float(max(previewHeight, 1))
                var p = start
                p.x += Float(value.translation.width) * perPoint
                p.y -= Float(value.translation.height) * perPoint
                model.setValue(layer.id, \Layer.transform.position, p, key: "position")
            }
            .onEnded { _ in dragStart = nil }

        let pinch = MagnifyGesture()
            .onChanged { value in
                guard !model.editingSurface, let layer = model.selectedLayer else { return }
                if pinchStart == nil { pinchStart = layer.transform.scale.value(at: model.keyTime) }
                guard let start = pinchStart else { return }
                let s = simd_clamp(start * Float(value.magnification),
                                   SIMD3<Float>(repeating: 1), SIMD3<Float>(repeating: 5000))
                model.setValue(layer.id, \Layer.transform.scale, s, key: "scale")
            }
            .onEnded { _ in pinchStart = nil }

        let rotate = RotateGesture()
            .onChanged { value in
                guard !model.editingSurface, let layer = model.selectedLayer else { return }
                if rotateStart == nil { rotateStart = layer.transform.rotation.value(at: model.keyTime) }
                guard let start = rotateStart else { return }
                var r = start
                r.z = start.z - Float(value.rotation.degrees)
                model.setValue(layer.id, \Layer.transform.rotation, r, key: "rotation")
            }
            .onEnded { _ in rotateStart = nil }

        return SimultaneousGesture(drag, SimultaneousGesture(pinch, rotate))
    }
}

struct TransportBar: View {
    let model: EditorModel
    @ObservedObject var clock: PlaybackClock

    var body: some View {
        VStack(spacing: 0) {
            Slider(value: Binding(get: { clock.time }, set: { model.seek(to: model.snap($0)) }),
                   in: 0...max(model.duration, 0.01))
                .controlSize(.mini)
                .padding(.horizontal)
            controls
        }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            Button { model.stepFrame(-1) } label: { Image(systemName: "backward.frame.fill") }
            Button { model.togglePlay() } label: {
                Image(systemName: clock.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3)
                    .frame(width: 34, height: 34)
            }
            Button { model.stepFrame(1) } label: { Image(systemName: "forward.frame.fill") }
            Spacer()
            Text(Self.format(clock.time))
                .font(.callout.monospacedDigit())
            Text("q \(Int((clock.time * model.fps).rounded()))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Spacer()
            Button { model.jumpToKey(forward: false) } label: { Image(systemName: "arrowtriangle.left.fill") }
            Button { model.jumpToKey(forward: true) } label: { Image(systemName: "arrowtriangle.right.fill") }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal)
        .padding(.vertical, 4)
    }

    static func format(_ t: Double) -> String {
        let total = max(t, 0)
        let m = Int(total) / 60
        let s = total - Double(m * 60)
        return String(format: "%d:%05.2f", m, s)
    }
}
