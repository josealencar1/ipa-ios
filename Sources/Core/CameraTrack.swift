import Foundation
import simd

/// Uma amostra da câmera rastreada (convenção do renderer: x direita, y cima, olha para -Z).
/// Transforma pontos do mundo (= câmera no quadro de referência) para a câmera neste instante.
struct CameraTrackSample: Codable, Equatable {
    var time: Double
    /// Quaternion (x, y, z, w).
    var rotation: SIMD4<Float>
    /// Translação para plano a distância 1 (multiplicar por distance × distanceFactor).
    var translationUnit: SIMD3<Float>
    var inliers: Int
}

/// Homografia bruta guardada para recalcular sem rastrear de novo (ex.: trocar a lente).
struct TrackHomography: Codable, Equatable {
    var time: Double
    var h: [Float]
}

/// Câmera rastreada a partir de uma superfície plana.
struct CameraTrack: Codable, Equatable {
    /// true = rastreado pelo quadro inteiro (texto flutuando livre na cena, sem superfície escolhida).
    var freeMode: Bool?
    var isFree: Bool { freeMode ?? false }
    var enabled = true
    var referenceTime: Double
    /// Cantos da superfície no quadro de referência, normalizados (0...1, y para baixo).
    var quad: [SIMD2<Float>]
    /// Normal do plano no mundo (aponta da câmera para o plano).
    var normal: SIMD3<Float>
    /// Distância até a superfície (no raio do centro da região), em metros de cena.
    var distance: Float = 3
    var distanceFactor: Float
    var focalLength35mm: Float
    var trackWidth: Int
    var trackHeight: Int
    var samples: [CameraTrackSample]
    var homographies: [TrackHomography]

    /// d do plano n·X = d.
    var planeOffset: Float { distance * distanceFactor }

    var aspect: Float { Float(trackWidth) / Float(max(trackHeight, 1)) }

    var trackedFraction: Double {
        guard !homographies.isEmpty else { return 0 }
        return Double(samples.count) / Double(homographies.count)
    }

    /// Matriz de visão no tempo t (interpola entre amostras; fora do intervalo, segura a ponta).
    func viewMatrix(at t: Double) -> float4x4 {
        guard enabled, let first = samples.first else { return matrix_identity_float4x4 }
        let d = planeOffset
        func mat(_ q: simd_quatf, _ tu: SIMD3<Float>) -> float4x4 {
            var m = float4x4(q)
            m.columns.3 = SIMD4<Float>(tu * d, 1)
            return m
        }
        if samples.count == 1 || t <= first.time {
            return mat(simd_quatf(vector: first.rotation), first.translationUnit)
        }
        let last = samples[samples.count - 1]
        if t >= last.time { return mat(simd_quatf(vector: last.rotation), last.translationUnit) }
        var lo = 0, hi = samples.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if samples[mid].time <= t { lo = mid } else { hi = mid }
        }
        let a = samples[lo], b = samples[hi]
        let u = Float((t - a.time) / max(b.time - a.time, 1e-9))
        let q = simd_slerp(simd_quatf(vector: a.rotation), simd_quatf(vector: b.rotation), u)
        let tu = a.translationUnit + (b.translationUnit - a.translationUnit) * u
        return mat(q, tu)
    }

    private var fovY: Float { CameraSettings(focalLength35mm: focalLength35mm).fovY(aspect: aspect) }

    /// Ponto do plano no centro da região (mundo).
    var surfaceCenter: SIMD3<Float> {
        let c = quad.reduce(SIMD2<Float>(0, 0), +) / Float(max(quad.count, 1))
        return pointOnPlane(normalized: c)
    }

    /// Interseção do raio do ponto normalizado (no quadro de referência) com o plano.
    func pointOnPlane(normalized p: SIMD2<Float>) -> SIMD3<Float> {
        let ty = tan(fovY / 2), tx = ty * aspect
        let dir = SIMD3<Float>((2 * p.x - 1) * tx, (1 - 2 * p.y) * ty, -1)
        let denom = simd_dot(normal, dir)
        if abs(denom) < 1e-6 { return dir * distance }
        return dir * (planeOffset / denom)
    }

    /// Rotação (graus, ordem X→Y→Z do app) que deita o texto na superfície, de frente para a câmera.
    var surfaceRotationDegrees: SIMD3<Float> {
        let z = simd_normalize(-normal)
        var upHint = SIMD3<Float>(0, 1, 0)
        if abs(simd_dot(upHint, z)) > 0.9 { upHint = SIMD3<Float>(0, 0, -1) }
        let x = simd_normalize(simd_cross(upHint, z))
        let y = simd_cross(z, x)
        return CameraTrack.eulerDegreesXYZ(float3x3(columns: (x, y, z)))
    }

    /// Ângulos para M = Rz · Ry · Rx (mesma ordem de float4x4.rotationDegrees).
    static func eulerDegreesXYZ(_ m: float3x3) -> SIMD3<Float> {
        let r20 = m.columns.0.z, r21 = m.columns.1.z, r22 = m.columns.2.z
        let r10 = m.columns.0.y, r00 = m.columns.0.x
        let r01 = m.columns.1.x, r11 = m.columns.1.y
        let beta = asin(min(max(-r20, -1), 1))
        var alpha: Float
        var gamma: Float
        if abs(cos(beta)) > 1e-4 {
            alpha = atan2(r21, r22)
            gamma = atan2(r10, r00)
        } else {
            alpha = 0
            gamma = atan2(-r01, r11)
        }
        return SIMD3<Float>(alpha, beta, gamma) * (180 / Float.pi)
    }

    /// Projeta os cantos da superfície no tempo t (normalizados), para conferir o rastreamento.
    func projectedQuad(at t: Double) -> [SIMD2<Float>]? {
        let ty = tan(fovY / 2), tx = ty * aspect
        let v = viewMatrix(at: t)
        var out: [SIMD2<Float>] = []
        for q in quad {
            let w = pointOnPlane(normalized: q)
            let c = v * SIMD4<Float>(w, 1)
            if c.z > -1e-4 { return nil }
            let x = c.x / -c.z / tx, y = c.y / -c.z / ty
            out.append(SIMD2<Float>((x + 1) / 2, (1 - y) / 2))
        }
        return out
    }
}

