import Foundation
import Metal
import CoreVideo
import simd

/// O que desenhar em um instante. O renderer não tem relógio próprio:
/// o mesmo FrameDescription sempre gera a mesma imagem (export determinístico).
struct FrameDescription {
    var project: Project
    var time: Double
}

struct MeshUniforms {
    var mvp: float4x4
    var model: float4x4
    var normalMatrix: float4x4
    var color: SIMD4<Float>
    var params: SIMD4<Float>
    var lightDir: SIMD4<Float>
    var cameraPos: SIMD4<Float>
}

struct BGUniforms {
    var rotation: Int32
    var opacity: Float
    var pad: SIMD2<Float> = SIMD2<Float>(0, 0)
}

final class GPUMesh {
    let vertexBuffer: MTLBuffer
    let indexBuffer: MTLBuffer
    let indexCount: Int

    init(vertexBuffer: MTLBuffer, indexBuffer: MTLBuffer, indexCount: Int) {
        self.vertexBuffer = vertexBuffer
        self.indexBuffer = indexBuffer
        self.indexCount = indexCount
    }
}

/// Renderer Metal próprio: fundo de vídeo + camadas 3D, MSAA 4x.
/// Uma instância por uso (preview e export têm instâncias separadas; não é thread-safe).
final class Renderer {
    let device: MTLDevice
    let queue: MTLCommandQueue
    let sampleCount: Int

    private let bgPipeline: MTLRenderPipelineState
    private let meshPipeline: MTLRenderPipelineState
    private let meshDepthState: MTLDepthStencilState
    private let bgDepthState: MTLDepthStencilState
    private var textureCache: CVMetalTextureCache?
    private var msaaColor: MTLTexture?
    private var depthTexture: MTLTexture?
    private var meshes: [TextGeometryKey: GPUMesh] = [:]

    static let lightDirection = simd_normalize(SIMD3<Float>(-0.4, 0.8, 0.6))

