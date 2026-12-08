import XCTest
import AVFoundation
import CoreVideo
@testable import Editor3D

/// Prova de ponta a ponta: vídeo → render com texto 3D → export.
/// Confere resolução, número de quadros, fundo preservado e texto desenhado.
final class ExportTests: XCTestCase {
    func testExportKeepsSizeFramesAndDrawsText() async throws {
        let tmp = FileManager.default.temporaryDirectory
        let source = tmp.appendingPathComponent("fonte-\(UUID().uuidString).mp4")
        let output = tmp.appendingPathComponent("saida-\(UUID().uuidString).mp4")
        try await Self.makeTestVideo(url: source, width: 320, height: 180, fps: 30, frames: 30)

        var project = Project(name: "Teste")
        project.video = try await VideoInfo.load(from: source)
        var layer = Layer()
        layer.text.string = "IIII"
        layer.text.material = .neon
        layer.look.color.base = .white
        layer.text.size = 1.0
        layer.transform.position.base = SIMD3<Float>(0, 0, -2)
        project.layers = [layer]

        let url = try await VideoExporter().export(project: project, sourceURL: source, outputURL: output,
                                                   codec: .h264) { _ in }
        let info = try await VideoInfo.load(from: url)
        XCTAssertEqual(info.width, 320)
        XCTAssertEqual(info.height, 180)
        XCTAssertEqual(info.frameRate, 30, accuracy: 0.5)

        let stats = try Self.analyze(url: url, frameIndex: 15)
        print("EXPORT: \(stats.frameCount) quadros, \(String(format: "%.2f", stats.brightFraction * 100))% pixels claros, azul do canto \(stats.cornerBlue)")
        XCTAssertEqual(stats.frameCount, 30)
        XCTAssertGreaterThan(stats.brightFraction, 0.01, "O texto não apareceu no quadro exportado")
        XCTAssertGreaterThan(stats.cornerBlue, 50, "O fundo do vídeo não foi preservado")
    }

    // MARK: Auxiliares

    static func makeTestVideo(url: URL, width: Int, height: Int, fps: Int32, frames: Int) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for i in 0..<frames {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
            let buffer = pb!
            CVPixelBufferLockBaseAddress(buffer, [])
            let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
            let bpr = CVPixelBufferGetBytesPerRow(buffer)
            for y in 0..<height {
                for x in 0..<width {
                    let o = y * bpr + x * 4
                    base[o] = 160      // B
                    base[o + 1] = 30   // G
                    base[o + 2] = 20   // R
                    base[o + 3] = 255
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            XCTAssertTrue(adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: fps)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
    }

    struct Stats {
        var frameCount: Int
        var brightFraction: Double
        var cornerBlue: Int
    }

    static func analyze(url: URL, frameIndex: Int) throws -> Stats {
        let asset = AVURLAsset(url: url)
        let track = asset.tracks(withMediaType: .video)[0]
        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        reader.add(out)
        reader.startReading()
        var count = 0
        var bright = 0.0
        var corner = 0
        while let sample = out.copyNextSampleBuffer() {
            if count == frameIndex, let pb = CMSampleBufferGetImageBuffer(sample) {
                CVPixelBufferLockBaseAddress(pb, .readOnly)
                let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
                let bpr = CVPixelBufferGetBytesPerRow(pb)
                let base = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self)
                var n = 0
                for y in 0..<h {
                    for x in 0..<w {
                        let o = y * bpr + x * 4
                        let lum = (Int(base[o]) + Int(base[o + 1]) + Int(base[o + 2])) / 3
                        if lum > 200 { n += 1 }
                    }
                }
                bright = Double(n) / Double(w * h)
                corner = Int(base[2 * bpr + 2 * 4])
                CVPixelBufferUnlockBaseAddress(pb, .readOnly)
            }
            count += 1
        }
        return Stats(frameCount: count, brightFraction: bright, cornerBlue: corner)
    }
}
