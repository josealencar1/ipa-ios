import Foundation
import AVFoundation
import QuartzCore

/// Toca o vídeo do projeto e entrega o quadro atual (BGRA) para o preview em Metal.
final class PlaybackController {
    let player: AVPlayer
    let item: AVPlayerItem
    private let output: AVPlayerItemVideoOutput
    private var lastBuffer: CVPixelBuffer?
    private var endObserver: NSObjectProtocol?
    private var timeObserver: Any?
    var onTime: ((Double) -> Void)?

    init(url: URL) {
        item = AVPlayerItem(asset: AVURLAsset(url: url))
        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]
        output = AVPlayerItemVideoOutput(pixelBufferAttributes: attrs)
        item.add(output)
        player = AVPlayer(playerItem: item)
        player.actionAtItemEnd = .pause

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            self?.player.seek(to: .zero)
            self?.player.play()
        }
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 30), queue: .main
        ) { [weak self] t in
            let s = t.seconds
            self?.onTime?(s.isFinite ? s : 0)
        }
    }

    deinit {
        if let o = endObserver { NotificationCenter.default.removeObserver(o) }
        if let t = timeObserver { player.removeTimeObserver(t) }
        player.pause()
    }

    var isPlaying: Bool { player.rate != 0 }

    var currentSeconds: Double {
        let s = item.currentTime().seconds
        return s.isFinite ? s : 0
    }

    func play() { player.play() }
    func pause() { player.pause() }

    func seek(to seconds: Double) {
        let t = CMTime(seconds: max(seconds, 0), preferredTimescale: 600)
        player.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// Chamado a cada desenho do preview (thread principal).
    func currentPixelBuffer() -> CVPixelBuffer? {
        let t = output.itemTime(forHostTime: CACurrentMediaTime())
        if output.hasNewPixelBuffer(forItemTime: t),
           let pb = output.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil) {
            lastBuffer = pb
        }
        return lastBuffer
    }
}
