import SwiftUI
import simd

/// Editor: vídeo em cima, controles de tempo, timeline com a linha do "agora" no meio
/// e uma barra de ferramentas que muda conforme o que está selecionado.
struct EditorView: View {
    @StateObject private var model: EditorModel
    @State private var tool: EditorTool?
    @State private var showExport = false
    @State private var showTutorial = false
    @AppStorage("tutorialSeen.v1") private var tutorialSeen = false
    @AppStorage("gestureHints.v1") private var gestureHints = 0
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
        VStack(spacing: 0) {
            preview
            TransportControls(model: model, clock: model.clock)
            SimpleTimeline(model: model, clock: model.clock,
                           onAddText: addText,
                           onEditText: { tool = .edit },
                           onEditCaption: { tool = .captionEdit })
                .frame(height: 196)
                .background(Theme.surface)
            toolbar
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle(model.project.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.bg, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(!model.canUndo)
                    .accessibilityLabel("Desfazer")
                Button { model.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                    .disabled(!model.canRedo)
                    .accessibilityLabel("Refazer")
                Button {
                    model.pause()
                    model.saveNow()
                    showExport = true
                } label: {
                    Text("Exportar").font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
            }
        }
        .sheet(item: $tool) { t in
            ToolSheetContent(model: model, tool: t, onDone: { tool = nil })
                .presentationDetents(t.detents)
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                .presentationBackground(Theme.bg)
                .presentationCornerRadius(24)
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showExport) {
            ExportView(project: model.project)
        }
        .fullScreenCover(isPresented: $showTutorial) {
            OnboardingView {
                tutorialSeen = true
                showTutorial = false
            }
        }
        .onAppear {
            model.loadFilmstrip()
            if !tutorialSeen { showTutorial = true }
        }
        .onChange(of: model.selectedLayerID) { _, id in
            if id != nil { gestureHints += 1 }
        }
        .onDisappear {
            model.pause()
            model.saveNow()
        }
    }

    private func addText() {
        model.addTextLayer()
        tool = .edit
    }

    // MARK: Vídeo

    private var preview: some View {
        GeometryReader { geo in
            let fittedHeight = min(geo.size.height, geo.size.width / videoAspect)
            ZStack(alignment: .top) {
                PreviewView(model: model)
                    .aspectRatio(videoAspect, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(SurfaceOverlay(model: model, clock: model.clock))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(manipulation(previewHeight: fittedHeight))
                previewHint
                    .padding(.top, 10)
                if let p = model.captionProgress {
                    Button { tool = .captions } label: {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small).tint(.white)
                            Text("Legendas \(Int((p * 100).rounded()))%")
                                .font(.caption.weight(.semibold))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(.black.opacity(0.7)))
                    }
                    .foregroundStyle(.white)
                    .padding(.top, model.analysisTitle == nil ? 10 : 50)
                }
                if let title = model.analysisTitle {
                    Button { tool = title.contains("pessoas") ? .people : .track } label: {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small).tint(.white)
                            Text("\(title) \(Int((model.analysisProgress * 100).rounded()))%")
                                .font(.caption.weight(.semibold))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(.black.opacity(0.7)))
                    }
                    .foregroundStyle(.white)
                    .padding(.top, 10)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 6)
    }

    @ViewBuilder
    private var previewHint: some View {
        if model.analysisTitle == nil && !model.editingSurface {
            if model.project.layers.isEmpty {
                HintLabel(icon: "text.badge.plus", text: "Toque em Texto para adicionar")
            } else if model.selectedLayer == nil {
                HintLabel(icon: "hand.tap", text: "Toque num texto na timeline para editar")
            } else if gestureHints <= 5 {
                HintLabel(icon: "hand.draw", text: "Arraste: mover · pinça: tamanho · 2 dedos: girar")
            }
        } else if model.editingSurface {
            HintLabel(icon: "hand.point.up.left", text: "Arraste os 4 cantos amarelos sobre a superfície")
        }
    }

    // MARK: Barra de ferramentas

