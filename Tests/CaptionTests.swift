import XCTest
import CoreVideo
@testable import Editor3D

/// Legendas: divisão por limite de letras (palavra inteira), pontuação, montagem das palavras,
/// edição de blocos, SRT, compatibilidade do arquivo e desenho palavra por palavra.
final class CaptionTests: XCTestCase {
    private func words(_ text: String, _ a: Double = 0, _ b: Double = 4) -> [CaptionWord] {
        CaptionWordBuilder.spread(text, from: a, to: b)
    }

    private func texts(_ segs: [CaptionSegment]) -> [String] { segs.map(\.text) }

    func testUserExampleTwelveChars() {
        var s = CaptionSplitSettings()
        s.maxChars = 12
        let segs = CaptionSegmenter.segments(from: words("eu andei de bicicleta e cai na escola."), settings: s)
        print("LEGENDAS: exemplo 12 letras -> \(texts(segs).joined(separator: " | "))")
        XCTAssertEqual(texts(segs), ["eu andei de", "bicicleta", "e cai na", "escola."])
        for seg in segs { XCTAssertLessThanOrEqual(seg.text.count, 12) }
    }

    func testNeverCutsWordsAndRespectsLimit() {
        var s = CaptionSplitSettings()
        s.maxChars = 5
        let segs = CaptionSegmenter.segments(from: words("paralelepípedo é bem duro"), settings: s)
        XCTAssertEqual(texts(segs), ["paralelepípedo", "é bem", "duro"])
        let all = segs.flatMap(\.words).map(\.text)
        XCTAssertEqual(all, ["paralelepípedo", "é", "bem", "duro"])
    }

    func testPunctuationBreaks() {
        var s = CaptionSplitSettings()
        s.maxChars = 40
        let segs = CaptionSegmenter.segments(from: words("Oi, tudo bem? Eu vou sair agora."), settings: s)
        XCTAssertEqual(texts(segs), ["Oi,", "tudo bem?", "Eu vou sair agora."])
        s.breakOnComma = false
        XCTAssertEqual(texts(CaptionSegmenter.segments(from: words("Oi, tudo bem? Eu vou."), settings: s)),
                       ["Oi, tudo bem?", "Eu vou."])
    }

    func testPauseBreaksAndTiming() {
        var w = words("olá pessoal", 0, 1) + words("tudo certo", 3, 4)
        w = PortugueseText.tidy(w)
        var s = CaptionSplitSettings()
        s.maxChars = 40
        let segs = CaptionSegmenter.segments(from: w, settings: s)
        XCTAssertEqual(texts(segs), ["Olá pessoal", "tudo certo"])
        // pausa longa: o primeiro some um pouco depois da última palavra, sem encostar no próximo
        XCTAssertLessThan(segs[0].end, 3)
        XCTAssertGreaterThan(segs[0].end, segs[0].words.last!.end)
        XCTAssertLessThanOrEqual(segs[0].end, segs[1].start)
    }

    func testTwoLines() {
        var s = CaptionSplitSettings()
        s.maxChars = 12
        s.maxLines = 2
        let segs = CaptionSegmenter.segments(from: words("eu andei de bicicleta e cai na escola"), settings: s)
        for seg in segs {
            let lines = CaptionSegmenter.lines(of: seg, maxChars: 12, maxLines: 2)
            XCTAssertLessThanOrEqual(lines.count, 2)
            for l in lines { XCTAssertLessThanOrEqual(l.map(\.text).joined(separator: " ").count, 12) }
        }
        XCTAssertLessThan(segs.count, 4)
    }

    func testWordBuilderFromRecognizerPieces() {
        let pieces: [(text: String, start: Double, end: Double)] = [
            (text: "eu", start: 0, end: 0.3), (text: " sei", start: 0.3, end: 0.6), (text: ".", start: 0.6, end: 0.62),
            (text: " você", start: 0.8, end: 1.1), (text: " vem", start: 1.1, end: 1.3), (text: "?", start: 1.3, end: 1.3),
            (text: " tudo bem", start: 1.5, end: 2.1),
        ]
        let w = CaptionWordBuilder.words(from: pieces)
        XCTAssertEqual(w.map(\.text), ["Eu", "sei.", "Você", "vem?", "Tudo", "bem"])
        XCTAssertEqual(w[0].start, 0, accuracy: 1e-9)
        XCTAssertEqual(w[1].end, 0.62, accuracy: 1e-9)
        XCTAssertEqual(w[4].start, 1.5, accuracy: 1e-9)
        XCTAssertEqual(w[5].end, 2.1, accuracy: 1e-9)
        XCTAssertLessThan(w[4].end, w[5].end)
    }

