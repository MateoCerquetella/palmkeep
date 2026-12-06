import Foundation
import RealityKit
import UIKit
import simd

/// Builds every game object. Each builder uses the authored USDZ model from `Art` when it's
/// loaded and falls back to primitives otherwise, so collision, names and pivots match either way.
@MainActor
enum Models {
    // MARK: - Palette

    static let grass = UIColor(red: 0.22, green: 0.34, blue: 0.21, alpha: 1)
    static let stone = UIColor(red: 0.64, green: 0.62, blue: 0.58, alpha: 1)
    static let darkStone = UIColor(red: 0.40, green: 0.39, blue: 0.38, alpha: 1)
    static let roof = UIColor(red: 0.66, green: 0.20, blue: 0.17, alpha: 1)
    static let wood = UIColor(red: 0.46, green: 0.31, blue: 0.18, alpha: 1)
    static let darkWood = UIColor(red: 0.28, green: 0.19, blue: 0.11, alpha: 1)
    static let brambleLeaf = UIColor(red: 0.20, green: 0.36, blue: 0.17, alpha: 1)
    static let gold = UIColor(red: 0.96, green: 0.74, blue: 0.30, alpha: 1)
    static let dirt = UIColor(red: 0.16, green: 0.11, blue: 0.08, alpha: 1)
    /// Freshly turned earth thrown up by a digger.
    static let freshEarth = UIColor(red: 0.47, green: 0.35, blue: 0.23, alpha: 1)
    static let wardBlue = UIColor(red: 0.35, green: 0.85, blue: 1.0, alpha: 1)
    static let wardenBlue = UIColor(red: 0.20, green: 0.42, blue: 0.78, alpha: 1)
    static let archerGreen = UIColor(red: 0.26, green: 0.56, blue: 0.36, alpha: 1)
    static let skinTone = UIColor(red: 0.93, green: 0.76, blue: 0.62, alpha: 1)
    static let kiteCloth = UIColor(red: 0.98, green: 0.56, blue: 0.22, alpha: 1)

    // MARK: - Materials and cached meshes

    static func matte(_ color: UIColor, roughness: Float = 0.85) -> SimpleMaterial {
        SimpleMaterial(color: color, roughness: .float(roughness), isMetallic: false)
    }

    static func glow(_ color: UIColor, opacity: Float = 1) -> UnlitMaterial {
        var material = UnlitMaterial(color: color)
        if opacity < 1 {
            material.blending = .transparent(opacity: .init(scale: opacity))
        }
        return material
    }

    private static var meshCache: [String: MeshResource] = [:]

    private static func cached(_ key: String, _ make: () -> MeshResource) -> MeshResource {
        if let mesh = meshCache[key] { return mesh }
        let mesh = make()
        meshCache[key] = mesh
        return mesh
    }

    static func sphere(_ r: Float) -> MeshResource {
        cached("s\(r)") { .generateSphere(radius: r) }
    }

    static func box(_ x: Float, _ y: Float, _ z: Float) -> MeshResource {
        cached("b\(x),\(y),\(z)") { .generateBox(size: SIMD3<Float>(x, y, z)) }
    }

    static func cylinder(_ h: Float, _ r: Float) -> MeshResource {
        cached("c\(h),\(r)") { .generateCylinder(height: h, radius: r) }
    }

    static func cone(_ h: Float, _ r: Float) -> MeshResource {
        cached("k\(h),\(r)") { .generateCone(height: h, radius: r) }
    }

