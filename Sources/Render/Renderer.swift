import Foundation
import Metal
import CoreVideo
import simd

/// O que desenhar em um instante. O renderer não tem relógio próprio:
/// o mesmo FrameDescription sempre gera a mesma imagem (export determinístico).
struct FrameDescription {
    var project: Project
    var time: Double
    /// Máscara de pessoas deste quadro (para camadas "atrás das pessoas").
    var mask: OcclusionMask? = nil
}

struct MeshUniforms {
    var mvp: float4x4
    var model: float4x4
    var normalMatrix: float4x4
    var color: SIMD4<Float>
    var params: SIMD4<Float>
    var lightDir: SIMD4<Float>
    var cameraPos: SIMD4<Float>
    var maskParams: SIMD4<Float>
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
    let glyphs: [GlyphInfo]
    let charCount: Int
    let wordCount: Int
    let lineCount: Int

    init(vertexBuffer: MTLBuffer, indexBuffer: MTLBuffer, mesh: TextMesh) {
        self.vertexBuffer = vertexBuffer
        self.indexBuffer = indexBuffer
        self.indexCount = mesh.indices.count
        self.glyphs = mesh.glyphs
        self.charCount = mesh.charCount
        self.wordCount = mesh.wordCount
        self.lineCount = mesh.lineCount
    }
}

