import XCTest
import simd
import CoreVideo
@testable import Editor3D

/// Rastreamento com verdade conhecida: um plano texturizado renderizado com uma câmera que
/// gira e anda; o rastreador + solver precisam recuperar a normal e a pose de cada quadro.
final class TrackingTests: XCTestCase {

    // MARK: Homografia

    func testHomographyFitAndRansac() {
        let truth = Homography(rowMajor: [1.02, 0.03, 5, -0.02, 0.98, -3, 0.0004, -0.0002, 1])
        var rng: UInt64 = 42
        func rnd() -> Double {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            return Double(rng >> 11) / Double(UInt64(1) << 53)
        }
        var src: [SIMD2<Double>] = []
        var dst: [SIMD2<Double>] = []
        for i in 0..<100 {
            let p = SIMD2<Double>(rnd() * 320, rnd() * 240)
            src.append(p)
            var q = truth.apply(p)
            if i % 3 == 0 { q += SIMD2<Double>(rnd() * 60 - 30, rnd() * 60 - 30) }
            dst.append(q)
        }
        let clean = (0..<100).filter { $0 % 3 != 0 }
        XCTAssertNotNil(HomographyEstimator.fit(clean.map { src[$0] }, clean.map { dst[$0] }))
        guard let rr = HomographyEstimator.ransac(src, dst, threshold: 1.0) else { return XCTFail("RANSAC falhou") }
        let h = rr.0
        for p in [SIMD2<Double>(0, 0), SIMD2<Double>(320, 240), SIMD2<Double>(160, 60)] {
            XCTAssertLessThan(simd_length(h.apply(p) - truth.apply(p)), 0.05)
        }
        XCTAssertGreaterThanOrEqual(rr.1.filter { $0 }.count, 60)
    }

    // MARK: Plano sintético

    struct Scene {
        let k: Intrinsics
        let n: SIMD3<Double>
        let d: Double
        let e1: SIMD3<Double>
        let e2: SIMD3<Double>

        init(width: Int, height: Int) {
            k = Intrinsics(width: width, height: height, fovY: 50 * Double.pi / 180)
            n = simd_normalize(SIMD3<Double>(0.1, 0.55, 0.83))
            d = 3
            let b = CameraSolver.basis(n)
            e1 = b.0
            e2 = b.1
        }

        func pose(_ i: Int) -> PlanePose {
            let f = Double(i)
            let ry = simd_quatd(angle: 0.35 * f * Double.pi / 180, axis: SIMD3<Double>(0, 1, 0))
            let rx = simd_quatd(angle: -0.15 * f * Double.pi / 180, axis: SIMD3<Double>(1, 0, 0))
            let R = simd_double3x3(rx * ry)
            let t = SIMD3<Double>(-0.025 * f, 0.004 * f, -0.012 * f)
            return PlanePose(R: R, t: t)
        }

        static func hash(_ x: Int, _ y: Int) -> Double {
            var h = UInt64(bitPattern: Int64((x &* 73856093) ^ (y &* 19349663)))
            h = (h ^ (h >> 13)) &* 0x9E3779B97F4A7C15
            h ^= h >> 29
            return Double(h % 10000) / 10000
        }

        static func noise(_ u: Double, _ v: Double, cell: Double) -> Double {
            let x = u / cell, y = v / cell
            let x0 = Int(floor(x)), y0 = Int(floor(y))
            let fx = x - floor(x), fy = y - floor(y)
            let sx = fx * fx * (3 - 2 * fx), sy = fy * fy * (3 - 2 * fy)
            let a = hash(x0, y0), b = hash(x0 + 1, y0), c = hash(x0, y0 + 1), dd = hash(x0 + 1, y0 + 1)
            return (a + (b - a) * sx) * (1 - sy) + (c + (dd - c) * sx) * sy
        }

        func render(_ i: Int, width: Int, height: Int) -> [UInt8] {
            let p = pose(i)
            let Rt = p.R.transpose
            let nt = simd_dot(n, Rt * p.t)
            var out = [UInt8](repeating: 128, count: width * height)
            for y in 0..<height {
                for x in 0..<width {
                    let r = k.ray(SIMD2<Double>(Double(x) + 0.5, Double(y) + 0.5))
                    let rr = Rt * r
                    let den = simd_dot(n, rr)
                    if den <= 1e-6 { continue }
                    let lambda = (d + nt) / den
                    if lambda <= 0 { continue }
                    let X = Rt * (r * lambda - p.t)
                    let u = simd_dot(X, e1), v = simd_dot(X, e2)
                    let val = 0.6 * Scene.noise(u, v, cell: 0.05) + 0.4 * Scene.noise(u + 7, v - 3, cell: 0.13)
                    out[y * width + x] = UInt8(min(max(val * 255, 0), 255))
                }
            }
            return out
        }
    }

