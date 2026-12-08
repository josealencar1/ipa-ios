import Foundation
import AVFoundation
import Accelerate
import Vision
import CoreVideo

enum AnalysisError: LocalizedError {
    case noVideo
    case cannotRead(String)
    case cancelled
    case segmentationUnavailable(String)
    case trackingFailed(String)

    var errorDescription: String? {
        switch self {
        case .noVideo: return "O projeto não tem vídeo."
        case .cannotRead(let s): return "Não consegui ler o vídeo: \(s)"
        case .cancelled: return "Cancelado."
        case .segmentationUnavailable(let s): return "Detecção de pessoas indisponível: \(s)"
        case .trackingFailed(let s): return s
        }
    }
}

/// Passadas de análise sobre o vídeo (fora da thread principal).
enum VideoAnalyzer {
    /// UV de exibição → UV do quadro gravado (igual ao orientUV do shader).
    static func orientUV(_ u: Float, _ v: Float, rotation: Int) -> (Float, Float) {
        switch rotation {
        case 90: return (v, 1 - u)
        case 180: return (1 - u, 1 - v)
        case 270: return (1 - v, u)
        default: return (u, v)
        }
    }

    /// Tamanho de exibição reduzido para o lado maior = longSide (números pares).
    static func displaySize(info: VideoInfo, longSide: Int) -> (Int, Int) {
        let s = Float(longSide) / Float(max(info.width, info.height, 1))
        let w = max(Int((Float(info.width) * s / 2).rounded()) * 2, 16)
        let h = max(Int((Float(info.height) * s / 2).rounded()) * 2, 16)
        return (w, h)
    }

