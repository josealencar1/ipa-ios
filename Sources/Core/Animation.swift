import Foundation
import simd

// MARK: - Valores interpoláveis

/// Tipos que podem ser animados por keyframes. (Não usar o nome "Animatable": colide com o SwiftUI.)
protocol Interpolatable: Codable, Equatable {
    static func mix(_ a: Self, _ b: Self, _ t: Float) -> Self
}

extension Float: Interpolatable {
    static func mix(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
}

extension SIMD3: Interpolatable where Scalar == Float {
    static func mix(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ t: Float) -> SIMD3<Float> { a + (b - a) * t }
}

extension RGBA: Interpolatable {
    static func mix(_ a: RGBA, _ b: RGBA, _ t: Float) -> RGBA {
        RGBA(r: a.r + (b.r - a.r) * t, g: a.g + (b.g - a.g) * t,
             b: a.b + (b.b - a.b) * t, a: a.a + (b.a - a.a) * t)
    }
}

// MARK: - Curva bezier (igual ao "cubic-bezier" / influência do After Effects)

enum CubicBezier {
    /// y para um x em [0,1] na curva com pontos (0,0) (x1,y1) (x2,y2) (1,1).
    static func solve(x1: Double, y1: Double, x2: Double, y2: Double, x: Double) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        let ax1 = min(max(x1, 0), 1)
        let ax2 = min(max(x2, 0), 1)
        if abs(ax1 - y1) < 1e-9 && abs(ax2 - y2) < 1e-9 { return x }   // linear

        func bx(_ s: Double) -> Double {
            let m = 1 - s
            return 3 * m * m * s * ax1 + 3 * m * s * s * ax2 + s * s * s
        }
        func dbx(_ s: Double) -> Double {
            let m = 1 - s
            return 3 * m * m * ax1 + 6 * m * s * (ax2 - ax1) + 3 * s * s * (1 - ax2)
        }
        func by(_ s: Double) -> Double {
            let m = 1 - s
            return 3 * m * m * s * y1 + 3 * m * s * s * y2 + s * s * s
        }

        var s = x
        for _ in 0..<8 {
            let f = bx(s) - x
            if abs(f) < 1e-7 { return by(s) }
            let d = dbx(s)
            if abs(d) < 1e-6 { break }
            s = min(max(s - f / d, 0), 1)
        }
        var lo = 0.0, hi = 1.0
        s = x
        for _ in 0..<40 {
            let f = bx(s)
            if abs(f - x) < 1e-7 { break }
            if f < x { lo = s } else { hi = s }
            s = (lo + hi) / 2
        }
        return by(s)
    }
}

// MARK: - Keyframes e trilhas

/// Keyframe estilo After Effects. A curva do trecho entre A e B usa a "saída" de A e a "entrada" de B.
/// easeOut/easeIn = influência (0 = linear, 0,333 = Easy Ease). easeOutY/easeInY permitem
/// antecipação/overshoot no editor de curvas.
struct Keyframe<V: Interpolatable>: Codable, Equatable, Identifiable {
    var id = UUID()
    var time: Double
    var value: V
    var hold = false
    var easeOut: Double = 0
    var easeOutY: Double = 0
    var easeIn: Double = 0
    var easeInY: Double = 0
}

struct Track<V: Interpolatable>: Codable, Equatable {
    /// Valor quando não há keyframes ("cronômetro" desligado).
    var base: V
    /// Sempre ordenados por tempo.
    var keys: [Keyframe<V>] = []

    init(_ value: V) { base = value }

    var isAnimated: Bool { !keys.isEmpty }

    func value(at t: Double) -> V {
        guard let first = keys.first else { return base }
        if keys.count == 1 || t <= first.time { return first.value }
        let last = keys[keys.count - 1]
        if t >= last.time { return last.value }
        var lo = 0
        var hi = keys.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if keys[mid].time <= t { lo = mid } else { hi = mid }
        }
        let a = keys[lo]
        let b = keys[hi]
        if a.hold { return a.value }
        let u = (t - a.time) / max(b.time - a.time, 1e-9)
        let e = CubicBezier.solve(x1: a.easeOut, y1: a.easeOutY, x2: 1 - b.easeIn, y2: 1 - b.easeInY, x: u)
        return V.mix(a.value, b.value, Float(e))
    }

    /// Comportamento do After Effects: com cronômetro ligado, mudar o valor cria/atualiza keyframe
    /// no tempo atual; desligado, muda o valor fixo.
    mutating func setValue(_ v: V, at t: Double) {
        if keys.isEmpty { base = v } else { setKey(v, at: t) }
    }

    mutating func setKey(_ v: V, at t: Double) {
        if let i = keyIndex(near: t) {
            keys[i].value = v
        } else {
            var k = Keyframe(time: t, value: v)
            // herda a suavização dos vizinhos para não quebrar o movimento
            if let prev = keys.last(where: { $0.time < t }) {
                k.easeIn = prev.easeOut; k.easeOut = prev.easeOut
            }
            keys.append(k)
            keys.sort { $0.time < $1.time }
        }
    }

    func keyIndex(near t: Double, tolerance: Double = 1.0 / 240.0) -> Int? {
        keys.firstIndex { abs($0.time - t) < tolerance }
    }

    mutating func sortKeys() { keys.sort { $0.time < $1.time } }
}

