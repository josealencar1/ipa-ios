import Foundation
import CoreGraphics
import CoreText

/// Faixa da imagem com a legenda pronta (BGRA pré-multiplicado), posicionada no quadro.
struct CaptionImage {
    var bytes: [UInt8]
    var width: Int
    var height: Int
    /// Linha do quadro (em pixels, de cima) onde a faixa começa.
    var top: Int
}

/// Desenha a legenda de um instante com Core Graphics (letras com contorno, caixa, sombra, destaque),
/// palavra por palavra. A mesma entrada sempre gera a mesma imagem (preview = export).
final class CaptionRasterizer {
    private var pathCache: [String: (CGPath, CGFloat)] = [:]
    private var fontCache: [String: CTFont] = [:]

    // MARK: Estado de cada palavra num instante

    struct WordState {
        var visible = true
        var alpha: CGFloat = 1
        var scale: CGFloat = 1
        var dy: CGFloat = 0
        var highlighted = false
        var active = false
        /// Letras visíveis (nil = todas).
        var chars: Int?
    }

    static func easeOut(_ p: Double) -> Double { 1 - pow(1 - min(max(p, 0), 1), 3) }

    static func backOut(_ p: Double) -> Double {
        let x = min(max(p, 0), 1)
        let c1 = 1.70158, c3 = c1 + 1
        return 1 + c3 * pow(x - 1, 3) + c1 * pow(x - 1, 2)
    }

    static func bounceOut(_ p: Double) -> Double {
        var x = min(max(p, 0), 1)
        let n1 = 7.5625, d1 = 2.75
        if x < 1 / d1 { return n1 * x * x }
        if x < 2 / d1 { x -= 1.5 / d1; return n1 * x * x + 0.75 }
        if x < 2.5 / d1 { x -= 2.25 / d1; return n1 * x * x + 0.9375 }
        x -= 2.625 / d1
        return n1 * x * x + 0.984375
    }

    /// Palavra sendo dita no tempo t (a última que já começou).
    static func activeIndex(_ words: [CaptionWord], at t: Double) -> Int? {
        var idx: Int?
        for (k, w) in words.enumerated() where w.start <= t + 0.0005 { idx = k }
        return idx
    }

    static func wordState(_ w: CaptionWord, index k: Int, active: Int?, segment: CaptionSegment,
                          anim a: CaptionAnimation, time t: Double, em: CGFloat) -> WordState {
        var st = WordState()
        let appear: Double
        switch a.reveal {
        case .line: appear = segment.start
        case .word, .single, .letter: appear = w.start
        }
        if t + 0.0005 < appear { st.visible = false; return st }
        if a.reveal == .letter {
            let n = w.text.count
            let span = max(w.end - w.start, 0.04)
            let c = Int(((t - w.start) / span) * Double(n)) + 1
            st.chars = min(max(c, 1), n)
        }
        let p = a.wordDuration > 0.001 ? (t - appear) / a.wordDuration : 1
        let e = CGFloat(easeOut(p))
        switch a.wordIn {
        case .cut: break
        case .fade: st.alpha = CGFloat(min(max(p, 0), 1))
        case .rise:
            st.alpha = e
            st.dy = (1 - e) * 0.28 * em
            st.scale = 0.94 + 0.06 * e
        case .pop:
            st.scale = CGFloat(0.35 + 0.65 * backOut(p))
            st.alpha = CGFloat(min(max(p * 3, 0), 1))
        case .slideUp:
            st.alpha = e
            st.dy = (1 - e) * 0.6 * em
        case .bounce:
            st.dy = -(1 - CGFloat(bounceOut(p))) * 0.9 * em
            st.alpha = CGFloat(min(max(p * 4, 0), 1))
        case .zoom:
            st.scale = 1.8 - 0.8 * e
            st.alpha = e
        case .drop:
            st.dy = -(1 - e) * 0.7 * em
            st.alpha = e
        }
        if let act = active {
            st.active = k == act
            switch a.highlight {
            case .none: break
            case .active: st.highlighted = k == act
            case .spoken: st.highlighted = k <= act
            }
        }
        if st.active && (a.highlight == .active || a.highlightBox) && a.highlightScale != 1 {
            st.scale *= CGFloat(a.highlightScale)
        }
        return st
    }