extension CameraTrack {
    /// Monta a trilha a partir do rastreamento e da solução do plano (converte CV → renderer).
    static func build(result: PlaneTrackResult, solution: PlaneSolution, times: [Double],
                      quad: [SIMD2<Float>], focal: Float, width: Int, height: Int,
                      distance: Float) -> CameraTrack {
        let C = simd_double3x3(diagonal: SIMD3<Double>(1, -1, -1))
        var samples: [CameraTrackSample] = []
        var hs: [TrackHomography] = []
        for i in 0..<min(times.count, result.homographies.count) {
            if let h = result.homographies[i] {
                hs.append(TrackHomography(time: times[i], h: h.rowMajor.map { Float($0) }))
            }
            guard i < solution.poses.count, let p = solution.poses[i] else { continue }
            let R = C * p.R * C
            let t = C * p.t
            let rf = float3x3(columns: (
                SIMD3<Float>(Float(R.columns.0.x), Float(R.columns.0.y), Float(R.columns.0.z)),
                SIMD3<Float>(Float(R.columns.1.x), Float(R.columns.1.y), Float(R.columns.1.z)),
                SIMD3<Float>(Float(R.columns.2.x), Float(R.columns.2.y), Float(R.columns.2.z))))
            let q = simd_quatf(rf)
            samples.append(CameraTrackSample(time: times[i], rotation: q.vector,
                                             translationUnit: SIMD3<Float>(Float(t.x), Float(t.y), Float(t.z)),
                                             inliers: result.inliers[i]))
        }
        let n = C * solution.normal
        let refIdx = min(max(result.referenceIndex, 0), max(times.count - 1, 0))
        return CameraTrack(referenceTime: times.isEmpty ? 0 : times[refIdx],
                           quad: quad,
                           normal: SIMD3<Float>(Float(n.x), Float(n.y), Float(n.z)),
                           distance: distance,
                           distanceFactor: Float(solution.distanceFactor),
                           focalLength35mm: focal,
                           trackWidth: width, trackHeight: height,
                           samples: samples, homographies: hs)
    }

    /// Homografias guardadas → formato do solver (na ordem dos tempos dados).
    func storedHomographies(times: [Double]) -> [Homography?] {
        var map: [Int: Homography] = [:]
        for th in homographies where th.h.count == 9 {
            let key = Int((th.time * 1000).rounded())
            map[key] = Homography(rowMajor: th.h.map { Double($0) })
        }
        return times.map { map[Int(($0 * 1000).rounded())] }
    }
}
