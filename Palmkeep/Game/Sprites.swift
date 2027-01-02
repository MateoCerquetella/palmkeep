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
    /// A shaft of light standing on the deck, and a stretch of the light behind something that flies: pieces laid half a
    /// length apart add up to one even line.
    case beam, streak
    /// Light all along something thin and straight.
    case line
    /// A target drawn on the deck, and what fills it up as a blow comes down on it.
    case mark, fill
    /// An energy shield, the same from everywhere, the storm round a hole in your wall, and what turns inside their gate.
    case bubble, vortex, whirl
    /// A wave racing outward, and a burn mark: both seen from above.
    case ring, scorch
    /// What's under your fist cracks, and there's light in the cracks: seen from above.
    case crack
    /// The dark round the foot of a building, the dark under a robot in a ring of light, and the same in a strong light.
    case shade, stand, lit

    /// Frames across its sheet, and down.
    var across: Int {
        switch self {
        case .blast: return 8
        case .smoke, .arcs: return 4
        case .flash: return 2
        case .glow, .beam, .streak, .line, .mark, .fill, .bubble, .vortex, .whirl, .ring, .scorch, .crack, .shade, .stand, .lit: return 1
        }
    }
    var frames: Int { across * across }
    /// Its frames are a film, not a choice of pictures.
    var plays: Bool { self == .blast || self == .smoke }
    /// Light is added to what's behind it. The others are laid over it, some with a picture for their colour too.
    var isLight: Bool { ![.blast, .smoke, .fill, .ring, .scorch, .shade, .stand, .lit].contains(self) }
    var hasColor: Bool { plays || self == .stand || self == .lit }
}

/// The glow round something thin and straight that stays: a band under tension.
@MainActor
final class Ray {
    let entity = ModelEntity(mesh: Sprites.card(.line, frame: 0), materials: [Models.glow(.white)])

    func paint(_ color: UIColor, strength: Float) {
        guard let light = Sprites.material(.line, tint: color, step: Sprites.step(strength)) else { return }
        entity.model?.materials = [light]
    }

    /// From `a` to `b`, turned about itself to face `eye`.
    func draw(from a: SIMD3<Float>, to b: SIMD3<Float>, width: Float, eye: SIMD3<Float>) {
        let length = max(simd_distance(a, b), 1e-5), way = (b - a) / length
        entity.position = (a + b) / 2
        entity.scale = SIMD3<Float>(width, length, 1)
        let across = simd_cross(way, eye - entity.position)
        guard simd_length(across) > 1e-5 else { return }
        let x = simd_normalize(across)
        entity.orientation = basisRotation(x: x, y: way, z: simd_cross(x, way))
    }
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

    /// Each picture's material, white and at full strength. The looks are copies of it: making one from nothing in the middle of a
    /// fight costs milliseconds.
    private static var bases: [Sprite: UnlitMaterial] = [:]
    private static var opacities: [Sprite: TextureResource] = [:]
    private static var materials: [Look: UnlitMaterial] = [:]
    private static var cards: [Sprite: [MeshResource]] = [:]

    /// How many looks are kept to be used again (harness/Leaks, DemoSoak).
    static var kept: Int { materials.count }

    /// The pictures that are here.
    private(set) static var loadedCount = 0

    /// Called by `Art.preload`. A picture that's missing just isn't drawn.
    static func load() async {
        guard loadedCount == 0 else { return }
        // Unlit, but added to what's behind it.
        var adding = UnlitMaterial.Program.Descriptor()
        adding.blendMode = .add
        adding.applyPostProcessToneMap = false
        let light = await UnlitMaterial.Program(descriptor: adding)
        var bases: [Sprite: UnlitMaterial] = [:], opacities: [Sprite: TextureResource] = [:], count = 0
        for sprite in Sprite.allCases {
            var base: UnlitMaterial
            if sprite.isLight {
                guard let color = await picture("fx_\(sprite.rawValue).jpg", .color) else { continue }
                count += 1
                base = UnlitMaterial(program: light)
                base.color = .init(tint: .white, texture: .init(color))
                base.blending = .transparent(opacity: 1.0)
            } else {
                let color = sprite.hasColor ? await picture("fx_\(sprite.rawValue)_color.jpg", .color) : nil
                guard let opacity = await picture(sprite.hasColor ? "fx_\(sprite.rawValue)_alpha.png" : "fx_\(sprite.rawValue).png", .raw) else { continue }
                count += color == nil ? 1 : 2
                opacities[sprite] = opacity
                base = UnlitMaterial(applyPostProcessToneMap: false)
                base.color = .init(tint: .white, texture: color.map { .init($0) })
                base.blending = .transparent(opacity: .init(scale: 1, texture: .init(opacity)))
            }
            base.writesDepth = false
            base.faceCulling = .none
            bases[sprite] = base
        }
        // All at once: nobody finds half of them.
        (self.bases, self.opacities, loadedCount) = (bases, opacities, count)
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
        guard var made = bases[sprite] else { return nil }
        let strength = Float(step) / Float(steps)
        if let opacity = opacities[sprite] {
            made.color.tint = tint
            made.blending = .transparent(opacity: .init(scale: strength, texture: .init(opacity)))
        } else {
            // Added to what's behind it, black is nothing already: weaker light is only a darker tint.
            let dim = CGFloat(pow(strength, 1 / 2.2))
            made.color.tint = UIColor(red: r * dim, green: g * dim, blue: b * dim, alpha: 1)
        }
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
