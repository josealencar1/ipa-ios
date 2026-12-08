import Foundation
import simd

/// Keyframes copiados de uma propriedade (valor + curvas), sem depender do tipo concreto.
struct CopiedTrack: Equatable {
    var propID: String
    var label: String
    /// Tipo do valor ("Float", "SIMD3<Float>", "RGBA"): só cola em propriedade do mesmo tipo.
    var kind: String
    /// Se veio de um animador: índice dele na camada de origem (para colar no animador equivalente).
    var animatorIndex: Int?
    var propSuffix: String
    /// [Keyframe<V>] em JSON.
    var keys: Data
    var firstTime: Double
    var count: Int
}

/// Área de transferência de keyframes (igual ao Ctrl+C / Ctrl+V do After Effects):
/// colar põe o keyframe mais cedo no cursor e mantém o espaçamento entre todos os copiados.
struct KeyClipboard: Equatable {
    var tracks: [CopiedTrack]
    var earliest: Double
    var totalKeys: Int { tracks.reduce(0) { $0 + $1.count } }
}

extension Track {
    static var kindName: String { String(describing: V.self) }

    func copyKeys(ids: Set<UUID>) -> (data: Data, first: Double, count: Int)? {
        let chosen = keys.filter { ids.contains($0.id) }.sorted { $0.time < $1.time }
        guard let first = chosen.first, let data = try? JSONEncoder().encode(chosen) else { return nil }
        return (data, first.time, chosen.count)
    }

    /// Cola com deslocamento `dt`. Keyframe que cair no mesmo quadro de um existente o substitui.
    /// Retorna os IDs novos.
    @discardableResult
    mutating func pasteKeys(_ data: Data, shift dt: Double) -> [UUID] {
        guard let pasted = try? JSONDecoder().decode([Keyframe<V>].self, from: data) else { return [] }
        var ids: [UUID] = []
        for var k in pasted {
            k.id = UUID()
            k.time = max(0, k.time + dt)
            if let i = keyIndex(near: k.time) { keys.remove(at: i) }
            keys.append(k)
            ids.append(k.id)
        }
        sortKeys()
        return ids
    }
}

extension PropDescriptor {
    var valueKind: String {
        switch access {
        case .float: return Track<Float>.kindName
        case .vec3: return Track<SIMD3<Float>>.kindName
        case .color: return Track<RGBA>.kindName
        }
    }

    func copyKeys(from layer: Layer, ids: Set<UUID>) -> (data: Data, first: Double, count: Int)? {
        switch access {
        case .float(let kp, _, _): return layer[keyPath: kp].copyKeys(ids: ids)
        case .vec3(let kp, _, _): return layer[keyPath: kp].copyKeys(ids: ids)
        case .color(let kp): return layer[keyPath: kp].copyKeys(ids: ids)
        }
    }

    func pasteKeys(into layer: inout Layer, _ data: Data, shift dt: Double) -> [UUID] {
        switch access {
        case .float(let kp, _, _): return layer[keyPath: kp].pasteKeys(data, shift: dt)
        case .vec3(let kp, _, _): return layer[keyPath: kp].pasteKeys(data, shift: dt)
        case .color(let kp): return layer[keyPath: kp].pasteKeys(data, shift: dt)
        }
    }
}

enum KeyClipboardOps {
    /// Copia os keyframes selecionados da camada (de todas as propriedades).
    static func copy(from layer: Layer, ids: Set<UUID>) -> KeyClipboard? {
        var tracks: [CopiedTrack] = []
        let animatorIDs = layer.animators.map { $0.id.uuidString }
        for d in PropertyRegistry.descriptors(for: layer) {
            guard let c = d.copyKeys(from: layer, ids: ids) else { continue }
            var animatorIndex: Int?
            var suffix = d.id
            if let i = animatorIDs.firstIndex(where: { d.id.hasPrefix($0 + "-") }) {
                animatorIndex = i
                suffix = String(d.id.dropFirst(animatorIDs[i].count + 1))
            }
            tracks.append(CopiedTrack(propID: d.id, label: d.label, kind: d.valueKind, animatorIndex: animatorIndex,
                                      propSuffix: suffix, keys: c.data, firstTime: c.first, count: c.count))
        }
        guard let earliest = tracks.map(\.firstTime).min() else { return nil }
        return KeyClipboard(tracks: tracks, earliest: earliest)
    }

    /// Onde colar cada propriedade copiada:
    /// 1) se foi copiada só uma propriedade, na propriedade em foco, se for do mesmo tipo;
    /// 2) senão, na mesma propriedade (ou no animador de mesma posição, para animadores).
    static func target(for c: CopiedTrack, in layer: Layer, single: Bool, focusPropID: String?) -> PropDescriptor? {
        let descs = PropertyRegistry.descriptors(for: layer)
        if single, let f = focusPropID, let d = descs.first(where: { $0.id == f }), d.valueKind == c.kind {
            return d
        }
        if let i = c.animatorIndex {
            guard i < layer.animators.count else { return nil }
            let id = "\(layer.animators[i].id.uuidString)-\(c.propSuffix)"
            return descs.first { $0.id == id && $0.valueKind == c.kind }
        }
        return descs.first { $0.id == c.propID && $0.valueKind == c.kind }
    }

    /// Cola no tempo `time`. Retorna os IDs dos keyframes criados.
    static func paste(_ clip: KeyClipboard, into layer: inout Layer, at time: Double, focusPropID: String?) -> [UUID] {
        let dt = time - clip.earliest
        let single = clip.tracks.count == 1
        var ids: [UUID] = []
        for c in clip.tracks {
            guard let d = target(for: c, in: layer, single: single, focusPropID: focusPropID) else { continue }
            ids += d.pasteKeys(into: &layer, c.keys, shift: dt)
        }
        return ids
    }
}
