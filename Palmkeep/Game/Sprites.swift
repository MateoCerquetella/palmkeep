import Foundation
import RealityKit
import UIKit
import simd

/// The pictures explosions, smoke and sparks are made of (tools/assets/render_fx.py). Some are sheets of frames, which
/// `Effects` plays on a card.
enum Sprite: String, CaseIterable {
    /// A fireball that rolls up and turns to smoke.
    case blast
    /// One puff coming apart, pale, to be tinted.
    case smoke
    /// Electricity: any frame can follow any other.
    case arcs
    /// Four different muzzle flashes.
    case flash
    case glow
    /// A shaft of light standing on the deck.
    case beam
    /// An energy shield, the same from everywhere, and the storm round a hole in your wall.
    case bubble, vortex
    /// Dust racing outward, and a burn mark: both seen from above.
    case ring, scorch

    /// Frames across its sheet, and down.
    var across: Int {
        switch self {
        case .blast: return 8
        case .smoke, .arcs: return 4
        case .flash: return 2
        case .glow, .beam, .bubble, .vortex, .ring, .scorch: return 1
        }
    }
    var frames: Int { across * across }
    /// Its frames are a film, not a choice of pictures.
    var plays: Bool { self == .blast || self == .smoke }
    /// Light is added to what's behind it. The others are laid over it.
    var isLight: Bool { self != .blast && self != .smoke && self != .ring && self != .scorch }
}

@MainActor
enum Sprites {
    /// How strong a picture can be drawn, in steps: each is a material of its own, made once.
    private static let steps = 8
    static func step(_ strength: Float) -> Int { min(max(Int((strength * Float(steps)).rounded()), 0), steps) }

    private struct Look: Hashable {
        let sprite: Sprite
        let tint: UInt32
        let step: Int
    }

    private static var colors: [Sprite: TextureResource] = [:]
    private static var opacities: [Sprite: TextureResource] = [:]
    /// Unlit, but added to what's behind it.
    private static var light: UnlitMaterial?
    private static var materials: [Look: UnlitMaterial] = [:]
    private static var cards: [Sprite: [MeshResource]] = [:]

    static var loadedCount: Int { colors.count + opacities.count }

    /// Called by `Art.preload`. A picture that's missing just isn't drawn.
    static func load() async {
        guard loadedCount == 0 else { return }
        var adding = UnlitMaterial.Program.Descriptor()
        adding.blendMode = .add
        adding.applyPostProcessToneMap = false
        let light = UnlitMaterial(program: await UnlitMaterial.Program(descriptor: adding))
        var colors: [Sprite: TextureResource] = [:], opacities: [Sprite: TextureResource] = [:]
        for sprite in Sprite.allCases {
            if sprite.isLight {
                colors[sprite] = await picture("fx_\(sprite.rawValue).jpg", .color)
            } else {
                if sprite.plays { colors[sprite] = await picture("fx_\(sprite.rawValue)_color.jpg", .color) }
                opacities[sprite] = await picture(sprite.plays ? "fx_\(sprite.rawValue)_alpha.png" : "fx_\(sprite.rawValue).png", .raw)
            }
        }
        // All at once: a material made from half of them would be kept.
        (self.light, self.colors, self.opacities) = (light, colors, opacities)
    }

    private static func picture(_ file: String, _ semantic: TextureResource.Semantic) async -> TextureResource? {
        guard let image = UIImage(named: file)?.cgImage else {
            print("Palmkeep: \(file) missing")
            return nil
        }
        do {
            return try await TextureResource(image: image, withName: file, options: .init(semantic: semantic))
        } catch {
            print("Palmkeep: \(file) didn't load: \(error)")
            return nil
        }
    }

    /// `step`: from `step(_:)`.
    static func material(_ sprite: Sprite, tint: UIColor, step: Int) -> UnlitMaterial? {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        tint.getRed(&r, green: &g, blue: &b, alpha: &a)
        let look = Look(sprite: sprite, tint: UInt32(r * 255) << 16 | UInt32(g * 255) << 8 | UInt32(b * 255), step: step)
        if let known = materials[look] { return known }
        let strength = Float(step) / Float(steps)
        var made: UnlitMaterial
        if sprite.isLight, let light, let color = colors[sprite] {
            // Added to what's behind it, black is nothing already: weaker light is only a darker tint.
            let dim = CGFloat(pow(strength, 1 / 2.2))
            made = light
            made.color = .init(tint: UIColor(red: r * dim, green: g * dim, blue: b * dim, alpha: 1), texture: .init(color))
            made.blending = .transparent(opacity: 1.0)
        } else {
            guard let opacity = opacities[sprite] ?? colors[sprite] else { return nil }
            made = UnlitMaterial(applyPostProcessToneMap: false)
            made.color = .init(tint: tint, texture: colors[sprite].map { .init($0) })
            made.blending = .transparent(opacity: .init(scale: strength, texture: .init(opacity)))
        }
        made.writesDepth = false
        made.faceCulling = .none
        materials[look] = made
        return made
    }

    /// A card a metre across, facing +z, that shows one frame. (A beam stands on its foot, the others are centred.)
    /// The frame is in the mesh rather than in the material, so playing a sheet makes no new materials.
    static func card(_ sprite: Sprite, frame: Int) -> MeshResource {
        if let made = cards[sprite] { return made[frame] }
        let n = sprite.across
        let made = (0..<sprite.frames).map { k -> MeshResource in
            let corners: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)]
            // Rows run from the top of the picture, texture coordinates from its bottom.
            let cell = SIMD2<Float>(Float(k % n), Float(n - 1 - k / n))
            var d = MeshDescriptor(name: "fx-\(sprite.rawValue)-\(k)")
            d.positions = MeshBuffers.Positions(corners.map { SIMD3<Float>($0.x - 0.5, sprite == .beam ? $0.y : $0.y - 0.5, 0) })
            d.normals = MeshBuffers.Normals(Array(repeating: SIMD3<Float>(0, 0, 1), count: 4))
            d.textureCoordinates = MeshBuffers.TextureCoordinates(corners.map { ($0 + cell) / Float(n) })
            d.primitives = .triangles([0, 1, 2, 0, 2, 3])
            return (try? MeshResource.generate(from: [d])) ?? .generatePlane(width: 1, height: 1)
        }
        cards[sprite] = made
        return made[frame]
    }

    /// Every card there is, with its picture: to be put in the scene before they're needed.
    static func samples() -> [(mesh: MeshResource, material: UnlitMaterial)] {
        Sprite.allCases.flatMap { sprite -> [(mesh: MeshResource, material: UnlitMaterial)] in
            guard let material = material(sprite, tint: .white, step: steps) else { return [] }
            return (0..<sprite.frames).map { (card(sprite, frame: $0), material) }
        }
    }
}
