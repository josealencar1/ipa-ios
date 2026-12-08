import Foundation
import simd

// Efeitos por camada, no espírito do menu Effect do After Effects.
// Tamanhos em pixels de um quadro de 1080 px no lado menor: o resultado é o mesmo no preview e no export 4K.

/// Glow: brilho difuso ao redor das partes da camada.
struct GlowEffect: Codable, Equatable {
    var enabled = false
    /// Raio em px (referência 1080p).
    var radius = Track(Float(28))
    /// Porcentagem (100 = brilho normal, até 400).
    var intensity = Track(Float(120))
    /// true = brilho usa as cores da própria camada; false = usa `color`.
    var useLayerColor = true
    var color = Track(RGBA(r: 1, g: 0.75, b: 0.3, a: 1))
}

/// Drop Shadow do AE: direção em graus (0 = para cima, sentido horário; 135 = para baixo e à direita).
struct ShadowEffect: Codable, Equatable {
    var enabled = false
    var color = Track(RGBA(r: 0, g: 0, b: 0, a: 1))
    /// Porcentagem.
    var opacity = Track(Float(60))
    var direction = Track(Float(135))
    /// Distância em px (referência 1080p).
    var distance = Track(Float(14))
    /// Suavidade (raio do desfoque) em px.
    var softness = Track(Float(12))
}

/// Gaussian Blur.
struct BlurEffect: Codable, Equatable {
    var enabled = false
    /// Raio em px (referência 1080p).
    var amount = Track(Float(8))
}

/// Desfoque de movimento: mistura vários instantes dentro do tempo de obturador.
struct MotionBlurEffect: Codable, Equatable {
    var enabled = false
    /// Ângulo do obturador (180° = metade do quadro, padrão do AE).
    var shutterAngle: Float = 180
    /// Amostras por quadro (mais = mais suave e mais lento).
    var samples: Int = 8
}

struct LayerEffects: Codable, Equatable {
    var blur = BlurEffect()
    var shadow = ShadowEffect()
    var glow = GlowEffect()
    var motionBlur = MotionBlurEffect()

    /// Algum efeito precisa do caminho de render separado (quadro próprio da camada).
    var needsOffscreen: Bool { blur.enabled || shadow.enabled || glow.enabled || motionBlur.enabled }
}

extension Layer {
    /// Efeitos (opcional no JSON para abrir projetos antigos).
    var effects: LayerEffects {
        get { effectsData ?? LayerEffects() }
        set { effectsData = newValue == LayerEffects() ? nil : newValue }
    }
}

/// Tempos de amostra do desfoque de movimento (centrados no instante, como a fase −ângulo/2 do AE).
enum MotionBlurSampling {
    static func times(at t: Double, fps: Double, effect: MotionBlurEffect) -> [Double] {
        guard effect.enabled else { return [t] }
        let n = min(max(effect.samples, 2), 32)
        let shutter = Double(min(max(effect.shutterAngle, 1), 720)) / 360 / max(fps, 1)
        return (0..<n).map { i in
            t - shutter / 2 + shutter * (Double(i) + 0.5) / Double(n)
        }
    }
}
