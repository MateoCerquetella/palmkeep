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

    /// Your half and theirs without the arena's picture, which has both painted in (tools/assets/arena_paint.py).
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

    /// How far the painted edge of the docks reaches in from the board's sides.
    static let edgeBand: Float = 0.012

    /// The deck, wearing its arena's picture (`sheet` puts it in place).
    @MainActor static func deck(_ skin: Textures) -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(texture: .init(skin.albedo))
        m.roughness = .init(scale: 1, texture: .init(skin.roughness))
        m.normal = .init(texture: .init(skin.normal))
        if let glow = skin.glow {
            // Only the picture: a colour is added to it, and white lit up the whole floor.
            m.emissiveColor = .init(texture: .init(glow))
            m.emissiveIntensity = 1
        }
        m.metallic = .init(floatLiteral: 0.15)
        return m
    }

    /// A deck that has no picture.
    @MainActor static func plain(_ tint: UIColor) -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        tint.getRed(&r, green: &g, blue: &b, alpha: &a)
        m.baseColor = .init(tint: UIColor(red: r * 0.11, green: g * 0.11, blue: b * 0.12, alpha: 1))
        m.roughness = .init(floatLiteral: 0.55)
        m.metallic = .init(floatLiteral: 0.15)
        return m
    }

    /// The part of the slab that's one side's: its floor and its rim.
    static func half(_ team: Team) -> String { "half\(team.rawValue)" }

    /// Puts out every light in one side's half. Returns what it wore, for the next fight.
    @MainActor static func putOut(_ half: Entity) -> Art.Look {
        let own = Art.look(of: half)
        for part in half.children {
            guard part.name == "floor", var model = part.components[ModelComponent.self] else {
                Art.tint(part, to: Palette.deck)
                continue
            }
            model.materials = model.materials.map { material in
                guard var floor = material as? PhysicallyBasedMaterial else { return material }
                floor.emissiveIntensity = 0
                return floor
            }
            part.components.set(model)
        }
        return own
    }

    /// The docks' painted edge: a tile ten times as long as it's wide, over and over.
    @MainActor static func edge(_ skin: Textures, length: Float) -> PhysicallyBasedMaterial {
        var m = deck(skin)
        m.textureCoordinateTransform = .init(scale: SIMD2<Float>((length / (10 * edgeBand)).rounded(), 1))
        return m
    }

    /// The square an arena's picture covers, its middle the board's: the widest board there is. A narrower one shows
    /// less of it.
    static let skinSize: Float = 0.72

    /// A flat strip of deck across the board from `near` to `far` (z), lying at y = 0, with the arena's picture in place on it.
    @MainActor static func sheet(width: Float, from far: Float, to near: Float) -> MeshResource {
        let x = width / 2
        let corners = [SIMD3<Float>(-x, 0, near), SIMD3<Float>(x, 0, near), SIMD3<Float>(x, 0, far), SIMD3<Float>(-x, 0, far)]
        var d = MeshDescriptor(name: "deck")
        d.positions = MeshBuffers.Positions(corners)
        d.normals = MeshBuffers.Normals(Array(repeating: SIMD3<Float>(0, 1, 0), count: 4))
        // The picture seen from above: its right is +x, its top their end.
        d.tangents = MeshBuffers.Tangents(Array(repeating: SIMD3<Float>(1, 0, 0), count: 4))
        d.bitangents = MeshBuffers.Tangents(Array(repeating: SIMD3<Float>(0, 0, -1), count: 4))
        d.textureCoordinates = MeshBuffers.TextureCoordinates(corners.map { SIMD2<Float>($0.x / skinSize + 0.5, 0.5 - $0.z / skinSize) })
        d.primitives = .triangles([0, 1, 2, 0, 2, 3])
        return (try? MeshResource.generate(from: [d])) ?? .generatePlane(width: width, depth: near - far)
    }

    typealias Textures = (albedo: TextureResource, normal: TextureResource, roughness: TextureResource, glow: TextureResource?)

    /// What the board on the table wears, or the next one will: loading takes long enough to be noticed when you let go of a corner,
    /// and two arenas at once would take too much memory.
    @MainActor private static var worn: [String: Textures] = [:]

    /// Reads an arena's pictures while there's time. Its board then goes up without stopping the game for them (0.2 to 0.5 s).
    @MainActor static func fetch(_ arena: MapLayout) async {
        #if !targetEnvironment(simulator)
        for skin in [arena.skin] + (arena == .docks ? ["edge"] : []) where worn[skin] == nil {
            func load(_ part: String, _ semantic: TextureResource.Semantic) async -> TextureResource? {
                guard let image = picture(skin, part) else { return nil }
                return try? await TextureResource(image: image, options: .init(semantic: semantic))
            }
            guard let albedo = await load("albedo", .color), let normal = await load("normal", .normal), let roughness = await load("rough", .raw) else { return }
            let made = (albedo, normal, roughness, await load("glow", .color))
            // Its board couldn't wait, and has read its own.
            if worn[skin] == nil { keep(made, as: skin) }
        }
        #endif
    }

    /// An arena's floor (tools/assets/own_arena.py), or the docks' painted edge.
    @MainActor static func loadTextures(_ skin: String) -> Textures? {
        #if !targetEnvironment(simulator)
        // (The simulator would show them black: see `TextureKeeper`. There every slab loads its own.)
        if let ready = worn[skin] { return ready }
        #endif
        func load(_ part: String, _ semantic: TextureResource.Semantic) -> TextureResource? {
            picture(skin, part).flatMap { try? TextureResource(image: $0, options: .init(semantic: semantic)) }
        }
        guard let albedo = load("albedo", .color), let normal = load("normal", .normal), let roughness = load("rough", .raw) else {
            print("Palmkeep: deck \(skin) missing, using a flat one")
            return nil
        }
        let made = (albedo, normal, roughness, load("glow", .color))
        keep(made, as: skin)
        return made
    }

    @MainActor private static func picture(_ skin: String, _ part: String) -> CGImage? { UIImage(named: "deck_\(skin)_\(part).jpg")?.cgImage }

    @MainActor private static func keep(_ made: Textures, as skin: String) {
        if skin != "edge" { worn = [:] }
        worn[skin] = made
    }
}
