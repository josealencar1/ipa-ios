import Foundation
import AVFoundation
import CoreVideo

enum ExportCodec: String, CaseIterable, Identifiable {
    case hevc, h264
    var id: String { rawValue }
    var label: String { self == .hevc ? "HEVC (menor arquivo)" : "H.264 (mais compatível)" }
    var avType: AVVideoCodecType { self == .hevc ? .hevc : .h264 }
}

enum ExportError: LocalizedError {
    case noVideo
    case cannotRead(String)
    case cannotWrite(String)
    case renderFailed
    case cancelled

    var errorDescription: String? {
        switch self {
        case .noVideo: return "O projeto não tem vídeo."
        case .cannotRead(let s): return "Não consegui ler o vídeo: \(s)"
        case .cannotWrite(let s): return "Não consegui gravar o vídeo: \(s)"
        case .renderFailed: return "Falha ao desenhar um quadro."
        case .cancelled: return "Exportação cancelada."
        }
    }
}

final class CancelFlag {
    private let lock = NSLock()
    private var value = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func cancel() { lock.lock(); value = true; lock.unlock() }
}

private final class ErrorBox {
    private let lock = NSLock()
    private var stored: Error?
    var error: Error? { lock.lock(); defer { lock.unlock() }; return stored }
    func set(_ e: Error) { lock.lock(); if stored == nil { stored = e }; lock.unlock() }
}

/// Export quadro a quadro, determinístico: cada quadro do original é lido, desenhado com as
/// camadas no tempo exato dele (PTS) e gravado com o mesmo PTS. Mesma resolução e fps.
/// Áudio original copiado sem recompressão quando possível.
final class VideoExporter {
    let cancelFlag = CancelFlag()

    static let rec709: [String: Any] = [
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
    ]

    func cancel() { cancelFlag.cancel() }

    func export(project: Project, sourceURL: URL, outputURL: URL, codec: ExportCodec,
                progress: @escaping (Double) -> Void) async throws -> URL {
        guard let video = project.video else { throw ExportError.noVideo }
        guard let renderer = Renderer() else { throw ExportError.renderFailed }
        let needsMask = project.layers.contains(where: { $0.occludedByPeople })
        let masks: MaskStore? = needsMask ? MaskStore.load(for: project) : nil

        let asset = AVURLAsset(url: sourceURL)
        guard let vTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw ExportError.noVideo
        }
        let aTrack = try await asset.loadTracks(withMediaType: .audio).first
        let duration = max(try await asset.load(.duration).seconds, 0.001)
        var audioHint: CMFormatDescription?
        if let a = aTrack { audioHint = try await a.load(.formatDescriptions).first }

        try? FileManager.default.removeItem(at: outputURL)

