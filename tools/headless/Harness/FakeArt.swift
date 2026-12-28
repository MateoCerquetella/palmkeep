import RealityKit
import simd

/// Stand-ins for the authored USDZ models, built with the same structure Blender exports:
/// file root -> "root" (rotated -90° about X, i.e. Z-up -> Y-up) -> model -> named joints,
/// joint positions in Blender's Z-up frame. This exercises Art/Rig exactly as on device,
/// including the axis conversion, without a USDZ loader.
@MainActor
enum FakeArt {
    /// Rest pose of every joint, per asset, so snapshots can export how far each joint moved.
    static var rest: [String: [String: (rotation: simd_quatf, position: SIMD3<Float>)]] = [:]

    static func install() {
        // The characters are skinned (tools/assets/import_kaykit.py): one mesh, one animation
        // timeline carrying every clip, which the game trims per ArtClips.
        for name in ArtClips.table.keys.sorted() {
            let file = model(name, joints: [])
            let end = ArtClips.table[name]?.values.map(\.end).max() ?? 1
            file.availableAnimations = [AnimationResource(definition: HeadlessClip(name: "timeline", duration: end))]
            Art.install(file, as: name)
        }
        // The turret's gun swivels on its own joint.
        Art.install(model("Turret", joints: [("TurretHead", nil, SIMD3(0, 0, 0.02), .zero)]), as: "Turret")
        // Each core has a crystal that turns.
        for name in ["Core", "EnemyCore"] {
            Art.install(model(name, joints: [("CoreSpin", nil, SIMD3(0, 0, 0.045), .zero)]), as: name)
        }
        // Each gunship has two fans that turn.
        for name in ["ShipPlayer", "ShipEnemy"] {
            Art.install(model(name, joints: [("FanL", nil, SIMD3(-0.02, -0.004, 0.001), .zero), ("FanR", nil, SIMD3(0.02, -0.004, 0.001), .zero)]), as: name)
        }
        for name in ["GunTower", "EnemyTower", "Wreck", "Shadow"]
            + Art.propNames {
            Art.install(model(name, joints: (pieces[name] ?? []).map { ($0, nil, SIMD3(0.01, 0, 0), .zero) }), as: name)
        }
    }

    /// The files that carry several pieces, taken out one by one (`Models.piece`).
    static let pieces = ["BoardRim": ["RimBar", "RimCorner", "RimBlock", "RimMid", "MidSeam"],
                         "ArenaHeights": ["Bridge", "GapLip", "GapWall"],
                         "ArenaCore": ["ShaftCollar", "ReactorHall", "ReactorCore"]]

    /// joints: (name, parent joint or nil for the model root, Blender-space position, XYZ euler radians)
    private static func model(_ name: String, rootName: String? = nil,
                              joints: [(String, String?, SIMD3<Float>, SIMD3<Float>)]) -> Entity {
        let file = Entity()
        file.name = "asset:" + name
        let root = Entity()
        root.name = "root"
        root.orientation = simd_quatf(angle: -.pi / 2, axis: SIMD3(1, 0, 0))
        file.addChild(root)
        let top = Entity()
        top.name = rootName ?? name
        root.addChild(top)
        top.addChild(mesh(top.name + "Mesh"))
        var made: [String: Entity] = [:]
        for (jointName, parentName, position, euler) in joints {
            let joint = Entity()
            joint.name = jointName
            joint.position = position
            joint.orientation = simd_quatf(angle: euler.z, axis: SIMD3(0, 0, 1))
                * simd_quatf(angle: euler.y, axis: SIMD3(0, 1, 0))
                * simd_quatf(angle: euler.x, axis: SIMD3(1, 0, 0))
            (parentName.flatMap { made[$0] } ?? top).addChild(joint)
            rest[name, default: [:]][jointName] = (joint.orientation, joint.position)
            joint.addChild(mesh(jointName + "Mesh"))
            made[jointName] = joint
        }
        return file
    }

    private static func mesh(_ name: String) -> Entity {
        let m = ModelEntity(mesh: .generateSphere(radius: 0.003), materials: [])
        m.name = name
        return m
    }
}