    func testEditingBlocks() {
        var t = CaptionTrack()
        t.split.maxChars = 12
        t.segments = CaptionSegmenter.segments(from: words("eu andei de bicicleta e cai na escola."), settings: t.split)
        let first = t.segments[0]
        // mesmo número de palavras: mantém o tempo de cada uma
        t.setText("Eu andei da", segment: first.id)
        XCTAssertEqual(t.segments[0].text, "Eu andei da")
        XCTAssertEqual(t.segments[0].words.map(\.start), first.words.map(\.start))
        // juntar e dividir
        XCTAssertTrue(t.mergeWithNext(segment: first.id))
        XCTAssertEqual(t.segments.count, 3)
        XCTAssertEqual(t.segments[0].text, "Eu andei da bicicleta")
        let cut = t.segments[0].words[3].start
        XCTAssertTrue(t.split(segment: first.id, at: cut))
        XCTAssertEqual(Array(texts(t.segments).prefix(2)), ["Eu andei da", "bicicleta"])
        // reorganizar com outro limite mantém a correção
        t.split.maxChars = 30
        t.resegment()
        XCTAssertTrue(t.segments[0].text.hasPrefix("Eu andei da bicicleta"))
        // tempo: não passa do vizinho
        let a = t.segments[0]
        t.setTiming(segment: a.id, end: 999, videoDuration: 10)
        if t.segments.count > 1 { XCTAssertLessThanOrEqual(t.segments[0].end, t.segments[1].start) }
        // apagar
        t.delete(segment: a.id)
        XCTAssertNil(t.index(of: a.id))
    }

    func testWordResync() {
        var t = CaptionTrack()
        t.segments = CaptionSegmenter.segments(from: words("um dois três", 1, 2), settings: t.split)
        let seg = t.segments[0]
        let mid = seg.words[1]
        t.setWordStart(segment: seg.id, word: mid.id, to: 1.2)
        let w = t.segments[0].words
        XCTAssertEqual(w[1].start, 1.2, accuracy: 1e-9)
        XCTAssertLessThanOrEqual(w[0].end, 1.2 + 1e-9)
        XCTAssertLessThanOrEqual(w[1].start, w[2].start)
    }

    func testSRT() {
        var t = CaptionTrack()
        t.split.maxChars = 12
        t.segments = CaptionSegmenter.segments(from: words("eu andei de bicicleta", 1, 2.5), settings: t.split)
        let srt = CaptionSRT.make(t)
        XCTAssertTrue(srt.hasPrefix("1\n00:00:01,000 --> "))
        XCTAssertTrue(srt.contains("\n\n2\n"))
        XCTAssertTrue(srt.contains("bicicleta"))
        XCTAssertEqual(CaptionSRT.timestamp(3725.5), "01:02:05,500")
    }

    func testProjectCompatibility() throws {
        var p = Project(name: "Velho")
        let old = try JSONEncoder().encode(p)
        let back = try JSONDecoder().decode(Project.self, from: old)
        XCTAssertNil(back.captions)
        var t = CaptionTrack()
        t.segments = CaptionSegmenter.segments(from: words("teste de legenda"), settings: t.split)
        t.animation = CaptionAnimPreset.karaoke.animation
        t.style = CaptionStylePreset.bold.style
        p.captions = t
        let data = try JSONEncoder().encode(p)
        XCTAssertEqual(try JSONDecoder().decode(Project.self, from: data).captions, t)
    }

    func testPresetsAreDistinct() {
        let anims = CaptionAnimPreset.allCases.map(\.animation)
        XCTAssertEqual(Set(anims.map(\.preset)).count, CaptionAnimPreset.allCases.count)
        XCTAssertEqual(CaptionAnimPreset.rise.label, "Surgir")
        XCTAssertEqual(CaptionAnimPreset.rise.animation.reveal, .word)
    }

    // MARK: Desenho

