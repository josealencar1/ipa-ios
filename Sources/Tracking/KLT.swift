import Foundation
import simd

/// Imagem em tons de cinza (0...255) em Float.
struct GrayImage {
    let width: Int
    let height: Int
    var data: [Float]

    init(width: Int, height: Int, data: [Float]) {
        self.width = width
        self.height = height
        self.data = data
    }

    init(bytes: [UInt8], width: Int, height: Int) {
        self.width = width
        self.height = height
        self.data = bytes.map { Float($0) }
    }

    /// Desfoque binomial 3x3 (reduz ruído antes do rastreamento).
    func blurred() -> GrayImage {
        let w = width, h = height
        var tmp = [Float](repeating: 0, count: w * h)
        var out = [Float](repeating: 0, count: w * h)
        data.withUnsafeBufferPointer { src in
            for y in 0..<h {
                let row = y * w
                for x in 0..<w {
                    let a = src[row + max(x - 1, 0)]
                    let b = src[row + x]
                    let c = src[row + min(x + 1, w - 1)]
                    tmp[row + x] = (a + 2 * b + c) * 0.25
                }
            }
        }
        for y in 0..<h {
            let r0 = max(y - 1, 0) * w, r1 = y * w, r2 = min(y + 1, h - 1) * w
            for x in 0..<w {
                out[r1 + x] = (tmp[r0 + x] + 2 * tmp[r1 + x] + tmp[r2 + x]) * 0.25
            }
        }
        return GrayImage(width: w, height: h, data: out)
    }

    /// Metade do tamanho (média 2x2).
    func downsampled() -> GrayImage {
        let nw = max(width / 2, 1), nh = max(height / 2, 1)
        var out = [Float](repeating: 0, count: nw * nh)
        for y in 0..<nh {
            let y0 = min(2 * y, height - 1) * width
            let y1 = min(2 * y + 1, height - 1) * width
            for x in 0..<nw {
                let x0 = min(2 * x, width - 1), x1 = min(2 * x + 1, width - 1)
                out[y * nw + x] = (data[y0 + x0] + data[y0 + x1] + data[y1 + x0] + data[y1 + x1]) * 0.25
            }
        }
        return GrayImage(width: nw, height: nh, data: out)
    }

    /// Gradientes por diferença central.
    func gradients() -> ([Float], [Float]) {
        let w = width, h = height
        var gx = [Float](repeating: 0, count: w * h)
        var gy = [Float](repeating: 0, count: w * h)
        data.withUnsafeBufferPointer { s in
            for y in 0..<h {
                let row = y * w
                let up = max(y - 1, 0) * w, dn = min(y + 1, h - 1) * w
                for x in 0..<w {
                    gx[row + x] = (s[row + min(x + 1, w - 1)] - s[row + max(x - 1, 0)]) * 0.5
                    gy[row + x] = (s[dn + x] - s[up + x]) * 0.5
                }
            }
        }
        return (gx, gy)
    }
}

/// Pirâmide com gradientes por nível.
final class ImagePyramid {
    let levels: [GrayImage]
    let gx: [[Float]]
    let gy: [[Float]]

    init(_ base: GrayImage, levelCount: Int = 3) {
        var lv = [base.blurred()]
        while lv.count < levelCount, let last = lv.last, last.width >= 32, last.height >= 32 {
            lv.append(last.downsampled())
        }
        levels = lv
        var gxs: [[Float]] = []
        var gys: [[Float]] = []
        for l in lv {
            let (a, b) = l.gradients()
            gxs.append(a)
            gys.append(b)
        }
        gx = gxs
        gy = gys
    }
}

@inline(__always)
private func bilinear(_ p: UnsafeBufferPointer<Float>, _ w: Int, _ h: Int, _ x: Float, _ y: Float) -> Float {
    var xi = Int(x.rounded(.down))
    var yi = Int(y.rounded(.down))
    xi = min(max(xi, 0), w - 2)
    yi = min(max(yi, 0), h - 2)
    let fx = min(max(x - Float(xi), 0), 1)
    let fy = min(max(y - Float(yi), 0), 1)
    let i = yi * w + xi
    let a = p[i], b = p[i + 1], c = p[i + w], d = p[i + w + 1]
    return (a + (b - a) * fx) + ((c + (d - c) * fx) - (a + (b - a) * fx)) * fy
}

