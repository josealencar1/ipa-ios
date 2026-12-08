import Foundation
import CoreText
import CoreGraphics
import simd

/// Uma letra dentro da malha (para animadores por letra/palavra/linha).
struct GlyphInfo: Equatable {
    var indexStart: Int
    var indexCount: Int
    /// Centro da letra no espaço local (já centralizado).
    var center: SIMD2<Float>
    var charIndex: Int
    var wordIndex: Int
    var lineIndex: Int
}

/// Malha final de um texto: vértices intercalados (px py pz nx ny nz) + índices.
/// Profundidade unitária (z de -0,5 a 0,5): a extrusão real é uma escala em Z (animável).
struct TextMesh {
    var vertices: [Float] = []
    var indices: [UInt32] = []
    var glyphs: [GlyphInfo] = []
    var charCount = 0
    var wordCount = 0
    var lineCount = 0
    var boundsMin = SIMD3<Float>(repeating: 0)
    var boundsMax = SIMD3<Float>(repeating: 0)

    var vertexCount: Int { vertices.count / 6 }
    var isEmpty: Bool { indices.isEmpty }
}

/// Tudo que muda a forma da malha (cor/material não entram).
struct TextGeometryKey: Hashable {
    var string: String
    var fontName: String
    var size: Float
    var tracking: Float
    var lineSpacing: Float
    var alignment: TextAlign

    init(_ s: TextStyle) {
        string = s.string
        fontName = s.fontName
        size = s.size
        tracking = s.tracking
        lineSpacing = s.lineSpacing
        alignment = s.alignment
    }
}

/// Pipeline próprio (sem MeshResource.generateText):
/// CoreText (kerning, ligaduras, fallback) → CGPath por glifo → achatar curvas →
/// libtess2 NONZERO → tampa da frente/trás + paredes laterais com normais suaves.
enum TextMeshBuilder {
    static let layoutFontSize: CGFloat = 100
    /// Ângulo acima do qual a lateral fica com quina viva (sem suavizar normal).
    static let smoothAngleCos: Float = cos(35 * Float.pi / 180)

    private static var glyphCache: [String: GlyphGeometry] = [:]
    private static let lock = NSLock()

    // MARK: Glifo

    static func glyphGeometry(font: CTFont, glyph: CGGlyph) -> GlyphGeometry {
        let ps = CTFontCopyPostScriptName(font) as String
        let key = "\(ps)|\(Int(CTFontGetSize(font) * 100))|\(glyph)"
        lock.lock()
        if let cached = glyphCache[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        var geo = GlyphGeometry.empty
        if let path = CTFontCreatePathForGlyph(font, glyph, nil) {
            let contours = flatten(path, tolerance: CTFontGetSize(font) * 0.03)
            geo = Tessellator.tessellate(contours)
        }

        lock.lock()
        if glyphCache.count > 4000 { glyphCache.removeAll() }
        glyphCache[key] = geo
        lock.unlock()
        return geo
    }

    /// Converte o CGPath em polígonos (curvas viram segmentos de ~tolerance).
    static func flatten(_ path: CGPath, tolerance: CGFloat) -> [[SIMD2<Float>]] {
        var contours: [[SIMD2<Float>]] = []
        var current: [CGPoint] = []
        var last = CGPoint.zero
        var start = CGPoint.zero
        let tol = max(tolerance, 0.0001)

        func flush() {
            var pts: [SIMD2<Float>] = []
            pts.reserveCapacity(current.count)
            for p in current {
                let v = SIMD2<Float>(Float(p.x), Float(p.y))
                if let l = pts.last, simd_distance(l, v) < 1e-4 { continue }
                pts.append(v)
            }
            if pts.count > 1, simd_distance(pts[0], pts[pts.count - 1]) < 1e-4 {
                pts.removeLast()
            }
            if pts.count >= 3 { contours.append(pts) }
            current.removeAll(keepingCapacity: true)
        }

        func dist(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
            hypot(b.x - a.x, b.y - a.y)
        }

        func segments(_ length: CGFloat) -> Int {
            max(2, min(32, Int((length / tol).rounded(.up))))
        }

        path.applyWithBlock { element in
            let e = element.pointee
            switch e.type {
            case .moveToPoint:
                flush()
                start = e.points[0]
                last = start
                current.append(start)
            case .addLineToPoint:
                last = e.points[0]
                current.append(last)
            case .addQuadCurveToPoint:
                let c = e.points[0]
                let end = e.points[1]
                let n = segments(dist(last, c) + dist(c, end))
                for i in 1...n {
                    let t = CGFloat(i) / CGFloat(n)
                    let mt = 1 - t
                    let x = mt * mt * last.x + 2 * mt * t * c.x + t * t * end.x
                    let y = mt * mt * last.y + 2 * mt * t * c.y + t * t * end.y
                    current.append(CGPoint(x: x, y: y))
                }
                last = end
            case .addCurveToPoint:
                let c1 = e.points[0]
                let c2 = e.points[1]
                let end = e.points[2]
                let n = segments(dist(last, c1) + dist(c1, c2) + dist(c2, end))
                for i in 1...n {
                    let t = CGFloat(i) / CGFloat(n)
                    let mt = 1 - t
                    let a = mt * mt * mt
                    let b = 3 * mt * mt * t
                    let c = 3 * mt * t * t
                    let d = t * t * t
                    let x = a * last.x + b * c1.x + c * c2.x + d * end.x
                    let y = a * last.y + b * c1.y + c * c2.y + d * end.y
                    current.append(CGPoint(x: x, y: y))
                }
                last = end
            case .closeSubpath:
                flush()
                last = start
            @unknown default:
                break
            }
        }
        flush()
        return contours
    }

    // MARK: Texto completo

    static func build(_ style: TextStyle) -> TextMesh {
        let baseFont = FontCatalog.font(named: style.fontName, size: layoutFontSize)
        let scale = style.size / Float(layoutFontSize)
        let depth: Float = 1
        let kern = CGFloat(style.tracking) / 1000 * layoutFontSize

        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): baseFont,
            NSAttributedString.Key(kCTKernAttributeName as String): NSNumber(value: Double(kern)),
        ]
        let ascent = CTFontGetAscent(baseFont)
        let descent = CTFontGetDescent(baseFont)
        let leading = CTFontGetLeading(baseFont)
        let lineHeight = (ascent + descent + leading) * CGFloat(max(style.lineSpacing, 0.1))

