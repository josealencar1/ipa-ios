import Foundation
import simd

/// Unidade do seletor ("Baseado em" no After Effects).
enum AnimatorUnit: String, Codable, CaseIterable, Identifiable {
    case characters, words, lines
    var id: String { rawValue }
    var label: String {
        switch self {
        case .characters: return "Letras"
        case .words: return "Palavras"
        case .lines: return "Linhas"
        }
    }
}

/// Forma do seletor de intervalo ("Shape" no After Effects).
enum SelectorShape: String, Codable, CaseIterable, Identifiable {
    case square, rampUp, rampDown, triangle, round, smooth
    var id: String { rawValue }
    var label: String {
        switch self {
        case .square: return "Quadrado"
        case .rampUp: return "Rampa ↑"
        case .rampDown: return "Rampa ↓"
        case .triangle: return "Triângulo"
        case .round: return "Redondo"
        case .smooth: return "Suave"
        }
    }
}

/// Animador de texto estilo After Effects: um seletor de intervalo (Início, Fim, Deslocamento,
/// Forma, Suavidade, Quantidade, Ordem aleatória) + propriedades aplicadas às letras selecionadas.
struct TextAnimator: Codable, Equatable, Identifiable {
    var id = UUID()
    var name = "Animador"
    var enabled = true
    var unit: AnimatorUnit = .characters

    // Seletor de intervalo (porcentagens)
    var start = Track(Float(0))
    var end = Track(Float(100))
    var offset = Track(Float(0))
    var amount = Track(Float(100))
    var shape: SelectorShape = .square
    /// 0 = corte seco (máquina de escrever), 100 = transição suave entre letras.
    var smoothness: Float = 100
    var randomize = false
    var seed: Int = 1

    // Propriedades animadas (deslocamentos aplicados com o peso do seletor)
    var position = Track(SIMD3<Float>(0, 0, 0))
    var rotation = Track(SIMD3<Float>(0, 0, 0))
    /// Porcentagem (100 = sem mudança).
    var scale = Track(SIMD3<Float>(100, 100, 100))
    /// Porcentagem final da opacidade nas letras selecionadas (100 = sem mudança).
    var opacity = Track(Float(100))
    var useFillColor = false
    var fillColor = Track(RGBA(r: 1, g: 0.84, b: 0.2, a: 1))
    /// Espaçamento extra em milésimos do em (acumula letra a letra).
    var tracking = Track(Float(0))

    /// Peso do seletor (0...1) para a unidade `index` de `count`, no tempo t.
    func weight(index: Int, count: Int, at t: Double) -> Float {
        guard enabled, count > 0 else { return 0 }
        let i = randomize ? TextAnimator.permuted(index, count: count, seed: seed) : index
        return TextAnimator.selectorWeight(
            index: i, count: count,
            start: start.value(at: t), end: end.value(at: t), offset: offset.value(at: t),
            shape: shape, smoothness: smoothness, amount: amount.value(at: t))
    }

    static func selectorWeight(index: Int, count: Int, start: Float, end: Float, offset: Float,
                               shape: SelectorShape, smoothness: Float, amount: Float) -> Float {
        var s = (start + offset) / 100
        var e = (end + offset) / 100
        if s > e { swap(&s, &e) }
        let a = Float(index) / Float(count)
        let b = Float(index + 1) / Float(count)
        let mid = (a + b) / 2
        var w: Float
        switch shape {
        case .square:
            let hard: Float = (mid >= s && mid < e) ? 1 : 0
            let soft = max(0, min(b, e) - max(a, s)) / max(b - a, 1e-6)
            let k = min(max(smoothness / 100, 0), 1)
            w = hard + (soft - hard) * k
        default:
            let width = e - s
            if width < 1e-6 {
                switch shape {
                case .rampUp: w = mid >= e ? 1 : 0
                case .rampDown: w = mid < s ? 1 : 0
                default: w = 0
                }
            } else {
                let x = (mid - s) / width
                switch shape {
                case .rampUp: w = x < 0 ? 0 : (x > 1 ? 1 : x)
                case .rampDown: w = x < 0 ? 1 : (x > 1 ? 0 : 1 - x)
                case .triangle: w = (x < 0 || x > 1) ? 0 : 1 - abs(2 * x - 1)
                case .round:
                    let y = 2 * x - 1
                    w = (x < 0 || x > 1) ? 0 : sqrt(max(0, 1 - y * y))
                case .smooth: w = (x < 0 || x > 1) ? 0 : 0.5 - 0.5 * cos(2 * Float.pi * x)
                case .square: w = 0
                }
            }
        }
        return w * (amount / 100)
    }

    /// Permutação determinística (embaralhamento com semente) para "Ordem aleatória".
    static func permuted(_ index: Int, count: Int, seed: Int) -> Int {
        var order = Array(0..<count)
        var state = UInt64(truncatingIfNeeded: seed &* 2654435761 &+ 1)
        if count > 1 {
            for i in stride(from: count - 1, to: 0, by: -1) {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                let j = Int((state >> 33) % UInt64(i + 1))
                order.swapAt(i, j)
            }
        }
        return order[min(max(index, 0), count - 1)]
    }
}
