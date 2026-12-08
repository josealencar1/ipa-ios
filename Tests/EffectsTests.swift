import XCTest
import CoreVideo
import simd
@testable import Editor3D

/// Efeitos por camada: cada teste renderiza um quadro 320x180 e mede pixels.
final class EffectsTests: XCTestCase {
    struct Stats {
        var bright = 0      // vermelho > 200
        var lit = 0         // vermelho > 40 (fundo ≈ 15)
        var partial = 0     // 40 < vermelho < 200
        var redOnly = 0     // vermelho > 128 e verde < 60 (sombra vermelha)
    }

    private func makeProject(_ edit: (inout Layer) -> Void) -> Project {
        var project = Project(name: "Efeitos")
        project.video = VideoInfo(width: 320, height: 180, naturalWidth: 320, naturalHeight: 180,
                                  rotationDegrees: 0, frameRate: 30, duration: 2)
        var layer = Layer()
        layer.text.string = "IIII"
        layer.text.material = .neon
        layer.text.size = 0.6
        layer.transform.position.base = SIMD3<Float>(0, 0, -2)
        edit(&layer)
        project.layers = [layer]
        return project
    }

    private func render(_ project: Project, time: Double = 0.5, renderer: Renderer) throws -> Stats {
        var pb: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]
        CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pb)
        let out = try XCTUnwrap(pb)
        XCTAssertTrue(renderer.renderOffline(background: nil, output: out,
                                             frame: FrameDescription(project: project, time: time)))
        CVPixelBufferLockBaseAddress(out, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(out, .readOnly) }
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(out)).assumingMemoryBound(to: UInt8.self)
        let bpr = CVPixelBufferGetBytesPerRow(out)
        var s = Stats()
        for y in 0..<180 {
            for x in 0..<320 {
                let g = base[y * bpr + x * 4 + 1]
                let r = base[y * bpr + x * 4 + 2]
                if r > 200 { s.bright += 1 }
                if r > 40 { s.lit += 1 }
                if r > 40 && r < 200 { s.partial += 1 }
                if r > 128 && g < 60 { s.redOnly += 1 }
            }
        }
        return s
    }

    func testEffectsChangeTheImage() throws {
        let renderer = try XCTUnwrap(Renderer())
        let plain = try render(makeProject { _ in }, renderer: renderer)

        // Caminho separado sem efeito visível (desfoque de movimento numa camada parada) = mesma imagem.
        let offscreen = try render(makeProject { $0.effects.motionBlur.enabled = true }, renderer: renderer)

        let glow = try render(makeProject { l in
            l.effects.glow.enabled = true
            l.effects.glow.radius.base = 30
            l.effects.glow.intensity.base = 200
        }, renderer: renderer)

        let shadow = try render(makeProject { l in
            l.effects.shadow.enabled = true
            l.effects.shadow.color.base = RGBA(r: 1, g: 0, b: 0, a: 1)
            l.effects.shadow.opacity.base = 100
            l.effects.shadow.direction.base = 90
            l.effects.shadow.distance.base = 40
            l.effects.shadow.softness.base = 0
        }, renderer: renderer)

        let blur = try render(makeProject { l in
            l.effects.blur.enabled = true
            l.effects.blur.amount.base = 40
        }, renderer: renderer)

        // Texto atravessando a tela a 40 unidades/s.
        func moving(_ mb: Bool) -> Project {
            makeProject { l in
                l.transform.position.setKey(SIMD3<Float>(-20, 0, -2), at: 0)
                l.transform.position.setKey(SIMD3<Float>(20, 0, -2), at: 1)
                l.effects.motionBlur.enabled = mb
                l.effects.motionBlur.samples = 16
            }
        }
        let still = try render(moving(false), renderer: renderer)
        let smeared = try render(moving(true), renderer: renderer)

        print("EFEITOS: normal \(plain), separado \(offscreen)")
        print("EFEITOS: brilho \(glow.lit) acesos (normal \(plain.lit))")
        print("EFEITOS: sombra vermelha \(shadow.redOnly) px (normal \(plain.redOnly))")
        print("EFEITOS: desfoque claros \(blur.bright) / acesos \(blur.lit) (normal \(plain.bright) / \(plain.lit))")
        print("EFEITOS: movimento parciais \(smeared.partial) acesos \(smeared.lit) (sem: \(still.partial) / \(still.lit))")

        XCTAssertGreaterThan(plain.bright, 200)
        XCTAssertEqual(Double(offscreen.lit), Double(plain.lit), accuracy: Double(plain.lit) * 0.03)
        XCTAssertEqual(Double(offscreen.bright), Double(plain.bright), accuracy: Double(plain.bright) * 0.03)

        XCTAssertGreaterThan(glow.lit, Int(Double(plain.lit) * 1.3), "brilho não espalhou")
        XCTAssertGreaterThanOrEqual(glow.bright, plain.bright - plain.bright / 50)

        XCTAssertEqual(plain.redOnly, 0)
        XCTAssertGreaterThan(shadow.redOnly, plain.bright / 4, "sombra não apareceu ao lado")

        XCTAssertLessThan(blur.bright, plain.bright * 3 / 4, "desfoque não suavizou")
        XCTAssertGreaterThan(blur.lit, plain.lit, "desfoque não espalhou")

        XCTAssertGreaterThan(smeared.partial, still.partial * 2, "desfoque de movimento não borrou")
        XCTAssertGreaterThan(smeared.lit, still.lit)
    }

    func testEffectsCodableAndRegistry() throws {
        var layer = Layer()
        XCTAssertNil(layer.effectsData)
        XCTAssertFalse(PropertyRegistry.descriptors(for: layer).contains { $0.group == "Efeitos" })
        layer.effects.glow.enabled = true
        layer.effects.shadow.enabled = true
        XCTAssertNotNil(layer.effectsData)
        let ids = PropertyRegistry.descriptors(for: layer).filter { $0.group == "Efeitos" }.map(\.id)
        XCTAssertTrue(ids.contains("fx-glowRadius") && ids.contains("fx-shadowDistance"))

        let data = try JSONEncoder().encode(layer)
        let back = try JSONDecoder().decode(Layer.self, from: data)
        XCTAssertEqual(back, layer)

        // Projeto antigo (sem o campo) abre sem efeitos.
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json.removeValue(forKey: "effectsData")
        let old = try JSONDecoder().decode(Layer.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertFalse(old.effects.needsOffscreen)

        // Keyframes de efeito andam junto com a camada.
        var l = Layer()
        AnimationPreset.blurIn.apply(to: &l, duration: 1, currentTime: 0, videoDuration: 5)
        XCTAssertEqual(l.effects.blur.amount.value(at: 0), 60, accuracy: 1e-4)
        XCTAssertEqual(l.effects.blur.amount.value(at: 1), 0, accuracy: 1e-4)
        l.editAllTracks { $0.shiftAll(by: 2) }
        XCTAssertEqual(l.effects.blur.amount.value(at: 2), 60, accuracy: 1e-4)

        let times = MotionBlurSampling.times(at: 1, fps: 30, effect: MotionBlurEffect(enabled: true, shutterAngle: 180, samples: 4))
        XCTAssertEqual(times.count, 4)
        XCTAssertEqual(times.reduce(0, +) / 4, 1, accuracy: 1e-9)
        XCTAssertEqual(times.last! - times.first!, (1.0 / 60) * 3 / 4, accuracy: 1e-9)
    }
}