    @ViewBuilder
    private var toolbar: some View {
        Group {
            if let layer = model.selectedLayer {
                HStack(spacing: 0) {
                    ToolButton(icon: "chevron.down", title: "Fechar") {
                        model.selectedLayerID = nil
                    }
                    .padding(.horizontal, 6)
                    Rectangle().fill(Theme.line).frame(width: 1, height: 44)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ToolButton(icon: "pencil", title: "Editar") { tool = .edit }
                            ToolButton(icon: "paintpalette", title: "Estilo") { tool = .style }
                            ToolButton(icon: "move.3d", title: "Mover") { tool = .move }
                            ToolButton(icon: "sparkles", title: "Animar") { tool = .animate }
                            ToolButton(icon: "wand.and.stars", title: "Efeitos") { tool = .effects }
                            ToolButton(icon: "clock", title: "Tempo") { tool = .timing }
                            ToolButton(icon: "diamond", title: "Keyframes") { tool = .keyframes }
                            ToolButton(icon: "scissors", title: "Dividir") { model.splitSelected() }
                            ToolButton(icon: "plus.square.on.square", title: "Duplicar") { model.duplicateSelected() }
                            ToolButton(icon: "person.crop.rectangle", title: "Pessoas") { tool = .people }
                            ToolButton(icon: layer.visible ? "eye.slash" : "eye", title: layer.visible ? "Ocultar" : "Mostrar") {
                                model.toggleVisibility(layer.id)
                            }
                            ToolButton(icon: "square.3.layers.3d.top.filled", title: "Frente") { model.moveSelected(up: true) }
                            ToolButton(icon: "square.3.layers.3d.bottom.filled", title: "Trás") { model.moveSelected(up: false) }
                        }
                        .padding(.horizontal, 6)
                    }
                    Rectangle().fill(Theme.line).frame(width: 1, height: 44)
                    ToolButton(icon: "trash", title: "Apagar", tint: Theme.danger) {
                        model.deleteSelected()
                    }
                    .padding(.horizontal, 6)
                }
            } else if let cap = model.selectedCaption {
                HStack(spacing: 0) {
                    ToolButton(icon: "chevron.down", title: "Fechar") {
                        model.selectedCaptionID = nil
                    }
                    .padding(.horizontal, 6)
                    Rectangle().fill(Theme.line).frame(width: 1, height: 44)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ToolButton(icon: "text.cursor", title: "Corrigir") { tool = .captionEdit }
                            ToolButton(icon: "scissors", title: "Dividir") { model.splitCaptionAtPlayhead() }
                            ToolButton(icon: "arrow.merge", title: "Juntar") { model.mergeCaptionWithNext() }
                            ToolButton(icon: "sparkles", title: "Animação") { tool = .captionAnimate }
                            ToolButton(icon: "paintpalette", title: "Estilo") { tool = .captionStyle }
                            ToolButton(icon: "list.bullet", title: "Lista") { tool = .captionList }
                            ToolButton(icon: "slider.horizontal.3", title: "Divisão") { tool = .captions }
                        }
                        .padding(.horizontal, 6)
                    }
                    Rectangle().fill(Theme.line).frame(width: 1, height: 44)
                    ToolButton(icon: "trash", title: "Apagar", tint: Theme.danger) {
                        model.deleteCaption(cap.id)
                    }
                    .padding(.horizontal, 6)
                }
            } else {
                HStack(spacing: 0) {
                    ToolButton(icon: "textformat", title: "Texto", highlighted: true, action: addText)
                    Spacer()
                    ToolButton(icon: "captions.bubble", title: "Legendas") { tool = .captions }
                    Spacer()
                    ToolButton(icon: "scope", title: "Rastrear") { tool = .track }
                    Spacer()
                    ToolButton(icon: "person.crop.rectangle", title: "Pessoas") { tool = .people }
                    Spacer()
                    ToolButton(icon: "diamond", title: "Keyframes") { tool = .keyframes }
                    Spacer()
                    ToolButton(icon: "questionmark.circle", title: "Ajuda") { showTutorial = true }
                }
                .padding(.horizontal, 10)
            }
        }
        .frame(height: 76)
        .frame(maxWidth: .infinity)
        .background(Theme.bg)
        .animation(.easeInOut(duration: 0.18), value: model.selectedLayerID)
        .animation(.easeInOut(duration: 0.18), value: model.selectedCaptionID)
    }

    // MARK: Gestos no vídeo (1 dedo move, pinça escala, 2 dedos giram)
    // Com keyframes ligados (botão Marcar ou cronômetro), o gesto grava keyframe no tempo atual.

    private func manipulation(previewHeight: CGFloat) -> some Gesture {
        let drag = DragGesture(minimumDistance: 4)
            .onChanged { value in
                guard !model.editingSurface, let layer = model.selectedLayer else { return }
                let t = model.keyTime
                if dragStart == nil { dragStart = layer.transform.position.value(at: t); model.pause() }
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

/// Tempo atual, play e o botão Marcar (keyframe de um toque).
struct TransportControls: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var clock: PlaybackClock

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 3) {
                Text(Self.format(clock.time))
                    .foregroundStyle(.white)
                Text("/ " + Self.format(model.duration))
                    .foregroundStyle(Theme.muted)
            }
            .font(.system(size: 13, weight: .medium).monospacedDigit())
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 18) {
                Button { model.stepFrame(-1) } label: {
                    Image(systemName: "backward.frame.fill").font(.system(size: 15))
                }
                .accessibilityLabel("Quadro anterior")
                Button { model.togglePlay() } label: {
                    Image(systemName: clock.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(Theme.bg)
                        .frame(width: 46, height: 46)
                        .background(Circle().fill(Color.white))
                }
                .buttonStyle(PressableStyle())
                .accessibilityLabel(clock.isPlaying ? "Pausar" : "Tocar")
                Button { model.stepFrame(1) } label: {
                    Image(systemName: "forward.frame.fill").font(.system(size: 15))
                }
                .accessibilityLabel("Próximo quadro")
            }
            .foregroundStyle(.white)

            Group {
                if model.selectedLayer != nil {
                    let marked = model.hasTransformKeyHere
                    Button {
                        Theme.haptic(.medium)
                        model.toggleTransformKeys()
                    } label: {
                        Label(marked ? "Marcado" : "Marcar", systemImage: marked ? "diamond.fill" : "diamond")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(marked ? Theme.bg : Theme.key)
                            .padding(.horizontal, 11)
                            .frame(height: 30)
                            .background(Capsule().fill(marked ? Theme.key : Theme.key.opacity(0.15)))
                    }
                    .buttonStyle(PressableStyle())
                } else {
                    Color.clear.frame(height: 30)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .frame(height: 62)
    }

    static func format(_ t: Double) -> String {
        let total = max(t, 0)
        let m = Int(total) / 60
        let s = total - Double(m * 60)
        return String(format: "%d:%04.1f", m, s)
    }
}
