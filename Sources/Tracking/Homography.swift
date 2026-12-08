import Foundation
import simd

/// Homografia 3x3 (precisão dupla). Aplica em pontos 2D com divisão projetiva.
struct Homography: Equatable {
    var m: simd_double3x3

    static let identity = Homography(m: matrix_identity_double3x3)

    init(m: simd_double3x3) { self.m = m }

    /// h em ordem de linhas: [h00 h01 h02 h10 h11 h12 h20 h21 h22].
    init(rowMajor h: [Double]) {
        m = simd_double3x3(rows: [
            SIMD3<Double>(h[0], h[1], h[2]),
            SIMD3<Double>(h[3], h[4], h[5]),
            SIMD3<Double>(h[6], h[7], h[8]),
        ])
    }

    var rowMajor: [Double] {
        let t = m.transpose
        return [t.columns.0.x, t.columns.0.y, t.columns.0.z,
                t.columns.1.x, t.columns.1.y, t.columns.1.z,
                t.columns.2.x, t.columns.2.y, t.columns.2.z]
    }

    func apply(_ p: SIMD2<Double>) -> SIMD2<Double> {
        let q = m * SIMD3<Double>(p.x, p.y, 1)
        let w = abs(q.z) < 1e-12 ? 1e-12 : q.z
        return SIMD2<Double>(q.x / w, q.y / w)
    }

    /// self depois de other (aplica other primeiro).
    func after(_ other: Homography) -> Homography { Homography(m: m * other.m) }

    var inverse: Homography { Homography(m: m.inverse) }

    /// Normaliza para h22 = 1 (quando possível).
    var normalized: Homography {
        let s = m.columns.2.z
        if abs(s) < 1e-12 { return self }
        return Homography(m: m * (1 / s))
    }
}

enum HomographyEstimator {
    /// Mínimos quadrados (DLT normalizado, h22 = 1). Precisa de >= 4 pares não degenerados.
    static func fit(_ src: [SIMD2<Double>], _ dst: [SIMD2<Double>]) -> Homography? {
        let n = min(src.count, dst.count)
        guard n >= 4 else { return nil }
        let (ts, ns) = normalization(Array(src.prefix(n)))
        let (td, nd) = normalization(Array(dst.prefix(n)))
        var ata = [Double](repeating: 0, count: 64)
        var atb = [Double](repeating: 0, count: 8)
        var r1 = [Double](repeating: 0, count: 8)
        var r2 = [Double](repeating: 0, count: 8)
        for i in 0..<n {
            let x = ns[i].x, y = ns[i].y, u = nd[i].x, v = nd[i].y
            r1[0] = x; r1[1] = y; r1[2] = 1; r1[3] = 0; r1[4] = 0; r1[5] = 0; r1[6] = -u * x; r1[7] = -u * y
            r2[0] = 0; r2[1] = 0; r2[2] = 0; r2[3] = x; r2[4] = y; r2[5] = 1; r2[6] = -v * x; r2[7] = -v * y
            for a in 0..<8 {
                atb[a] += r1[a] * u + r2[a] * v
                for b in 0..<8 {
                    ata[a * 8 + b] += r1[a] * r1[b] + r2[a] * r2[b]
                }
            }
        }
        guard let h = solve(ata, atb, n: 8) else { return nil }
        let hn = Homography(rowMajor: h + [1])
        let full = Homography(m: td.inverse * hn.m * ts)
        let out = full.normalized
        for v in out.rowMajor where !v.isFinite { return nil }
        return out
    }

    /// RANSAC determinístico (semente fixa) + reajuste nos inliers.
    static func ransac(_ src: [SIMD2<Double>], _ dst: [SIMD2<Double>], threshold: Double = 1.5,
                       iterations: Int = 300, seed: UInt64 = 0x5EED) -> (Homography, [Bool])? {
        let n = min(src.count, dst.count)
        guard n >= 4 else { return nil }
        var rng = seed
        func next() -> Int {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            return Int((rng >> 33) % UInt64(n))
        }
        let t2 = threshold * threshold
        var best: Homography?
        var bestCount = -1
        var bestErr = Double.infinity
        let iters = n == 4 ? 1 : iterations
        for _ in 0..<iters {
            var ids: [Int] = []
            var guardCount = 0
            while ids.count < 4 && guardCount < 60 {
                let k = n == 4 ? ids.count : next()
                if !ids.contains(k) { ids.append(k) }
                guardCount += 1
            }
            if ids.count < 4 { continue }
            guard let h = fit(ids.map { src[$0] }, ids.map { dst[$0] }) else { continue }
            var count = 0
            var err = 0.0
            for i in 0..<n {
                let e = simd_length_squared(h.apply(src[i]) - dst[i])
                if e < t2 { count += 1; err += e }
            }
            if count > bestCount || (count == bestCount && err < bestErr) {
                best = h; bestCount = count; bestErr = err
            }
        }
        guard var h = best, bestCount >= 4 else { return nil }
        var inliers = [Bool](repeating: false, count: n)
        for _ in 0..<2 {
            for i in 0..<n { inliers[i] = simd_length_squared(h.apply(src[i]) - dst[i]) < t2 }
            let s = (0..<n).filter { inliers[$0] }
            guard s.count >= 4, let refit = fit(s.map { src[$0] }, s.map { dst[$0] }) else { break }
            h = refit
        }
        for i in 0..<n { inliers[i] = simd_length_squared(h.apply(src[i]) - dst[i]) < t2 }
        return (h, inliers)
    }

    /// Normalização de Hartley: centróide na origem, distância média √2.
    private static func normalization(_ p: [SIMD2<Double>]) -> (simd_double3x3, [SIMD2<Double>]) {
        var c = SIMD2<Double>(0, 0)
        for q in p { c += q }
        c /= Double(max(p.count, 1))
        var md = 0.0
        for q in p { md += simd_length(q - c) }
        md /= Double(max(p.count, 1))
        let s = md > 1e-12 ? sqrt(2.0) / md : 1
        let t = simd_double3x3(rows: [
            SIMD3<Double>(s, 0, -s * c.x),
            SIMD3<Double>(0, s, -s * c.y),
            SIMD3<Double>(0, 0, 1),
        ])
        return (t, p.map { ($0 - c) * s })
    }

    /// Eliminação de Gauss com pivotamento parcial. a é n×n em ordem de linhas.
    static func solve(_ aIn: [Double], _ bIn: [Double], n: Int) -> [Double]? {
        var a = aIn
        var b = bIn
        for col in 0..<n {
            var piv = col
            var best = abs(a[col * n + col])
            for r in (col + 1)..<n {
                let v = abs(a[r * n + col])
                if v > best { best = v; piv = r }
            }
            if best < 1e-14 { return nil }
            if piv != col {
                for k in 0..<n { a.swapAt(col * n + k, piv * n + k) }
                b.swapAt(col, piv)
            }
            let d = a[col * n + col]
            for r in 0..<n where r != col {
                let f = a[r * n + col] / d
                if f == 0 { continue }
                for k in col..<n { a[r * n + k] -= f * a[col * n + k] }
                b[r] -= f * b[col]
            }
        }
        return (0..<n).map { b[$0] / a[$0 * n + $0] }
    }
}
