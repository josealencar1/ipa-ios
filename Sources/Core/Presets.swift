import Foundation
import simd

enum PresetKind { case entrance, exit, emphasis }

/// Presets estilo "Animation Presets" do After Effects. Geram keyframes/animadores editáveis
/// (nada é escondido: depois de aplicar, tudo aparece na timeline).
enum AnimationPreset: String, CaseIterable, Identifiable {
    case fadeIn, popIn, slideUp, zoomIn3D, flipIn, typewriter, lettersRise, lettersSpin, lettersPop, wordsPop, lettersRandom, blurIn
    case fadeOut, popOut, slideDown, zoomOut3D, typewriterOut, lettersFall, lettersSpinOut, blurOut
    case pulse, shake, spinOnce

    var id: String { rawValue }

    var kind: PresetKind {
        switch self {
        case .fadeIn, .popIn, .slideUp, .zoomIn3D, .flipIn, .typewriter, .lettersRise, .lettersSpin,
             .lettersPop, .wordsPop, .lettersRandom, .blurIn:
            return .entrance
        case .fadeOut, .popOut, .slideDown, .zoomOut3D, .typewriterOut, .lettersFall, .lettersSpinOut, .blurOut:
            return .exit
        case .pulse, .shake, .spinOnce:
            return .emphasis
        }
    }

    var label: String {
        switch self {
        case .fadeIn: return "Surgir"
        case .popIn: return "Pop com rebote"
        case .slideUp: return "Subir"
        case .zoomIn3D: return "Zoom 3D"
        case .flipIn: return "Virar (eixo X)"
        case .typewriter: return "Máquina de escrever"
        case .lettersRise: return "Letras sobem"
        case .lettersSpin: return "Letras giram 3D"
        case .lettersPop: return "Letras pop"
        case .wordsPop: return "Palavra a palavra"
        case .lettersRandom: return "Letras aleatórias"
        case .fadeOut: return "Sumir"
        case .popOut: return "Pop de saída"
        case .slideDown: return "Descer"
        case .zoomOut3D: return "Zoom 3D saída"
        case .typewriterOut: return "Apagar digitando"
        case .lettersFall: return "Letras caem"
        case .lettersSpinOut: return "Letras giram saída"
        case .blurIn: return "Desfocado entrando"
        case .blurOut: return "Desfocar saindo"
        case .pulse: return "Pulsar"
        case .shake: return "Tremer"
        case .spinOnce: return "Giro completo"
        }
    }

    var icon: String {
        switch kind {
        case .entrance: return "arrow.down.right.circle"
        case .exit: return "arrow.up.right.circle"
        case .emphasis: return "sparkles"
        }
    }