enum KLT {
    /// Lucas-Kanade piramidal. Retorna a nova posição (ou nil se perdeu o ponto).
    static func track(prev: ImagePyramid, next: ImagePyramid, points: [SIMD2<Float>],
                      guesses: [SIMD2<Float>], radius: Int = 5, iterations: Int = 14) -> [SIMD2<Float>?] {
        let levelCount = min(prev.levels.count, next.levels.count)
        let side = 2 * radius + 1
        let area = side * side
        var tI = [Float](repeating: 0, count: area)
        var tX = [Float](repeating: 0, count: area)
        var tY = [Float](repeating: 0, count: area)
        var result = [SIMD2<Float>?](repeating: nil, count: points.count)

        for (pi, p0) in points.enumerated() {
            let guess = pi < guesses.count ? guesses[pi] : SIMD2<Float>(0, 0)
            var d = guess / Float(1 << (levelCount - 1))
            var ok = true
            var finalResidual: Float = 0
            for l in stride(from: levelCount - 1, through: 0, by: -1) {
                let scale = Float(1 << l)
                let p = p0 / scale
                let pimg = prev.levels[l]
                let nimg = next.levels[l]
                let w = pimg.width, h = pimg.height
                let rf = Float(radius)
                if p.x < rf || p.y < rf || p.x > Float(w - 1) - rf || p.y > Float(h - 1) - rf {
                    if l == 0 { ok = false; break }
                    d *= 2
                    continue
                }
                var gxx: Float = 0, gxy: Float = 0, gyy: Float = 0
                pimg.data.withUnsafeBufferPointer { pd in
                    prev.gx[l].withUnsafeBufferPointer { px in
                        prev.gy[l].withUnsafeBufferPointer { py in
                            var k = 0
                            for oy in -radius...radius {
                                for ox in -radius...radius {
                                    let sx = p.x + Float(ox), sy = p.y + Float(oy)
                                    let iv = bilinear(pd, w, h, sx, sy)
                                    let ix = bilinear(px, w, h, sx, sy)
                                    let iy = bilinear(py, w, h, sx, sy)
                                    tI[k] = iv; tX[k] = ix; tY[k] = iy
                                    gxx += ix * ix; gxy += ix * iy; gyy += iy * iy
                                    k += 1
                                }
                            }
                        }
                    }
                }
                let det = gxx * gyy - gxy * gxy
                let tr = gxx + gyy
                let minEig = tr / 2 - sqrt(max(0, (gxx - gyy) * (gxx - gyy) / 4 + gxy * gxy))
                if minEig / Float(area) < 0.5 || abs(det) < 1e-6 {
                    if l == 0 { ok = false; break }
                    d *= 2
                    continue
                }
                let inv00 = gyy / det, inv01 = -gxy / det, inv11 = gxx / det
                let nw = nimg.width, nh = nimg.height
                nimg.data.withUnsafeBufferPointer { nd in
                    for _ in 0..<iterations {
                        let q = p + d
                        if q.x < 1 || q.y < 1 || q.x > Float(nw - 2) || q.y > Float(nh - 2) { break }
                        var bx: Float = 0, by: Float = 0
                        var res: Float = 0
                        var k = 0
                        for oy in -radius...radius {
                            for ox in -radius...radius {
                                let j = bilinear(nd, nw, nh, q.x + Float(ox), q.y + Float(oy))
                                let e = tI[k] - j
                                bx += e * tX[k]; by += e * tY[k]
                                res += abs(e)
                                k += 1
                            }
                        }
                        finalResidual = res / Float(area)
                        let dx = inv00 * bx + inv01 * by
                        let dy = inv01 * bx + inv11 * by
                        d += SIMD2<Float>(dx, dy)
                        if dx * dx + dy * dy < 1e-4 { break }
                    }
                }
                if l > 0 { d *= 2 }
            }
            if !ok { continue }
            let q = p0 + d
            let base = next.levels[0]
            if q.x < Float(radius) || q.y < Float(radius) ||
                q.x > Float(base.width - 1 - radius) || q.y > Float(base.height - 1 - radius) { continue }
            if finalResidual > 22 { continue }
            result[pi] = q
        }
        return result
    }

    /// Rastreia ida e volta e só aceita pontos que voltam ao lugar (erro < maxError px).
    static func trackChecked(prev: ImagePyramid, next: ImagePyramid, points: [SIMD2<Float>],
                             guesses: [SIMD2<Float>], maxError: Float = 1.0) -> [SIMD2<Float>?] {
        let fwd = track(prev: prev, next: next, points: points, guesses: guesses)
        var idx: [Int] = []
        var pts: [SIMD2<Float>] = []
        var back: [SIMD2<Float>] = []
        for (i, f) in fwd.enumerated() {
            if let f = f {
                idx.append(i)
                pts.append(f)
                back.append(points[i] - f)
            }
        }
        let bwd = track(prev: next, next: prev, points: pts, guesses: back)
        var out = [SIMD2<Float>?](repeating: nil, count: points.count)
        for (k, i) in idx.enumerated() {
            if let b = bwd[k], simd_length(b - points[i]) < maxError { out[i] = fwd[i] }
        }
        return out
    }

