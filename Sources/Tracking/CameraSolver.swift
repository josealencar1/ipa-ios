import Foundation
import simd

/// Lente pinhole (pixels quadrados, centro óptico no meio). Convenção de visão computacional:
/// x para a direita, y para baixo, z para a frente.
struct Intrinsics {
    var f: Double
    var cx: Double
    var cy: Double

    init(f: Double, cx: Double, cy: Double) {
        self.f = f; self.cx = cx; self.cy = cy
    }

    init(width: Int, height: Int, fovY: Double) {
        f = Double(height) / 2 / tan(fovY / 2)
        cx = Double(width) / 2
        cy = Double(height) / 2
    }

    var K: simd_double3x3 {
        simd_double3x3(rows: [SIMD3<Double>(f, 0, cx), SIMD3<Double>(0, f, cy), SIMD3<Double>(0, 0, 1)])
    }

    var Kinv: simd_double3x3 { K.inverse }

    func ray(_ p: SIMD2<Double>) -> SIMD3<Double> {
        SIMD3<Double>((p.x - cx) / f, (p.y - cy) / f, 1)
    }

    func project(_ X: SIMD3<Double>) -> SIMD2<Double> {
        SIMD2<Double>(f * X.x / X.z + cx, f * X.y / X.z + cy)
    }
}

/// Pose da câmera i em relação à câmera de referência: X_i = R X_ref + t (t para plano a distância 1).
struct PlanePose {
    var R: simd_double3x3
    var t: SIMD3<Double>
}

struct PlaneSolution {
    /// Normal do plano na câmera de referência (aponta da câmera para o plano), convenção CV.
    var normal: SIMD3<Double>
    var poses: [PlanePose?]
    var residual: Double
    /// d = distância_escolhida × distanceFactor (distância medida no raio do centro da região).
    var distanceFactor: Double
}

/// Resolve a câmera a partir das homografias de um plano (lente conhecida):
/// para cada normal candidata n, A = K⁻¹HK deve ser R + t nᵀ; escolhe a n em que todos os quadros
/// ficam mais próximos de uma rotação no plano. Com pouco deslocamento da câmera, um leve
/// "prior" de retângulo na região escolhida desempata.
enum CameraSolver {
    static func solve(homographies: [Homography?], intrinsics k: Intrinsics,
                      quad: [SIMD2<Double>]) -> PlaneSolution? {
        let K = k.K
        let Kinv = k.Kinv
        var calibrated: [simd_double3x3?] = homographies.map { h in h.map { Kinv * $0.m * K } }
        let valid = calibrated.compactMap { $0 }
        guard !valid.isEmpty, quad.count == 4 else { return nil }
        let step = max(1, valid.count / 200)
        let sample = stride(from: 0, to: valid.count, by: step).map { valid[$0] }
        let rays = quad.map { k.ray($0) }

        func normal(_ a: Double, _ b: Double) -> SIMD3<Double> {
            SIMD3<Double>(sin(a) * cos(b), sin(a) * sin(b), cos(a))
        }

        func score(_ n: SIMD3<Double>) -> Double {
            for r in rays where simd_dot(n, simd_normalize(r)) < 0.03 { return .infinity }
            let (v1, v2) = basis(n)
            var total = 0.0
            for A in sample {
                let a1 = A * v1, a2 = A * v2
                let l1 = simd_length(a1), l2 = simd_length(a2)
                let s = (l1 + l2) / 2
                if s < 1e-9 { return .infinity }
                let e1 = (l1 - l2) / s
                let e2 = simd_dot(a1, a2) / (s * s)
                total += e1 * e1 + e2 * e2
            }
            return total / Double(sample.count) + 2e-5 * rectanglePenalty(n, rays)
        }

        var best = (a: 0.0, b: 0.0, s: Double.infinity)
        let deg = Double.pi / 180
        var a = 0.0
        while a <= 86 {
            var b = 0.0
            let bStep = a == 0 ? 360.0 : 5.0
            while b < 360 {
                let s = score(normal(a * deg, b * deg))
                if s < best.s { best = (a * deg, b * deg, s) }
                b += bStep
            }
            a += 2
        }
        guard best.s.isFinite else { return nil }
        // Refino local (busca de padrão)
        var stepA = 2.0 * deg, stepB = 5.0 * deg
        for _ in 0..<40 {
            var improved = false
            for (da, db) in [(stepA, 0.0), (-stepA, 0.0), (0.0, stepB), (0.0, -stepB)] {
                let na = min(max(best.a + da, 0), 88 * deg)
                let nb = best.b + db
                let s = score(normal(na, nb))
                if s < best.s { best = (na, nb, s); improved = true }
            }
            if !improved {
                stepA /= 2; stepB /= 2
                if stepA < 0.02 * deg { break }
            }
        }
        let n = normal(best.a, best.b)
        let poses = calibrated.indices.map { i -> PlanePose? in
            guard let A = calibrated[i] else { return nil }
            return pose(A, n)
        }
        calibrated.removeAll()
        let center = quad.reduce(SIMD2<Double>(0, 0), +) / 4
        let rc = k.ray(center)
        let factor = simd_dot(n, rc) / simd_length(rc)
        return PlaneSolution(normal: n, poses: poses, residual: best.s, distanceFactor: factor)
    }

    /// Base ortonormal do plano com v1 × v2 = n.
    static func basis(_ n: SIMD3<Double>) -> (SIMD3<Double>, SIMD3<Double>) {
        let a = abs(n.x) < 0.9 ? SIMD3<Double>(1, 0, 0) : SIMD3<Double>(0, 1, 0)
        let v1 = simd_normalize(simd_cross(n, a))
        let v2 = simd_cross(n, v1)
        return (v1, v2)
    }

    static func pose(_ A: simd_double3x3, _ n: SIMD3<Double>) -> PlanePose? {
        let (v1, v2) = basis(n)
        let a1 = A * v1, a2 = A * v2
        let s = (simd_length(a1) + simd_length(a2)) / 2
        guard s > 1e-9 else { return nil }
        let sign: Double = (simd_dot(a1, v1) + simd_dot(a2, v2)) >= 0 ? 1 : -1
        let r1 = a1 * (sign / s), r2 = a2 * (sign / s)
        let r3 = simd_normalize(simd_cross(r1, r2))
        // M ≈ R = [r1 r2 r3] [v1 v2 n]ᵀ
        let M = simd_double3x3(columns: (r1, r2, r3)) * simd_double3x3(columns: (v1, v2, n)).transpose
        guard let R = orthonormalize(M) else { return nil }
        let t = A * n * (sign / s) - R * n
        return PlanePose(R: R, t: t)
    }

    /// Decomposição polar iterativa (rotação mais próxima).
    static func orthonormalize(_ m: simd_double3x3) -> simd_double3x3? {
        var x = m
        for _ in 0..<12 {
            let d = x.determinant
            if abs(d) < 1e-12 { return nil }
            x = (x + x.inverse.transpose) * 0.5
        }
        return x.determinant > 0 ? x : nil
    }

    /// 0 quando a região, projetada no plano, é um retângulo.
    static func rectanglePenalty(_ n: SIMD3<Double>, _ rays: [SIMD3<Double>]) -> Double {
        let X = rays.map { $0 / simd_dot(n, $0) }
        var p = 0.0
        for i in 0..<4 {
            let a = simd_normalize(X[(i + 1) % 4] - X[i])
            let b = simd_normalize(X[(i + 3) % 4] - X[i])
            let c = simd_dot(a, b)
            p += c * c
        }
        return p
    }
}
