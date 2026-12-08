import Foundation
import AVFoundation
import UIKit
import simd

/// Miniatura do vídeo para a faixa da timeline.
struct FilmFrame: Identifiable {
    let id: Int
    let time: Double
    let image: UIImage
}

extension EditorModel {
    // MARK: Marcar (keyframe de um toque)

    static let transformPropIDs = ["position", "rotation", "scale", "opacity"]

    /// Há keyframe de posição/giro/tamanho/opacidade da camada selecionada neste quadro?
    var hasTransformKeyHere: Bool {
        guard let l = selectedLayer else { return false }
        let t = keyTime
        let tr = l.transform
        return tr.position.keyIndex(near: t) != nil || tr.rotation.keyIndex(near: t) != nil
            || tr.scale.keyIndex(near: t) != nil || tr.opacity.keyIndex(near: t) != nil
    }

    /// Botão "Marcar": grava posição, giro, tamanho e opacidade atuais neste tempo
    /// (ou tira a marca, se já houver). Depois disso, mover o texto em outro tempo cria o movimento.
    func toggleTransformKeys() {
        guard let id = selectedLayerID else { return }
        let t = keyTime
        let remove = hasTransformKeyHere
        updateLayer(id, key: nil) { l in
            func apply<V: Interpolatable>(_ track: inout Track<V>) {
                if remove {
                    if let i = track.keyIndex(near: t) { track.removeKey(id: track.keys[i].id) }
                } else {
                    track.setKey(track.value(at: t), at: t)
                }
            }
            apply(&l.transform.position)
            apply(&l.transform.rotation)
            apply(&l.transform.scale)
            apply(&l.transform.opacity)
        }
    }

    // MARK: Camadas pela timeline

    func deleteLayer(_ id: UUID) {
        update { $0.layers.removeAll { $0.id == id } }
        if selectedLayerID == id { selectedLayerID = nil }
    }

    // MARK: Faixa de miniaturas

    /// Gera ~1 miniatura por segundo (no máximo 40) em segundo plano.
    func loadFilmstrip() {
        guard filmstrip.isEmpty, let url = ProjectStore.videoURL(for: project), duration > 0 else { return }
        let d = duration
        let count = min(max(Int(d.rounded(.up)), 2), 40)
        let step = d / Double(count)
        Task.detached(priority: .utility) { [weak self] in
            let asset = AVURLAsset(url: url)
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 160, height: 160)
            gen.requestedTimeToleranceBefore = CMTime(seconds: step / 2, preferredTimescale: 600)
            gen.requestedTimeToleranceAfter = CMTime(seconds: step / 2, preferredTimescale: 600)
            var frames: [FilmFrame] = []
            for i in 0..<count {
                let t = Double(i) * step
                if let cg = try? await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image {
                    frames.append(FilmFrame(id: i, time: t, image: UIImage(cgImage: cg)))
                }
                if i % 8 == 7 || i == count - 1 {
                    let snapshot = frames
                    await MainActor.run { self?.filmstrip = snapshot }
                }
            }
        }
    }
}