    @discardableResult
    static func add(_ parent: Entity,
                    _ mesh: MeshResource,
                    _ material: any RealityKit.Material,
                    at position: SIMD3<Float>,
                    scale: SIMD3<Float> = .one,
                    rotation: simd_quatf = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))) -> ModelEntity {
        let model = ModelEntity(mesh: mesh, materials: [material])
        model.position = position
        model.scale = scale
        model.orientation = rotation
        parent.addChild(model)
        return model
    }

    static func staticBody(_ entity: Entity, size: SIMD3<Float>, centerY: Float) {
        let shape = ShapeResource.generateBox(size: size).offsetBy(translation: SIMD3<Float>(0, centerY, 0))
        entity.components.set(CollisionComponent(shapes: [shape]))
        entity.components.set(PhysicsBodyComponent(massProperties: .default,
                                                   material: .generate(friction: 0.9, restitution: 0.15),
                                                   mode: .static))
    }

    // MARK: - Placement

    /// Unit-sized glowing pad, scaled to each detected table.
    static func tableHighlight() -> Entity {
        let pad = ModelEntity(mesh: box(1, 0.004, 1), materials: [glow(wardBlue, opacity: 0.22)])
        pad.components.set(CollisionComponent(shapes: [.generateBox(size: SIMD3<Float>(1, 0.01, 1))]))
        pad.components.set(InputTargetComponent())
        pad.components.set(HoverEffectComponent())
        return pad
    }

    // MARK: - Board

    static func board() -> Entity {
        let root = Entity()
        root.name = "board"
        let w = Arena.halfWidth * 2
        let d = Arena.halfDepth * 2

        if let art = Art.instance("Board", shadows: false) {
            // The real table is the ground: the art is only burrows, edge dressing and the yard.
            root.addChild(art)
        } else {
            proceduralBoard(root, w: w, d: d)
        }
        root.addChild(playAreaOutline(w: w, d: d))

        // A thick slab so fast throws can't tunnel through the table.
        staticBody(root, size: SIMD3<Float>(w, 0.2, d), centerY: -0.1)
        root.components.set(InputTargetComponent())
        return root
    }

    /// Where the play area ends on your table: gold corner brackets and a faint line between them.
    /// Named "outline" so resizing the board can light it up.
    static func playAreaOutline(w: Float, d: Float) -> Entity {
        let outline = Entity()
        outline.name = "outline"
        let arm: Float = 0.06
        let t: Float = 0.0035
        let gold = glow(Models.gold, opacity: 0.7)
        for sx: Float in [-1, 1] {
            for sz: Float in [-1, 1] {
                let corner = SIMD3<Float>(sx * w / 2, 0.0008, sz * d / 2)
                add(outline, box(arm, 0.0012, t), gold, at: corner + SIMD3<Float>(-sx * arm / 2, 0, 0))
                add(outline, box(t, 0.0012, arm), gold, at: corner + SIMD3<Float>(0, 0, -sz * arm / 2))
            }
        }
        let faint = glow(.white, opacity: 0.16)
        add(outline, box(w - 2 * arm, 0.0008, 0.0015), faint, at: SIMD3<Float>(0, 0.0006, -d / 2))
        add(outline, box(w - 2 * arm, 0.0008, 0.0015), faint, at: SIMD3<Float>(0, 0.0006, d / 2))
        add(outline, box(0.0015, 0.0008, d - 2 * arm), faint, at: SIMD3<Float>(-w / 2, 0.0006, 0))
        add(outline, box(0.0015, 0.0008, d - 2 * arm), faint, at: SIMD3<Float>(w / 2, 0.0006, 0))
        return outline
    }

    /// A soft dark disc under a unit's feet. The real table can't catch RealityKit's grounding
    /// shadows, so this is what keeps the little figures standing on it rather than floating.
    static func contactShadow(radius: Float) -> Entity {
        let holder = Entity()
        holder.name = "shadow"
        if let art = Art.instance("Shadow", shadows: false) {
            art.scale = SIMD3<Float>(radius, radius, radius)
            holder.addChild(art)
        } else {
            add(holder, cylinder(0.0004, radius * 0.8), glow(.black, opacity: 0.25), at: .zero)
        }
        holder.position.y = 0.0006
        return holder
    }

    private static func proceduralBoard(_ root: Entity, w: Float, d: Float) {
        add(root, box(w, 0.004, d), matte(grass, roughness: 1), at: SIMD3<Float>(0, -0.002, 0))

        let rim: Float = 0.008
        add(root, box(w + rim, 0.008, rim), matte(darkWood), at: SIMD3<Float>(0, 0.002, -d / 2))
        add(root, box(w + rim, 0.008, rim), matte(darkWood), at: SIMD3<Float>(0, 0.002, d / 2))
        add(root, box(rim, 0.008, d + rim), matte(darkWood), at: SIMD3<Float>(-w / 2, 0.002, 0))
        add(root, box(rim, 0.008, d + rim), matte(darkWood), at: SIMD3<Float>(w / 2, 0.002, 0))

        for burrow in Arena.burrows {
            add(root, cylinder(0.002, 0.02), matte(UIColor(red: 0.30, green: 0.22, blue: 0.14, alpha: 1)),
                at: burrow + SIMD3<Float>(0, 0.0005, 0))
            add(root, cylinder(0.002, 0.014), matte(dirt, roughness: 1),
                at: burrow + SIMD3<Float>(0, 0.0012, 0))
        }

        // Fixed scatter of grass tufts and pebbles so the board reads as ground.
        let tufts: [SIMD2<Float>] = [
            [-0.28, 0.15], [-0.18, -0.05], [-0.08, 0.17], [0.09, -0.12], [0.19, 0.14],
            [0.27, -0.16], [-0.27, -0.17], [0.05, 0.19], [-0.12, -0.18], [0.29, 0.06],
        ]
        for (i, t) in tufts.enumerated() {
            let base = SIMD3<Float>(t.x, 0, t.y)
            add(root, cone(0.008, 0.003), matte(UIColor(red: 0.30, green: 0.50, blue: 0.24, alpha: 1)),
                at: base + SIMD3<Float>(0, 0.004, 0))
            add(root, cone(0.006, 0.0025), matte(UIColor(red: 0.34, green: 0.56, blue: 0.27, alpha: 1)),
                at: base + SIMD3<Float>(0.004, 0.003, 0.002))
            if i % 2 == 0 {
                add(root, sphere(0.003), matte(darkStone), at: base + SIMD3<Float>(-0.006, 0.0015, 0.004),
                    scale: SIMD3<Float>(1.3, 0.6, 1))
            }
        }
    }

    static func keep() -> Entity {
        let root = Entity()
        root.name = "keep"
        staticBody(root, size: SIMD3<Float>(0.1, 0.13, 0.1), centerY: 0.065)
        if let art = Art.instance("Keep") {
            root.addChild(art)
            return root
        }
        let stoneMat = matte(stone)
        let roofMat = matte(roof)

        add(root, box(0.09, 0.07, 0.09), stoneMat, at: SIMD3<Float>(0, 0.035, 0))
        // Battlements
        for i in 0..<4 {
            let offset = -0.03 + Float(i) * 0.02
            for edge: Float in [-0.04, 0.04] {
                add(root, box(0.01, 0.01, 0.01), stoneMat, at: SIMD3<Float>(offset, 0.075, edge))
                add(root, box(0.01, 0.01, 0.01), stoneMat, at: SIMD3<Float>(edge, 0.075, offset))
            }
        }
        // Corner turrets
        for x: Float in [-0.045, 0.045] {
            for z: Float in [-0.045, 0.045] {
                add(root, cylinder(0.1, 0.016), stoneMat, at: SIMD3<Float>(x, 0.05, z))
                add(root, cone(0.032, 0.021), roofMat, at: SIMD3<Float>(x, 0.116, z))
            }
        }
        // Central tower, roof and flag
        add(root, box(0.046, 0.05, 0.046), stoneMat, at: SIMD3<Float>(0, 0.095, 0))
        add(root, cone(0.045, 0.036), roofMat, at: SIMD3<Float>(0, 0.1425, 0))
        add(root, cylinder(0.04, 0.0012), matte(darkWood), at: SIMD3<Float>(0, 0.18, 0))
        add(root, box(0.018, 0.011, 0.001), glow(gold), at: SIMD3<Float>(0.009, 0.193, 0))
        // Door, windows and banner on the side that faces the player
        add(root, box(0.022, 0.032, 0.004), matte(darkWood), at: SIMD3<Float>(0, 0.016, 0.046))
        add(root, box(0.006, 0.01, 0.002), glow(gold), at: SIMD3<Float>(-0.014, 0.1, 0.0235))
        add(root, box(0.006, 0.01, 0.002), glow(gold), at: SIMD3<Float>(0.014, 0.1, 0.0235))
        add(root, box(0.016, 0.026, 0.001), matte(roof), at: SIMD3<Float>(0, 0.052, 0.0458))
        return root
    }

    /// The heap of loose earth that travels over a tunnelling digger.
    static func dirtMound() -> Entity {
        let root = Entity()
        root.name = "mound"
        // Dark, freshly turned earth so it stands out from the paths and the grass.
        let earth = matte(UIColor(red: 0.30, green: 0.19, blue: 0.11, alpha: 1))
        let clod = matte(UIColor(red: 0.42, green: 0.29, blue: 0.17, alpha: 1))
        add(root, sphere(0.019), earth, at: .zero).scale = SIMD3<Float>(1, 0.55, 1.25)
        for (x, z, r) in [(Float(-0.012), Float(0.012), Float(0.006)), (0.013, 0.004, 0.005), (-0.004, -0.017, 0.0055),
                          (0.009, 0.016, 0.0045)] {
            add(root, sphere(r), clod, at: SIMD3<Float>(x, 0.003, z))
        }
        // The digger's hard hat and lamp poking out of the top: you can tell what it is.
        add(root, sphere(0.0075), matte(gold, roughness: 0.45), at: SIMD3<Float>(0, 0.0095, -0.002))
            .scale = SIMD3<Float>(1.05, 0.7, 1.05)
        add(root, sphere(0.0024), glow(UIColor(red: 1, green: 0.93, blue: 0.6, alpha: 1)), at: SIMD3<Float>(0, 0.011, 0.0058))
        return root
    }

    /// A little pennant planted beside a ranked-up defense: silver-blue for rank 2, gold with a
    /// finial for rank 3. The cloth always faces the player's side of the board so it reads.
    static func setRankBadge(on defense: Entity, rank: Int, item: ShopItem, board: Entity?) {
        defense.children.first { $0.name == "rank" }?.removeFromParent()
        guard rank > 1 else { return }
        let badge = Entity()
        badge.name = "rank"
        let offset: SIMD3<Float>
        switch item {
        case .archerTower: offset = SIMD3(0.024, 0, 0.018)
        case .warden: offset = SIMD3(0.014, 0, -0.008)
        case .palisade: offset = SIMD3(0.066, 0, 0)
        case .bramble: offset = SIMD3(0.03, 0, 0.012)
        }
        badge.position = offset
        defense.addChild(badge)
        if let board { badge.setOrientation(simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0)), relativeTo: board) }
        let cloth = rank >= 3 ? gold : UIColor(red: 0.62, green: 0.74, blue: 0.95, alpha: 1)
        add(badge, cylinder(0.05, 0.0012), matte(darkWood), at: SIMD3<Float>(0, 0.025, 0))
        add(badge, box(0.016, 0.01, 0.0015), matte(cloth, roughness: 0.6), at: SIMD3<Float>(0.0085, 0.044, 0))
        add(badge, cone(0.006, 0.005), matte(cloth, roughness: 0.6), at: SIMD3<Float>(0.0085, 0.0365, 0),
            rotation: simd_quatf(angle: .pi, axis: SIMD3<Float>(1, 0, 0)))
        if rank >= 3 {
            add(badge, sphere(0.0026), glow(gold), at: SIMD3<Float>(0, 0.0515, 0))
            add(badge, box(0.012, 0.007, 0.0015), matte(cloth, roughness: 0.6), at: SIMD3<Float>(0.0065, 0.03, 0))
        }
    }

    /// What is left after a defeat: wall stumps, turret stubs and a rubble heap with the fallen roof.
    static func ruins() -> Entity {
        let root = Entity()
        root.name = "ruins"
        if let art = Art.instance("Ruins") {
            root.addChild(art)
            return root
        }
        let stoneMat = matte(stone)
        let darkMat = matte(UIColor(red: 0.45, green: 0.43, blue: 0.40, alpha: 1))
        add(root, sphere(0.048), darkMat, at: SIMD3<Float>(0, 0.004, 0)).scale = SIMD3<Float>(1, 0.5, 1)
        for (i, corner) in [SIMD2<Float>(-1, -1), SIMD2(1, -1), SIMD2(-1, 1), SIMD2(1, 1)].enumerated() {
            let h: Float = [0.05, 0.026, 0.038, 0.018][i]
            add(root, cylinder(h, 0.0175), stoneMat, at: SIMD3<Float>(corner.x * 0.047, h / 2, corner.y * 0.047))
        }
        var seed: UInt64 = 11
        func rnd() -> Float {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Float(seed >> 40) / Float(1 << 24)
        }
        for _ in 0..<40 {
            let r = 0.05 * rnd().squareRoot(), a = rnd() * 2 * .pi
            let size = 0.006 + rnd() * 0.007
            let stoneBit = add(root, box(size, size, size), rnd() < 0.4 ? darkMat : stoneMat,
                               at: SIMD3<Float>(cos(a) * r, 0.022 * (1 - r / 0.05) + 0.005, sin(a) * r))
            stoneBit.orientation = simd_quatf(angle: rnd() * 3, axis: simd_normalize(SIMD3<Float>(rnd(), rnd(), rnd()) + 0.01))
        }
        let fallen = add(root, cone(0.044, 0.04), matte(roof), at: SIMD3<Float>(0.02, 0.03, -0.016))
        fallen.orientation = simd_quatf(angle: 1.3, axis: SIMD3<Float>(0.6, 0, 0.8))
        return root
    }

    // MARK: - Raiders

    /// Joints the authored raiders carry (see tools/assets/build_assets.py).
    static let raiderJoints = ["Body", "Head", "Ear_L", "Ear_R", "Arm_L", "Arm_R", "Leg_L", "Leg_R", "Kite"]

    static func creature(_ kind: EnemyKind) -> (root: Entity, visual: Entity, rig: Rig?, puppet: Puppet?) {
        let root = Entity()
        root.name = "raider"
        let visual = Entity()
        root.addChild(visual)

        var rig: Rig?
        var puppet: Puppet?
        if let art = Art.instance(kind.artName) {
            visual.addChild(art)
            puppet = Puppet(art, name: kind.artName)
            if puppet == nil { rig = Rig(art, joints: raiderJoints) }
            if puppet != nil && kind == .kite { kite(in: visual, at: 0.088) }
        } else {
            proceduralCreature(kind, in: visual)
        }

        let s = kind.scale
        let shape = ShapeResource.generateBox(size: SIMD3<Float>(0.024, 0.044, 0.022) * s)
            .offsetBy(translation: SIMD3<Float>(0, 0.022 * s, 0))
        root.components.set(CollisionComponent(shapes: [shape]))
        let body = PhysicsBodyComponent(massProperties: .default,
                                        material: .generate(friction: 0.9, restitution: 0.25),
                                        mode: .kinematic)
        root.components.set(body)
        return (root, visual, rig, puppet)
    }

    /// The kite a kite raider hangs from: a diamond of cloth on a spar, a line and a tail of bows.
    static func kite(in visual: Entity, at height: Float) {
        let tilt = simd_quatf(angle: -0.35, axis: SIMD3<Float>(1, 0, 0))
        let diamond = simd_quatf(angle: .pi / 4, axis: SIMD3<Float>(0, 0, 1))
        add(visual, box(0.032, 0.032, 0.0015), matte(kiteCloth), at: SIMD3<Float>(0, height, -0.004),
            rotation: tilt * diamond)
        add(visual, box(0.0015, 0.044, 0.002), matte(darkWood), at: SIMD3<Float>(0, height, -0.0035),
            rotation: tilt)
        add(visual, cylinder(height - 0.042, 0.0005), matte(.white),
            at: SIMD3<Float>(0, (height + 0.042) / 2 - 0.004, -0.002))
        for i in 0..<3 {
            add(visual, box(0.004, 0.004, 0.001), glow(gold),
                at: SIMD3<Float>(0, height - 0.024 - Float(i) * 0.008, -0.012 - Float(i) * 0.003),
                rotation: diamond)
        }
    }

    private static func proceduralCreature(_ kind: EnemyKind, in visual: Entity) {
        let skin = matte(kind.skin)
        let dark = matte(kind.accent)
        add(visual, sphere(0.010), skin, at: SIMD3<Float>(0, 0.012, 0), scale: SIMD3<Float>(1, 1.15, 0.9))
        add(visual, sphere(0.0068), matte(kind.belly), at: SIMD3<Float>(0, 0.011, 0.0045))
        add(visual, sphere(0.0085), skin, at: SIMD3<Float>(0, 0.0265, 0.001))
        add(visual, cone(0.011, 0.0034), skin, at: SIMD3<Float>(0.0068, 0.0335, 0),
            rotation: simd_quatf(angle: -0.7, axis: SIMD3<Float>(0, 0, 1)))
        add(visual, cone(0.011, 0.0034), skin, at: SIMD3<Float>(-0.0068, 0.0335, 0),
            rotation: simd_quatf(angle: 0.7, axis: SIMD3<Float>(0, 0, 1)))
        add(visual, sphere(0.0017), glow(.yellow), at: SIMD3<Float>(0.0033, 0.0285, 0.0074))
        add(visual, sphere(0.0017), glow(.yellow), at: SIMD3<Float>(-0.0033, 0.0285, 0.0074))
        add(visual, box(0.005, 0.003, 0.007), dark, at: SIMD3<Float>(0.0045, 0.0015, 0.001))
        add(visual, box(0.005, 0.003, 0.007), dark, at: SIMD3<Float>(-0.0045, 0.0015, 0.001))

        switch kind {
        case .gnawling:
            add(visual, cylinder(0.016, 0.0019), matte(wood), at: SIMD3<Float>(0.0115, 0.017, 0.004),
                rotation: simd_quatf(angle: 0.5, axis: SIMD3<Float>(1, 0, 0)))
        case .digger:
            add(visual, sphere(0.0105), matte(gold), at: SIMD3<Float>(0, 0.031, 0)).scale = SIMD3<Float>(1.05, 0.6, 1.05)
            add(visual, sphere(0.0022), glow(.yellow), at: SIMD3<Float>(0, 0.032, 0.0105))
            add(visual, cylinder(0.016, 0.0012), matte(wood), at: SIMD3<Float>(0.0115, 0.017, 0.004),
                rotation: simd_quatf(angle: 0.5, axis: SIMD3<Float>(1, 0, 0)))
            add(visual, box(0.016, 0.0025, 0.0025), matte(stone), at: SIMD3<Float>(0.0115, 0.0245, 0.008))
        case .brute, .warlord:
            if kind == .warlord {
                add(visual, cylinder(0.005, 0.0062), glow(gold), at: SIMD3<Float>(0, 0.037, 0.001))
            }
            add(visual, cone(0.008, 0.0028), matte(stone), at: SIMD3<Float>(0.004, 0.035, 0.004),
                rotation: simd_quatf(angle: -0.4, axis: SIMD3<Float>(0, 0, 1)))
            add(visual, cone(0.008, 0.0028), matte(stone), at: SIMD3<Float>(-0.004, 0.035, 0.004),
                rotation: simd_quatf(angle: 0.4, axis: SIMD3<Float>(0, 0, 1)))
            add(visual, cylinder(0.018, 0.0022), matte(darkWood), at: SIMD3<Float>(0.012, 0.016, 0.004),
                rotation: simd_quatf(angle: 0.5, axis: SIMD3<Float>(1, 0, 0)))
            add(visual, sphere(0.0045), matte(darkStone), at: SIMD3<Float>(0.012, 0.024, 0.009))
        case .kite:
            let tilt = simd_quatf(angle: -0.35, axis: SIMD3<Float>(1, 0, 0))
            let diamond = simd_quatf(angle: .pi / 4, axis: SIMD3<Float>(0, 0, 1))
            add(visual, box(0.032, 0.032, 0.0015), matte(kiteCloth), at: SIMD3<Float>(0, 0.074, -0.004),
                rotation: tilt * diamond)
            add(visual, box(0.0015, 0.044, 0.002), matte(darkWood), at: SIMD3<Float>(0, 0.074, -0.0035),
                rotation: tilt)
            add(visual, cylinder(0.036, 0.0005), matte(.white), at: SIMD3<Float>(0, 0.05, -0.002))
            for i in 0..<3 {
                add(visual, box(0.004, 0.004, 0.001), glow(gold),
                    at: SIMD3<Float>(0, 0.05 - Float(i) * 0.008, -0.012 - Float(i) * 0.003),
                    rotation: diamond)
            }
        }
    }

    // MARK: - Defenses

    static func palisade() -> Entity {
        let root = Entity()
        root.name = "palisade"
        let length: Float = 0.12
        staticBody(root, size: SIMD3<Float>(length, 0.036, 0.012), centerY: 0.018)
        if let art = Art.instance("Palisade") {
            root.addChild(art)
            return root
        }
        let stakes = 9
        for i in 0..<stakes {
            let x = -length / 2 + length * Float(i) / Float(stakes - 1)
            let h: Float = 0.032 + (i % 2 == 0 ? 0.004 : 0)
            add(root, cylinder(h, 0.0055), matte(wood), at: SIMD3<Float>(x, h / 2, 0))
            add(root, cone(0.008, 0.0055), matte(wood), at: SIMD3<Float>(x, h + 0.004, 0))
        }
        add(root, box(length + 0.006, 0.004, 0.003), matte(darkWood), at: SIMD3<Float>(0, 0.012, 0.006))
        add(root, box(length + 0.006, 0.004, 0.003), matte(darkWood), at: SIMD3<Float>(0, 0.024, 0.006))
        return root
    }

    /// A low thicket of thorny canes with a few red berries. No collision: raiders walk (and
    /// land) into it. The first child is the part that sways when something pushes through.
    static func bramble() -> Entity {
        let root = Entity()
        root.name = "bramble"
        let bush = Entity()
        root.addChild(bush)
        if let art = Art.instance("Bramble") {
            bush.addChild(art)
            return root
        }
        let leaf = matte(brambleLeaf, roughness: 0.8)
        let dark = matte(UIColor(red: 0.14, green: 0.26, blue: 0.12, alpha: 1), roughness: 0.8)
        let cane = matte(UIColor(red: 0.36, green: 0.20, blue: 0.16, alpha: 1), roughness: 0.7)
        let clumps: [(Float, Float, Float)] = [(0, 0, 0.013), (0.018, 0.008, 0.01), (-0.017, 0.01, 0.011),
                                               (0.006, -0.019, 0.01), (-0.012, -0.014, 0.009), (0.02, -0.012, 0.008)]
        for (i, c) in clumps.enumerated() {
            add(bush, sphere(c.2), i % 2 == 0 ? leaf : dark, at: SIMD3<Float>(c.0, c.2 * 0.6, c.1))
                .scale = SIMD3<Float>(1, 0.7, 1)
        }
        for i in 0..<10 {
            let a = Float(i) / 10 * 2 * .pi
            let r: Float = 0.016 + Float(i % 3) * 0.006
            let tilt = simd_quatf(angle: 0.7, axis: SIMD3<Float>(cos(a + .pi / 2), 0, sin(a + .pi / 2)))
            add(bush, cylinder(0.024, 0.0011), cane, at: SIMD3<Float>(cos(a) * r * 0.6, 0.011, sin(a) * r * 0.6), rotation: tilt)
            add(bush, cone(0.004, 0.0012), cane, at: SIMD3<Float>(cos(a) * r, 0.017, sin(a) * r), rotation: tilt)
        }
        for (x, z) in [(0.008, 0.006), (-0.006, -0.004), (0.014, -0.009)] as [(Float, Float)] {
            add(bush, sphere(0.0023), matte(UIColor(red: 0.72, green: 0.10, blue: 0.14, alpha: 1), roughness: 0.35),
                at: SIMD3<Float>(x, 0.019, z))
        }
        return root
    }

    static func archerTower() -> Entity {
        let root = Entity()
        root.name = "tower"
        staticBody(root, size: SIMD3<Float>(0.036, 0.085, 0.036), centerY: 0.0425)
        if let art = Art.instance("ArcherTower") {
            root.addChild(art)
            // The archer stands on the battlements, grouped under "Archer" so the Rig turns it to aim.
            if let archer = Art.instance("Archer") {
                let post = Entity()
                post.name = "Archer"
                post.position = SIMD3<Float>(0, 0.0745, 0)
                post.addChild(archer)
                root.addChild(post)
            }
            return root
        }
        for x: Float in [-0.012, 0.012] {
            for z: Float in [-0.012, 0.012] {
                add(root, cylinder(0.078, 0.0028), matte(wood), at: SIMD3<Float>(x, 0.039, z))
            }
        }
        add(root, box(0.03, 0.003, 0.003), matte(darkWood), at: SIMD3<Float>(0, 0.04, 0.012))
        add(root, box(0.03, 0.003, 0.003), matte(darkWood), at: SIMD3<Float>(0, 0.04, -0.012))
        add(root, box(0.038, 0.005, 0.038), matte(darkWood), at: SIMD3<Float>(0, 0.08, 0))
        // Grouped under "Archer" so the same Rig code turns it to aim.
        let archer = Entity()
        archer.name = "Archer"
        archer.position = SIMD3<Float>(0, 0.089, 0)
        root.addChild(archer)
        add(archer, sphere(0.0065), matte(archerGreen), at: .zero)
        add(archer, sphere(0.0048), matte(skinTone), at: SIMD3<Float>(0, 0.01, 0.001))
        add(archer, cylinder(0.03, 0.0008), matte(darkWood), at: SIMD3<Float>(0.007, 0.011, 0.007))
        add(root, cone(0.024, 0.027), matte(roof), at: SIMD3<Float>(0, 0.124, 0))
        return root
    }

    static func warden() -> (root: Entity, spear: Entity) {
        let root = Entity()
        root.name = "warden"
        if let art = Art.instance("Warden") {
            root.addChild(art)
            // The knight's sword is part of its skinned mesh and its strike is an animation; the
            // spear entity is only a handle the procedural warden moves.
            let spear = art.findEntity(named: "Spear") ?? Entity()
            if spear.parent == nil { root.addChild(spear) }
            return (root, spear)
        }
        add(root, sphere(0.0095), matte(wardenBlue), at: SIMD3<Float>(0, 0.012, 0), scale: SIMD3<Float>(1, 1.2, 0.9))
        add(root, sphere(0.0072), matte(skinTone), at: SIMD3<Float>(0, 0.027, 0))
        add(root, cone(0.009, 0.0078), matte(stone, roughness: 0.4), at: SIMD3<Float>(0, 0.0335, 0))
        add(root, box(0.015, 0.018, 0.002), matte(gold, roughness: 0.4), at: SIMD3<Float>(-0.01, 0.014, 0.006))

        let spear = Entity()
        spear.position = SIMD3<Float>(0.01, 0.016, 0.004)
        spear.orientation = simd_quatf(angle: 1.2, axis: SIMD3<Float>(1, 0, 0))
        add(spear, cylinder(0.05, 0.0011), matte(wood), at: SIMD3<Float>(0, 0.01, 0))
        add(spear, cone(0.008, 0.0024), matte(stone, roughness: 0.3), at: SIMD3<Float>(0, 0.039, 0))
        root.addChild(spear)
        return (root, spear)
    }

    static func arrow() -> Entity {
        let root = Entity()
        if let art = Art.instance("Arrow", shadows: false) {
            root.addChild(art)
            return root
        }
        add(root, box(0.0016, 0.0016, 0.028), matte(darkWood), at: .zero)
        add(root, box(0.003, 0.003, 0.004), glow(gold), at: SIMD3<Float>(0, 0, -0.014))
        return root
    }

    /// The player's longbow (22 cm USDZ, shooting toward -Z), or a plain stave if it's missing.
    static func longbow() -> Entity {
        let root = Entity()
        root.name = "longbow"
        if let art = Art.instance("Bow", shadows: false) {
            root.addChild(art)
            return root
        }
        add(root, box(0.007, 0.2, 0.007), matte(darkWood), at: SIMD3<Float>(0, 0, 0.015))
        add(root, box(0.011, 0.034, 0.011), matte(gold), at: .zero)
        return root
    }

    // MARK: - Training cue

    /// A bobbing gold arrow plus a pulsing ring, moved around by the tutorial.
    static func tutorialHint() -> (root: Entity, arrow: Entity, ring: Entity) {
        let root = Entity()
        root.name = "tutorialHint"
        let arrow = Entity()
        add(arrow, cone(0.014, 0.008), glow(gold), at: SIMD3<Float>(0, 0.007, 0),
            rotation: simd_quatf(angle: .pi, axis: SIMD3<Float>(1, 0, 0)))
        add(arrow, cylinder(0.014, 0.0028), glow(gold), at: SIMD3<Float>(0, 0.021, 0))
        root.addChild(arrow)
        let ring = ModelEntity(mesh: cylinder(0.0012, 1), materials: [glow(gold, opacity: 0.28)])
        root.addChild(ring)
        return (root, arrow, ring)
    }

    /// A small text sign that always turns to face you, centred on its origin.
    static func label(_ text: String, size: Float, color: UIColor) -> Entity {
        let mesh = MeshResource.generateText(text,
                                             extrusionDepth: size * 0.15,
                                             font: .systemFont(ofSize: CGFloat(size), weight: .heavy),
                                             containerFrame: .zero,
                                             alignment: .center,
                                             lineBreakMode: .byClipping)
        let holder = Entity()
        holder.components.set(BillboardComponent())
        let center = mesh.bounds.center
        let shadow = ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: Effects.textShadow)])
        shadow.position = SIMD3<Float>(-center.x + size * 0.07, -center.y - size * 0.09, -size * 0.25)
        holder.addChild(shadow)
        let model = ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: color)])
        model.position = SIMD3<Float>(-center.x, -center.y, 0)
        holder.addChild(model)
        return holder
    }

    // MARK: - Ward indicator

    /// Flat glowing disc of radius 1, scaled at runtime. Starts hidden.
    static func marker(color: UIColor, opacity: Float) -> ModelEntity {
        let disc = ModelEntity(mesh: cylinder(0.001, 1), materials: [glow(color, opacity: opacity)])
        disc.isEnabled = false
        return disc
    }

    /// Billboarded health bar. Returns the holder and the fill to scale.
    static func healthBar(width: Float) -> (holder: Entity, fill: Entity) {
        let holder = Entity()
        holder.components.set(BillboardComponent())
        add(holder, box(width + 0.002, 0.0045, 0.0008), glow(.black, opacity: 0.6), at: .zero)
        let fillPivot = Entity()
        fillPivot.position = SIMD3<Float>(-width / 2, 0, 0.0006)
        holder.addChild(fillPivot)
        add(fillPivot, box(width, 0.003, 0.0008), glow(UIColor(red: 0.95, green: 0.3, blue: 0.25, alpha: 1)),
            at: SIMD3<Float>(width / 2, 0, 0))
        return (holder, fillPivot)
    }

    /// The ward's outline at unit radius (scale it by the ward radius in x and z): a faint floor
    /// disc, a bright rim and six rune stones that rise as the ward charges (see `chargeWardRing`).
    static func wardRing() -> Entity {
        let root = Entity()
        root.name = "wardRing"
        root.addChild(wardDisc(opacity: 0.16))
        let segments = 36
        let rimMat = glow(wardBlue, opacity: 0.9)
        for i in 0..<segments {
            let a = Float(i) / Float(segments) * 2 * .pi
            add(root, box(2 * .pi / Float(segments) * 1.04, 0.003, 0.035), rimMat,
                at: SIMD3<Float>(sin(a), 0.0015, cos(a)),
                rotation: simd_quatf(angle: a, axis: SIMD3<Float>(0, 1, 0)))
        }
        let runeMat = glow(UIColor(red: 0.75, green: 0.95, blue: 1.0, alpha: 1), opacity: 0.95)
        for i in 0..<6 {
            let a = Float(i) / 6 * 2 * .pi
            let rune = add(root, box(0.06, 0.014, 0.06), runeMat, at: SIMD3<Float>(sin(a) * 1.0, 0.007, cos(a) * 1.0),
                           rotation: simd_quatf(angle: a + .pi / 4, axis: SIMD3<Float>(0, 1, 0)))
            rune.name = "rune"
        }
        return root
    }

    /// Raises the rune stones one after another as `progress` goes from 0 to 1.
    static func chargeWardRing(_ ring: Entity, progress: Float) {
        let runes = ring.children.filter { $0.name == "rune" }
        for (i, rune) in runes.enumerated() {
            let k = min(max(progress * Float(runes.count) - Float(i), 0), 1)
            rune.isEnabled = k > 0
            rune.scale = SIMD3<Float>(1, max(k, 0.01), 1)
            rune.position.y = 0.007 * k
        }
    }

    static func wardDisc(opacity: Float) -> ModelEntity {
        ModelEntity(mesh: cylinder(0.0015, 1), materials: [glow(wardBlue, opacity: opacity)])
    }
}
