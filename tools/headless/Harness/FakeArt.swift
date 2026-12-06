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
        let raider: [(String, String?, SIMD3<Float>, SIMD3<Float>)] = [
            ("Body", nil, SIMD3(0, 0, 0.007), .zero),
            ("Head", "Body", SIMD3(0, 0, 0.0195), .zero),
            ("Ear_L", "Head", SIMD3(-0.0062, 0.0006, 0.0145), SIMD3(-0.14, -0.9, 0.17)),
            ("Ear_R", "Head", SIMD3(0.0062, 0.0006, 0.0145), SIMD3(-0.14, 0.9, -0.17)),
            ("Arm_L", "Body", SIMD3(-0.0098, -0.001, 0.0145), SIMD3(-0.26, 0.2, 0)),
            ("Arm_R", "Body", SIMD3(0.0098, -0.001, 0.0145), SIMD3(-0.26, -0.2, 0)),
            ("Leg_L", nil, SIMD3(-0.0048, 0, 0.0072), .zero),
            ("Leg_R", nil, SIMD3(0.0048, 0, 0.0072), .zero),
        ]
        for name in ["Gnawling", "Brute", "Warlord", "Digger"] {
            Art.install(model(name, joints: raider), as: name)
        }
        Art.install(model("KiteRaider", joints: raider + [("Kite", nil, SIMD3(0, 0.002, 0.034), .zero)]), as: "KiteRaider")
        Art.install(model("Keep", joints: [("Flag", nil, SIMD3(0, 0, 0.21), .zero)]), as: "Keep")
        Art.install(model("ArcherTower", rootName: "Tower", joints: [("Archer", nil, SIMD3(0, 0, 0.0855), .zero)]), as: "ArcherTower")
        Art.install(model("Warden", joints: [
            ("Head", nil, SIMD3(0, 0, 0.022), .zero),
            ("Arm_L", nil, SIMD3(-0.0095, 0, 0.0175), .zero),
            ("Arm_R", nil, SIMD3(0.0095, 0, 0.0175), .zero),
            ("Spear", "Arm_R", SIMD3(0.001, -0.002, -0.007), SIMD3(1.082, 0, 0)),
        ]), as: "Warden")
        for name in ["Board", "Ruins", "Palisade", "Bramble", "Arrow"] {
            Art.install(model(name, joints: []), as: name)
        }
    }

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