    private static func makeReader(url: URL) async throws -> (AVAssetReader, AVAssetReaderTrackOutput, Double) {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw AnalysisError.noVideo }
        let fps = Double(try await track.load(.nominalFrameRate))
        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        out.alwaysCopiesSampleData = false
        guard reader.canAdd(out) else { throw AnalysisError.cannotRead("trilha de vídeo") }
        reader.add(out)
        guard reader.startReading() else {
            throw AnalysisError.cannotRead(reader.error?.localizedDescription ?? "desconhecido")
        }
        return (reader, out, fps)
    }

    // MARK: Quadros em cinza (para o rastreamento)

    static func grayFrames(url: URL, info: VideoInfo, longSide: Int = 540, memoryBudget: Int = 180_000_000,
                           progress: @escaping (Double) -> Void,
                           isCancelled: @escaping () -> Bool) async throws -> GrayVideo {
        let estimatedFrames = max(Int(info.duration * info.frameRate) + 2, 1)
        var side = longSide
        while side > 320 {
            let (w, h) = displaySize(info: info, longSide: side)
            if w * h * estimatedFrames <= memoryBudget { break }
            side -= 40
        }
        let (W, H) = displaySize(info: info, longSide: side)
        let rot = info.rotationDegrees
        let swapped = rot == 90 || rot == 270
        let sw = swapped ? H : W, sh = swapped ? W : H

        let (reader, out, _) = try await makeReader(url: url)
        let scaled = UnsafeMutableRawPointer.allocate(byteCount: sw * sh * 4, alignment: 16)
        defer { scaled.deallocate() }
        var video = GrayVideo(width: W, height: H, times: [], frames: [])

        // Mapa de índice (exibição → natural) calculado uma vez.
        var map = [Int](repeating: 0, count: W * H)
        for y in 0..<H {
            for x in 0..<W {
                let (u, v) = orientUV((Float(x) + 0.5) / Float(W), (Float(y) + 0.5) / Float(H), rotation: rot)
                let ix = min(max(Int(u * Float(sw)), 0), sw - 1)
                let iy = min(max(Int(v * Float(sh)), 0), sh - 1)
                map[y * W + x] = (iy * sw + ix) * 4
            }
        }

        while let sample = out.copyNextSampleBuffer() {
            if isCancelled() { reader.cancelReading(); throw AnalysisError.cancelled }
            autoreleasepool {
                guard let pb = CMSampleBufferGetImageBuffer(sample) else { return }
                let t = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                CVPixelBufferLockBaseAddress(pb, .readOnly)
                defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
                guard let base = CVPixelBufferGetBaseAddress(pb) else { return }
                var src = vImage_Buffer(data: base,
                                        height: vImagePixelCount(CVPixelBufferGetHeight(pb)),
                                        width: vImagePixelCount(CVPixelBufferGetWidth(pb)),
                                        rowBytes: CVPixelBufferGetBytesPerRow(pb))
                var dst = vImage_Buffer(data: scaled, height: vImagePixelCount(sh), width: vImagePixelCount(sw),
                                        rowBytes: sw * 4)
                let err = vImageScale_ARGB8888(&src, &dst, nil, vImage_Flags(kvImageHighQualityResampling))
                guard err == kvImageNoError else { return }
                let px = scaled.assumingMemoryBound(to: UInt8.self)
                var gray = [UInt8](repeating: 0, count: W * H)
                for i in 0..<(W * H) {
                    let o = map[i]
                    let b = Int(px[o]), g = Int(px[o + 1]), r = Int(px[o + 2])
                    gray[i] = UInt8((29 * b + 150 * g + 77 * r) >> 8)
                }
                video.times.append(t)
                video.frames.append(gray)
                progress(min(t / max(info.duration, 0.001), 1))
            }
        }
        if reader.status == .failed {
            throw AnalysisError.cannotRead(reader.error?.localizedDescription ?? "falha")
        }
        return video
    }

    // MARK: Máscaras de pessoas (Vision)

    static func peopleMasks(url: URL, info: VideoInfo, longSide: Int = 384, output: URL,
                            progress: @escaping (Double) -> Void,
                            isCancelled: @escaping () -> Bool) async throws -> MaskStore {
        let (W, H) = displaySize(info: info, longSide: longSide)
        let rot = info.rotationDegrees
        let (reader, out, _) = try await makeReader(url: url)
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .accurate
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8

        var times: [Double] = []
        var frames: [[UInt8]] = []
        var lastError: Error?

        while let sample = out.copyNextSampleBuffer() {
            if isCancelled() { reader.cancelReading(); throw AnalysisError.cancelled }
            autoreleasepool {
                guard let pb = CMSampleBufferGetImageBuffer(sample) else { return }
                let t = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                var mask = [UInt8](repeating: 0, count: W * H)
                do {
                    let handler = VNImageRequestHandler(cvPixelBuffer: pb, orientation: .up, options: [:])
                    try handler.perform([request])
                    if let result = request.results?.first {
                        resample(result.pixelBuffer, into: &mask, width: W, height: H, rotation: rot)
                    }
                } catch {
                    lastError = error
                }
                times.append(t)
                frames.append(mask)
                progress(min(t / max(info.duration, 0.001), 1))
            }
            if lastError != nil && frames.count <= 2 {
                reader.cancelReading()
                throw AnalysisError.segmentationUnavailable(lastError?.localizedDescription ?? "erro")
            }
        }
        if reader.status == .failed {
            throw AnalysisError.cannotRead(reader.error?.localizedDescription ?? "falha")
        }
        guard !frames.isEmpty else { throw AnalysisError.cannotRead("nenhum quadro") }
        let smooth = MaskStore.smoothTemporally(frames)
        try MaskStore.write(width: W, height: H, times: times, frames: smooth, to: output)
        guard let store = MaskStore.load(url: output) else { throw AnalysisError.cannotRead("cache de máscara") }
        return store
    }

    /// Reamostra a máscara do Vision (orientação natural) para a orientação de exibição, bilinear.
    static func resample(_ pb: CVPixelBuffer, into mask: inout [UInt8], width W: Int, height H: Int, rotation: Int) {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return }
        let mw = CVPixelBufferGetWidth(pb), mh = CVPixelBufferGetHeight(pb)
        let bpr = CVPixelBufferGetBytesPerRow(pb)
        let p = base.assumingMemoryBound(to: UInt8.self)
        guard mw > 1, mh > 1 else { return }
        for y in 0..<H {
            for x in 0..<W {
                let (u, v) = orientUV((Float(x) + 0.5) / Float(W), (Float(y) + 0.5) / Float(H), rotation: rotation)
                let fx = min(max(u * Float(mw) - 0.5, 0), Float(mw - 1))
                let fy = min(max(v * Float(mh) - 0.5, 0), Float(mh - 1))
                let x0 = min(Int(fx), mw - 2), y0 = min(Int(fy), mh - 2)
                let ax = fx - Float(x0), ay = fy - Float(y0)
                let a = Float(p[y0 * bpr + x0]), b = Float(p[y0 * bpr + x0 + 1])
                let c = Float(p[(y0 + 1) * bpr + x0]), d = Float(p[(y0 + 1) * bpr + x0 + 1])
                let top = a + (b - a) * ax
                let bottom = c + (d - c) * ax
                mask[y * W + x] = UInt8(min(max(top + (bottom - top) * ay, 0), 255))
            }
        }
    }
}
