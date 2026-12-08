import XCTest
import simd
@testable import Editor3D

/// Motor de animação: curvas, keyframes, semântica do cronômetro, seletor de texto, presets.
final class AnimationTests: XCTestCase {
    func testBezierLinearAndEasy() {
        for x in stride(from: 0.0, through: 1.0, by: 0.1) {
            XCTAssertEqual(CubicBezier.solve(x1: 0, y1: 0, x2: 1, y2: 1, x: x), x, accuracy: 1e-6)
        }
        let easy = { (x: Double) in CubicBezier.solve(x1: 1.0 / 3, y1: 0, x2: 2.0 / 3, y2: 1, x: x) }
        XCTAssertEqual(easy(0.5), 0.5, accuracy: 1e-4)
        XCTAssertLessThan(easy(0.1), 0.1)
        XCTAssertGreaterThan(easy(0.9), 0.9)
        let over = CubicBezier.solve(x1: 0.34, y1: 1.56, x2: 0.64, y2: 1, x: 0.6)
        XCTAssertGreaterThan(over, 1.0)
    }

    func testTrackInterpolationAndHold() {
        var tr = Track(Float(0))
        XCTAssertEqual(tr.value(at: 5), 0)
        tr.setKey(0, at: 0)
        tr.setKey(100, at: 2)
        XCTAssertEqual(tr.value(at: -1), 0)
        XCTAssertEqual(tr.value(at: 1), 50, accuracy: 1e-4)
        XCTAssertEqual(tr.value(at: 3), 100)
        tr.applyEase(.hold, keyID: tr.keys[0].id)
        XCTAssertEqual(tr.value(at: 1.9), 0)
        tr.applyEase(.easyEase, keyID: tr.keys[0].id)
        tr.applyEase(.easyEase, keyID: tr.keys[1].id)
        XCTAssertEqual(tr.value(at: 1), 50, accuracy: 0.01)
        XCTAssertLessThan(tr.value(at: 0.2), 10)
    }

    func testStopwatchSemantics() {
        var tr = Track(SIMD3<Float>(0, 0, -3))
        tr.setValue(SIMD3<Float>(1, 0, -3), at: 1)
        XCTAssertFalse(tr.isAnimated)
        XCTAssertEqual(tr.base.x, 1)
        tr.toggleAnimation(at: 0)
        XCTAssertEqual(tr.keys.count, 1)
        tr.setValue(SIMD3<Float>(2, 0, -3), at: 1)
        XCTAssertEqual(tr.keys.count, 2)
        XCTAssertEqual(tr.value(at: 0.5).x, 1.5, accuracy: 1e-4)
        tr.setValue(SIMD3<Float>(3, 0, -3), at: 1)
        XCTAssertEqual(tr.keys.count, 2)
        tr.toggleAnimation(at: 1)
        XCTAssertFalse(tr.isAnimated)
        XCTAssertEqual(tr.base.x, 3)
    }

    func testMoveAndShiftKeys() {
        var tr = Track(Float(0))
        tr.setKey(0, at: 1)
        tr.setKey(10, at: 2)
        let id = tr.keys[0].id
        tr.moveKey(id: id, to: 3)
        XCTAssertEqual(tr.keys.map { $0.time }, [2, 3])
        tr.shiftAll(by: -1)
        XCTAssertEqual(tr.keys.map { $0.time }, [1, 2])
    }

    func testTypewriterSelector() {
        let w = (0..<10).map {
            TextAnimator.selectorWeight(index: $0, count: 10, start: 30, end: 100, offset: 0,
                                        shape: .square, smoothness: 0, amount: 100)
        }
        XCTAssertEqual(w, [0, 0, 0, 1, 1, 1, 1, 1, 1, 1])
    }

    func testRampSweepRevealsLeftToRight() {
        let w = (0..<10).map {
            TextAnimator.selectorWeight(index: $0, count: 10, start: 30, end: 70, offset: 0,
                                        shape: .rampUp, smoothness: 100, amount: 100)
        }
        XCTAssertEqual(w.first ?? -1, 0, accuracy: 1e-6)
        XCTAssertEqual(w.last ?? -1, 1, accuracy: 1e-6)
        for i in 1..<w.count { XCTAssertGreaterThanOrEqual(w[i], w[i - 1]) }
    }

    func testRandomPermutationIsBijective() {
        let p = (0..<17).map { TextAnimator.permuted($0, count: 17, seed: 7) }
        XCTAssertEqual(Set(p).count, 17)
    }

    func testPresetsCreateEditableKeys() {
        for preset in AnimationPreset.allCases {
            var layer = Layer()
            preset.apply(to: &layer, duration: 1, currentTime: 2, videoDuration: 10)
            XCTAssertTrue(layer.allKeyTimes().count > 0, "\(preset.rawValue) não criou keyframes")
        }
        var l = Layer()
        l.startTime = 1
        AnimationPreset.fadeIn.apply(to: &l, duration: 0.5, currentTime: 0, videoDuration: 10)
        XCTAssertEqual(l.transform.opacity.value(at: 1), 0, accuracy: 1e-4)
        XCTAssertEqual(l.transform.opacity.value(at: 1.5), 100, accuracy: 1e-4)

        var tw = Layer()
        AnimationPreset.typewriter.apply(to: &tw, duration: 1, currentTime: 0, videoDuration: 10)
        let a = tw.animators[0]
        XCTAssertEqual(a.weight(index: 0, count: 5, at: 0), 1, accuracy: 1e-6)
        XCTAssertEqual(a.weight(index: 4, count: 5, at: 1), 0, accuracy: 1e-6)
    }

