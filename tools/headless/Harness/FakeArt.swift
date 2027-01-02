import RealityKit
import UIKit
import simd

/// Stand-ins for the authored USDZ models, built with the same structure Blender exports:
/// file root -> "root" (rotated -90° about X, i.e. Z-up -> Y-up) -> model -> named joints,
/// joint positions in Blender's Z-up frame. This exercises Art/Rig exactly as on device,
/// including the axis conversion, without a USDZ loader.
@MainActor
enum FakeArt {
    static func install() {
        // The characters are skinned (tools/assets/own_robots.py): one mesh, one animation
        // timeline carrying every clip, which the game trims per ArtClips.
        for name in ArtClips.table.keys.sorted() {
            let file = model(name, joints: [])
            paint(file, lamps: true)
            let end = ArtClips.table[name]?.values.map(\.end).max() ?? 1
            file.availableAnimations = [AnimationResource(definition: HeadlessClip(name: "timeline", duration: end))]
            // As Blender writes them: the chest's own axes are the robot's.
            (file.findEntity(named: name + "Mesh") as? ModelEntity)?.headlessSkeleton(["root", "root/Hips", "root/Hips/Chest"], [
                Transform(), Transform(translation: SIMD3(0, 0, 0.01)),
                Transform(rotation: simd_quatf(angle: .pi / 2, axis: SIMD3(1, 0, 0)), translation: SIMD3(0, 0, 0.008)),
            ])
            Art.install(file, as: name)
        }
        // The turret's gun swivels on its own joint.
        Art.install(model("Turret", joints: [("TurretHead", nil, SIMD3(0, 0, 0.02), .zero)]), as: "Turret")
        // Each core has a crystal that turns.
        for name in ["Core", "EnemyCore"] {
            let file = model(name, joints: [("CoreSpin", nil, SIMD3(0, 0, 0.045), .zero)])
            paint(file, lamps: true)
            Art.install(file, as: name)
        }
        // Each gunship has two fans that turn.
        for name in ["ShipPlayer", "ShipEnemy"] {
            Art.install(model(name, joints: [("FanL", nil, SIMD3(-0.02, -0.004, 0.001), .zero), ("FanR", nil, SIMD3(0.02, -0.004, 0.001), .zero)]), as: name)
        }
        // The shockbot's two lids turn, and its paint shows how charged it is.
        let bot = model("Shockbot", joints: [("LidT", nil, .zero, .zero), ("LidB", nil, .zero, .zero)])
        paint(bot)
        Art.install(bot, as: "Shockbot")
        for name in ["GunTower", "EnemyTower", "Wreck"]
            + Art.propNames where name != "Shockbot" {
            let file = model(name, joints: (pieces[name] ?? []).map { ($0, nil, SIMD3(0.01, 0, 0), .zero) })
            // The gloves' lamps are found by their paint, and the towers' go down and out.
            if name == "Glove" { paint(file) }
            if ["GunTower", "EnemyTower"].contains(name) { paint(file, lamps: true) }
            Art.install(file, as: name)
        }
    }

    /// The files that carry several pieces, taken out one by one (`Models.piece`).
    static let pieces = ["CityStand": ["StandPost", "StandHead"], "Glove": ["Finger1", "Finger2", "Finger3", "Thumb1", "PalmR", "PalmL", "Web", "Arm"],
                         "BoardRim": ["RimBar", "RimCorner", "RimBlock", "RimMid", "MidSeam"],
                         "ArenaHeights": ["Bridge", "GapLip", "GapWall"],
                         "ArenaCore": ["ShaftCollar", "ReactorHall", "ReactorCore"],
                         "CityTraffic": ["Close", "Low", "High", "Top"].flatMap { [$0, $0 + "Heads", $0 + "Tails"] },
                         "SkyTrain": ["Train", "Track"],
                         "BombPack": ["BombLamp"], "RankPlate": ["Rank1", "Rank2", "Rank3"], "Bumper": ["BumperCap"], "Magnet": ["MagnetRing"],
                         "CityRoof": ["RoofSatin", "RoofWater", "RoofDamp"]]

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
            joint.addChild(mesh(jointName + "Mesh"))
            made[jointName] = joint
        }
        return file
    }

    private static func picture(_ name: String) -> MaterialParameters.Texture? {
        UIImage(contentsOfFile: name)?.cgImage.flatMap { try? TextureResource(image: $0, options: .init(semantic: .color)) }.map { .init($0) }
    }

    /// In the colours our models' panels, and their lamps, have in their files, with the pictures tools/assets/lamps.py puts there.
    private static func paint(_ entity: Entity, lamps: Bool = false) {
        if var model = entity.components[ModelComponent.self] {
            var accent = PhysicallyBasedMaterial()
            accent.baseColor.tint = UIColor(red: 1, green: 0.4, blue: 0.05, alpha: 1)
            var lamp = accent, body = PhysicallyBasedMaterial()
            lamp.baseColor.tint = UIColor(red: 1, green: 0, blue: 0, alpha: 1)
            if lamps {
                accent.emissiveColor.texture = picture("shade")
                lamp.emissiveColor.texture = picture("heat")
                body.baseColor.texture = picture("body")
            }
            model.materials = lamps ? [accent, lamp, body] : [accent]
            entity.components.set(model)
        }
        entity.children.forEach { paint($0, lamps: lamps) }
    }

    private static func mesh(_ name: String) -> Entity {
        let m = ModelEntity(mesh: .generateSphere(radius: 0.003), materials: [])
        m.name = name
        return m
    }
}
