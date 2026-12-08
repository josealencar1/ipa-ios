import Foundation
import simd

/// Resultado 2D de um glifo: tampa triangulada + contornos limpos para as laterais.
struct GlyphGeometry {
    /// 3 vértices por triângulo, sempre anti-horário.
    var triangles: [SIMD2<Float>]
    /// Contornos sem sobreposição: externos anti-horário, furos horário (interior à esquerda).
    var contours: [[SIMD2<Float>]]

    static let empty = GlyphGeometry(triangles: [], contours: [])
}

/// Envolve a libtess2. Usa a regra NONZERO, a mesma que as fontes TrueType/OpenType usam:
/// contornos sobrepostos e contraformas (A, B, O, 8, @...) saem certos.
enum Tessellator {
    static func signedArea(_ c: [SIMD2<Float>]) -> Float {
        guard c.count >= 3 else { return 0 }
        var a: Float = 0
        for i in 0..<c.count {
            let p = c[i]
            let q = c[(i + 1) % c.count]
            a += p.x * q.y - q.x * p.y
        }
        return a * 0.5
    }

    private static func addContours(_ tess: OpaquePointer, _ contours: [[SIMD2<Float>]]) {
        let stride = Int32(MemoryLayout<SIMD2<Float>>.stride)
        for c in contours where c.count >= 3 {
            c.withUnsafeBufferPointer { buf in
                if let base = buf.baseAddress {
                    tessAddContour(tess, 2, UnsafeRawPointer(base), stride, Int32(buf.count))
                }
            }
        }
    }

    static func tessellate(_ contours: [[SIMD2<Float>]]) -> GlyphGeometry {
        let valid = contours.filter { $0.count >= 3 }
        if valid.isEmpty { return .empty }
        var normal: [TESSreal] = [0, 0, 1]
        let nonzero = Int32(TESS_WINDING_NONZERO.rawValue)

        // 1) Tampa: triângulos
        var triangles: [SIMD2<Float>] = []
        if let tess = tessNewTess(nil) {
            addContours(tess, valid)
            if tessTesselate(tess, nonzero, Int32(TESS_POLYGONS.rawValue), 3, 2, &normal) == 1,
               let verts = tessGetVertices(tess),
               let elems = tessGetElements(tess) {
                let count = Int(tessGetElementCount(tess))
                triangles.reserveCapacity(count * 3)
                for i in 0..<count {
                    let ia = Int(elems[i * 3])
                    let ib = Int(elems[i * 3 + 1])
                    let ic = Int(elems[i * 3 + 2])
                    if ia < 0 || ib < 0 || ic < 0 { continue }
                    let a = SIMD2<Float>(verts[ia * 2], verts[ia * 2 + 1])
                    let b = SIMD2<Float>(verts[ib * 2], verts[ib * 2 + 1])
                    let c = SIMD2<Float>(verts[ic * 2], verts[ic * 2 + 1])
                    let cross = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
                    if abs(cross) < 1e-10 { continue }
                    if cross > 0 {
                        triangles.append(a); triangles.append(b); triangles.append(c)
                    } else {
                        triangles.append(a); triangles.append(c); triangles.append(b)
                    }
                }
            }
            tessDeleteTess(tess)
        }

        // 2) Contornos limpos (sem sobreposição) para as paredes laterais
        var outlines: [[SIMD2<Float>]] = []
        if let tess = tessNewTess(nil) {
            addContours(tess, valid)
            if tessTesselate(tess, nonzero, Int32(TESS_BOUNDARY_CONTOURS.rawValue), 3, 2, &normal) == 1,
               let verts = tessGetVertices(tess),
               let elems = tessGetElements(tess) {
                let count = Int(tessGetElementCount(tess))
                for i in 0..<count {
                    let base = Int(elems[i * 2])
                    let n = Int(elems[i * 2 + 1])
                    if base < 0 || n < 3 { continue }
                    var c: [SIMD2<Float>] = []
                    c.reserveCapacity(n)
                    for j in 0..<n {
                        let k = base + j
                        c.append(SIMD2<Float>(verts[k * 2], verts[k * 2 + 1]))
                    }
                    outlines.append(c)
                }
            }
            tessDeleteTess(tess)
        }

        // A área total tem que ser positiva (externos anti-horário). Se veio invertido, inverte tudo.
        let total = outlines.reduce(Float(0)) { $0 + signedArea($1) }
        if total < 0 {
            outlines = outlines.map { Array($0.reversed()) }
        }
        return GlyphGeometry(triangles: triangles, contours: outlines)
    }
}
