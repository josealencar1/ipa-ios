import Foundation
import simd

/// Quadros em tons de cinza já na orientação de exibição, em resolução de rastreamento.
struct GrayVideo {
    var width: Int
    var height: Int
    var times: [Double]
    var frames: [[UInt8]]

    var count: Int { frames.count }

    func image(_ i: Int) -> GrayImage { GrayImage(bytes: frames[i], width: width, height: height) }

    func nearestIndex(to t: Double) -> Int {
        guard !times.isEmpty else { return 0 }
        var lo = 0, hi = times.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if times[mid] <= t { lo = mid } else { hi = mid }
        }
        return abs(times[lo] - t) <= abs(times[hi] - t) ? lo : hi
    }
}

struct PlaneTrackResult {
    /// Homografia do quadro de referência para cada quadro (nil = perdido).
    var homographies: [Homography?]
    var inliers: [Int]
    var referenceIndex: Int

    var trackedFraction: Double {
        guard !homographies.isEmpty else { return 0 }
        return Double(homographies.filter { $0 != nil }.count) / Double(homographies.count)
    }
}

/// Rastreamento planar (estilo Mocha): pontos KLT dentro de uma região, homografia RANSAC
/// quadro a quadro, encadeada a partir do quadro de referência (para frente e para trás).
enum PlaneTracker {
    static let targetFeatures = 160

    static func track(video: GrayVideo, referenceIndex: Int, quad: [SIMD2<Float>],
                      exclude: ((Int, Float, Float) -> Bool)? = nil,
                      progress: ((Double) -> Void)? = nil,
                      isCancelled: (() -> Bool)? = nil) -> PlaneTrackResult {
        let n = video.count
        var hs = [Homography?](repeating: nil, count: n)
        var inl = [Int](repeating: 0, count: n)
        guard n > 0, referenceIndex >= 0, referenceIndex < n else {
            return PlaneTrackResult(homographies: hs, inliers: inl, referenceIndex: referenceIndex)
        }
        hs[referenceIndex] = .identity
        let refImg = video.image(referenceIndex)
        let refPyr = ImagePyramid(refImg)
        let refExclude: ((Float, Float) -> Bool)? = exclude.map { ex in { x, y in ex(referenceIndex, x, y) } }
        let refPts = KLT.detect(refImg, region: quad, existing: [], maxCount: targetFeatures, exclude: refExclude)
        inl[referenceIndex] = refPts.count
        var done = 1
        for direction in [1, -1] {
            var pts = refPts
            var hCur = Homography.identity     // referência -> último quadro bom
            var hVel = Homography.identity     // movimento de um quadro (previsão)
            var prevPyr = refPyr
            // Âncora (quadro-chave): refinar contra ela corrige a deriva do encadeamento quadro a quadro.
            var anchorPyr = refPyr
            var anchorPts = refPts
            var anchorH = Homography.identity
            var misses = 0
            var i = referenceIndex + direction
            while i >= 0 && i < n {
                if isCancelled?() == true { break }
                let img = video.image(i)
                let pyr = ImagePyramid(img)
                let ex: ((Float, Float) -> Bool)? = exclude.map { e in { x, y in e(i, x, y) } }

                // 1) quadro a quadro, com previsão pela velocidade (vezes os quadros perdidos)
                var hPred = hVel
                for _ in 0..<misses { hPred = hVel.after(hPred) }
                let step = trackStep(from: prevPyr, to: pyr, points: pts, predict: hPred, exclude: ex)
                guard let (hStep, kept) = step else {
                    // Quadro ruim (borrado, alguém passou na frente): pula e tenta o próximo.
                    misses += 1
                    if misses > 8 { break }
                    i += direction
                    continue
                }
                hCur = hStep.after(hCur).normalized

                // 2) refino direto contra a âncora
                var anchorStale = true
                let toCur = hCur.after(anchorH.inverse)
                if let (hA, anchorKept) = trackStep(from: anchorPyr, to: pyr, points: anchorPts, predict: toCur,
                                                    exclude: ex, minCount: 12),
                   anchorKept.count * 2 >= anchorPts.count {
                    hCur = hA.after(anchorH).normalized
                    anchorStale = false
                }

                hVel = hStep
                hs[i] = hCur
                inl[i] = kept.count
                pts = kept
                misses = 0
                if pts.count < targetFeatures * 6 / 10 {
                    let region = quad.map { q -> SIMD2<Float> in
                        let r = hCur.apply(SIMD2<Double>(Double(q.x), Double(q.y)))
                        return SIMD2<Float>(Float(r.x), Float(r.y))
                    }
                    pts += KLT.detect(img, region: region, existing: pts,
                                      maxCount: targetFeatures - pts.count, exclude: ex)
                }
                if anchorStale {
                    anchorPyr = pyr
                    anchorPts = pts
                    anchorH = hCur
                }
                prevPyr = pyr
                done += 1
                progress?(Double(done) / Double(n))
                i += direction
            }
        }
        return PlaneTrackResult(homographies: hs, inliers: inl, referenceIndex: referenceIndex)
    }

    /// Segue `points` de um quadro a outro (KLT com previsão `predict`) e ajusta uma homografia RANSAC.
    /// Retorna a homografia e os pontos que sobraram (no quadro de destino).
    static func trackStep(from a: ImagePyramid, to b: ImagePyramid, points: [SIMD2<Float>], predict: Homography,
                          exclude: ((Float, Float) -> Bool)?, minCount: Int = 8) -> (Homography, [SIMD2<Float>])? {
        guard points.count >= minCount else { return nil }
        let guesses: [SIMD2<Float>] = points.map { p in
            let q = predict.apply(SIMD2<Double>(Double(p.x), Double(p.y)))
            return SIMD2<Float>(Float(q.x), Float(q.y)) - p
        }
        let tracked = KLT.trackChecked(prev: a, next: b, points: points, guesses: guesses)
        var src: [SIMD2<Double>] = []
        var dst: [SIMD2<Double>] = []
        var dstF: [SIMD2<Float>] = []
        for (k, t) in tracked.enumerated() {
            guard let t = t else { continue }
            if exclude?(t.x, t.y) == true { continue }
            src.append(SIMD2<Double>(Double(points[k].x), Double(points[k].y)))
            dst.append(SIMD2<Double>(Double(t.x), Double(t.y)))
            dstF.append(t)
        }
        guard src.count >= minCount, let fit = HomographyEstimator.ransac(src, dst, threshold: 1.5) else { return nil }
        let kept = (0..<dstF.count).filter { fit.1[$0] }.map { dstF[$0] }
        guard kept.count >= minCount else { return nil }
        return (fit.0, kept)
    }
}
