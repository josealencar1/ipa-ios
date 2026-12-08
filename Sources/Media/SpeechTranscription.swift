import Foundation
import AVFoundation
import CoreMedia
import Speech

enum TranscriptionError: LocalizedError {
    case noAudio
    case denied
    case languageUnsupported
    case onDeviceUnavailable
    case nothingHeard
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .noAudio: return "Esse vídeo não tem som."
        case .denied: return "Sem permissão para reconhecer fala. Ative em Ajustes > Editor 3D > Reconhecimento de Fala."
        case .languageUnsupported: return "O reconhecimento de português não está disponível neste iPhone."
        case .onDeviceUnavailable:
            return "O reconhecimento offline de português não está baixado. Em Ajustes > Geral > Teclado, ative o Ditado e o idioma Português (Brasil); depois tente de novo. Você também pode digitar o texto."
        case .nothingHeard: return "Não deu para ouvir fala no vídeo. Você pode digitar o texto e o app sincroniza."
        case .failed(let s): return "Falha ao reconhecer a fala: \(s)"
        }
    }
}

/// Transcreve a fala do vídeo NO APARELHO (nada sai do iPhone) e devolve palavras com tempo.
enum SpeechTranscription {
    static let sampleRate: Double = 16_000

    // MARK: Áudio

    /// Lê o som do vídeo como PCM mono 16 kHz.
    static func loadSamples(from url: URL) async throws -> [Float] {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw TranscriptionError.noAudio }
        let reader = try AVAssetReader(asset: asset)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw TranscriptionError.noAudio }
        reader.add(output)
        guard reader.startReading() else { throw TranscriptionError.failed(reader.error?.localizedDescription ?? "leitura do áudio") }
        var samples: [Float] = []
        while let sb = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sb) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var chunk = [Float](repeating: 0, count: length / 4)
            chunk.withUnsafeMutableBytes { raw in
                if let base = raw.baseAddress {
                    _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: base)
                }
            }
            samples.append(contentsOf: chunk)
        }
        if reader.status == .failed { throw TranscriptionError.failed(reader.error?.localizedDescription ?? "áudio") }
        if samples.isEmpty { throw TranscriptionError.noAudio }
        return samples
    }

    static var pcmFormat: AVAudioFormat {
        AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
    }

    static func buffer(_ samples: ArraySlice<Float>) -> AVAudioPCMBuffer? {
        guard let buf = AVAudioPCMBuffer(pcmFormat: pcmFormat, frameCapacity: AVAudioFrameCount(max(samples.count, 1))) else { return nil }
        buf.frameLength = AVAudioFrameCount(samples.count)
        if let dst = buf.floatChannelData?[0] {
            samples.withUnsafeBufferPointer { src in
                if let s = src.baseAddress { dst.update(from: s, count: samples.count) }
            }
        }
        return buf
    }

    /// Grava as amostras num arquivo .caf temporário (o reconhecedor novo lê de arquivo).
    static func writeTempFile(_ samples: [Float]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fala-\(UUID().uuidString).caf")
        let file = try AVAudioFile(forWriting: url, settings: pcmFormat.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        var i = 0
        while i < samples.count {
            let j = min(i + 160_000, samples.count)
            if let b = buffer(samples[i..<j]) { try file.write(from: b) }
            i = j
        }
        return url
    }

    /// Energia (RMS) em janelas de 50 ms.
    static func envelope(_ samples: [Float], window: Int = 800) -> [Float] {
        var out: [Float] = []
        out.reserveCapacity(samples.count / window + 1)
        var i = 0
        while i < samples.count {
            let j = min(i + window, samples.count)
            var acc: Float = 0
            for k in i..<j { acc += samples[k] * samples[k] }
            out.append(sqrt(acc / Float(max(j - i, 1))))
            i = j
        }
        return out
    }

    /// Trecho com voz (do primeiro ao último som acima do ruído), em segundos.
    static func voiceRange(_ samples: [Float]) -> ClosedRange<Double>? {
        let env = envelope(samples)
        guard let peak = env.max(), peak > 0.002 else { return nil }
        let sorted = env.sorted()
        let noise = sorted[sorted.count / 10]
        let thr = max(noise * 3, peak * 0.08)
        guard let a = env.firstIndex(where: { $0 > thr }), let b = env.lastIndex(where: { $0 > thr }) else { return nil }
        return (Double(a) * 0.05)...(Double(b + 1) * 0.05)
    }

    /// Pontos de corte (amostras) perto de `target` segundos, no trecho mais silencioso.
    static func chunkBounds(_ samples: [Float], target: Double = 20, slack: Double = 6) -> [Int] {
        let env = envelope(samples)
        let win = 0.05
        var cuts: [Int] = [0]
        var pos = 0.0
        let total = Double(samples.count) / sampleRate
        while total - pos > target + slack {
            let lo = Int((pos + target - slack) / win), hi = min(Int((pos + target + slack) / win), env.count - 1)
            var best = lo
            if lo < hi { for k in lo...hi where env[k] < env[best] { best = k } }
            let cutSec = Double(best) * win
            cuts.append(Int(cutSec * sampleRate))
            pos = cutSec
        }
        cuts.append(samples.count)
        return cuts
    }

    // MARK: Permissão

    static func authorize() async -> Bool {
        let status = SFSpeechRecognizer.authorizationStatus()
        if status == .authorized { return true }
        if status == .denied || status == .restricted { return false }
        return await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0 == .authorized) }
        }
    }

    // MARK: Transcrever

    /// Transcreve o vídeo. `progress` vai de 0 a 1 (chamado na thread principal).
    static func transcribe(videoURL: URL, language: String, progress: @escaping @MainActor (Double, String) -> Void) async throws -> [CaptionWord] {
        await progress(0.02, "Lendo o som do vídeo…")
        let samples = try await loadSamples(from: videoURL)
        let duration = Double(samples.count) / sampleRate
        guard voiceRange(samples) != nil else { throw TranscriptionError.nothingHeard }
        guard await authorize() else { throw TranscriptionError.denied }
        let locale = Locale(identifier: language)

        var words: [CaptionWord] = []
        if #available(iOS 26.0, *) {
            do {
                words = try await ModernTranscriber.run(samples: samples, duration: duration, locale: locale, progress: progress)
            } catch let e as TranscriptionError {
                if case .languageUnsupported = e {
                    words = try await legacy(samples: samples, duration: duration, locale: locale, progress: progress)
                } else { throw e }
            }
        } else {
            words = try await legacy(samples: samples, duration: duration, locale: locale, progress: progress)
        }
        if words.isEmpty { throw TranscriptionError.nothingHeard }
        await progress(1, "Pronto")
        return words
    }

    /// iOS 17–25: SFSpeechRecognizer offline, em pedaços de ~20 s cortados nos silêncios.
    static func legacy(samples: [Float], duration: Double, locale: Locale,
                       progress: @escaping @MainActor (Double, String) -> Void) async throws -> [CaptionWord] {
        guard let rec = SFSpeechRecognizer(locale: locale) else { throw TranscriptionError.languageUnsupported }
        guard rec.supportsOnDeviceRecognition else { throw TranscriptionError.onDeviceUnavailable }
        let cuts = chunkBounds(samples)
        var pieces: [(text: String, start: Double, end: Double)] = []
        for c in 0..<(cuts.count - 1) {
            let a = cuts[c], b = cuts[c + 1]
            let offset = Double(a) / sampleRate
            await progress(0.1 + 0.88 * offset / max(duration, 0.01), "Reconhecendo a fala…")
            let req = SFSpeechAudioBufferRecognitionRequest()
            req.requiresOnDeviceRecognition = true
            req.shouldReportPartialResults = false
            req.addsPunctuation = true
            req.taskHint = .dictation
            var i = a
            while i < b {
                let j = min(i + 16_000, b)
                if let buf = buffer(samples[i..<j]) { req.append(buf) }
                i = j
            }
            req.endAudio()
            let segs: [(String, Double, Double)] = await withCheckedContinuation { cont in
                let gate = ResumeGate()
                let task = rec.recognitionTask(with: req) { result, error in
                    if let r = result, r.isFinal {
                        let s = r.bestTranscription.segments.map { ($0.substring, $0.timestamp, $0.timestamp + $0.duration) }
                        if gate.claim() { cont.resume(returning: s) }
                    } else if error != nil {
                        if gate.claim() { cont.resume(returning: []) }
                    }
                }
                _ = task
            }
            for (text, s, e) in segs { pieces.append((text: " " + text, start: s + offset, end: e + offset)) }
        }
        return CaptionWordBuilder.words(from: pieces)
    }
}

