import Foundation
import RealityKit
import UIKit

/// The board's physical build: sizes (board units, like everything on the board) and materials.
enum Slab {
    /// From the deck's top (y = 0) to the slab's underside.
    static let thickness: Float = 0.012
    /// The metal rim round the play area.
    static let rim: Float = 0.016
    /// How far the rim stands above the deck.
    static let rimHeight: Float = 0.003
    /// The trench across the middle.
    static let trench: Float = 0.012
    /// One deck plate (the texture's tile) is this square.
    static let plate: Float = 0.12

    /// Your half a little cool, theirs a little warm: enough to tell them apart without neon.
    static let playerTint = UIColor(red: 0.80, green: 0.93, blue: 1.0, alpha: 1)
    static let enemyTint = UIColor(red: 1.0, green: 0.80, blue: 0.80, alpha: 1)

    @MainActor static let bodyMaterial: PhysicallyBasedMaterial = {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: UIColor(red: 0.07, green: 0.08, blue: 0.095, alpha: 1))
        m.roughness = .init(floatLiteral: 0.42)
        m.metallic = .init(floatLiteral: 0.1)
        m.clearcoat = .init(scale: 0.35)
        m.clearcoatRoughness = .init(scale: 0.25)
        return m
    }()

    @MainActor static let rimMaterial: PhysicallyBasedMaterial = {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: UIColor(red: 0.42, green: 0.45, blue: 0.5, alpha: 1))
        m.roughness = .init(floatLiteral: 0.3)
        m.metallic = .init(floatLiteral: 1)
        return m
    }()

    /// Base pads: dark gunmetal, a step lighter than the body.
    @MainActor static let padMaterial: PhysicallyBasedMaterial = {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: UIColor(red: 0.12, green: 0.13, blue: 0.15, alpha: 1))
        m.roughness = .init(floatLiteral: 0.35)
        m.metallic = .init(floatLiteral: 0.85)
        return m
    }()

    @MainActor static let trenchWall: PhysicallyBasedMaterial = {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: UIColor(red: 0.05, green: 0.04, blue: 0.06, alpha: 1))
        m.roughness = .init(floatLiteral: 0.6)
        m.emissiveColor = .init(color: Palette.magenta)
        m.emissiveIntensity = 0.35
        return m
    }()

    /// A dim, opaque line in a side's colour (blended into the deck rather than see-through).
    @MainActor static func laneMaterial(_ color: UIColor) -> UnlitMaterial {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        let k: CGFloat = 0.42
        let base: CGFloat = 0.06
        return Models.glow(UIColor(red: base + (r - base) * k, green: base + (g - base) * k, blue: base + (b - base) * k, alpha: 1))
    }

    /// The deck plates for one half, `width` x `depth`, tiled so plates stay square.
    @MainActor static func deck(tint: UIColor, width: Float, depth: Float) -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        if let textures {
            m.baseColor = .init(tint: tint, texture: .init(textures.albedo))
            m.roughness = .init(scale: 1, texture: .init(textures.roughness))
            m.normal = .init(texture: .init(textures.normal))
            m.textureCoordinateTransform = .init(scale: SIMD2<Float>(width / plate, depth / plate))
        } else {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            tint.getRed(&r, green: &g, blue: &b, alpha: &a)
            m.baseColor = .init(tint: UIColor(red: r * 0.11, green: g * 0.11, blue: b * 0.12, alpha: 1))
            m.roughness = .init(floatLiteral: 0.55)
        }
        m.metallic = .init(floatLiteral: 0.15)
        return m
    }

    /// The baked plate textures (tools/assets/make_board_textures.py), loaded once.
    @MainActor static let textures: (albedo: TextureResource, normal: TextureResource, roughness: TextureResource)? = {
        func load(_ name: String, _ semantic: TextureResource.Semantic) -> TextureResource? {
            guard let image = UIImage(named: name)?.cgImage else { return nil }
            return try? TextureResource(image: image, withName: name, options: .init(semantic: semantic))
        }
        guard let albedo = load("board_albedo", .color), let normal = load("board_normal", .normal),
              let roughness = load("board_rough", .raw) else {
            print("Palmkeep: board textures missing, using flat plates")
            return nil
        }
        return (albedo, normal, roughness)
    }()
}
