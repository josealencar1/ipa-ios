import Foundation

/// Legendas: gerar pela fala, digitar, editar blocos, aplicar estilo e animação em todas.
extension EditorModel {
    var captions: CaptionTrack? { project.captions }
    var hasCaptions: Bool { !(project.captions?.segments.isEmpty ?? true) }

    var selectedCaption: CaptionSegment? {
        guard let id = selectedCaptionID else { return nil }
        return project.captions?.segments.first { $0.id == id }
    }

    /// Muda as legendas (com desfazer). Cria a trilha se ainda não existir.
    func updateCaptions(_ key: String? = nil, _ change: (inout CaptionTrack) -> Void) {
        update(key) { p in
            var track = p.captions ?? CaptionTrack()
            change(&track)
            p.captions = track
        }
    }

    // MARK: Gerar

    /// Reconhece a fala do vídeo (no aparelho) e cria os blocos com as regras atuais.
    func generateCaptions() {
        guard captionProgress == nil, let url = ProjectStore.videoURL(for: project) else { return }
        pause()
        captionError = nil
        captionProgress = 0
        captionStatus = "Preparando…"
        let language = project.captions?.language ?? "pt-BR"
        Task { [weak self] in
            do {
                let words = try await SpeechTranscription.transcribe(videoURL: url, language: language) { p, msg in
                    self?.captionProgress = p
                    self?.captionStatus = msg
                }
                await MainActor.run {
                    guard let self else { return }
                    self.updateCaptions { t in
                        t.segments = CaptionSegmenter.segments(from: words, settings: t.split)
                    }
                    self.captionProgress = nil
                    self.selectedCaptionID = nil
                }
            } catch {
                await MainActor.run {
                    self?.captionProgress = nil
                    self?.captionError = error.localizedDescription
                }
            }
        }
    }

    /// Texto digitado pelo usuário: as palavras são espalhadas no trecho com voz (ou no vídeo todo).
    func captionsFromTypedText(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let d = max(duration, 1)
        let url = ProjectStore.videoURL(for: project)
        captionProgress = 0.3
        captionStatus = "Sincronizando o texto com a voz…"
        Task { [weak self] in
            var range: ClosedRange<Double> = 0...d
            if let u = url, let samples = try? await SpeechTranscription.loadSamples(from: u),
               let v = SpeechTranscription.voiceRange(samples) {
                range = max(v.lowerBound, 0)...min(max(v.upperBound, v.lowerBound + 0.5), d)
            }
            let r = range
            await MainActor.run {
                guard let self else { return }
                let words = PortugueseText.tidy(CaptionWordBuilder.spread(trimmed, from: r.lowerBound, to: r.upperBound))
                self.updateCaptions { t in
                    t.segments = CaptionSegmenter.segments(from: words, settings: t.split)
                }
                self.captionProgress = nil
            }
        }
    }

    // MARK: Regras, estilo e animação (valem para todas)

    func setSplit(_ key: String, resegment: Bool = true, _ change: (inout CaptionSplitSettings) -> Void) {
        updateCaptions("split-\(key)") { t in
            change(&t.split)
            if resegment { t.resegment() }
        }
        if let id = selectedCaptionID, project.captions?.index(of: id) == nil { selectedCaptionID = nil }
    }

    func applyCaptionAnimation(_ preset: CaptionAnimPreset) {
        updateCaptions { $0.animation = preset.animation }
    }

    /// Troca o visual, mantendo a posição escolhida.
    func applyCaptionStyle(_ preset: CaptionStylePreset) {
        updateCaptions { t in
            let y = t.style.positionY
            t.style = preset.style
            t.style.positionY = y
        }
    }

    func setCaptionStyle(_ key: String, _ change: (inout CaptionStyle) -> Void) {
        updateCaptions("style-\(key)") { change(&$0.style) }
    }

    func setCaptionAnimation(_ key: String, _ change: (inout CaptionAnimation) -> Void) {
        updateCaptions("anim-\(key)") { change(&$0.animation) }
    }

    // MARK: Blocos

    func selectCaption(at t: Double) {
        selectedCaptionID = project.captions?.segment(at: t)?.id
    }

    func setCaptionText(_ text: String, id: UUID) {
        updateCaptions("captext-\(id)") { $0.setText(text, segment: id) }
        if project.captions?.index(of: id) == nil { selectedCaptionID = nil }
    }

    func splitCaptionAtPlayhead() {
        guard let id = selectedCaptionID else { return }
        let t = currentTime
        updateCaptions { $0.split(segment: id, at: t) }
    }

    func mergeCaptionWithNext() {
        guard let id = selectedCaptionID else { return }
        updateCaptions { $0.mergeWithNext(segment: id) }
    }

    func deleteCaption(_ id: UUID) {
        updateCaptions { $0.delete(segment: id) }
        if selectedCaptionID == id { selectedCaptionID = nil }
    }

    func addCaption(text: String) {
        let t = currentTime
        let d = duration
        var newID: UUID?
        updateCaptions { newID = $0.insert(text: text, at: t, videoDuration: d) }
        if let id = newID { selectedCaptionID = id }
    }

    func setCaptionTiming(_ id: UUID, start: Double? = nil, end: Double? = nil) {
        let d = duration
        updateCaptions("captime-\(id)") { $0.setTiming(segment: id, start: start, end: end, videoDuration: d) }
    }

    func shiftCaption(_ original: CaptionTrack, id: UUID, by delta: Double) {
        let d = duration
        update("capshift-\(id)") { p in
            var t = original
            t.shift(segment: id, by: delta, videoDuration: d)
            p.captions = t
        }
    }

    func trimCaption(_ original: CaptionTrack, id: UUID, start: Double? = nil, end: Double? = nil) {
        let d = duration
        update("captrim-\(id)") { p in
            var t = original
            t.setTiming(segment: id, start: start, end: end, videoDuration: d)
            p.captions = t
        }
    }

    func setWordStartToPlayhead(segment id: UUID, word wid: UUID) {
        let t = currentTime
        updateCaptions { $0.setWordStart(segment: id, word: wid, to: t) }
    }

    func removeAllCaptions() {
        update { $0.captions = nil }
        selectedCaptionID = nil
    }

    func jumpToCaption(forward: Bool) {
        guard let segs = project.captions?.segments, !segs.isEmpty else { return }
        let t = currentTime
        let target = forward ? segs.first { $0.start > t + 0.02 } : segs.last { $0.start < t - 0.02 }
        if let s = target {
            seek(to: s.start)
            selectedCaptionID = s.id
        }
    }

    /// Arquivo .srt das legendas (para usar em outros apps).
    func writeSRT() -> URL? {
        guard let track = project.captions, !track.segments.isEmpty else { return nil }
        let safe = project.name.replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe.isEmpty ? "legendas" : safe).srt")
        do {
            try CaptionSRT.make(track).write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }
}
