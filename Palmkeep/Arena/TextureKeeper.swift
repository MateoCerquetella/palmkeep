#if targetEnvironment(simulator)
import SwiftUI
import RealityKit

/// For the pictures CI takes in the simulator; a headset's build has none of this. The simulator drops a texture that nothing has
/// drawn for a few seconds and then shows it black: every robot in a second fight. (Its Metal driver doesn't say what it dropped:
/// https://developer.apple.com/forums/thread/694134.) So every picture the models and effects wear is on a speck a tenth of a
/// millimetre across that's drawn all the time, from the moment it's loaded. The specks are solid and side by side: one too faint to
/// see, or on an `AnchorEntity(.head)`, didn't count.
@MainActor
final class TextureKeeper {
    let root = Entity()
    private var loaded = 0
    private var models: Set<String> = []
    private var effects = false

    init() {
        root.name = "textureKeeper"
        root.scale = SIMD3<Float>(repeating: 1e-4)
    }

    /// Every frame: takes in what has loaded, and moves to a new board, onto the metal edge to your left, above everything on it.
    func update(board: Entity? = nil) {
        if let board, root.parent !== board {
            root.position = SIMD3<Float>(-(Layout.halfWidth + Slab.rim / 2), 0.0048, 0.1)
            root.orientation = simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0))
            board.addChild(root)
        }
        let now = Art.loadedCount + Sprites.loadedCount + City.pictures.count + Halo.made.count
        guard now != loaded else { return }
        loaded = now
        for name in Art.names where !models.contains(name) {
            guard let model = Art.instance(name) else { continue }
            models.insert(name)
            // Pictures are told apart by address, so they all have to be around at once: a freed one's address is used again.
            let materials = Self.textured(model)
            let pictures = materials.map { [$0.baseColor.texture?.resource, $0.emissiveColor.texture?.resource] }
            for (k, material) in materials.enumerated() where !pictures[..<k].contains(where: { zip($0, pictures[k]).allSatisfy { $0 === $1 } }) {
                hold(Models.box(1, 1, 1), material)
            }
        }
        for (name, picture) in City.pictures.merging(Halo.made, uniquingKeysWith: { city, _ in city }) where !models.contains(name) {
            models.insert(name)
            var flat = UnlitMaterial(applyPostProcessToneMap: false)
            flat.color = .init(tint: .white, texture: .init(picture))
            hold(Models.box(1, 1, 1), flat)
        }
        if !effects, Sprites.loadedCount > 0 {
            effects = true
            for sprite in Sprite.allCases {
                guard let material = Sprites.material(sprite, tint: .white, step: Sprites.step(1)) else { continue }
                hold(Sprites.card(sprite, frame: 0), material)
            }
        }
    }

    /// Into the top left corner of the simulator's picture (54 degrees high): a close-up leaves the board's edge out.
    func stay(inSightOf viewer: (eye: SIMD3<Float>, look: SIMD3<Float>)) {
        let ahead = simd_normalize(viewer.look.flat), up = SIMD3<Float>(0, 1, 0)
        root.setPosition(viewer.eye + (ahead - simd_cross(ahead, up) * 0.84 + up * 0.47) * 0.25, relativeTo: nil)
        root.setOrientation(yawRotation(atan2(-ahead.x, -ahead.z)), relativeTo: nil)
        root.setScale(SIMD3<Float>(repeating: 5e-5), relativeTo: nil)
    }

    private static func textured(_ entity: Entity) -> [PhysicallyBasedMaterial] {
        (entity.components[ModelComponent.self]?.materials ?? []).compactMap { $0 as? PhysicallyBasedMaterial }
            .filter { $0.baseColor.texture != nil || $0.emissiveColor.texture != nil } + entity.children.flatMap(textured)
    }

    private func hold(_ mesh: MeshResource, _ material: any RealityKit.Material) {
        let k = root.children.count
        Models.add(root, mesh, material, at: SIMD3<Float>(Float(k % 8) - 3.5, Float(k / 8) - 3.5, 0) * 1.4)
    }
}

/// The launcher's, for while no board is up. In front of the window's panel: nothing behind that is drawn.
struct KeepTextures: View {
    @State private var updates: EventSubscription?

    var body: some View {
        RealityView { content in
            let keeper = TextureKeeper()
            content.add(keeper.root)
            updates = content.subscribe(to: SceneEvents.Update.self) { _ in MainActor.assumeIsolated { keeper.update() } }
        }
        .frame(width: 4, height: 4)
        .frame(depth: 4)
        .offset(z: 8)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
#endif