    /// Aplica o preset. Entrada começa no ponto de entrada, saída termina no ponto de saída,
    /// ênfase começa no tempo atual.
    func apply(to layer: inout Layer, duration: Double, currentTime: Double, videoDuration: Double) {
        let d = max(duration, 0.05)
        let t0: Double
        switch kind {
        case .entrance: t0 = layer.startTime
        case .exit: t0 = max(layer.startTime, layer.outPoint(duration: videoDuration) - d)
        case .emphasis: t0 = currentTime
        }
        let t1 = t0 + d
        let size = layer.text.size

        let restPos = layer.transform.position.value(at: kind == .exit ? t0 : t1)
        let restRot = layer.transform.rotation.value(at: kind == .exit ? t0 : t1)
        let restScale = layer.transform.scale.value(at: kind == .exit ? t0 : t1)
        let restOpacity = layer.transform.opacity.value(at: kind == .exit ? t0 : t1)

        switch self {
        case .fadeIn:
            Self.key(&layer.transform.opacity, t0, 0, .easeOut)
            Self.key(&layer.transform.opacity, t1, restOpacity, .easyEase)
        case .fadeOut:
            Self.key(&layer.transform.opacity, t0, restOpacity, .easyEase)
            Self.key(&layer.transform.opacity, t1, 0, .easeIn)
        case .popIn:
            Self.key(&layer.transform.scale, t0, SIMD3<Float>(repeating: 0), .easeOut)
            Self.key(&layer.transform.scale, t0 + d * 0.65, restScale * 1.12, .easyEase)
            Self.key(&layer.transform.scale, t1, restScale, .easyEase)
            Self.key(&layer.transform.opacity, t0, 0, .linear)
            Self.key(&layer.transform.opacity, t0 + d * 0.3, restOpacity, .linear)
        case .popOut:
            Self.key(&layer.transform.scale, t0, restScale, .easyEase)
            Self.key(&layer.transform.scale, t0 + d * 0.35, restScale * 1.12, .easyEase)
            Self.key(&layer.transform.scale, t1, SIMD3<Float>(repeating: 0), .easeIn)
            Self.key(&layer.transform.opacity, t0 + d * 0.7, restOpacity, .linear)
            Self.key(&layer.transform.opacity, t1, 0, .linear)
        case .slideUp:
            Self.key(&layer.transform.position, t0, restPos - SIMD3<Float>(0, size * 1.5, 0), .easeOut)
            Self.key(&layer.transform.position, t1, restPos, .easyEase)
            Self.key(&layer.transform.opacity, t0, 0, .linear)
            Self.key(&layer.transform.opacity, t0 + d * 0.6, restOpacity, .linear)
        case .slideDown:
            Self.key(&layer.transform.position, t0, restPos, .easyEase)
            Self.key(&layer.transform.position, t1, restPos - SIMD3<Float>(0, size * 1.5, 0), .easeIn)
            Self.key(&layer.transform.opacity, t0 + d * 0.4, restOpacity, .linear)
            Self.key(&layer.transform.opacity, t1, 0, .linear)
        case .zoomIn3D:
            Self.key(&layer.transform.position, t0, restPos + SIMD3<Float>(0, 0, -4), .easeOut)
            Self.key(&layer.transform.position, t1, restPos, .easyEase)
            Self.key(&layer.transform.rotation, t0, restRot + SIMD3<Float>(0, -70, 0), .easeOut)
            Self.key(&layer.transform.rotation, t1, restRot, .easyEase)
            Self.key(&layer.transform.opacity, t0, 0, .linear)
            Self.key(&layer.transform.opacity, t0 + d * 0.5, restOpacity, .linear)
        case .zoomOut3D:
            Self.key(&layer.transform.position, t0, restPos, .easyEase)
            Self.key(&layer.transform.position, t1, restPos + SIMD3<Float>(0, 0, -4), .easeIn)
            Self.key(&layer.transform.rotation, t0, restRot, .easyEase)
            Self.key(&layer.transform.rotation, t1, restRot + SIMD3<Float>(0, 70, 0), .easeIn)
            Self.key(&layer.transform.opacity, t0 + d * 0.5, restOpacity, .linear)
            Self.key(&layer.transform.opacity, t1, 0, .linear)
        case .flipIn:
            Self.key(&layer.transform.rotation, t0, restRot + SIMD3<Float>(90, 0, 0), .easeOut)
            Self.key(&layer.transform.rotation, t1, restRot, .easyEase)
            Self.key(&layer.transform.opacity, t0, 0, .linear)
            Self.key(&layer.transform.opacity, t0 + d * 0.4, restOpacity, .linear)
        case .blurIn:
            layer.effects.blur.enabled = true
            Self.key(&layer.effects.blur.amount, t0, 60, .easeOut)
            Self.key(&layer.effects.blur.amount, t1, 0, .easyEase)
            Self.key(&layer.transform.opacity, t0, 0, .linear)
            Self.key(&layer.transform.opacity, t0 + d * 0.5, restOpacity, .linear)
        case .blurOut:
            layer.effects.blur.enabled = true
            Self.key(&layer.effects.blur.amount, t0, 0, .easyEase)
            Self.key(&layer.effects.blur.amount, t1, 60, .easeIn)
            Self.key(&layer.transform.opacity, t0 + d * 0.5, restOpacity, .linear)
            Self.key(&layer.transform.opacity, t1, 0, .linear)
        case .pulse:
            Self.key(&layer.transform.scale, t0, restScale, .easyEase)
            Self.key(&layer.transform.scale, t0 + d / 2, restScale * 1.15, .easyEase)
            Self.key(&layer.transform.scale, t1, restScale, .easyEase)
        case .shake:
            let steps = 8
            for i in 0...steps {
                let sign: Float = i % 2 == 0 ? 1 : -1
                let falloff: Float = Float(steps - i) / Float(steps)
                let amp: Float = (i == 0 || i == steps) ? 0 : sign * size * 0.15 * falloff
                Self.key(&layer.transform.position, t0 + d * Double(i) / Double(steps), restPos + SIMD3<Float>(amp, 0, 0), .linear)
            }
        case .spinOnce:
            Self.key(&layer.transform.rotation, t0, restRot, .easyEase)
            Self.key(&layer.transform.rotation, t1, restRot + SIMD3<Float>(0, 360, 0), .easyEase)

        case .typewriter:
            var a = Self.animator("Máquina de escrever", unit: .characters)
            a.shape = .square
            a.smoothness = 0
            a.opacity = Track(0)
            Self.key(&a.start, t0, 0, .linear)
            Self.key(&a.start, t1, 100, .linear)
            layer.animators.append(a)
        case .typewriterOut:
            var a = Self.animator("Apagar digitando", unit: .characters)
            a.shape = .square
            a.smoothness = 0
            a.opacity = Track(0)
            a.end = Track(0)
            Self.key(&a.end, t0, 0, .linear)
            Self.key(&a.end, t1, 100, .linear)
            layer.animators.append(a)
        case .lettersRise, .lettersSpin, .lettersPop, .wordsPop, .lettersRandom:
            var a = Self.animator(label, unit: self == .wordsPop ? .words : .characters)
            a.shape = .rampUp
            a.opacity = Track(0)
            switch self {
            case .lettersRise: a.position = Track(SIMD3<Float>(0, -size * 1.2, 0))
            case .lettersSpin: a.rotation = Track(SIMD3<Float>(0, 90, 0))
            case .lettersRandom:
                a.randomize = true
                a.scale = Track(SIMD3<Float>(repeating: 0))
            default: a.scale = Track(SIMD3<Float>(repeating: 0))
            }
            Self.sweep(&a, t0, t1, out: false)
            layer.animators.append(a)
        case .lettersFall, .lettersSpinOut:
            var a = Self.animator(label, unit: .characters)
            a.shape = .rampDown
            a.opacity = Track(0)
            if self == .lettersFall {
                a.position = Track(SIMD3<Float>(0, -size * 1.2, 0))
            } else {
                a.rotation = Track(SIMD3<Float>(0, -90, 0))
            }
            Self.sweep(&a, t0, t1, out: true)
            layer.animators.append(a)
        }
    }

    // MARK: Auxiliares

    static func key<V>(_ track: inout Track<V>, _ t: Double, _ v: V, _ ease: EasePreset) {
        track.setKey(v, at: t)
        if let i = track.keyIndex(near: t) {
            track.applyEase(ease, keyID: track.keys[i].id)
        }
    }

    static func animator(_ name: String, unit: AnimatorUnit) -> TextAnimator {
        var a = TextAnimator()
        a.name = name
        a.unit = unit
        return a
    }

    /// Faixa de 40% que atravessa o texto da esquerda para a direita.
    static func sweep(_ a: inout TextAnimator, _ t0: Double, _ t1: Double, out: Bool) {
        let w: Float = 40
        key(&a.start, t0, -w, out ? .easeIn : .easeOut)
        key(&a.start, t1, 100, .easyEase)
        key(&a.end, t0, 0, out ? .easeIn : .easeOut)
        key(&a.end, t1, 100 + w, .easyEase)
    }
}