    /// Cantos de Shi-Tomasi dentro de um polígono, espalhados em grade.
    static func detect(_ img: GrayImage, region: [SIMD2<Float>], existing: [SIMD2<Float>],
                       maxCount: Int, minDistance: Float = 8,
                       exclude: ((Float, Float) -> Bool)? = nil) -> [SIMD2<Float>] {
        guard maxCount > 0, region.count >= 3 else { return [] }
        let b = img.blurred()
        let (gx, gy) = b.gradients()
        let w = img.width, h = img.height
        // Imagens integrais de Ixx, Ixy, Iyy
        let iw = w + 1
        var sxx = [Double](repeating: 0, count: iw * (h + 1))
        var sxy = sxx
        var syy = sxx
        for y in 0..<h {
            var rxx = 0.0, rxy = 0.0, ryy = 0.0
            for x in 0..<w {
                let a = Double(gx[y * w + x]), c = Double(gy[y * w + x])
                rxx += a * a; rxy += a * c; ryy += c * c
                let o = (y + 1) * iw + x + 1
                sxx[o] = sxx[o - iw] + rxx
                sxy[o] = sxy[o - iw] + rxy
                syy[o] = syy[o - iw] + ryy
            }
        }
        func box(_ s: [Double], _ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) -> Double {
            s[(y1 + 1) * iw + x1 + 1] - s[y0 * iw + x1 + 1] - s[(y1 + 1) * iw + x0] + s[y0 * iw + x0]
        }
        let border = 10
        let xs = region.map { $0.x }, ys = region.map { $0.y }
        let bx0 = max(Int((xs.min() ?? 0).rounded(.down)), border)
        let bx1 = min(Int((xs.max() ?? 0).rounded(.up)), w - 1 - border)
        let by0 = max(Int((ys.min() ?? 0).rounded(.down)), border)
        let by1 = min(Int((ys.max() ?? 0).rounded(.up)), h - 1 - border)
        guard bx1 > bx0 + 4, by1 > by0 + 4 else { return [] }

        let areaBox = Float((bx1 - bx0) * (by1 - by0))
        let cell = max(Int(minDistance), Int(sqrt(areaBox / Float(maxCount * 2))))
        var candidates: [(SIMD2<Float>, Double)] = []
        var globalMax = 0.0
        var cy = by0
        while cy <= by1 {
            var cx = bx0
            while cx <= bx1 {
                var best = -1.0
                var bestP = SIMD2<Float>(0, 0)
                for y in cy..<min(cy + cell, by1 + 1) {
                    for x in cx..<min(cx + cell, bx1 + 1) {
                        let fx = Float(x), fy = Float(y)
                        let a = box(sxx, x - 2, y - 2, x + 2, y + 2)
                        let bb = box(sxy, x - 2, y - 2, x + 2, y + 2)
                        let c = box(syy, x - 2, y - 2, x + 2, y + 2)
                        let e = (a + c) / 2 - sqrt(max(0, (a - c) * (a - c) / 4 + bb * bb))
                        if e > best && pointInPolygon(SIMD2<Float>(fx, fy), region) && !(exclude?(fx, fy) ?? false) {
                            best = e
                            bestP = SIMD2<Float>(fx, fy)
                        }
                    }
                }
                if best > 0 {
                    candidates.append((bestP, best))
                    globalMax = max(globalMax, best)
                }
                cx += cell
            }
            cy += cell
        }
        let threshold = max(globalMax * 0.02, 150)
        candidates = candidates.filter { $0.1 >= threshold }.sorted { $0.1 > $1.1 }
        var out: [SIMD2<Float>] = []
        let md2 = minDistance * minDistance
        for (p, _) in candidates {
            if out.count >= maxCount { break }
            if existing.contains(where: { simd_length_squared($0 - p) < md2 }) { continue }
            if out.contains(where: { simd_length_squared($0 - p) < md2 }) { continue }
            out.append(p)
        }
        return out
    }

    static func pointInPolygon(_ p: SIMD2<Float>, _ poly: [SIMD2<Float>]) -> Bool {
        var inside = false
        var j = poly.count - 1
        for i in 0..<poly.count {
            let a = poly[i], b = poly[j]
            if (a.y > p.y) != (b.y > p.y) {
                let x = (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x
                if p.x < x { inside.toggle() }
            }
            j = i
        }
        return inside
    }
}
