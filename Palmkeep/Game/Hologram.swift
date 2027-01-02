import Foundation
import RealityKit
import UIKit

/// What's made of light: who you're up against on the brief, the robots under a card you're dragging, a turret that's only drawn
/// so far. You see through it, its edges and its eyes are bright, and lines climb it (the shader: tools/assets/make_hologram.py).
@MainActor
enum Hologram {
    private static var shader: ShaderGraphMaterial?

    /// Called by `Art.preload`. Without it, they're solid and only glow.
    static func load() async {
        for name in ["Hologram", "Plain"] where shader == nil {
            do {
                shader = try await ShaderGraphMaterial(named: "/Root/\(name)", from: "Hologram.usda", in: Bundle.main)
                print("Palmkeep: \(name) is ready (\(shader?.parameterNames ?? []))")
            } catch {
                print("Palmkeep: \(name) in Hologram.usda unavailable (\(error))")
            }
        }
    }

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
        let tint = MaterialParameters.Value.color(color.cgColor)
        if var known = part as? ShaderGraphMaterial {
            try? known.setParameter(name: "tint", value: tint)
            return known
        }
        guard var made = shader else {
            var plain = PhysicallyBasedMaterial()
            plain.baseColor = .init(tint: color.dimmed(0.5))
            plain.emissiveColor = .init(color: color)
            plain.emissiveIntensity = 0.4
            plain.roughness = 0.3
            plain.metallic = 0.0
            return plain
        }
        // Its lamps and eyes shine by themselves, its painted panels a little; the rest shows the paint it has.
        let paint = part as? PhysicallyBasedMaterial
        let lamp: Float = paint.map { $0.emissiveIntensity == Art.lampHeat ? 1 : Art.isAccent($0) ? 0.35 : 0 } ?? 1
        let picture = lamp == 0 ? paint?.baseColor.texture?.resource : nil
        try? made.setParameter(name: "tint", value: tint)
        try? made.setParameter(name: "lamp", value: .float(lamp))
        try? made.setParameter(name: "painted", value: .float(picture == nil ? 0 : 1))
        if let picture { try? made.setParameter(name: "picture", value: .textureResource(picture)) }
        return made
    }
}