    func testPlanarTrackRecoversCamera() {
        let W = 320, H = 240, frames = 30
        let scene = Scene(width: W, height: H)
        var video = GrayVideo(width: W, height: H, times: [], frames: [])
        for i in 0..<frames {
            video.times.append(Double(i) / 30)
            video.frames.append(scene.render(i, width: W, height: H))
        }
        let quad: [SIMD2<Float>] = [SIMD2<Float>(70, 80), SIMD2<Float>(250, 80), SIMD2<Float>(270, 200), SIMD2<Float>(50, 200)]
        let result = PlaneTracker.track(video: video, referenceIndex: 0, quad: quad)
        let tracked = result.homographies.filter { $0 != nil }.count
        print("TRACK: \(tracked)/\(frames) quadros, inliers médios \(result.inliers.reduce(0, +) / max(frames, 1))")
        XCTAssertEqual(tracked, frames, "perdeu quadros no rastreamento")

        var worstPx = 0.0
        for i in 0..<frames {
            guard let h = result.homographies[i] else { continue }
            let p = scene.pose(i)
            let tn = simd_double3x3(columns: (p.t * (scene.n.x / scene.d),
                                              p.t * (scene.n.y / scene.d),
                                              p.t * (scene.n.z / scene.d)))
            let truth = Homography(m: scene.k.K * (p.R + tn) * scene.k.Kinv)
            for c in quad {
                let q = SIMD2<Double>(Double(c.x), Double(c.y))
                worstPx = max(worstPx, simd_length(h.apply(q) - truth.apply(q)))
            }
        }
        print("TRACK: pior erro de canto \(String(format: "%.2f", worstPx)) px")
        XCTAssertLessThan(worstPx, 2.0, "deriva do rastreamento grande demais")

        guard let sol = CameraSolver.solve(homographies: result.homographies, intrinsics: scene.k,
                                           quad: quad.map { SIMD2<Double>(Double($0.x), Double($0.y)) }) else {
            return XCTFail("solver não achou solução")
        }
        let normalErr = acos(min(max(simd_dot(sol.normal, scene.n), -1), 1)) * 180 / Double.pi
        print("SOLVER: erro da normal \(String(format: "%.2f", normalErr))°, resíduo \(sol.residual)")
        XCTAssertLessThan(normalErr, 6)

        var worstRot = 0.0, worstT = 0.0
        for i in 0..<frames {
            guard let est = sol.poses[i] else { XCTFail("sem pose no quadro \(i)"); continue }
            let p = scene.pose(i)
            let dR = est.R * p.R.transpose
            let tr = dR.columns.0.x + dR.columns.1.y + dR.columns.2.z
            let ang = acos(min(max((tr - 1) / 2, -1), 1)) * 180 / Double.pi
            worstRot = max(worstRot, ang)
            worstT = max(worstT, simd_length(est.t - p.t / scene.d))
        }
        print("SOLVER: pior rotação \(String(format: "%.3f", worstRot))°, pior translação \(String(format: "%.4f", worstT))")
        XCTAssertLessThan(worstRot, 0.8)
        XCTAssertLessThan(worstT, 0.03)
    }

    // MARK: Trilha de câmera

