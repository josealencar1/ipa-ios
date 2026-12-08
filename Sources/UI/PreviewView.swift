import SwiftUI
import MetalKit

/// Viewport: MTKView que desenha o quadro atual do vídeo + camadas 3D.
struct PreviewView: UIViewRepresentable {
    let model: EditorModel

    func makeCoordinator() -> PreviewCoordinator {
        PreviewCoordinator(model: model)
    }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: context.coordinator.renderer?.device)
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.preferredFramesPerSecond = 60
        view.enableSetNeedsDisplay = false
        view.isPaused = false
        view.backgroundColor = .black
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        context.coordinator.model = model
    }
}

final class PreviewCoordinator: NSObject, MTKViewDelegate {
    let renderer: Renderer?
    var model: EditorModel

    init(model: EditorModel) {
        self.model = model
        self.renderer = Renderer()
        super.init()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let renderer = renderer,
              let drawable = view.currentDrawable,
              let commandBuffer = renderer.queue.makeCommandBuffer() else { return }
        var background: (MTLTexture, CVMetalTexture?)?
        if let pb = model.playback?.currentPixelBuffer() {
            background = renderer.texture(from: pb)
        }
        let t = model.currentTime
        let frame = FrameDescription(project: model.project, time: t, mask: model.masks?.frame(at: t))
        renderer.encode(commandBuffer, target: drawable.texture, background: background?.0, frame: frame)
        let keepAlive = background?.1
        commandBuffer.addCompletedHandler { _ in
            withExtendedLifetime(keepAlive) {}
        }
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
}
