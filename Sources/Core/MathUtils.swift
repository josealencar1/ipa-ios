import Foundation
import simd

extension float4x4 {
    static func translation(_ t: SIMD3<Float>) -> float4x4 {
        var m = matrix_identity_float4x4
        m.columns.3 = SIMD4<Float>(t.x, t.y, t.z, 1)
        return m
    }

    static func scaling(_ s: SIMD3<Float>) -> float4x4 {
        float4x4(diagonal: SIMD4<Float>(s.x, s.y, s.z, 1))
    }

    /// Rotação em graus, aplicada na ordem X, depois Y, depois Z.
    static func rotationDegrees(_ d: SIMD3<Float>) -> float4x4 {
        let r = d * (Float.pi / 180)
        let qx = simd_quatf(angle: r.x, axis: SIMD3<Float>(1, 0, 0))
        let qy = simd_quatf(angle: r.y, axis: SIMD3<Float>(0, 1, 0))
        let qz = simd_quatf(angle: r.z, axis: SIMD3<Float>(0, 0, 1))
        return float4x4(qz * qy * qx)
    }

    /// Perspectiva destra (câmera olha para -Z), profundidade de 0 a 1 (Metal).
    static func perspective(fovY: Float, aspect: Float, near: Float, far: Float) -> float4x4 {
        let y = 1 / tan(fovY * 0.5)
        let x = y / aspect
        let z = far / (near - far)
        return float4x4(columns: (
            SIMD4<Float>(x, 0, 0, 0),
            SIMD4<Float>(0, y, 0, 0),
            SIMD4<Float>(0, 0, z, -1),
            SIMD4<Float>(0, 0, z * near, 0)
        ))
    }
}
