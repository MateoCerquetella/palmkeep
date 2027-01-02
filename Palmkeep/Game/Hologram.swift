import RealityKit
import UIKit

/// What's made of light: who you're up against on the brief, the robots under a card you're dragging, a turret that's only drawn
/// so far. Glass in its colour: you see through its armour, its edges catch the light, and its panels and eyes shine.
/// (A shader of our own took the system's renderer down with it the moment it was given a picture. This is RealityKit's own material.)
@MainActor
enum Hologram {
    /// A model's parts, by how bright they are: that tells them apart once they're made of light.
    private static let eye: Float = 2.4, panel: Float = 1.5, armour: Float = 0.32
    /// How much of what's behind it its armour hides.
    private static let covers: Float = 0.62

    /// Makes a model of light, or one that is already another colour.
    static func make(_ entity: Entity, _ color: UIColor) {
        // Its depth is drawn first: you see its near side, and not its insides.
        let group = ModelSortGroup(depthPass: .prePass)
        func paint(_ entity: Entity) {
            if var model = entity.components[ModelComponent.self] {
                model.materials = model.materials.map { light(color, on: $0) }
                entity.components.set(model)
                entity.components.set(ModelSortGroupComponent(group: group, order: 0))
                entity.components.remove(GroundingShadowComponent.self)
            }
            entity.children.forEach(paint)
        }
        paint(entity)
    }

    private static func light(_ color: UIColor, on part: any RealityKit.Material) -> any RealityKit.Material {
        let was = part as? PhysicallyBasedMaterial
        var bright = panel
        if let was {
            switch was.emissiveIntensity {
            case eye, Art.lampHeat: bright = eye
            case panel: bright = panel
            case armour: bright = armour
            default: bright = Art.isAccent(was) ? panel : armour
            }
        }
        var made = PhysicallyBasedMaterial()
        // (Its paint is in the colour it's lit in: a glowing picture would keep its own.)
        made.baseColor = .init(tint: color, texture: bright == armour ? was?.baseColor.texture : nil)
        made.emissiveColor = .init(color: bright == eye ? color.lightened(0.6) : color)
        made.emissiveIntensity = bright
        made.sheen = .init(tint: color)
        made.roughness = 0.25
        made.metallic = 0.0
        made.blending = .transparent(opacity: .init(scale: bright == armour ? covers : 1))
        return made
    }
}