    private func litPixels(_ img: CaptionImage?) -> Int {
        guard let img else { return 0 }
        var n = 0
        var i = 3
        while i < img.bytes.count {
            if img.bytes[i] > 128 { n += 1 }
            i += 4
        }
        return n
    }

    func testWordByWordReveal() throws {
        var t = CaptionTrack()
        t.split.maxChars = 40
        t.segments = CaptionSegmenter.segments(from: words("palavra seguinte outra", 1, 2.5), settings: t.split)
        t.animation = CaptionAnimPreset.rise.animation
        t.animation.reveal = .word
        t.animation.wordIn = .cut
        let r = CaptionRasterizer()
        let w = t.segments[0].words
        XCTAssertNil(r.render(t, time: 0.5, width: 640, height: 360), "antes da fala não desenha nada")
        let one = litPixels(r.render(t, time: w[0].start + 0.01, width: 640, height: 360))
        let two = litPixels(r.render(t, time: w[1].start + 0.01, width: 640, height: 360))
        let three = litPixels(r.render(t, time: w[2].start + 0.01, width: 640, height: 360))
        print("LEGENDAS: pixels palavra a palavra \(one) -> \(two) -> \(three)")
        XCTAssertGreaterThan(one, 100)
        XCTAssertGreaterThan(two, one + 50)
        XCTAssertGreaterThan(three, two + 50)

        // frase inteira: tudo aparece de uma vez
        t.animation = CaptionAnimPreset.classic.animation
        let whole = litPixels(r.render(t, time: w[0].start + 0.01, width: 640, height: 360))
        XCTAssertGreaterThan(whole, two)

        // todas as animações e estilos desenham algo no meio da fala
        for p in CaptionAnimPreset.allCases {
            t.animation = p.animation
            XCTAssertGreaterThan(litPixels(r.render(t, time: w[2].start + 0.3, width: 640, height: 360)), 50, p.label)
        }
        for p in CaptionStylePreset.allCases {
            t.style = p.style
            XCTAssertGreaterThan(litPixels(r.render(t, time: w[2].start + 0.3, width: 640, height: 360)), 50, p.label)
        }
    }

    func testCaptionAppearsInRenderedFrame() throws {
        var project = Project(name: "Legenda")
        project.video = VideoInfo(width: 320, height: 180, naturalWidth: 320, naturalHeight: 180,
                                  rotationDegrees: 0, frameRate: 30, duration: 3)
        var t = CaptionTrack()
        t.segments = CaptionSegmenter.segments(from: words("TESTE", 0.5, 2), settings: t.split)
        t.style.textColor = RGBA(r: 1, g: 0, b: 0, a: 1)
        t.style.strokeWidth = 0
        t.style.shadowEnabled = false
        t.style.size = 160
        t.animation = CaptionAnimPreset.classic.animation
        t.style.positionY = 0.75
        project.captions = t
        let renderer = try XCTUnwrap(Renderer())

        func redPixels(at time: Double) throws -> (count: Int, minY: Int, maxY: Int) {
            var pb: CVPixelBuffer?
            let attrs: [String: Any] = [
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
                kCVPixelBufferMetalCompatibilityKey as String: true,
            ]
            CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pb)
            let out = try XCTUnwrap(pb)
            XCTAssertTrue(renderer.renderOffline(background: nil, output: out, frame: FrameDescription(project: project, time: time)))
            CVPixelBufferLockBaseAddress(out, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(out, .readOnly) }
            let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(out)).assumingMemoryBound(to: UInt8.self)
            let bpr = CVPixelBufferGetBytesPerRow(out)
            var n = 0, lo = 999, hi = -1
            for y in 0..<180 {
                for x in 0..<320 {
                    let g = base[y * bpr + x * 4 + 1], r = base[y * bpr + x * 4 + 2]
                    if r > 150 && g < 80 { n += 1; lo = min(lo, y); hi = max(hi, y) }
                }
            }
            return (n, lo, hi)
        }
        let before = try redPixels(at: 0.2)
        let during = try redPixels(at: 1.0)
        print("LEGENDAS: no quadro \(during.count) px vermelhos, linhas \(during.minY)-\(during.maxY)")
        XCTAssertEqual(before.count, 0)
        XCTAssertGreaterThan(during.count, 200)
        // fica na parte de baixo (posição 0.75), não no topo
        XCTAssertGreaterThan(during.minY, 90)
    }
}