/// Estado de uma letra depois de aplicar os animadores.
private struct GlyphState {
    var position = SIMD3<Float>(0, 0, 0)
    var rotation = SIMD3<Float>(0, 0, 0)
    var scale = SIMD3<Float>(1, 1, 1)
    var opacity: Float = 1
    var color: RGBA
    var trackingAfter: Float = 0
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
    private var emptyMask: MTLTexture?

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
        emptyMask = makeMaskTexture(width: 1, height: 1, bytes: Data([0]))
    }

    /// Textura R8 a partir da máscara (nova a cada quadro: a GPU pode ainda estar lendo a anterior).
    func makeMaskTexture(width: Int, height: Int, bytes: Data) -> MTLTexture? {
        guard width > 0, height > 0, bytes.count >= width * height else { return nil }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: width, height: height, mipmapped: false)
        desc.usage = .shaderRead
        desc.storageMode = .shared
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        bytes.withUnsafeBytes { raw in
            if let base = raw.baseAddress {
                tex.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                            withBytes: base, bytesPerRow: width)
            }
        }
        return tex
    }

    // MARK: Texturas de vídeo

    /// Retorna a textura e o CVMetalTexture (que precisa ficar vivo até a GPU terminar).
    /// Se o buffer não for compatível com Metal (sem IOSurface), copia pela CPU.
    func texture(from pixelBuffer: CVPixelBuffer) -> (MTLTexture, CVMetalTexture?)? {
        let w = CVPixelBufferGetWidth(pixelBuffer)
        let h = CVPixelBufferGetHeight(pixelBuffer)
        if let cache = textureCache {
            var cvTex: CVMetalTexture?
            let status = CVMetalTextureCacheCreateTextureFromImage(
                kCFAllocatorDefault, cache, pixelBuffer, nil, .bgra8Unorm, w, h, 0, &cvTex)
            if status == kCVReturnSuccess, let cv = cvTex, let tex = CVMetalTextureGetTexture(cv) {
                return (tex, cv)
            }
        }
        guard let tex = cpuTexture(from: pixelBuffer) else { return nil }
        return (tex, nil)
    }

    private func cpuTexture(from pb: CVPixelBuffer) -> MTLTexture? {
        guard CVPixelBufferGetPixelFormatType(pb) == kCVPixelFormatType_32BGRA else { return nil }
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        let w = CVPixelBufferGetWidth(pb)
        let h = CVPixelBufferGetHeight(pb)
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        desc.usage = .shaderRead
        desc.storageMode = .shared
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0,
                    withBytes: base, bytesPerRow: CVPixelBufferGetBytesPerRow(pb))
        return tex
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
        let gpu = GPUMesh(vertexBuffer: vertexBuffer, indexBuffer: indexBuffer, mesh: mesh)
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
        // Câmera: fixa na origem olhando para -Z, ou rastreada (mundo = câmera do quadro de referência).
        let view = frame.project.cameraTrack?.viewMatrix(at: frame.time) ?? matrix_identity_float4x4
        let camWorld = view.inverse * SIMD4<Float>(0, 0, 0, 1)
        var maskTexture: MTLTexture?
        if let m = frame.mask { maskTexture = makeMaskTexture(width: m.width, height: m.height, bytes: m.bytes) }
        enc.setFragmentTexture(maskTexture ?? emptyMask, index: 0)
        let targetSize = SIMD2<Float>(Float(target.width), Float(target.height))

        enc.setRenderPipelineState(meshPipeline)
        enc.setDepthStencilState(meshDepthState)
        enc.setCullMode(.none)

        let t = frame.time
        for layer in frame.project.layers where layer.isActive(at: t) {
            let layerOpacity = layer.transform.opacity.value(at: t) / 100
            if layerOpacity <= 0.001 { continue }
            guard let mesh = gpuMesh(for: layer.text) else { continue }
            let layerMatrix = layer.transform.matrix(at: t)
            let extrusion = max(layer.look.extrusion.value(at: t), 0.0005)
            let depthScale = float4x4.scaling(SIMD3<Float>(1, 1, extrusion))
            let baseColor = layer.look.color.value(at: t)
            let useMask = layer.occludedByPeople && maskTexture != nil
            enc.setVertexBuffer(mesh.vertexBuffer, offset: 0, index: 0)

            func draw(model: float4x4, color: RGBA, opacity: Float, indexStart: Int, indexCount: Int) {
                var u = MeshUniforms(
                    mvp: projection * view * model,
                    model: model,
                    normalMatrix: model.inverse.transpose,
                    color: color.simd,
                    params: layer.text.material.shaderParams(opacity: opacity),
                    lightDir: SIMD4<Float>(Renderer.lightDirection, 0),
                    cameraPos: camWorld,
                    maskParams: SIMD4<Float>(useMask ? 1 : 0, targetSize.x, targetSize.y, 0)
                )
                enc.setVertexBytes(&u, length: MemoryLayout<MeshUniforms>.stride, index: 1)
                enc.setFragmentBytes(&u, length: MemoryLayout<MeshUniforms>.stride, index: 1)
                enc.drawIndexedPrimitives(type: .triangle, indexCount: indexCount, indexType: .uint32,
                                          indexBuffer: mesh.indexBuffer,
                                          indexBufferOffset: indexStart * MemoryLayout<UInt32>.stride)
            }

            let animators = layer.animators.filter { $0.enabled }
            if animators.isEmpty || mesh.glyphs.isEmpty {
                draw(model: layerMatrix * depthScale, color: baseColor, opacity: layerOpacity,
                     indexStart: 0, indexCount: mesh.indexCount)
                continue
            }

            // Animadores: calcula o estado de cada letra
            var states: [GlyphState] = []
            states.reserveCapacity(mesh.glyphs.count)
            for g in mesh.glyphs {
                var st = GlyphState(color: baseColor)
                for a in animators {
                    let index: Int
                    let count: Int
                    switch a.unit {
                    case .characters: index = g.charIndex; count = mesh.charCount
                    case .words: index = g.wordIndex; count = mesh.wordCount
                    case .lines: index = g.lineIndex; count = mesh.lineCount
                    }
                    let w = a.weight(index: index, count: count, at: t)
                    if w <= 0 { continue }
                    st.position += a.position.value(at: t) * w
                    st.rotation += a.rotation.value(at: t) * w
                    let s = a.scale.value(at: t) / 100
                    st.scale *= SIMD3<Float>(repeating: 1) + (s - SIMD3<Float>(repeating: 1)) * w
                    let o = a.opacity.value(at: t) / 100
                    st.opacity *= 1 + (o - 1) * w
                    if a.useFillColor { st.color = RGBA.mix(st.color, a.fillColor.value(at: t), w) }
                    st.trackingAfter += a.tracking.value(at: t) / 1000 * layer.text.size * w
                }
                states.append(st)
            }

            // Espaçamento acumulado por linha, mantendo o alinhamento
            var shifts = [Float](repeating: 0, count: mesh.glyphs.count)
            var lineStart = 0
            while lineStart < mesh.glyphs.count {
                let line = mesh.glyphs[lineStart].lineIndex
                var lineEnd = lineStart
                while lineEnd < mesh.glyphs.count && mesh.glyphs[lineEnd].lineIndex == line { lineEnd += 1 }
                var acc: Float = 0
                for i in lineStart..<lineEnd {
                    shifts[i] = acc
                    acc += states[i].trackingAfter
                }
                let total = acc - (lineEnd > lineStart ? states[lineEnd - 1].trackingAfter : 0)
                let correction: Float
                switch layer.text.alignment {
                case .left: correction = 0
                case .center: correction = -total / 2
                case .right: correction = -total
                }
                for i in lineStart..<lineEnd { shifts[i] += correction }
                lineStart = lineEnd
            }

            for (i, g) in mesh.glyphs.enumerated() {
                let st = states[i]
                let opacity = layerOpacity * st.opacity
                if opacity <= 0.001 { continue }
                if abs(st.scale.x) < 1e-5 || abs(st.scale.y) < 1e-5 { continue }
                let c = SIMD3<Float>(g.center.x, g.center.y, 0)
                let local = float4x4.translation(c + st.position + SIMD3<Float>(shifts[i], 0, 0))
                    * float4x4.rotationDegrees(st.rotation)
                    * float4x4.scaling(st.scale)
                    * float4x4.translation(-c)
                draw(model: layerMatrix * local * depthScale, color: st.color, opacity: opacity,
                     indexStart: g.indexStart, indexCount: g.indexCount)
            }
        }
        enc.endEncoding()
    }

    /// Render síncrono para export: desenha o quadro inteiro dentro de `output`.
    func renderOffline(background: CVPixelBuffer?, output: CVPixelBuffer, frame: FrameDescription) -> Bool {
        guard let out = texture(from: output), let cb = queue.makeCommandBuffer() else { return false }
        var bg: (MTLTexture, CVMetalTexture?)?
        if let background = background { bg = texture(from: background) }
        encode(cb, target: out.0, background: bg?.0, frame: frame)
        cb.commit()
        cb.waitUntilCompleted()
        withExtendedLifetime(out.1) {}
        withExtendedLifetime(bg?.1) {}
        return cb.status == .completed
    }
}
