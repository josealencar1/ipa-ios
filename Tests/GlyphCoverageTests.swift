import XCTest
import CoreText
import CoreGraphics
import simd
@testable import Editor3D

/// Critério de aceite da Fase 1: "A B D O P Q R 8 @ & sem nenhum furo extra em 5 fontes".
/// Compara, pixel a pixel, o preenchimento oficial do glifo (CoreGraphics, regra nonzero)
/// com os triângulos gerados pela nossa triangulação. Furo ou contraforma tapada = diferença grande.
final class GlyphCoverageTests: XCTestCase {
    static let fonts = [
        "Helvetica-Bold", "Georgia-Bold", "Futura-CondensedExtraBold", "AvenirNext-Heavy",
        "SnellRoundhand-Black", "Didot-Bold", "AmericanTypewriter-Bold", "MarkerFelt-Wide",
        "Baskerville-Bold", "Zapfino",
    ]
    static let characters = "ABDOPQR8@&gbe%"

    func testCountersHaveNoHoles() {
        var fontsTested = Set<String>()
        var glyphsTested = 0
        var failures: [String] = []
        var worst: Double = 0

        for name in Self.fonts {
            let font = CTFontCreateWithName(name as CFString, 100, nil)
            guard (CTFontCopyPostScriptName(font) as String) == name else { continue }
            for ch in Self.characters {
                let utf16 = Array(String(ch).utf16)
                var glyphs = [CGGlyph](repeating: 0, count: utf16.count)
                guard CTFontGetGlyphsForCharacters(font, utf16, &glyphs, utf16.count), glyphs[0] != 0,
                      let path = CTFontCreatePathForGlyph(font, glyphs[0], nil) else { continue }
                let geo = TextMeshBuilder.glyphGeometry(font: font, glyph: glyphs[0])
                let mismatch = Self.mismatchRatio(path: path, triangles: geo.triangles)
                worst = max(worst, mismatch)
                glyphsTested += 1
                fontsTested.insert(name)
                if mismatch > 0.03 {
                    failures.append("\(name) '\(ch)': \(String(format: "%.2f", mismatch * 100))%")
                }
            }
        }
        print("GLIFOS TESTADOS: \(glyphsTested) em \(fontsTested.count) fontes. Pior diferença: \(String(format: "%.3f", worst * 100))%")
        XCTAssertGreaterThanOrEqual(fontsTested.count, 5, "Menos de 5 fontes disponíveis: \(fontsTested)")
        XCTAssertTrue(failures.isEmpty, "Glifos com furo/diferença: \n" + failures.joined(separator: "\n"))
    }

    func testFullTextMeshIsValid() {
        var style = TextStyle()
        style.string = "ABDOPQR8@&\nSegunda linha ção"
        style.fontName = "Georgia-Bold"
        let mesh = TextMeshBuilder.build(style)
        XCTAssertFalse(mesh.isEmpty)
        XCTAssertEqual(mesh.indices.count % 3, 0)
        let vc = UInt32(mesh.vertexCount)
        XCTAssertTrue(mesh.indices.allSatisfy { $0 < vc })
        XCTAssertTrue(mesh.vertices.allSatisfy { $0.isFinite })
        XCTAssertGreaterThan(mesh.boundsMax.x - mesh.boundsMin.x, 0)
    }

    func testSystemFontsBuild() {
        for name in ["system-heavy", "system-black", "system-rounded"] {
            var style = TextStyle()
            style.fontName = name
            style.string = "O@8"
            XCTAssertFalse(TextMeshBuilder.build(style).isEmpty, name)
        }
    }

    /// Fração de pixels diferentes em relação à área do glifo.
    static func mismatchRatio(path: CGPath, triangles: [SIMD2<Float>]) -> Double {
        let size = 400
        let box = path.boundingBoxOfPath
        guard box.width > 0, box.height > 0 else { return 0 }
        let s = CGFloat(size - 20) / max(box.width, box.height)
        var t = CGAffineTransform(translationX: 10, y: 10).scaledBy(x: s, y: s).translatedBy(x: -box.minX, y: -box.minY)

        func raster(_ draw: (CGContext) -> Void) -> [UInt8] {
            var data = [UInt8](repeating: 0, count: size * size)
            data.withUnsafeMutableBytes { buf in
                guard let ctx = CGContext(data: buf.baseAddress, width: size, height: size, bitsPerComponent: 8,
                                          bytesPerRow: size, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
                ctx.setShouldAntialias(false)
                ctx.setAllowsAntialiasing(false)
                ctx.setFillColor(gray: 1, alpha: 1)
                draw(ctx)
            }
            return data
        }

        let reference = raster { ctx in
            if let p = path.copy(using: &t) {
                ctx.addPath(p)
                ctx.fillPath(using: .winding)
            }
        }
        let ours = raster { ctx in
            var i = 0
            while i + 2 < triangles.count {
                let a = CGPoint(x: CGFloat(triangles[i].x), y: CGFloat(triangles[i].y)).applying(t)
                let b = CGPoint(x: CGFloat(triangles[i + 1].x), y: CGFloat(triangles[i + 1].y)).applying(t)
                let c = CGPoint(x: CGFloat(triangles[i + 2].x), y: CGFloat(triangles[i + 2].y)).applying(t)
                ctx.move(to: a); ctx.addLine(to: b); ctx.addLine(to: c); ctx.closePath()
                i += 3
            }
            ctx.fillPath(using: .winding)
        }

        var inside = 0
        var diff = 0
        for i in 0..<reference.count {
            let a = reference[i] > 127
            let b = ours[i] > 127
            if a { inside += 1 }
            if a != b { diff += 1 }
        }
        return inside == 0 ? 0 : Double(diff) / Double(inside)
    }
}