    func testCameraTrackIdentityAtReferenceAndQuadProjection() {
        let quad: [SIMD2<Float>] = [SIMD2<Float>(0.3, 0.5), SIMD2<Float>(0.7, 0.5), SIMD2<Float>(0.75, 0.8), SIMD2<Float>(0.25, 0.8)]
        let sample = CameraTrackSample(time: 0, rotation: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1).vector,
                                       translationUnit: SIMD3<Float>(0, 0, 0), inliers: 100)
        let tr = CameraTrack(referenceTime: 0, quad: quad, normal: simd_normalize(SIMD3<Float>(0, -0.6, -0.8)),
                             distance: 3, distanceFactor: 0.8, focalLength35mm: 26, trackWidth: 304, trackHeight: 540,
                             samples: [sample], homographies: [])
        let v = tr.viewMatrix(at: 0)
        XCTAssertEqual(v.columns.0.x, 1, accuracy: 1e-6)
        XCTAssertEqual(v.columns.3.z, 0, accuracy: 1e-6)
        guard let pq = tr.projectedQuad(at: 0) else { return XCTFail("quad não projetou") }
        for (a, b) in zip(pq, quad) { XCTAssertLessThan(simd_length(a - b), 1e-3) }
    }

    func testEulerRoundTrip() {
        let cases: [SIMD3<Float>] = [SIMD3<Float>(10, 20, 30), SIMD3<Float>(-70, 5, 120),
                                     SIMD3<Float>(90, 0, 0), SIMD3<Float>(0, -45, -10)]
        for angles in cases {
            let m4 = float4x4.rotationDegrees(angles)
            let m3 = float3x3(columns: (SIMD3<Float>(m4.columns.0.x, m4.columns.0.y, m4.columns.0.z),
                                        SIMD3<Float>(m4.columns.1.x, m4.columns.1.y, m4.columns.1.z),
                                        SIMD3<Float>(m4.columns.2.x, m4.columns.2.y, m4.columns.2.z)))
            let back = float4x4.rotationDegrees(CameraTrack.eulerDegreesXYZ(m3))
            for c in 0..<4 {
                XCTAssertLessThan(simd_length(back[c] - m4[c]), 1e-4, "ângulos \(angles)")
            }
        }
    }

    /// Um quadro ruim no meio (tela lisa, sem detalhes) não pode parar o rastreamento do resto do vídeo.
    func testTrackerSurvivesBadFrame() {
        let W = 320, H = 240, frames = 30
        let scene = Scene(width: W, height: H)
        var clean = GrayVideo(width: W, height: H, times: [], frames: [])
        for i in 0..<frames {
            clean.times.append(Double(i) / 30)
            clean.frames.append(scene.render(i, width: W, height: H))
        }
        var broken = clean
        broken.frames[12] = [UInt8](repeating: 128, count: W * H)
        let quad: [SIMD2<Float>] = [SIMD2<Float>(70, 80), SIMD2<Float>(250, 80), SIMD2<Float>(270, 200), SIMD2<Float>(50, 200)]
        let a = PlaneTracker.track(video: clean, referenceIndex: 0, quad: quad)
        let b = PlaneTracker.track(video: broken, referenceIndex: 0, quad: quad)
        let tracked = b.homographies.filter { $0 != nil }.count
        var worst = 0.0
        if let ha = a.homographies[29], let hb = b.homographies[29] {
            for q in quad {
                let p = SIMD2<Double>(Double(q.x), Double(q.y))
                worst = max(worst, simd_length(ha.apply(p) - hb.apply(p)))
            }
        }
        print("TRACK: com quadro ruim \(tracked)/\(frames) quadros, diferença no fim \(worst) px")
        XCTAssertNil(b.homographies[12])
        XCTAssertNotNil(b.homographies[29], "rastreamento parou no quadro ruim")
        XCTAssertGreaterThanOrEqual(tracked, frames - 1)
        XCTAssertLessThan(worst, 1.5)
    }

    // MARK: Máscaras

    func testMaskStoreRoundTripAndSmoothing() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("m-\(UUID().uuidString).mask")
        let w = 8, h = 4
        let frames: [[UInt8]] = (0..<5).map { i in [UInt8](repeating: i == 2 ? 255 : 0, count: w * h) }
        let smooth = MaskStore.smoothTemporally(frames)
        XCTAssertEqual(smooth[2][0], 128)
        XCTAssertEqual(smooth[1][0], 64)
        try MaskStore.write(width: w, height: h, times: [0, 0.1, 0.2, 0.3, 0.4], frames: smooth, to: url)
        let store = try XCTUnwrap(MaskStore.load(url: url))
        XCTAssertEqual(store.count, 5)
        XCTAssertEqual(store.nearestIndex(to: 0.21), 2)
        XCTAssertEqual(store.value(index: 2, u: 0.5, v: 0.5), 128)
        XCTAssertNil(store.frame(at: 5))
        XCTAssertEqual(store.frame(at: 0.3)?.bytes.count, w * h)
    }

    /// Texto marcado "atrás das pessoas" some onde a máscara é 255 e aparece onde é 0.
    func testRendererHidesTextBehindMask() throws {
        let renderer = try XCTUnwrap(Renderer())
        var project = Project(name: "Oclusão")
        project.video = VideoInfo(width: 320, height: 180, naturalWidth: 320, naturalHeight: 180,
                                  rotationDegrees: 0, frameRate: 30, duration: 1)
        var layer = Layer()
        layer.text.string = "IIII"
        layer.text.material = .neon
        layer.text.size = 1
        layer.transform.position.base = SIMD3<Float>(0, 0, -2)
        layer.occludedByPeople = true
        project.layers = [layer]

        func bright(_ maskValue: UInt8?) throws -> Double {
            var pb: CVPixelBuffer?
            let attrs: [String: Any] = [
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
                kCVPixelBufferMetalCompatibilityKey as String: true,
            ]
            CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pb)
            let out = try XCTUnwrap(pb)
            var mask: OcclusionMask?
            if let v = maskValue {
                mask = OcclusionMask(width: 64, height: 36, bytes: Data(repeating: v, count: 64 * 36))
            }
            let frame = FrameDescription(project: project, time: 0.5, mask: mask)
            XCTAssertTrue(renderer.renderOffline(background: nil, output: out, frame: frame))
            CVPixelBufferLockBaseAddress(out, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(out, .readOnly) }
            let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(out)).assumingMemoryBound(to: UInt8.self)
            let bpr = CVPixelBufferGetBytesPerRow(out)
            var n = 0
            for y in 0..<180 {
                for x in 0..<320 where base[y * bpr + x * 4 + 2] > 128 { n += 1 }
            }
            return Double(n) / Double(320 * 180)
        }
        let visible = try bright(0)
        let hidden = try bright(255)
        let noMask = try bright(nil)
        print("OCLUSÃO: sem pessoa \(visible), com pessoa \(hidden), sem máscara \(noMask)")
        XCTAssertGreaterThan(visible, 0.01)
        XCTAssertLessThan(hidden, 0.001)
        XCTAssertEqual(noMask, visible, accuracy: 0.002)
    }
}