// MARK: - Edição genérica (para a timeline tratar qualquer trilha do mesmo jeito)

struct KeyInfo: Equatable, Identifiable {
    var id: UUID
    var time: Double
    var hold: Bool
    var easeOut: Double
    var easeOutY: Double
    var easeIn: Double
    var easeInY: Double
}

enum EasePreset: String, CaseIterable, Identifiable {
    case linear, easyEase, easeIn, easeOut, hold
    var id: String { rawValue }
    var label: String {
        switch self {
        case .linear: return "Linear"
        case .easyEase: return "Suave"
        case .easeIn: return "Suave entrada"
        case .easeOut: return "Suave saída"
        case .hold: return "Congelar"
        }
    }
}

protocol TrackEditing {
    var isAnimated: Bool { get }
    var keyInfos: [KeyInfo] { get }
    mutating func toggleAnimation(at t: Double)
    mutating func toggleKey(at t: Double)
    mutating func removeKey(id: UUID)
    mutating func moveKey(id: UUID, to t: Double)
    mutating func shiftAll(by dt: Double)
    mutating func setKeyInfo(_ info: KeyInfo)
    mutating func applyEase(_ preset: EasePreset, keyID: UUID)
    mutating func scaleTimes(from origin: Double, factor: Double)
}

extension Track: TrackEditing {
    var keyInfos: [KeyInfo] {
        keys.map { KeyInfo(id: $0.id, time: $0.time, hold: $0.hold, easeOut: $0.easeOut,
                           easeOutY: $0.easeOutY, easeIn: $0.easeIn, easeInY: $0.easeInY) }
    }

    mutating func toggleAnimation(at t: Double) {
        if keys.isEmpty {
            keys = [Keyframe(time: t, value: base)]
        } else {
            base = value(at: t)
            keys.removeAll()
        }
    }

    mutating func toggleKey(at t: Double) {
        if let i = keyIndex(near: t) {
            let v = value(at: t)
            keys.remove(at: i)
            if keys.isEmpty { base = v }
        } else {
            setKey(value(at: t), at: t)
        }
    }

    mutating func removeKey(id: UUID) {
        guard let i = keys.firstIndex(where: { $0.id == id }) else { return }
        let v = keys[i].value
        keys.remove(at: i)
        if keys.isEmpty { base = v }
    }

    mutating func moveKey(id: UUID, to t: Double) {
        guard let i = keys.firstIndex(where: { $0.id == id }) else { return }
        keys[i].time = max(0, t)
        sortKeys()
    }

    mutating func shiftAll(by dt: Double) {
        for i in keys.indices { keys[i].time = max(0, keys[i].time + dt) }
    }

    mutating func scaleTimes(from origin: Double, factor: Double) {
        for i in keys.indices { keys[i].time = max(0, origin + (keys[i].time - origin) * factor) }
        sortKeys()
    }

    mutating func setKeyInfo(_ info: KeyInfo) {
        guard let i = keys.firstIndex(where: { $0.id == info.id }) else { return }
        keys[i].hold = info.hold
        keys[i].easeOut = min(max(info.easeOut, 0), 1)
        keys[i].easeOutY = info.easeOutY
        keys[i].easeIn = min(max(info.easeIn, 0), 1)
        keys[i].easeInY = info.easeInY
        if abs(keys[i].time - info.time) > 1e-9 {
            keys[i].time = max(0, info.time)
            sortKeys()
        }
    }

    mutating func applyEase(_ preset: EasePreset, keyID: UUID) {
        guard let i = keys.firstIndex(where: { $0.id == keyID }) else { return }
        let easy = 1.0 / 3.0
        switch preset {
        case .linear:
            keys[i].hold = false
            keys[i].easeIn = 0; keys[i].easeOut = 0; keys[i].easeInY = 0; keys[i].easeOutY = 0
        case .easyEase:
            keys[i].hold = false
            keys[i].easeIn = easy; keys[i].easeOut = easy; keys[i].easeInY = 0; keys[i].easeOutY = 0
        case .easeIn:
            keys[i].hold = false
            keys[i].easeIn = easy; keys[i].easeInY = 0
        case .easeOut:
            keys[i].hold = false
            keys[i].easeOut = easy; keys[i].easeOutY = 0
        case .hold:
            keys[i].hold = true
        }
    }
}

// MARK: - Wiggle determinístico (expressão "wiggle(freq, amp)" do AE)

enum Wiggle {
    /// Ruído suave e determinístico em [-1, 1] por eixo, para frequência 1 Hz em t.
    static func noise(_ t: Double, seed: Int) -> SIMD3<Float> {
        func n(_ s: Double) -> Float {
            let a = sin(t * 1.000 * 2 * .pi + s * 12.9898)
            let b = sin(t * 2.137 * 2 * .pi + s * 78.233) * 0.5
            let c = sin(t * 3.791 * 2 * .pi + s * 37.719) * 0.25
            return Float((a + b + c) / 1.75)
        }
        let s = Double(seed)
        return SIMD3<Float>(n(s + 1), n(s + 2), n(s + 3))
    }
}