/// Garante que a continuação é retomada uma vez só.
final class ResumeGate {
    private let lock = NSLock()
    private var done = false
    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}

/// iOS 26: SpeechAnalyzer + SpeechTranscriber (modelo novo da Apple, no aparelho, com tempo por palavra).
@available(iOS 26.0, *)
enum ModernTranscriber {
    static func run(samples: [Float], duration: Double, locale: Locale,
                    progress: @escaping @MainActor (Double, String) -> Void) async throws -> [CaptionWord] {
        let supported = await SpeechTranscriber.supportedLocales
        let wanted = locale.identifier(.bcp47)
        guard let loc = supported.first(where: { $0.identifier(.bcp47) == wanted })
            ?? supported.first(where: { $0.language.languageCode == locale.language.languageCode }) else {
            throw TranscriptionError.languageUnsupported
        }
        let transcriber = SpeechTranscriber(locale: loc, transcriptionOptions: [], reportingOptions: [],
                                            attributeOptions: [.audioTimeRange])
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            await progress(0.06, "Baixando o reconhecedor de português (só na primeira vez)…")
            try await request.downloadAndInstall()
        }
        await progress(0.1, "Reconhecendo a fala…")
        let url = try SpeechTranscription.writeTempFile(samples)
        defer { try? FileManager.default.removeItem(at: url) }
        let file = try AVAudioFile(forReading: url)
        let analyzer = SpeechAnalyzer(modules: [transcriber])

        let collector = Task { () throws -> [(text: String, start: Double, end: Double)] in
            var pieces: [(text: String, start: Double, end: Double)] = []
            var lastEnd = 0.0
            for try await result in transcriber.results {
                let text = result.text
                for run in text.runs {
                    let s = String(text[run.range].characters)
                    if let r = run.audioTimeRange {
                        let a = r.start.seconds, b = r.end.seconds
                        let start = a.isFinite ? a : lastEnd
                        let end = b.isFinite ? max(b, start) : start
                        pieces.append((text: s, start: start, end: end))
                        lastEnd = end
                    } else {
                        pieces.append((text: s, start: lastEnd, end: lastEnd))
                    }
                }
                let reached = lastEnd
                await progress(0.1 + 0.88 * min(reached / max(duration, 0.01), 1), "Reconhecendo a fala…")
            }
            return pieces
        }

        if let last = try await analyzer.analyzeSequence(from: file) {
            try await analyzer.finalizeAndFinish(through: last)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        let pieces = try await collector.value
        return CaptionWordBuilder.words(from: pieces)
    }
}
