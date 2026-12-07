import RealityKit
import UIKit

/// Um texto 3D na cena.
/// Hierarquia: pivot (posição/orientação no mundo) > root (giro + escala) > animNode (animação) > model + frame
final class TextItem {
    let pivot = Entity()
    let root = Entity()
    let animNode = Entity()
    let model = ModelEntity()
    let frame = Entity()

    var text = "SEU TEXTO"
    var color = UIColor.white
    var depth: Float = 0.02
    var fontIndex = 0
    var materialIndex = 0
    var animIndex = 0
    var yaw: Float = 0      // radianos
    var scale: Float = 1
    var textSize = SIMD3<Float>(0.3, 0.1, 0.02)

    init() {
        pivot.addChild(root)
        root.addChild(animNode)
        animNode.addChild(model)
        animNode.addChild(frame)
        frame.isEnabled = false
    }
}
