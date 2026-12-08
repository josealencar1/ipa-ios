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

struct BlurParams {
    var step: SIMD2<Float>
    var sigma: Float
    var pad: Float = 0
}

/// Igual ao CompositeParams do shader (64 bytes).
struct CompositeParams {
    var shadowColor = SIMD4<Float>(0, 0, 0, 0)
    var glowColor = SIMD4<Float>(0, 0, 0, 0)
    var shadowOffset = SIMD2<Float>(0, 0)
    var glowIntensity: Float = 0
    var shadowOn: Float = 0
    var useMask: Float = 0
    var pad: Float = 0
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
    private var emptyFX: MTLTexture?
    private let layerMeshPipeline: MTLRenderPipelineState
    private let copyPipeline: MTLRenderPipelineState
    private let accumulatePipeline: MTLRenderPipelineState
    private let blurPipeline: MTLRenderPipelineState
    private let compositePipeline: MTLRenderPipelineState
    private let overlayPipeline: MTLRenderPipelineState
    private let captions = CaptionRasterizer()
    private var pool: [String: [MTLTexture]] = [:]
    private var poolUse: [String: Int] = [:]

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

        // Mesma malha, mas num quadro RGBA16F só da camada (efeitos).
        let layerDesc = meshDesc.copy() as! MTLRenderPipelineDescriptor
        layerDesc.label = "malha da camada"
        layerDesc.colorAttachments[0].pixelFormat = .rgba16Float

        func fsDesc(_ name: String, _ format: MTLPixelFormat, blend: MTLBlendFactor?) -> MTLRenderPipelineDescriptor {
            let d = MTLRenderPipelineDescriptor()
            d.label = name
            d.vertexFunction = library.makeFunction(name: "fs_vertex")
            d.fragmentFunction = library.makeFunction(name: name)
            d.colorAttachments[0].pixelFormat = format
            if let dst = blend {
                d.colorAttachments[0].isBlendingEnabled = true
                d.colorAttachments[0].sourceRGBBlendFactor = .one
                d.colorAttachments[0].sourceAlphaBlendFactor = .one
                d.colorAttachments[0].destinationRGBBlendFactor = dst
                d.colorAttachments[0].destinationAlphaBlendFactor = dst
            }
            return d
        }

