import Foundation
import simd

/// Como acessar uma propriedade animável de uma camada.
enum PropAccess {
    case float(WritableKeyPath<Layer, Track<Float>>, ClosedRange<Float>, String)
    case vec3(WritableKeyPath<Layer, Track<SIMD3<Float>>>, ClosedRange<Float>, String)
    case color(WritableKeyPath<Layer, Track<RGBA>>)
}

/// Uma linha da timeline / do inspetor.
struct PropDescriptor: Identifiable {
    let id: String
    let label: String
    let group: String
    let access: PropAccess

    func track(in layer: Layer) -> TrackEditing {
        switch access {
        case .float(let kp, _, _): return layer[keyPath: kp]
        case .vec3(let kp, _, _): return layer[keyPath: kp]
        case .color(let kp): return layer[keyPath: kp]
        }
    }

    func edit(_ layer: inout Layer, _ body: (inout TrackEditing) -> Void) {
        switch access {
        case .float(let kp, _, _):
            var tr: TrackEditing = layer[keyPath: kp]
            body(&tr)
            if let v = tr as? Track<Float> { layer[keyPath: kp] = v }
        case .vec3(let kp, _, _):
            var tr: TrackEditing = layer[keyPath: kp]
            body(&tr)
            if let v = tr as? Track<SIMD3<Float>> { layer[keyPath: kp] = v }
        case .color(let kp):
            var tr: TrackEditing = layer[keyPath: kp]
            body(&tr)
            if let v = tr as? Track<RGBA> { layer[keyPath: kp] = v }
        }
    }
}

enum PropertyRegistry {
    static func descriptors(for layer: Layer) -> [PropDescriptor] {
        var d: [PropDescriptor] = [
            PropDescriptor(id: "position", label: "Posição", group: "Transformar",
                           access: .vec3(\Layer.transform.position, -10...10, "%.2f")),
            PropDescriptor(id: "rotation", label: "Giro", group: "Transformar",
                           access: .vec3(\Layer.transform.rotation, -360...360, "%.0f°")),
            PropDescriptor(id: "scale", label: "Escala", group: "Transformar",
                           access: .vec3(\Layer.transform.scale, 0...400, "%.0f%%")),
            PropDescriptor(id: "opacity", label: "Opacidade", group: "Transformar",
                           access: .float(\Layer.transform.opacity, 0...100, "%.0f%%")),
            PropDescriptor(id: "anchor", label: "Ancoragem", group: "Transformar",
                           access: .vec3(\Layer.transform.anchor, -3...3, "%.2f")),
            PropDescriptor(id: "color", label: "Cor", group: "Aparência",
                           access: .color(\Layer.look.color)),
            PropDescriptor(id: "extrusion", label: "Profundidade", group: "Aparência",
                           access: .float(\Layer.look.extrusion, 0.001...1, "%.3f")),
        ]
        // Efeitos: aparecem na timeline quando ligados (ou se já têm keyframes).
        let fx = layer.effects
        if fx.blur.enabled || fx.blur.amount.isAnimated {
            d.append(PropDescriptor(id: "fx-blur", label: "Desfoque", group: "Efeitos",
                                    access: .float(\Layer.effects.blur.amount, 0...120, "%.0f px")))
        }
        if fx.glow.enabled || fx.glow.radius.isAnimated || fx.glow.intensity.isAnimated || fx.glow.color.isAnimated {
            d.append(PropDescriptor(id: "fx-glowRadius", label: "Brilho: raio", group: "Efeitos",
                                    access: .float(\Layer.effects.glow.radius, 0...150, "%.0f px")))
            d.append(PropDescriptor(id: "fx-glowIntensity", label: "Brilho: força", group: "Efeitos",
                                    access: .float(\Layer.effects.glow.intensity, 0...400, "%.0f%%")))
            if !fx.glow.useLayerColor {
                d.append(PropDescriptor(id: "fx-glowColor", label: "Brilho: cor", group: "Efeitos",
                                        access: .color(\Layer.effects.glow.color)))
            }
        }
        let sh = fx.shadow
        if sh.enabled || sh.opacity.isAnimated || sh.distance.isAnimated || sh.direction.isAnimated
            || sh.softness.isAnimated || sh.color.isAnimated {
            d.append(PropDescriptor(id: "fx-shadowOpacity", label: "Sombra: opacidade", group: "Efeitos",
                                    access: .float(\Layer.effects.shadow.opacity, 0...100, "%.0f%%")))
            d.append(PropDescriptor(id: "fx-shadowDistance", label: "Sombra: distância", group: "Efeitos",
                                    access: .float(\Layer.effects.shadow.distance, 0...200, "%.0f px")))
            d.append(PropDescriptor(id: "fx-shadowDirection", label: "Sombra: direção", group: "Efeitos",
                                    access: .float(\Layer.effects.shadow.direction, 0...360, "%.0f°")))
            d.append(PropDescriptor(id: "fx-shadowSoftness", label: "Sombra: suavidade", group: "Efeitos",
                                    access: .float(\Layer.effects.shadow.softness, 0...100, "%.0f px")))
            d.append(PropDescriptor(id: "fx-shadowColor", label: "Sombra: cor", group: "Efeitos",
                                    access: .color(\Layer.effects.shadow.color)))
        }
        for (i, a) in layer.animators.enumerated() {
            let p = a.id.uuidString
            let g = a.name
            d.append(PropDescriptor(id: "\(p)-start", label: "Início", group: g,
                                    access: .float(\Layer.animators[i].start, -100...200, "%.0f%%")))
            d.append(PropDescriptor(id: "\(p)-end", label: "Fim", group: g,
                                    access: .float(\Layer.animators[i].end, -100...200, "%.0f%%")))
            d.append(PropDescriptor(id: "\(p)-offset", label: "Deslocamento", group: g,
                                    access: .float(\Layer.animators[i].offset, -200...200, "%.0f%%")))
            d.append(PropDescriptor(id: "\(p)-amount", label: "Quantidade", group: g,
                                    access: .float(\Layer.animators[i].amount, 0...100, "%.0f%%")))
            d.append(PropDescriptor(id: "\(p)-position", label: "Posição", group: g,
                                    access: .vec3(\Layer.animators[i].position, -3...3, "%.2f")))
            d.append(PropDescriptor(id: "\(p)-rotation", label: "Giro", group: g,
                                    access: .vec3(\Layer.animators[i].rotation, -360...360, "%.0f°")))
            d.append(PropDescriptor(id: "\(p)-scale", label: "Escala", group: g,
                                    access: .vec3(\Layer.animators[i].scale, 0...400, "%.0f%%")))
            d.append(PropDescriptor(id: "\(p)-opacity", label: "Opacidade", group: g,
                                    access: .float(\Layer.animators[i].opacity, 0...100, "%.0f%%")))
            d.append(PropDescriptor(id: "\(p)-tracking", label: "Espaçamento", group: g,
                                    access: .float(\Layer.animators[i].tracking, -500...1500, "%.0f")))
            if a.useFillColor {
                d.append(PropDescriptor(id: "\(p)-fill", label: "Cor", group: g,
                                        access: .color(\Layer.animators[i].fillColor)))
            }
        }
        return d
    }

    static func descriptor(id: String, in layer: Layer) -> PropDescriptor? {
        descriptors(for: layer).first { $0.id == id }
    }
}