    // MARK: Fonte e contornos das palavras

    private func font(_ name: String, size: CGFloat) -> CTFont {
        let key = "\(name)|\(Int(size * 4))"
        if let f = fontCache[key] { return f }
        let f = FontCatalog.font(named: name, size: size)
        if fontCache.count > 32 { fontCache.removeAll() }
        fontCache[key] = f
        return f
    }

    /// Contorno da palavra (espaço da fonte, base em y = 0) e a largura de avanço.
    private func wordPath(_ text: String, fontName: String, size: CGFloat, kern: CGFloat) -> (CGPath, CGFloat) {
        let key = "\(text)|\(fontName)|\(Int(size * 4))|\(Int(kern * 10))"
        if let c = pathCache[key] { return c }
        let f = font(fontName, size: size)
        var attrs: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): f]
        if kern != 0 { attrs[NSAttributedString.Key(kCTKernAttributeName as String)] = kern }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let path = CGMutablePath()
        let runs = (CTLineGetGlyphRuns(line) as NSArray) as? [CTRun] ?? []
        for run in runs {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            let runAttrs = CTRunGetAttributes(run) as NSDictionary
            var runFont = f
            if let v = runAttrs[kCTFontAttributeName as String], CFGetTypeID(v as CFTypeRef) == CTFontGetTypeID() {
                runFont = v as! CTFont
            }
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
            for i in 0..<count {
                if let g = CTFontCreatePathForGlyph(runFont, glyphs[i], nil) {
                    path.addPath(g, transform: CGAffineTransform(translationX: positions[i].x, y: positions[i].y))
                }
            }
        }
        let result = (path as CGPath, width)
        if pathCache.count > 600 { pathCache.removeAll() }
        pathCache[key] = result
        return result
    }

    // MARK: Desenho

    private struct PlacedWord {
        var word: CaptionWord
        var index: Int
        var text: String
        var x: CGFloat       // esquerda (px do quadro)
        var width: CGFloat
        var baseline: CGFloat // y (px do quadro, de cima)
        var line: Int
    }

    static func color(_ c: RGBA, alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(c.r), green: CGFloat(c.g), blue: CGFloat(c.b), alpha: CGFloat(c.a) * alpha)
    }

    /// Imagem da legenda no tempo t para um quadro W x H. nil = nada para mostrar.
    func render(_ track: CaptionTrack, time t: Double, width W: Int, height H: Int) -> CaptionImage? {
        guard track.enabled, W > 0, H > 0, let seg = track.segment(at: t), !seg.words.isEmpty else { return nil }
        let style = track.style
        let anim = track.animation
        let ref = CGFloat(min(W, H)) / 1080
        var em = CGFloat(max(style.size, 8)) * ref
        let tracking = CGFloat(style.tracking)
        let active = Self.activeIndex(seg.words, at: t)

        // Linhas (palavras com índice dentro do bloco)
        var lines: [[(CaptionWord, Int)]] = []
        if anim.reveal == .single {
            guard let a = active else { return nil }
            lines = [[(seg.words[a], a)]]
        } else {
            var k = 0
            for line in CaptionSegmenter.lines(of: seg, maxChars: track.split.maxChars, maxLines: track.split.maxLines) {
                var row: [(CaptionWord, Int)] = []
                for w in line {
                    row.append((w, k))
                    k += 1
                }
                lines.append(row)
            }
        }
        let upper = style.uppercase
        func display(_ s: String) -> String { upper ? s.uppercased() : s }

        // Tamanho: diminui se a linha mais larga não couber em 92% da largura
        func measure(_ size: CGFloat) -> (widths: [[CGFloat]], space: CGFloat, lineW: [CGFloat]) {
            let kern = tracking / 1000 * size
            let space = wordPath(" ", fontName: style.fontName, size: size, kern: kern).1
            var widths: [[CGFloat]] = []
            var lineW: [CGFloat] = []
            for line in lines {
                let ws = line.map { wordPath(display($0.0.text), fontName: style.fontName, size: size, kern: kern).1 }
                widths.append(ws)
                lineW.append(ws.reduce(0, +) + space * CGFloat(max(ws.count - 1, 0)))
            }
            return (widths, space, lineW)
        }
        var m = measure(em)
        let maxW = CGFloat(W) * 0.92
        if let widest = m.lineW.max(), widest > maxW, widest > 0 {
            em = max(em * maxW / widest, 6)
            m = measure(em)
        }
        let f = font(style.fontName, size: em)
        let ascent = CTFontGetAscent(f), descent = CTFontGetDescent(f)
        let lineH = (ascent + descent) * CGFloat(max(style.lineSpacing, 0.5))
        let blockH = lineH * CGFloat(lines.count)
        let margin = em * 0.6
        var centerY = CGFloat(style.positionY) * CGFloat(H)
        centerY = min(max(centerY, blockH / 2 + margin), CGFloat(H) - blockH / 2 - margin)

        var placed: [PlacedWord] = []
        for (li, line) in lines.enumerated() {
            var x = (CGFloat(W) - m.lineW[li]) / 2
            let baseline = centerY - blockH / 2 + lineH * CGFloat(li) + (lineH - (ascent + descent)) / 2 + ascent
            for (wi, item) in line.enumerated() {
                let wdt = m.widths[li][wi]
                placed.append(PlacedWord(word: item.0, index: item.1, text: display(item.0.text),
                                         x: x, width: wdt, baseline: baseline, line: li))
                x += wdt + m.space
            }
        }

        // Faixa do quadro que contém a legenda (com folga para animação, contorno e sombra)
        let pad = em * 1.3 + CGFloat(style.strokeWidth + style.shadowBlur + style.shadowOffset) * ref
        let top = max(Int((centerY - blockH / 2 - pad).rounded(.down)), 0)
        let bottom = min(Int((centerY + blockH / 2 + pad).rounded(.up)), H)
        let bandH = bottom - top
        guard bandH > 0 else { return nil }

        var bytes = [UInt8](repeating: 0, count: W * bandH * 4)
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let drew: Bool = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: W, height: bandH, bitsPerComponent: 8,
                                      bytesPerRow: W * 4, space: space, bitmapInfo: info) else { return false }
            // y para baixo, origem no topo do QUADRO
            ctx.translateBy(x: 0, y: CGFloat(bandH))
            ctx.scaleBy(x: 1, y: -1)
            ctx.translateBy(x: 0, y: -CGFloat(top))
            self.draw(ctx, placed: placed, segment: seg, track: track, time: t, em: em, ref: ref,
                      ascent: ascent, descent: descent, center: CGPoint(x: CGFloat(W) / 2, y: centerY), active: active)
            return true
        }
        guard drew else { return nil }
        return CaptionImage(bytes: bytes, width: W, height: bandH, top: top)
    }

    private func draw(_ ctx: CGContext, placed: [PlacedWord], segment seg: CaptionSegment, track: CaptionTrack,
                      time t: Double, em: CGFloat, ref: CGFloat, ascent: CGFloat, descent: CGFloat,
                      center: CGPoint, active: Int?) {
        let style = track.style
        let anim = track.animation

        // Animação do bloco inteiro
        var blockAlpha: CGFloat = 1
        var blockDy: CGFloat = 0
        var blockScale: CGFloat = 1
        let q = CGFloat(Self.easeOut((t - seg.start) / 0.25))
        switch anim.blockIn {
        case .none: break
        case .fade: blockAlpha = q
        case .slideUp: blockAlpha = q; blockDy = (1 - q) * 0.5 * em
        case .zoom: blockAlpha = q; blockScale = 0.85 + 0.15 * q
        }
        if anim.fadeOut {
            blockAlpha *= CGFloat(min(max((seg.end - t) / 0.15, 0), 1))
        }
        if blockAlpha <= 0.002 { return }

        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y + blockDy)
        ctx.scaleBy(x: blockScale, y: blockScale)
        ctx.translateBy(x: -center.x, y: -center.y)

        var states: [WordState] = []
        for p in placed {
            states.append(Self.wordState(p.word, index: p.index, active: active, segment: seg, anim: anim, time: t, em: em))
        }
        let kern = CGFloat(style.tracking) / 1000 * em

        // Caixa de fundo por linha (cresce com as palavras que já apareceram)
        if style.boxEnabled {
            let padX = em * 0.28, padY = em * 0.12
            let linesIdx = Set(placed.map { $0.line }).sorted()
            for li in linesIdx {
                let items = placed.indices.filter { placed[$0].line == li && states[$0].visible }
                guard let a = items.first, let b = items.last else { continue }
                let alpha = items.map { states[$0].alpha }.max() ?? 1
                let rect = CGRect(x: placed[a].x - padX, y: placed[a].baseline - ascent - padY,
                                  width: placed[b].x + placed[b].width - placed[a].x + padX * 2,
                                  height: ascent + descent + padY * 2)
                ctx.setFillColor(Self.color(style.boxColor, alpha: alpha * blockAlpha))
                ctx.addPath(CGPath(roundedRect: rect, cornerWidth: em * 0.18, cornerHeight: em * 0.18, transform: nil))
                ctx.fillPath()
            }
        }

        // Caixa colorida atrás da palavra falada
        if anim.highlightBox, let act = active, let pi = placed.firstIndex(where: { $0.index == act }), states[pi].visible {
            let p = placed[pi]
            let s = states[pi]
            let padX = em * 0.16, padY = em * 0.08
            let cx = p.x + p.width / 2, cy = p.baseline - (ascent - descent) / 2 + s.dy
            let w = (p.width + padX * 2) * s.scale, h = (ascent + descent + padY * 2) * s.scale
            let rect = CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h)
            ctx.setFillColor(Self.color(style.highlightColor, alpha: s.alpha * blockAlpha))
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: em * 0.16, cornerHeight: em * 0.16, transform: nil))
            ctx.fillPath()
        }

        // Palavras: uma camada com sombra; cada palavra com contorno + preenchimento
        let shadowOn = style.shadowEnabled && style.shadowColor.a > 0.001
        if shadowOn {
            ctx.setShadow(offset: CGSize(width: 0, height: -CGFloat(style.shadowOffset) * ref),
                          blur: CGFloat(style.shadowBlur) * ref,
                          color: Self.color(style.shadowColor, alpha: blockAlpha))
        }
        ctx.setAlpha(blockAlpha)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.setAlpha(1)
        let hc = style.highlightColor
        let boxLum = 0.299 * hc.r + 0.587 * hc.g + 0.114 * hc.b
        let stroke = CGFloat(style.strokeWidth) * ref
        for (i, p) in placed.enumerated() {
            let s = states[i]
            guard s.visible, s.alpha > 0.002, s.scale > 0.01 else { continue }
            var text = p.text
            if let n = s.chars, n < text.count { text = String(text.prefix(n)) }
            let path = wordPath(text, fontName: style.fontName, size: em, kern: kern).0
            var fill = style.textColor
            if s.highlighted { fill = style.highlightColor }
            let onBox = anim.highlightBox && s.active
            if onBox { fill = boxLum > 0.6 ? RGBA(r: 0.05, g: 0.05, b: 0.05, a: 1) : style.textColor }
            ctx.saveGState()
            ctx.setAlpha(s.alpha)
            let cx = p.x + p.width / 2
            let cy = p.baseline - (ascent - descent) / 2
            ctx.translateBy(x: cx, y: cy + s.dy)
            ctx.scaleBy(x: s.scale, y: s.scale)
            ctx.translateBy(x: -cx, y: -cy)
            ctx.translateBy(x: p.x, y: p.baseline)
            ctx.scaleBy(x: 1, y: -1)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            if stroke > 0.05 && style.strokeColor.a > 0.001 && !onBox {
                ctx.addPath(path)
                ctx.setLineWidth(stroke * 2)
                ctx.setStrokeColor(Self.color(style.strokeColor))
                ctx.strokePath()
            }
            ctx.addPath(path)
            ctx.setFillColor(Self.color(fill))
            ctx.fillPath()
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        }
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }
}