        let normalized = style.string
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var mesh = TextMesh()
        var charCounter = 0
        var wordCounter = 0
        var lineCounter = 0
        for (lineIndex, lineText) in lines.enumerated() {
            if lineText.isEmpty { continue }
            let nsLine = lineText as NSString
            var lineHasGlyph = false
            var inWord = false
            let attributed = NSAttributedString(string: lineText, attributes: attrs)
            let line = CTLineCreateWithAttributedString(attributed)
            let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            let x0: CGFloat
            switch style.alignment {
            case .left: x0 = 0
            case .center: x0 = -width / 2
            case .right: x0 = -width
            }
            let baseline = -CGFloat(lineIndex) * lineHeight
            let runs = CTLineGetGlyphRuns(line) as! [CTRun]
            for run in runs {
                let font = runFont(run) ?? baseFont
                let count = CTRunGetGlyphCount(run)
                if count <= 0 { continue }
                var glyphs = [CGGlyph](repeating: 0, count: count)
                var positions = [CGPoint](repeating: .zero, count: count)
                var stringIndices = [CFIndex](repeating: 0, count: count)
                CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
                CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
                CTRunGetStringIndices(run, CFRange(location: 0, length: 0), &stringIndices)
                for i in 0..<count {
                    let si = stringIndices[i]
                    var isSpace = false
                    if si >= 0 && si < nsLine.length {
                        let ch = nsLine.character(at: si)
                        isSpace = ch == 32 || ch == 9 || ch == 160 || ch == 0x3000
                    }
                    if isSpace {
                        if inWord { inWord = false; wordCounter += 1 }
                        continue
                    }
                    let geo = glyphGeometry(font: font, glyph: glyphs[i])
                    if geo.triangles.isEmpty { continue }
                    inWord = true
                    lineHasGlyph = true
                    let offset = SIMD2<Float>(Float(x0 + positions[i].x), Float(baseline + positions[i].y))
                    let start = mesh.indices.count
                    let center = appendGlyph(geo, offset: offset, scale: scale, depth: depth, to: &mesh)
                    mesh.glyphs.append(GlyphInfo(indexStart: start, indexCount: mesh.indices.count - start,
                                                 center: center, charIndex: charCounter,
                                                 wordIndex: wordCounter, lineIndex: lineCounter))
                    charCounter += 1
                }
            }
            if inWord { wordCounter += 1 }
            if lineHasGlyph { lineCounter += 1 }
        }
        mesh.charCount = charCounter
        mesh.wordCount = wordCounter
        mesh.lineCount = lineCounter
        centerXY(&mesh)
        return mesh
    }

    private static func runFont(_ run: CTRun) -> CTFont? {
        let attrs = CTRunGetAttributes(run) as NSDictionary
        guard let value = attrs[kCTFontAttributeName as String] else { return nil }
        return (value as! CTFont)
    }

    /// Adiciona a letra e devolve o centro dela (espaço local, antes de centralizar o bloco).
    @discardableResult
    private static func appendGlyph(_ g: GlyphGeometry, offset: SIMD2<Float>, scale: Float,
                                    depth: Float, to mesh: inout TextMesh) -> SIMD2<Float> {
        let zFront = depth / 2
        let zBack = -depth / 2

        func vertex(_ p: SIMD2<Float>, _ z: Float, _ n: SIMD3<Float>) -> UInt32 {
            let q = (p + offset) * scale
            let index = UInt32(mesh.vertices.count / 6)
            mesh.vertices.append(q.x)
            mesh.vertices.append(q.y)
            mesh.vertices.append(z)
            mesh.vertices.append(n.x)
            mesh.vertices.append(n.y)
            mesh.vertices.append(n.z)
            return index
        }

        // Tampas
        let front = SIMD3<Float>(0, 0, 1)
        let back = SIMD3<Float>(0, 0, -1)
        var t = 0
        while t + 2 < g.triangles.count {
            let a = g.triangles[t], b = g.triangles[t + 1], c = g.triangles[t + 2]
            let fa = vertex(a, zFront, front), fb = vertex(b, zFront, front), fc = vertex(c, zFront, front)
            mesh.indices.append(fa); mesh.indices.append(fb); mesh.indices.append(fc)
            let ba = vertex(a, zBack, back), bb = vertex(b, zBack, back), bc = vertex(c, zBack, back)
            mesh.indices.append(ba); mesh.indices.append(bc); mesh.indices.append(bb)
            t += 3
        }

        // Laterais: interior à esquerda → normal para fora = lado direito da aresta
        for contour in g.contours {
            let n = contour.count
            if n < 3 { continue }
            var edgeNormals: [SIMD2<Float>] = []
            edgeNormals.reserveCapacity(n)
            for i in 0..<n {
                let e = contour[(i + 1) % n] - contour[i]
                let len = simd_length(e)
                edgeNormals.append(len > 1e-8 ? SIMD2<Float>(e.y, -e.x) / len : SIMD2<Float>(0, 0))
            }
            for i in 0..<n {
                let a = contour[i]
                let b = contour[(i + 1) % n]
                let nThis = edgeNormals[i]
                let nPrev = edgeNormals[(i + n - 1) % n]
                let nNext = edgeNormals[(i + 1) % n]
                let na = smooth(nPrev, nThis)
                let nb = smooth(nNext, nThis)
                let n3a = SIMD3<Float>(na.x, na.y, 0)
                let n3b = SIMD3<Float>(nb.x, nb.y, 0)
                let i0 = vertex(a, zFront, n3a)
                let i1 = vertex(b, zFront, n3b)
                let i2 = vertex(b, zBack, n3b)
                let i3 = vertex(a, zBack, n3a)
                mesh.indices.append(i0); mesh.indices.append(i2); mesh.indices.append(i1)
                mesh.indices.append(i0); mesh.indices.append(i3); mesh.indices.append(i2)
            }
        }

        var mn = SIMD2<Float>(repeating: .greatestFiniteMagnitude)
        var mx = SIMD2<Float>(repeating: -.greatestFiniteMagnitude)
        for p in g.triangles {
            mn = simd_min(mn, p)
            mx = simd_max(mx, p)
        }
        return ((mn + mx) / 2 + offset) * scale
    }

    private static func smooth(_ neighbor: SIMD2<Float>, _ own: SIMD2<Float>) -> SIMD2<Float> {
        if simd_dot(neighbor, own) > smoothAngleCos {
            let s = neighbor + own
            let len = simd_length(s)
            if len > 1e-6 { return s / len }
        }
        return own
    }

    /// Centraliza o bloco de texto em X e Y (Z já é simétrico).
    private static func centerXY(_ mesh: inout TextMesh) {
        guard mesh.vertices.count >= 6 else { return }
        var mn = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var mx = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        var i = 0
        while i < mesh.vertices.count {
            let p = SIMD3<Float>(mesh.vertices[i], mesh.vertices[i + 1], mesh.vertices[i + 2])
            mn = simd_min(mn, p)
            mx = simd_max(mx, p)
            i += 6
        }
        let cx = (mn.x + mx.x) / 2
        let cy = (mn.y + mx.y) / 2
        i = 0
        while i < mesh.vertices.count {
            mesh.vertices[i] -= cx
            mesh.vertices[i + 1] -= cy
            i += 6
        }
        for g in mesh.glyphs.indices {
            mesh.glyphs[g].center -= SIMD2<Float>(cx, cy)
        }
        mesh.boundsMin = SIMD3<Float>(mn.x - cx, mn.y - cy, mn.z)
        mesh.boundsMax = SIMD3<Float>(mx.x - cx, mx.y - cy, mx.z)
    }
}