    func testRegistryEditsEveryTrack() {
        var layer = Layer()
        AnimationPreset.lettersRise.apply(to: &layer, duration: 1, currentTime: 0, videoDuration: 10)
        AnimationPreset.popIn.apply(to: &layer, duration: 1, currentTime: 0, videoDuration: 10)
        let before = layer.allKeyTimes().sorted()
        layer.editAllTracks { $0.shiftAll(by: 2) }
        let after = layer.allKeyTimes().sorted()
        XCTAssertEqual(before.count, after.count)
        for (b, a) in zip(before, after) { XCTAssertEqual(a, b + 2, accuracy: 1e-9) }
    }

    func testLayersRoundTripThroughJSON() throws {
        var p = Project(name: "JSON")
        var layer = Layer()
        AnimationPreset.lettersSpin.apply(to: &layer, duration: 1, currentTime: 0, videoDuration: 5)
        AnimationPreset.zoomIn3D.apply(to: &layer, duration: 1, currentTime: 0, videoDuration: 5)
        p.layers = [layer]
        let data = try JSONEncoder().encode(p)
        let back = try JSONDecoder().decode(Project.self, from: data)
        XCTAssertEqual(back.layers, p.layers)
    }

    // MARK: Copiar / colar keyframes

    func testCopyPasteKeyframes() throws {
        var a = Layer()
        a.transform.position.setKey(SIMD3<Float>(0, 0, -3), at: 1)
        a.transform.position.setKey(SIMD3<Float>(1, 0, -3), at: 2)
        a.transform.opacity.setKey(0, at: 1.5)
        let pid = try XCTUnwrap(a.transform.position.keys.first?.id)
        a.transform.position.applyEase(.easyEase, keyID: pid)
        let ids = Set(a.transform.position.keys.map(\.id) + a.transform.opacity.keys.map(\.id))
        let clip = try XCTUnwrap(KeyClipboardOps.copy(from: a, ids: ids))
        XCTAssertEqual(clip.totalKeys, 3)
        XCTAssertEqual(clip.earliest, 1, accuracy: 1e-9)

        // Cola em outra camada no tempo 4: mantém o espaçamento entre propriedades.
        var b = Layer()
        let pasted = KeyClipboardOps.paste(clip, into: &b, at: 4, focusPropID: nil)
        XCTAssertEqual(pasted.count, 3)
        XCTAssertEqual(b.transform.position.keys.map(\.time), [4, 5])
        XCTAssertEqual(b.transform.opacity.keys.map(\.time), [4.5])
        XCTAssertEqual(b.transform.position.value(at: 5).x, 1, accuracy: 1e-5)
        XCTAssertEqual(b.transform.position.keys[0].easeOut, 1.0 / 3.0, accuracy: 1e-9, "curva não veio junto")
        XCTAssertTrue(Set(pasted).isDisjoint(with: ids), "IDs repetidos")

        // Colar de novo no mesmo lugar substitui (não duplica) os keyframes.
        _ = KeyClipboardOps.paste(clip, into: &b, at: 4, focusPropID: nil)
        XCTAssertEqual(b.transform.position.keys.count, 2)

        // Uma propriedade só: cola na propriedade em foco do mesmo tipo (Posição -> Giro); tipo diferente é ignorado.
        let posOnly = try XCTUnwrap(KeyClipboardOps.copy(from: a, ids: Set(a.transform.position.keys.map(\.id))))
        var c = Layer()
        _ = KeyClipboardOps.paste(posOnly, into: &c, at: 0, focusPropID: "rotation")
        XCTAssertEqual(c.transform.rotation.keys.count, 2)
        XCTAssertFalse(c.transform.position.isAnimated)
        var d = Layer()
        _ = KeyClipboardOps.paste(posOnly, into: &d, at: 0, focusPropID: "opacity")
        XCTAssertEqual(d.transform.position.keys.count, 2, "tipo diferente: volta para a mesma propriedade")
        XCTAssertFalse(d.transform.opacity.isAnimated)

        // Animadores: cola no animador de mesma posição da camada de destino.
        var src = Layer()
        AnimationPreset.typewriter.apply(to: &src, duration: 1, currentTime: 0, videoDuration: 10)
        let aIDs = Set(src.animators[0].start.keys.map(\.id))
        let aClip = try XCTUnwrap(KeyClipboardOps.copy(from: src, ids: aIDs))
        var dst = Layer()
        dst.animators = [TextAnimator()]
        _ = KeyClipboardOps.paste(aClip, into: &dst, at: 2, focusPropID: nil)
        XCTAssertEqual(dst.animators[0].start.keys.map(\.time), [2, 3])
        var none = Layer()
        XCTAssertTrue(KeyClipboardOps.paste(aClip, into: &none, at: 2, focusPropID: nil).isEmpty)
    }
}