        // Leitura
        let reader = try AVAssetReader(asset: asset)
        let vOut = AVAssetReaderTrackOutput(track: vTrack, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            AVVideoColorPropertiesKey: VideoExporter.rec709,
        ])
        vOut.alwaysCopiesSampleData = false
        guard reader.canAdd(vOut) else { throw ExportError.cannotRead("trilha de vídeo") }
        reader.add(vOut)

        // Escrita
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        let fps = video.frameRate
        let pixels = Double(video.width * video.height)
        let bitrate = Int(pixels * fps * (codec == .hevc ? 0.15 : 0.25))
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: bitrate,
            AVVideoExpectedSourceFrameRateKey: Int(fps.rounded()),
        ]
        if codec == .h264 {
            compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        }
        let vSettings: [String: Any] = [
            AVVideoCodecKey: codec.avType,
            AVVideoWidthKey: video.width,
            AVVideoHeightKey: video.height,
            AVVideoColorPropertiesKey: VideoExporter.rec709,
            AVVideoCompressionPropertiesKey: compression,
        ]
        guard writer.canApply(outputSettings: vSettings, forMediaType: .video) else {
            throw ExportError.cannotWrite("configuração de vídeo não suportada")
        }
        let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: vSettings)
        vIn.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: video.width,
            kCVPixelBufferHeightKey as String: video.height,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ])
        guard writer.canAdd(vIn) else { throw ExportError.cannotWrite("entrada de vídeo") }
        writer.add(vIn)

        // Áudio: tenta copiar direto; se não der, recodifica em AAC
        var aOut: AVAssetReaderTrackOutput?
        var aIn: AVAssetWriterInput?
        if let a = aTrack {
            let passOut = AVAssetReaderTrackOutput(track: a, outputSettings: nil)
            let passIn = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: audioHint)
            if reader.canAdd(passOut) && writer.canAdd(passIn) {
                reader.add(passOut); writer.add(passIn)
                aOut = passOut; aIn = passIn
            } else {
                let pcmOut = AVAssetReaderTrackOutput(track: a, outputSettings: [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVSampleRateKey: 48000,
                    AVNumberOfChannelsKey: 2,
                    AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsBigEndianKey: false,
                    AVLinearPCMIsNonInterleaved: false,
                ])
                let aacIn = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: 48000,
                    AVNumberOfChannelsKey: 2,
                    AVEncoderBitRateKey: 192_000,
                ])
                if reader.canAdd(pcmOut) && writer.canAdd(aacIn) {
                    reader.add(pcmOut); writer.add(aacIn)
                    aOut = pcmOut; aIn = aacIn
                }
            }
        }

        guard reader.startReading() else {
            throw ExportError.cannotRead(reader.error?.localizedDescription ?? "desconhecido")
        }
        guard writer.startWriting() else {
            throw ExportError.cannotWrite(writer.error?.localizedDescription ?? "desconhecido")
        }
        writer.startSession(atSourceTime: .zero)

        let flag = cancelFlag
        let errors = ErrorBox()
        let videoQueue = DispatchQueue(label: "export.video")
        let audioQueue = DispatchQueue(label: "export.audio")

        do {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                let group = DispatchGroup()

                group.enter()
                var videoFinished = false
                vIn.requestMediaDataWhenReady(on: videoQueue) {
                    if videoFinished { return }
                    while vIn.isReadyForMoreMediaData {
                        if flag.isCancelled || errors.error != nil { videoFinished = true; break }
                        guard let sample = vOut.copyNextSampleBuffer() else { videoFinished = true; break }
                        let ok: Bool = autoreleasepool {
                            let pts = CMSampleBufferGetPresentationTimeStamp(sample)
                            guard let src = CMSampleBufferGetImageBuffer(sample),
                                  let pool = adaptor.pixelBufferPool else { return false }
                            var outPB: CVPixelBuffer?
                            guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &outPB) == kCVReturnSuccess,
                                  let dst = outPB else { return false }
                            let frame = FrameDescription(project: project, time: pts.seconds, mask: masks?.frame(at: pts.seconds))
                            guard renderer.renderOffline(background: src, output: dst, frame: frame) else { return false }
                            renderer.flushTextureCache()
                            guard adaptor.append(dst, withPresentationTime: pts) else { return false }
                            progress(min(max(pts.seconds / duration, 0), 1))
                            return true
                        }
                        if !ok {
                            errors.set(writer.error ?? ExportError.renderFailed)
                            videoFinished = true
                            break
                        }
                    }
                    if videoFinished {
                        vIn.markAsFinished()
                        group.leave()
                    }
                }

                if let aOut = aOut, let aIn = aIn {
                    group.enter()
                    var audioFinished = false
                    aIn.requestMediaDataWhenReady(on: audioQueue) {
                        if audioFinished { return }
                        while aIn.isReadyForMoreMediaData {
                            if flag.isCancelled || errors.error != nil { audioFinished = true; break }
                            guard let sample = aOut.copyNextSampleBuffer() else { audioFinished = true; break }
                            if !aIn.append(sample) {
                                errors.set(writer.error ?? ExportError.cannotWrite("áudio"))
                                audioFinished = true
                                break
                            }
                        }
                        if audioFinished {
                            aIn.markAsFinished()
                            group.leave()
                        }
                    }
                }

                group.notify(queue: .global(qos: .userInitiated)) {
                    if flag.isCancelled {
                        reader.cancelReading(); writer.cancelWriting()
                        cont.resume(throwing: ExportError.cancelled)
                        return
                    }
                    if let e = errors.error {
                        reader.cancelReading(); writer.cancelWriting()
                        cont.resume(throwing: e)
                        return
                    }
                    if reader.status == .failed {
                        writer.cancelWriting()
                        cont.resume(throwing: ExportError.cannotRead(reader.error?.localizedDescription ?? "falha"))
                        return
                    }
                    writer.finishWriting {
                        if writer.status == .completed {
                            cont.resume()
                        } else {
                            cont.resume(throwing: ExportError.cannotWrite(writer.error?.localizedDescription ?? "falha"))
                        }
                    }
                }
            }
        } catch {
            try? FileManager.default.removeItem(at: outputURL)
            throw error
        }
        progress(1)
        return outputURL
    }
}
