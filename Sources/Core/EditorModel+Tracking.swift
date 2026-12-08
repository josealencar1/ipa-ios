import Foundation
import simd

/// Ações de rastreamento de câmera e oclusão por pessoas.
extension EditorModel {
    var isAnalyzing: Bool { analysisTitle != nil }

    func cancelAnalysis() { analysisCancelled = true }

    private func beginAnalysis(_ title: String) {
        pause()
        analysisCancelled = false
        analysisTitle = title
        analysisProgress = 0
        analysisMessage = nil
    }

    private func finishAnalysis(_ message: String?) {
        analysisTitle = nil
        analysisMessage = message
    }

    // MARK: Pessoas

    func detectPeople() {
        guard !isAnalyzing, let info = project.video, let url = ProjectStore.videoURL(for: project) else { return }
        beginAnalysis("Detectando pessoas")
        let output = MaskStore.url(for: project)
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let store = try await VideoAnalyzer.peopleMasks(
                    url: url, info: info, output: output,
                    progress: { p in DispatchQueue.main.async { self?.analysisProgress = p } },
                    isCancelled: { self?.analysisCancelled ?? true })
                await MainActor.run {
                    guard let self = self else { return }
                    self.masks = store
                    if let l = self.selectedLayer, !l.occludedByPeople {
                        self.updateSelected("occlusion") { $0.occludedByPeople = true }
                    }
                    self.finishAnalysis("Pessoas detectadas em \(store.count) quadros. A camada selecionada agora fica atrás delas.")
                }
            } catch {
                await MainActor.run { self?.finishAnalysis(error.localizedDescription) }
            }
        }
    }

    func deleteMasks() {
        try? FileManager.default.removeItem(at: MaskStore.url(for: project))
        masks = nil
    }

    // MARK: Câmera

    /// Região usada no modo livre: o quadro quase inteiro (pessoas são excluídas pela máscara, se houver).
    static let freeQuad: [SIMD2<Float>] = [
        SIMD2<Float>(0.06, 0.06), SIMD2<Float>(0.94, 0.06), SIMD2<Float>(0.94, 0.94), SIMD2<Float>(0.06, 0.94),
    ]

    /// Rastreia a câmera. `onSurface == false` (padrão): usa o quadro inteiro e o texto fica flutuando
    /// onde estiver. `true`: usa a superfície desenhada pelo usuário (para prender o texto nela).
    func trackCamera(onSurface: Bool = false) {
        guard !isAnalyzing, let info = project.video, let url = ProjectStore.videoURL(for: project) else { return }
        let quad = onSurface ? surfaceQuad : EditorModel.freeQuad
        let free = !onSurface
        let refTime = keyTime
        let focal = project.camera.focalLength35mm
        let distance = project.cameraTrack?.distance ?? 3
        let maskStore = masks
        editingSurface = false
        beginAnalysis("Rastreando câmera")
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let video = try await VideoAnalyzer.grayFrames(
                    url: url, info: info,
                    progress: { p in DispatchQueue.main.async { self?.analysisProgress = p * 0.35 } },
                    isCancelled: { self?.analysisCancelled ?? true })
                guard video.count > 1 else { throw AnalysisError.trackingFailed("Vídeo curto demais para rastrear.") }
                let W = video.width, H = video.height
                let ref = video.nearestIndex(to: refTime)
                let quadPx = quad.map { SIMD2<Float>($0.x * Float(W), $0.y * Float(H)) }
                var exclude: ((Int, Float, Float) -> Bool)?
                if let ms = maskStore {
                    let times = video.times
                    exclude = { i, x, y in
                        let mi = ms.nearestIndex(to: times[i])
                        return ms.value(index: mi, u: x / Float(W), v: y / Float(H)) > 128
                    }
                }
                let result = PlaneTracker.track(
                    video: video, referenceIndex: ref, quad: quadPx, exclude: exclude,
                    progress: { p in DispatchQueue.main.async { self?.analysisProgress = 0.35 + p * 0.6 } },
                    isCancelled: { self?.analysisCancelled ?? true })
                if self?.analysisCancelled ?? true { throw AnalysisError.cancelled }
                let tracked = result.homographies.filter { $0 != nil }.count
                guard tracked >= 2 else {
                    throw AnalysisError.trackingFailed(free
                        ? "Não achei detalhes suficientes no vídeo para seguir a câmera. Vídeos muito escuros, borrados ou de parede lisa não funcionam."
                        : "Não achei pontos suficientes na superfície. Escolha uma área com textura (piso, parede com detalhes, mesa) e sem pessoas.")
                }
                let fov = CameraSettings(focalLength35mm: focal).fovY(aspect: Float(W) / Float(H))
                let K = Intrinsics(width: W, height: H, fovY: Double(fov))
                guard let sol = CameraSolver.solve(homographies: result.homographies, intrinsics: K,
                                                   quad: quadPx.map { SIMD2<Double>(Double($0.x), Double($0.y)) }) else {
                    throw AnalysisError.trackingFailed("Não consegui calcular a câmera a partir dessa superfície.")
                }
                var track = CameraTrack.build(result: result, solution: sol, times: video.times, quad: quad,
                                              focal: focal, width: W, height: H, distance: distance)
                track.freeMode = free
                await MainActor.run {
                    guard let self = self else { return }
                    self.update { $0.cameraTrack = track }
                    let pct = Int((result.trackedFraction * 100).rounded())
                    self.finishAnalysis("Câmera rastreada em \(pct)% dos quadros (\(tracked) de \(video.count)).")
                }
            } catch {
                await MainActor.run { self?.finishAnalysis(error.localizedDescription) }
            }
        }
    }

    /// Recalcula a câmera com outra lente, usando as homografias já rastreadas.
    func resolveTrack(focal: Float) {
        guard let tr = project.cameraTrack, !tr.homographies.isEmpty else { return }
        let times = tr.homographies.map { $0.time }
        let hs: [Homography?] = tr.homographies.map { Homography(rowMajor: $0.h.map { Double($0) }) }
        var refIndex = 0
        for (i, t) in times.enumerated() where abs(t - tr.referenceTime) < abs(times[refIndex] - tr.referenceTime) {
            refIndex = i
        }
        let inliers = times.map { t in tr.samples.first { abs($0.time - t) < 1e-6 }?.inliers ?? 0 }
        let result = PlaneTrackResult(homographies: hs, inliers: inliers, referenceIndex: refIndex)
        let W = tr.trackWidth, H = tr.trackHeight
        let quadPx = tr.quad.map { SIMD2<Double>(Double($0.x) * Double(W), Double($0.y) * Double(H)) }
        let fov = CameraSettings(focalLength35mm: focal).fovY(aspect: Float(W) / Float(max(H, 1)))
        guard let sol = CameraSolver.solve(homographies: hs, intrinsics: Intrinsics(width: W, height: H, fovY: Double(fov)),
                                           quad: quadPx) else {
            analysisMessage = "Não consegui recalcular com essa lente."
            return
        }
        var new = CameraTrack.build(result: result, solution: sol, times: times, quad: tr.quad,
                                    focal: focal, width: W, height: H, distance: tr.distance)
        new.enabled = tr.enabled
        new.freeMode = tr.freeMode
        update {
            $0.cameraTrack = new
            $0.camera.focalLength35mm = focal
        }
    }

    func setTrackDistance(_ d: Float) {
        update("trackDistance") { $0.cameraTrack?.distance = max(d, 0.05) }
    }

    func setTrackEnabled(_ on: Bool) {
        update { $0.cameraTrack?.enabled = on }
    }

    func deleteTrack() {
        update { $0.cameraTrack = nil }
    }

    /// Deita a camada selecionada sobre a superfície rastreada (no centro da região).
    func placeSelectedOnSurface() {
        guard let tr = project.cameraTrack, let l = selectedLayer else { return }
        setValue(l.id, \Layer.transform.position, tr.surfaceCenter, key: "surfacePos")
        setValue(l.id, \Layer.transform.rotation, tr.surfaceRotationDegrees, key: "surfaceRot")
    }

    /// Coloca a camada em pé sobre a superfície (útil para chão): base no centro, de frente para a câmera.
    func standSelectedOnSurface() {
        guard let tr = project.cameraTrack, let l = selectedLayer else { return }
        var p = tr.surfaceCenter
        p.y += l.text.size * 0.5
        setValue(l.id, \Layer.transform.position, p, key: "surfacePos")
        setValue(l.id, \Layer.transform.rotation, SIMD3<Float>(0, 0, 0), key: "surfaceRot")
    }
}