        do {
            bgPipeline = try device.makeRenderPipelineState(descriptor: bgDesc)
            meshPipeline = try device.makeRenderPipelineState(descriptor: meshDesc)
            layerMeshPipeline = try device.makeRenderPipelineState(descriptor: layerDesc)
            copyPipeline = try device.makeRenderPipelineState(descriptor: fsDesc("fx_copy", .rgba16Float, blend: nil))
            accumulatePipeline = try device.makeRenderPipelineState(descriptor: fsDesc("fx_copy", .rgba16Float, blend: .one))
            blurPipeline = try device.makeRenderPipelineState(descriptor: fsDesc("fx_blur", .rgba16Float, blend: nil))
            compositePipeline = try device.makeRenderPipelineState(
                descriptor: fsDesc("fx_composite", .bgra8Unorm, blend: .oneMinusSourceAlpha))
            let ov = fsDesc("overlay_fragment", .bgra8Unorm, blend: .oneMinusSourceAlpha)
            ov.label = "legenda"
            ov.vertexFunction = library.makeFunction(name: "overlay_vertex")
            overlayPipeline = try device.makeRenderPipelineState(descriptor: ov)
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
        let fxDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: 1, height: 1, mipmapped: false)
        fxDesc.usage = .shaderRead
        fxDesc.storageMode = .shared
        emptyFX = device.makeTexture(descriptor: fxDesc)
        var zero = [UInt16](repeating: 0, count: 4)
        emptyFX?.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &zero, bytesPerRow: 8)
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
        pool.removeAll()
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

    /// Câmera e projeção de um quadro (a câmera rastreada muda com o tempo; o desfoque de movimento usa isso).
    private struct CameraState {
        var projection: float4x4
        var view: float4x4
        var camWorld: SIMD4<Float>
    }

    private func cameraState(_ project: Project, time: Double, aspect: Float) -> CameraState {
        let projection = float4x4.perspective(
            fovY: project.camera.fovY(aspect: aspect), aspect: aspect, near: 0.01, far: 1000)
        // Câmera: fixa na origem olhando para -Z, ou rastreada (mundo = câmera do quadro de referência).
        let view = project.cameraTrack?.viewMatrix(at: time) ?? matrix_identity_float4x4
        return CameraState(projection: projection, view: view, camWorld: view.inverse * SIMD4<Float>(0, 0, 0, 1))
    }

    func encode(_ commandBuffer: MTLCommandBuffer, target: MTLTexture,
                background: MTLTexture?, frame: FrameDescription) {
        ensureAttachments(width: target.width, height: target.height)
        poolUse.removeAll(keepingCapacity: true)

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
        let t = frame.time
        let cam = cameraState(frame.project, time: t, aspect: aspect)
        var maskTexture: MTLTexture?
        if let m = frame.mask { maskTexture = makeMaskTexture(width: m.width, height: m.height, bytes: m.bytes) }
        let targetSize = SIMD2<Float>(Float(target.width), Float(target.height))

        // 1) Camadas sem efeito: direto no quadro, com teste de profundidade entre elas.
        enc.setFragmentTexture(maskTexture ?? emptyMask, index: 0)
        enc.setRenderPipelineState(meshPipeline)
        enc.setDepthStencilState(meshDepthState)
        enc.setCullMode(.none)
        for layer in frame.project.layers where layer.isActive(at: t) && !layer.effects.needsOffscreen {
            drawLayer(enc, layer, time: t, cam: cam,
                      useMask: layer.occludedByPeople && maskTexture != nil, targetSize: targetSize)
        }
        enc.endEncoding()

        // 2) Camadas com efeito: quadro próprio, efeitos, e composição por cima (na ordem das camadas).
        let fps = frame.project.video?.frameRate ?? 30
        for layer in frame.project.layers where layer.isActive(at: t) && layer.effects.needsOffscreen {
            renderEffectLayer(commandBuffer, layer: layer, frame: frame, fps: fps, aspect: aspect,
                              target: target, mask: maskTexture)
        }

        // 3) Legendas: por cima de tudo, em 2D.
        if let track = frame.project.captions {
            drawCaptions(commandBuffer, track: track, time: t, target: target)
        }
    }

    /// Desenha a legenda do instante (imagem da CPU) por cima do quadro.
    private func drawCaptions(_ cb: MTLCommandBuffer, track: CaptionTrack, time t: Double, target: MTLTexture) {
        guard let img = captions.render(track, time: t, width: target.width, height: target.height) else { return }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: img.width,
                                                            height: img.height, mipmapped: false)
        desc.usage = .shaderRead
        desc.storageMode = .shared
        guard let tex = device.makeTexture(descriptor: desc) else { return }
        img.bytes.withUnsafeBytes { raw in
            if let base = raw.baseAddress {
                tex.replace(region: MTLRegionMake2D(0, 0, img.width, img.height), mipmapLevel: 0,
                            withBytes: base, bytesPerRow: img.width * 4)
            }
        }
        let h = Float(target.height)
        let y0 = 1 - 2 * Float(img.top) / h
        let y1 = 1 - 2 * Float(img.top + img.height) / h
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .load
        pass.colorAttachments[0].storeAction = .store
        guard let enc = cb.makeRenderCommandEncoder(descriptor: pass) else { return }
        enc.setRenderPipelineState(overlayPipeline)
        var rect = SIMD4<Float>(-1, y0, 1, y1)
        enc.setVertexBytes(&rect, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
        enc.setFragmentTexture(tex, index: 0)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        enc.endEncoding()
    }

    /// Desenha as malhas de uma camada no encoder atual (pipeline e profundidade já definidos).
    private func drawLayer(_ enc: MTLRenderCommandEncoder, _ layer: Layer, time t: Double, cam: CameraState,
                           useMask: Bool, targetSize: SIMD2<Float>) {
        let layerOpacity = layer.transform.opacity.value(at: t) / 100
        if layerOpacity <= 0.001 { return }
        guard let mesh = gpuMesh(for: layer.text) else { return }
        let layerMatrix = layer.transform.matrix(at: t)
        let extrusion = max(layer.look.extrusion.value(at: t), 0.0005)
        let depthScale = float4x4.scaling(SIMD3<Float>(1, 1, extrusion))
        let baseColor = layer.look.color.value(at: t)
        enc.setVertexBuffer(mesh.vertexBuffer, offset: 0, index: 0)

        func draw(model: float4x4, color: RGBA, opacity: Float, indexStart: Int, indexCount: Int) {
            var u = MeshUniforms(
                mvp: cam.projection * cam.view * model,
                model: model,
                normalMatrix: model.inverse.transpose,
                color: color.simd,
                params: layer.text.material.shaderParams(opacity: opacity),
                lightDir: SIMD4<Float>(Renderer.lightDirection, 0),
                cameraPos: cam.camWorld,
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
            return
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

    // MARK: Efeitos

    /// Textura intermediária reaproveitada entre quadros (a fila executa os quadros em ordem).
    private func poolTexture(width: Int, height: Int, multisample: Bool = false) -> MTLTexture? {
        let key = "\(width)x\(height)\(multisample ? "m" : "")"
        let i = poolUse[key] ?? 0
        poolUse[key] = i + 1
        if let list = pool[key], i < list.count { return list[i] }
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float, width: max(width, 1), height: max(height, 1), mipmapped: false)
        desc.storageMode = .private
        if multisample {
            desc.textureType = .type2DMultisample
            desc.sampleCount = sampleCount
            desc.usage = .renderTarget
        } else {
            desc.usage = [.renderTarget, .shaderRead]
        }
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        pool[key, default: []].append(tex)
        return tex
    }

    /// Passe de tela cheia: um triângulo, texturas de entrada e parâmetros no buffer 0.
    private func fullscreen<P>(_ cb: MTLCommandBuffer, _ pipeline: MTLRenderPipelineState, into dst: MTLTexture,
                               clear: Bool, textures: [MTLTexture?], params: P) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = dst
        pass.colorAttachments[0].loadAction = clear ? .clear : .load
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let enc = cb.makeRenderCommandEncoder(descriptor: pass) else { return }
        enc.setRenderPipelineState(pipeline)
        for (i, t) in textures.enumerated() { enc.setFragmentTexture(t, index: i) }
        var p = params
        enc.setFragmentBytes(&p, length: MemoryLayout<P>.stride, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
    }

    /// Desfoque gaussiano. `sigma` em pixels da textura de entrada. Reduz pela metade até o sigma
    /// ficar pequeno (rápido para raios grandes); a composição amplia com filtro linear.
    private func blurred(_ cb: MTLCommandBuffer, _ src: MTLTexture, sigma: Float) -> MTLTexture {
        if sigma < 0.35 { return src }
        var cur = src
        var s = sigma
        while s > 4, cur.width > 32, cur.height > 32 {
            guard let half = poolTexture(width: cur.width / 2, height: cur.height / 2) else { break }
            fullscreen(cb, copyPipeline, into: half, clear: true, textures: [cur],
                       params: SIMD4<Float>(1, 0, 0, 0))
            cur = half
            s /= 2
        }
        guard let tmp = poolTexture(width: cur.width, height: cur.height),
              let out = poolTexture(width: cur.width, height: cur.height) else { return cur }
        fullscreen(cb, blurPipeline, into: tmp, clear: true, textures: [cur],
                   params: BlurParams(step: SIMD2<Float>(1 / Float(cur.width), 0), sigma: s))
        fullscreen(cb, blurPipeline, into: out, clear: true, textures: [tmp],
                   params: BlurParams(step: SIMD2<Float>(0, 1 / Float(cur.height)), sigma: s))
        return out
    }

    /// Desenha a camada (com subquadros se houver desfoque de movimento) numa textura própria,
    /// aplica desfoque/sombra/brilho e compõe por cima do alvo.
    private func renderEffectLayer(_ cb: MTLCommandBuffer, layer: Layer, frame: FrameDescription, fps: Double,
                                   aspect: Float, target: MTLTexture, mask: MTLTexture?) {
        let w = target.width, h = target.height
        let fx = layer.effects
        let t = frame.time
        guard let layerTex = poolTexture(width: w, height: h) else { return }
        let msaa = sampleCount > 1 ? poolTexture(width: w, height: h, multisample: true) : nil
        let targetSize = SIMD2<Float>(Float(w), Float(h))

        let times = MotionBlurSampling.times(at: t, fps: fps, effect: fx.motionBlur)
            .filter { layer.isActive(at: $0) }
        let sub = times.count > 1 ? poolTexture(width: w, height: h) : nil
        if times.isEmpty {
            fullscreen(cb, copyPipeline, into: layerTex, clear: true, textures: [emptyFX],
                       params: SIMD4<Float>(0, 0, 0, 0))
        }
        for (i, st) in times.enumerated() {
            let dest = sub ?? layerTex
            let pass = MTLRenderPassDescriptor()
            if let m = msaa {
                pass.colorAttachments[0].texture = m
                pass.colorAttachments[0].resolveTexture = dest
                pass.colorAttachments[0].storeAction = .multisampleResolve
            } else {
                pass.colorAttachments[0].texture = dest
                pass.colorAttachments[0].storeAction = .store
            }
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            pass.depthAttachment.texture = depthTexture
            pass.depthAttachment.loadAction = .clear
            pass.depthAttachment.clearDepth = 1
            pass.depthAttachment.storeAction = .dontCare
            guard let enc = cb.makeRenderCommandEncoder(descriptor: pass) else { return }
            enc.setRenderPipelineState(layerMeshPipeline)
            enc.setDepthStencilState(meshDepthState)
            enc.setCullMode(.none)
            enc.setFragmentTexture(emptyMask, index: 0)
            drawLayer(enc, layer, time: st, cam: cameraState(frame.project, time: st, aspect: aspect),
                      useMask: false, targetSize: targetSize)
            enc.endEncoding()
            if let s = sub {
                // média dos subquadros (soma com peso 1/N)
                fullscreen(cb, accumulatePipeline, into: layerTex, clear: i == 0, textures: [s],
                           params: SIMD4<Float>(1 / Float(times.count), 0, 0, 0))
            }
        }

        // Tamanhos dos efeitos: px de referência 1080p -> px deste alvo. Sigma = raio / 2.
        let pxScale = Float(min(w, h)) / 1080
        var base: MTLTexture = layerTex
        if fx.blur.enabled {
            base = blurred(cb, layerTex, sigma: max(fx.blur.amount.value(at: t), 0) * pxScale * 0.5)
        }

        var params = CompositeParams()
        var shadowTex: MTLTexture? = emptyFX
        if fx.shadow.enabled {
            let sh = fx.shadow
            let c = sh.color.value(at: t)
            let opacity = min(max(sh.opacity.value(at: t) / 100, 0), 1) * c.a
            if opacity > 0.001 {
                shadowTex = blurred(cb, base, sigma: max(sh.softness.value(at: t), 0) * pxScale * 0.5)
                let dir = sh.direction.value(at: t) * Float.pi / 180
                let dist = sh.distance.value(at: t) * pxScale
                params.shadowOffset = SIMD2<Float>(sin(dir) * dist / Float(w), -cos(dir) * dist / Float(h))
                params.shadowColor = SIMD4<Float>(c.r, c.g, c.b, opacity)
                params.shadowOn = 1
            }
        }
        var glowTex: MTLTexture? = emptyFX
        if fx.glow.enabled {
            let intensity = max(fx.glow.intensity.value(at: t), 0) / 100
            if intensity > 0.001 {
                glowTex = blurred(cb, base, sigma: max(fx.glow.radius.value(at: t), 0) * pxScale * 0.5)
                params.glowIntensity = intensity
                if !fx.glow.useLayerColor {
                    let c = fx.glow.color.value(at: t)
                    params.glowColor = SIMD4<Float>(c.r, c.g, c.b, 1)
                }
            }
        }
        params.useMask = layer.occludedByPeople && mask != nil ? 1 : 0
        fullscreen(cb, compositePipeline, into: target, clear: false,
                   textures: [base, shadowTex, glowTex, mask ?? emptyMask], params: params)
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