    init?(device existing: MTLDevice? = nil) {
        guard let device = existing ?? MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary() else { return nil }
        self.device = device
        self.queue = queue
        let sc = [4, 2].first { device.supportsTextureSampleCount($0) } ?? 1
        self.sampleCount = sc

        let bgDesc = MTLRenderPipelineDescriptor()
        bgDesc.label = "fundo"
        bgDesc.vertexFunction = library.makeFunction(name: "bg_vertex")
        bgDesc.fragmentFunction = library.makeFunction(name: "bg_fragment")
        bgDesc.colorAttachments[0].pixelFormat = .bgra8Unorm
        bgDesc.depthAttachmentPixelFormat = .depth32Float
        bgDesc.rasterSampleCount = sc

        let meshDesc = MTLRenderPipelineDescriptor()
        meshDesc.label = "malha"
        meshDesc.vertexFunction = library.makeFunction(name: "mesh_vertex")
        meshDesc.fragmentFunction = library.makeFunction(name: "mesh_fragment")
        meshDesc.colorAttachments[0].pixelFormat = .bgra8Unorm
        meshDesc.colorAttachments[0].isBlendingEnabled = true
        meshDesc.colorAttachments[0].rgbBlendOperation = .add
        meshDesc.colorAttachments[0].alphaBlendOperation = .add
        meshDesc.colorAttachments[0].sourceRGBBlendFactor = .one
        meshDesc.colorAttachments[0].sourceAlphaBlendFactor = .one
        meshDesc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        meshDesc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        meshDesc.depthAttachmentPixelFormat = .depth32Float
        meshDesc.rasterSampleCount = sc

        do {
            bgPipeline = try device.makeRenderPipelineState(descriptor: bgDesc)
            meshPipeline = try device.makeRenderPipelineState(descriptor: meshDesc)
        } catch {
            print("Renderer: falha ao criar pipeline: \(error)")
            return nil
        }

        let meshDepth = MTLDepthStencilDescriptor()
        meshDepth.depthCompareFunction = .less
        meshDepth.isDepthWriteEnabled = true
        let bgDepth = MTLDepthStencilDescriptor()
        bgDepth.depthCompareFunction = .always
        bgDepth.isDepthWriteEnabled = false
        guard let md = device.makeDepthStencilState(descriptor: meshDepth),
              let bd = device.makeDepthStencilState(descriptor: bgDepth) else { return nil }
        meshDepthState = md
        bgDepthState = bd

        var cache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache)
        textureCache = cache
    }

    // MARK: Texturas de vídeo

    /// Retorna a textura e o CVMetalTexture, que precisa ficar vivo até a GPU terminar.
    func texture(from pixelBuffer: CVPixelBuffer) -> (MTLTexture, CVMetalTexture)? {
        guard let cache = textureCache else { return nil }
        let w = CVPixelBufferGetWidth(pixelBuffer)
        let h = CVPixelBufferGetHeight(pixelBuffer)
        var cvTex: CVMetalTexture?
        let status = CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault, cache, pixelBuffer, nil, .bgra8Unorm, w, h, 0, &cvTex)
        guard status == kCVReturnSuccess, let cv = cvTex, let tex = CVMetalTextureGetTexture(cv) else {
            return nil
        }
        return (tex, cv)
    }

    func flushTextureCache() {
        if let cache = textureCache { CVMetalTextureCacheFlush(cache, 0) }
    }

    private func ensureAttachments(width: Int, height: Int) {
        if let d = depthTexture, d.width == width, d.height == height { return }
        let dDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .depth32Float, width: width, height: height, mipmapped: false)
        dDesc.textureType = sampleCount > 1 ? .type2DMultisample : .type2D
        dDesc.sampleCount = sampleCount
        dDesc.usage = .renderTarget
        dDesc.storageMode = .private
        depthTexture = device.makeTexture(descriptor: dDesc)

        if sampleCount > 1 {
            let cDesc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
            cDesc.textureType = .type2DMultisample
            cDesc.sampleCount = sampleCount
            cDesc.usage = .renderTarget
            cDesc.storageMode = .private
            msaaColor = device.makeTexture(descriptor: cDesc)
        } else {
            msaaColor = nil
        }
    }

    // MARK: Malhas

    private func gpuMesh(for style: TextStyle) -> GPUMesh? {
        let key = TextGeometryKey(style)
        if let cached = meshes[key] { return cached }
        let mesh = TextMeshBuilder.build(style)
        if mesh.isEmpty { return nil }
        let vb = mesh.vertices.withUnsafeBytes { raw -> MTLBuffer? in
            guard let base = raw.baseAddress else { return nil }
            return device.makeBuffer(bytes: base, length: raw.count, options: .storageModeShared)
        }
        let ib = mesh.indices.withUnsafeBytes { raw -> MTLBuffer? in
            guard let base = raw.baseAddress else { return nil }
            return device.makeBuffer(bytes: base, length: raw.count, options: .storageModeShared)
        }
        guard let vertexBuffer = vb, let indexBuffer = ib else { return nil }
        if meshes.count > 48 { meshes.removeAll() }
        let gpu = GPUMesh(vertexBuffer: vertexBuffer, indexBuffer: indexBuffer, indexCount: mesh.indices.count)
        meshes[key] = gpu
        return gpu
    }

    // MARK: Desenho

    func encode(_ commandBuffer: MTLCommandBuffer, target: MTLTexture,
                background: MTLTexture?, frame: FrameDescription) {
        ensureAttachments(width: target.width, height: target.height)

        let pass = MTLRenderPassDescriptor()
        if sampleCount > 1, let msaa = msaaColor {
            pass.colorAttachments[0].texture = msaa
            pass.colorAttachments[0].resolveTexture = target
            pass.colorAttachments[0].storeAction = .multisampleResolve
        } else {
            pass.colorAttachments[0].texture = target
            pass.colorAttachments[0].storeAction = .store
        }
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0.06, green: 0.06, blue: 0.07, alpha: 1)
        pass.depthAttachment.texture = depthTexture
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare

        guard let enc = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }

        if let bg = background {
            enc.setRenderPipelineState(bgPipeline)
            enc.setDepthStencilState(bgDepthState)
            var bu = BGUniforms(rotation: Int32(frame.project.video?.rotationDegrees ?? 0), opacity: 1)
            enc.setVertexBytes(&bu, length: MemoryLayout<BGUniforms>.stride, index: 0)
            enc.setFragmentBytes(&bu, length: MemoryLayout<BGUniforms>.stride, index: 0)
            enc.setFragmentTexture(bg, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }

        let aspect = Float(target.width) / Float(max(target.height, 1))
        let projection = float4x4.perspective(
            fovY: frame.project.camera.fovY(aspect: aspect), aspect: aspect, near: 0.01, far: 1000)
        let view = matrix_identity_float4x4   // Fase 1: câmera fixa na origem olhando para -Z

        enc.setRenderPipelineState(meshPipeline)
        enc.setDepthStencilState(meshDepthState)
        enc.setCullMode(.none)

        for layer in frame.project.layers where layer.isActive(at: frame.time) {
            guard let mesh = gpuMesh(for: layer.text) else { continue }
            let model = layer.transform.matrix
            var u = MeshUniforms(
                mvp: projection * view * model,
                model: model,
                normalMatrix: model.inverse.transpose,
                color: layer.text.color.simd,
                params: layer.text.material.shaderParams(opacity: layer.opacity),
                lightDir: SIMD4<Float>(Renderer.lightDirection, 0),
                cameraPos: SIMD4<Float>(0, 0, 0, 1)
            )
            enc.setVertexBuffer(mesh.vertexBuffer, offset: 0, index: 0)
            enc.setVertexBytes(&u, length: MemoryLayout<MeshUniforms>.stride, index: 1)
            enc.setFragmentBytes(&u, length: MemoryLayout<MeshUniforms>.stride, index: 1)
            enc.drawIndexedPrimitives(type: .triangle, indexCount: mesh.indexCount, indexType: .uint32,
                                      indexBuffer: mesh.indexBuffer, indexBufferOffset: 0)
        }
        enc.endEncoding()
    }

    /// Render síncrono para export: desenha o quadro inteiro dentro de `output`.
    func renderOffline(background: CVPixelBuffer?, output: CVPixelBuffer, frame: FrameDescription) -> Bool {
        guard let out = texture(from: output), let cb = queue.makeCommandBuffer() else { return false }
        var bg: (MTLTexture, CVMetalTexture)?
        if let background = background { bg = texture(from: background) }
        encode(cb, target: out.0, background: bg?.0, frame: frame)
        cb.commit()
        cb.waitUntilCompleted()
        withExtendedLifetime(out.1) {}
        withExtendedLifetime(bg?.1) {}
        return cb.status == .completed
    }
}
