import Foundation
import RealityKit
import UIKit
import simd

/// Builds every object in the scene: the authored USDZ models (see `Art`) where they exist, and
/// the holo-table, effects and markers from primitives.
@MainActor
enum Models {
    // MARK: - Materials and cached meshes

    static func matte(_ color: UIColor, roughness: Float = 0.85) -> SimpleMaterial {
        SimpleMaterial(color: color, roughness: .float(roughness), isMetallic: false)
    }

    // Materials are shared too: effects make thousands of particles, and a fresh material for
    // each one is a fresh asset for RealityKit to compile.
    private static var metalCache: [String: PhysicallyBasedMaterial] = [:]
    private static var glowCache: [String: UnlitMaterial] = [:]

    private static func key(_ color: UIColor, _ extra: Float...) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return ([r, g, b, a].map { String(format: "%.3f", Double($0)) } + extra.map { String(format: "%.3f", $0) }).joined(separator: ",")
    }

    static func metal(_ color: UIColor, roughness: Float = 0.35, metallic: Float = 0.7) -> PhysicallyBasedMaterial {
        let k = key(color, roughness, metallic)
        if let m = metalCache[k] { return m }
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: color)
        m.roughness = .init(floatLiteral: roughness)
        m.metallic = .init(floatLiteral: metallic)
        metalCache[k] = m
        return m
    }

    static func glow(_ color: UIColor, opacity: Float = 1) -> UnlitMaterial {
        let k = key(color, opacity)
        if let m = glowCache[k] { return m }
        var material = UnlitMaterial(color: color)
        if opacity < 1 {
            material.blending = .transparent(opacity: .init(scale: opacity))
        }
        glowCache[k] = material
        return material
    }

    private static var meshCache: [String: MeshResource] = [:]

    private static func cached(_ key: String, _ make: () -> MeshResource) -> MeshResource {
        if let mesh = meshCache[key] { return mesh }
        let mesh = make()
        meshCache[key] = mesh
        return mesh
    }

    static func sphere(_ r: Float) -> MeshResource { cached("s\(r)") { .generateSphere(radius: r) } }
    static func box(_ x: Float, _ y: Float, _ z: Float, corner: Float = 0) -> MeshResource {
        cached("b\(x),\(y),\(z),\(corner)") { .generateBox(size: SIMD3<Float>(x, y, z), cornerRadius: corner) }
    }
    static func cylinder(_ h: Float, _ r: Float) -> MeshResource { cached("c\(h),\(r)") { .generateCylinder(height: h, radius: r) } }
    static func cone(_ h: Float, _ r: Float) -> MeshResource { cached("k\(h),\(r)") { .generateCone(height: h, radius: r) } }

    @discardableResult
    static func add(_ parent: Entity, _ mesh: MeshResource, _ material: any RealityKit.Material,
                    at position: SIMD3<Float>, scale: SIMD3<Float> = .one,
                    rotation: simd_quatf = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))) -> ModelEntity {
        let model = ModelEntity(mesh: mesh, materials: [material])
        model.position = position
        model.scale = scale
        model.orientation = rotation
        parent.addChild(model)
        return model
    }

    /// Makes an entity hittable by gaze, pinch and fingertip.
    /// Collision shapes are shared: each new one is an asset RealityKit stalls its engine queue to load.
    private static var shapeCache: [String: ShapeResource] = [:]

    static func interactive(_ entity: Entity, size: SIMD3<Float>, center: SIMD3<Float> = .zero, hover: Bool = true) {
        let key = "\(size.x),\(size.y),\(size.z)@\(center.x),\(center.y),\(center.z)"
        let shape = shapeCache[key] ?? ShapeResource.generateBox(size: size).offsetBy(translation: center)
        shapeCache[key] = shape
        entity.components.set(CollisionComponent(shapes: [shape]))
        entity.components.set(InputTargetComponent())
        if hover { entity.components.set(HoverEffectComponent()) }
    }

    // MARK: - Table picking

    static func tableHighlight() -> Entity {
        let pad = ModelEntity(mesh: box(1, 0.004, 1), materials: [glow(Palette.cyan, opacity: 0.2)])
        interactive(pad, size: SIMD3<Float>(1, 0.01, 1))
        return pad
    }

    // MARK: - The board

    /// The board is a physical slab lying on your table: a graphite body with a chamfered edge,
    /// a brushed-metal rim, deck plates (a baked texture: seams, bolts, wear) tinted cool on your
    /// half and warm on theirs, and a recessed trench across the middle with a magenta light in
    /// its floor. Lit by the room (PBR) and casting a shadow onto the table, so it reads as an
    /// object rather than a projection. Few, opaque parts: no hairline grid, no stacked
    /// transparent layers (they cost overdraw, and the real table showing through them is what
    /// went soft when you leaned in).
    /// The slab (body, deck plates, trench, rim) is one child, "slab", so a setting can take it
    /// away and leave the fight on your bare table; "bareEdge" (an outline and a midline) stands
    /// in for it then.
    static func board() -> Entity {
        let board = Entity()
        board.name = "board"
        let slab = Entity()
        slab.name = "slab"
        board.addChild(slab)
        let w = Layout.halfWidth * 2
        let d = Layout.halfDepth * 2
        let t = Slab.thickness
        let deckDepth: Float = 0.006
        let rim = Slab.rim
        let trench = Slab.trench

        // Body: below the deck plates, out to the rim.
        let body = add(slab, box(w + 2 * rim, t - deckDepth, d + 2 * rim, corner: 0.004), Slab.bodyMaterial,
                       at: SIMD3<Float>(0, -deckDepth - (t - deckDepth) / 2, 0))
        body.components.set(GroundingShadowComponent(castsShadow: true))

        // Deck plates, one block per half, the trench between them.
        let half = Layout.halfDepth - trench / 2
        for (sign, tint) in [(Float(1), Slab.playerTint), (Float(-1), Slab.enemyTint)] {
            add(slab, box(w, deckDepth, half), Slab.deck(tint: tint, width: w, depth: half),
                at: SIMD3<Float>(0, -deckDepth / 2, sign * (trench / 2 + half / 2)))
        }
        // The trench: a lit floor and faintly lit walls.
        add(slab, box(w, 0.0006, trench), glow(Palette.magenta), at: SIMD3<Float>(0, -deckDepth + 0.0003, 0))
        for sign: Float in [-1, 1] {
            add(slab, box(w, deckDepth - 0.0008, 0.0006), Slab.trenchWall,
                at: SIMD3<Float>(0, -deckDepth / 2 - 0.0004, sign * (trench / 2 - 0.0003)))
        }

        // The rim: brushed metal standing a little proud of the deck, all round.
        let rimTop = Slab.rimHeight
        let rimTall = t + rimTop
        let rimY = rimTop - rimTall / 2
        for sx: Float in [-1, 1] {
            add(slab, box(rim, rimTall, d + 2 * rim, corner: 0.0015), Slab.rimMaterial,
                at: SIMD3<Float>(sx * (w / 2 + rim / 2), rimY, 0))
        }
        for sz: Float in [-1, 1] {
            add(slab, box(w, rimTall, rim, corner: 0.0015), Slab.rimMaterial,
                at: SIMD3<Float>(0, rimY, sz * (d / 2 + rim / 2)))
        }
        // Each side's colour, once: a light inlaid along the inner lip of its own end.
        for (sz, color) in [(Float(1), Palette.cyan), (Float(-1), Palette.red)] {
            add(slab, box(w - 0.01, 0.0012, 0.0022), glow(color), at: SIMD3<Float>(0, rimTop - 0.0004, sz * (d / 2 + 0.0018)))
        }

        // Without the slab: where the board ends and the middle line, drawn on your table.
        let bare = Entity()
        bare.name = "bareEdge"
        bare.isEnabled = false
        for sx: Float in [-1, 1] {
            add(bare, box(0.003, 0.0004, d), glow(Palette.white), at: SIMD3<Float>(sx * (w / 2 - 0.0015), 0.0002, 0))
        }
        for (sz, color) in [(Float(1), Palette.cyan), (Float(-1), Palette.red)] {
            add(bare, box(w, 0.0004, 0.003), glow(color), at: SIMD3<Float>(0, 0.0002, sz * (d / 2 - 0.0015)))
        }
        add(bare, box(w, 0.0004, 0.004), glow(Palette.magenta), at: SIMD3<Float>(0, 0.0002, 0))
        board.addChild(bare)

        let root = board
        // The lanes and the bases' pads: drawn with or without the slab, gone in the None look.
        let markings = Entity()
        markings.name = "markings"
        board.addChild(markings)
        // Lanes: a dim line down the middle of each, in each half's colour.
        for x in Layout.lanes {
            for (sign, color) in [(Float(1), Palette.cyan), (Float(-1), Palette.red)] {
                let from = trench / 2 + 0.03
                let to = Layout.halfDepth - 0.035
                add(markings, box(0.003, 0.0003, to - from), Slab.laneMaterial(color),
                    at: SIMD3<Float>(x, 0.00015, sign * (from + to) / 2))
            }
        }
        // Pads under each base: a metal plate with a thin light round it in that side's colour.
        for team in [Team.player, .enemy] {
            var spots = [Layout.coreSpot(team)]
            spots += [0, 2].map { Layout.turretSpot(team, lane: $0) }
            for (k, p) in spots.enumerated() {
                let size: Float = k == 0 ? 0.085 : 0.062
                add(markings, box(size + 0.005, 0.0004, size + 0.005, corner: 0.008), Slab.laneMaterial(team.color),
                    at: SIMD3<Float>(p.x, 0.0002, p.z))
                add(markings, box(size, 0.0012, size, corner: 0.007), Slab.padMaterial, at: SIMD3<Float>(p.x, 0.0006, p.z))
            }
        }

        // Deploy zones, lit while you carry a card.
        let zone = Entity()
        zone.name = "deployZone"
        let depth = Layout.deployBack - Layout.deployFront
        add(zone, box(w - 0.004, 0.0006, depth), glow(Palette.cyan, opacity: 0.14),
            at: SIMD3<Float>(0, 0.0016, (Layout.deployBack + Layout.deployFront) / 2))
        zone.isEnabled = false
        root.addChild(zone)
        for lane in [0, 2] {
            let push = Entity()
            push.name = "pushZone\(lane)"
            let pd = Layout.deployFront - Layout.pushFront
            add(push, box(0.11, 0.0006, pd), glow(Palette.cyan, opacity: 0.14),
                at: SIMD3<Float>(Layout.lanes[lane], 0.0016, (Layout.deployFront + Layout.pushFront) / 2))
            push.isEnabled = false
            root.addChild(push)
        }

        // Taps on the mat (deploys without hand tracking) need a target.
        interactive(root, size: SIMD3<Float>(w, 0.01, d), center: SIMD3<Float>(0, -0.004, 0), hover: false)
        return root
    }

    // MARK: - Board handles

    /// Glowing corner brackets you pinch and drag to resize and turn the board, and a bar along
    /// your edge to slide it. Children of the board, named `handle-corner-<i>` and `handle-move`.
    static func handles() -> Entity {
        let root = Entity()
        root.name = "handles"
        let w = Layout.halfWidth
        let d = Layout.halfDepth
        let mat = glow(Palette.white, opacity: 0.9)
        let corners: [SIMD2<Float>] = [[-1, 1], [1, 1], [1, -1], [-1, -1]]
        for (i, c) in corners.enumerated() {
            let handle = Entity()
            handle.name = "handle-corner-\(i)"
            handle.position = SIMD3<Float>(c.x * (w + 0.014), 0.004, c.y * (d + 0.014))
            let arm: Float = 0.032
            add(handle, box(arm, 0.006, 0.006, corner: 0.002), mat, at: SIMD3<Float>(-c.x * arm / 2, 0, 0))
            add(handle, box(0.006, 0.006, arm, corner: 0.002), mat, at: SIMD3<Float>(0, 0, -c.y * arm / 2))
            add(handle, sphere(0.006), glow(Palette.cyan), at: .zero)
            interactive(handle, size: SIMD3<Float>(0.05, 0.03, 0.05), center: SIMD3<Float>(-c.x * 0.012, 0, -c.y * 0.012))
            root.addChild(handle)
        }
        let bar = Entity()
        bar.name = "handle-move"
        bar.position = SIMD3<Float>(0, 0.006, d + 0.03)
        add(bar, box(0.1, 0.007, 0.011, corner: 0.0035), mat, at: .zero)
        interactive(bar, size: SIMD3<Float>(0.14, 0.03, 0.04))
        root.addChild(bar)
        return root
    }

    // MARK: - Units and buildings

    /// A unit's model, tinted for its side. Returns the root (feet at the origin) and the visual
    /// child that carries the meshes.
    static func unit(_ card: CardKind, team: Team) -> (root: Entity, visual: Entity, puppet: Puppet?) {
        let root = Entity()
        root.name = "unit"
        let visual = Entity()
        root.addChild(visual)
        let name = card.artName(for: team)
        var puppet: Puppet?
        let art = card.isRobot(for: team) ? Art.instance(name, team: team) : Art.instance(name)
        if let art {
            visual.addChild(art)
            puppet = Puppet(art, name: name)
            if !card.isRobot(for: team) {
                // Humans get a team-coloured light on the shoulder so sides read at a glance.
                add(visual, sphere(0.0028), glow(team.color), at: SIMD3<Float>(0, 0.05, -0.004))
            }
        } else {
            add(visual, sphere(0.012), metal(team.color, roughness: 0.4), at: SIMD3<Float>(0, 0.014, 0))
            add(visual, sphere(0.004), glow(.white), at: SIMD3<Float>(0, 0.02, 0.009))
        }
        return (root, visual, puppet)
    }

    /// A team ring under the unit: tells the sides apart from any angle.
    static func teamRing(_ team: Team, radius: Float) -> Entity {
        let ring = Entity()
        ring.name = "teamRing"
        // One opaque band in a dimmed team colour: see-through discs under every robot add up.
        add(ring, teamRingMesh, glow(team.color.dimmed(0.6)), at: .zero, scale: SIMD3<Float>(radius, 1, radius))
        ring.position.y = 0.0008
        return ring
    }

    /// A side turret: the gun pod with a gunner standing on top who turns to aim.
    static func tower(_ team: Team) -> (root: Entity, head: Entity, puppet: Puppet?) {
        let root = Entity()
        root.name = "tower"
        let head = Entity()
        head.name = "towerHead"
        var puppet: Puppet?
        if let pod = Art.instance("ArcherTower", team: team) {
            pod.scale = SIMD3<Float>(repeating: 0.95)
            root.addChild(pod)
            let gunnerName = team == .player ? "Warden" : "Digger"
            let gunner = team == .player ? Art.instance(gunnerName) : Art.instance(gunnerName, team: team)
            if let gunner {
                head.addChild(gunner)
                puppet = Puppet(gunner, name: gunnerName)
            }
            head.position = SIMD3<Float>(0, 0.072, 0)
        } else {
            add(root, cylinder(0.07, 0.016), metal(Palette.steel), at: SIMD3<Float>(0, 0.035, 0))
            add(head, box(0.014, 0.01, 0.026), metal(team.color, roughness: 0.3), at: SIMD3<Float>(0, 0.005, 0.006))
            head.position = SIMD3<Float>(0, 0.072, 0)
        }
        root.addChild(head)
        // A beacon so you can read which side owns it.
        add(root, cylinder(0.002, 0.024), glow(team.color, opacity: 0.6), at: SIMD3<Float>(0, 0.001, 0))
        return (root, head, puppet)
    }

    /// A base's core: a reactor container under a column of light.
    static func core(_ team: Team) -> (root: Entity, beam: Entity) {
        let root = Entity()
        root.name = "core"
        if team == .enemy, let art = Art.instance("EnemyCore", team: .enemy) {
            root.addChild(art)
        } else if let art = Art.instance("Keep", team: team) {
            art.scale = SIMD3<Float>(repeating: 0.85)
            art.orientation = yawRotation(team == .player ? 0 : .pi)
            root.addChild(art)
        } else {
            add(root, box(0.09, 0.06, 0.07, corner: 0.006), metal(Palette.steel), at: SIMD3<Float>(0, 0.03, 0))
        }
        let beam = Entity()
        beam.name = "coreBeam"
        add(beam, cylinder(0.05, 0.006), glow(team.color, opacity: 0.55), at: SIMD3<Float>(0, 0.025, 0))
        add(beam, cylinder(0.05, 0.0025), glow(.white, opacity: 0.9), at: SIMD3<Float>(0, 0.025, 0))
        add(beam, sphere(0.012), glow(team.color, opacity: 0.85), at: SIMD3<Float>(0, 0.052, 0))
        beam.position.y = 0.075
        root.addChild(beam)
        add(root, cylinder(0.002, 0.06), glow(team.color, opacity: 0.35), at: SIMD3<Float>(0, 0.001, 0))
        return (root, beam)
    }

    /// The wreck that replaces a destroyed building.
    static func wreck(scale: Float) -> Entity {
        let root = Entity()
        root.name = "wreck"
        if let art = Art.instance("Ruins") {
            art.scale = SIMD3<Float>(repeating: scale)
            root.addChild(art)
        } else {
            for i in 0..<6 {
                let a = Float(i) * 1.1
                add(root, box(0.014, 0.01, 0.012), metal(Palette.smoke), at: SIMD3<Float>(cos(a) * 0.02, 0.005, sin(a) * 0.02) * scale,
                    rotation: yawRotation(a))
            }
        }
        return root
    }

    /// A deployable turret (the card).
    static func turret(_ team: Team) -> (root: Entity, head: Entity) {
        let root = Entity()
        root.name = "turret"
        let head = Entity()
        head.name = "turretHead"
        if Art.has("Turret"), let art = Art.instance("Turret", team: team) {
            root.addChild(art)
            art.scale = SIMD3<Float>(repeating: 0.6)
            if let gun = art.findEntity(named: "TurretHead") { return (root, gun) }
            head.position = SIMD3<Float>(0, 0.03, 0)
        } else {
            add(root, cylinder(0.012, 0.016), metal(Palette.steel, roughness: 0.4), at: SIMD3<Float>(0, 0.006, 0))
            add(root, cylinder(0.02, 0.006), metal(Palette.steel), at: SIMD3<Float>(0, 0.02, 0))
            add(head, box(0.018, 0.012, 0.018, corner: 0.003), metal(team.color, roughness: 0.3, metallic: 0.5), at: .zero)
            add(head, box(0.004, 0.004, 0.02), metal(Palette.steel), at: SIMD3<Float>(-0.004, 0.001, 0.014))
            add(head, box(0.004, 0.004, 0.02), metal(Palette.steel), at: SIMD3<Float>(0.004, 0.001, 0.014))
            add(head, sphere(0.0025), glow(team.color), at: SIMD3<Float>(0, 0.004, 0.009))
            head.position = SIMD3<Float>(0, 0.034, 0)
        }
        root.addChild(head)
        return (root, head)
    }

    /// Billboarded health bar in the team's colour. Returns the holder and the fill to scale.
    static func healthBar(width: Float, team: Team) -> (holder: Entity, fill: Entity) {
        let holder = Entity()
        holder.components.set(BillboardComponent())
        add(holder, box(width + 0.002, 0.004, 0.0006, corner: 0.0008), glow(UIColor(red: 0.06, green: 0.06, blue: 0.07, alpha: 1)), at: .zero)
        let pivot = Entity()
        pivot.position = SIMD3<Float>(-width / 2, 0, 0.0005)
        holder.addChild(pivot)
        add(pivot, box(width, 0.0026, 0.0006), glow(team.color), at: SIMD3<Float>(width / 2, 0, 0))
        return (holder, pivot)
    }

    // MARK: - Cards

    /// A card in your hand: a dark glass tile with a rarity rim and a miniature on top.
    static func card(_ kind: CardKind) -> (root: Entity, face: Entity, figure: Entity, puppet: Puppet?) {
        let root = Entity()
        let face = Entity()
        face.name = "cardFace"
        root.addChild(face)
        add(face, box(0.058, 0.003, 0.074, corner: 0.006), glow(kind.rarityColor, opacity: 0.95), at: SIMD3<Float>(0, -0.0012, 0))
        add(face, box(0.054, 0.004, 0.07, corner: 0.005), metal(UIColor(red: 0.05, green: 0.06, blue: 0.09, alpha: 1), roughness: 0.25, metallic: 0.6),
            at: .zero)
        add(face, cylinder(0.0008, 0.017), glow(kind.rarityColor, opacity: 0.25), at: SIMD3<Float>(0, 0.0024, -0.008))
        // The miniature stands toward the card's far end so it never hides the name along the near edge.
        let figure = Entity()
        figure.name = "cardFigure"
        figure.position = SIMD3<Float>(0, 0.003, -0.009)
        face.addChild(figure)
        var puppet: Puppet?
        switch kind.role {
        case .unit:
            let made = unit(kind, team: .player)
            let size: Float = kind == .titan ? 0.36 : kind == .crusher || kind == .mech ? 0.48 : 0.66
            made.visual.scale = SIMD3<Float>(repeating: size)
            if kind.stats.flying { made.visual.position.y = 0.008 }
            figure.addChild(made.root)
            puppet = made.puppet
            puppet?.loop(.idle)
        case .building:
            let made = turret(.player)
            made.root.scale = SIMD3<Float>(repeating: 0.8)
            figure.addChild(made.root)
        case .spell where kind == .buzzsaw:
            let saw = buzzsaw(.player, radius: 0.01, halfWidth: 0.012)
            saw.root.position.y = 0.004
            figure.addChild(saw.root)
        case .spell:
            let color = kind == .emp ? Palette.cyan : kind == .hack ? Palette.magenta : Palette.orange
            add(figure, sphere(0.009), glow(color, opacity: 0.9), at: SIMD3<Float>(0, 0.016, 0))
            add(figure, cylinder(0.03, 0.0025), glow(.white, opacity: 0.9), at: SIMD3<Float>(0, 0.016, 0))
            add(figure, cylinder(0.001, 0.016), glow(color, opacity: 0.45), at: SIMD3<Float>(0, 0.001, 0))
        }
        // Pinch it directly, or look at it and pinch: both start a drag.
        interactive(root, size: SIMD3<Float>(0.06, 0.05, 0.076), center: SIMD3<Float>(0, 0.02, 0))
        return (root, face, figure, puppet)
    }

    // MARK: - Markers and effects

    /// A ring of radius 1 (scale it in x and z), with a faint fill.
    static func ring(_ color: UIColor, fill: Float = 0.12) -> Entity {
        let root = Entity()
        add(root, ringMesh, glow(color, opacity: 0.95), at: SIMD3<Float>(0, 0.0008, 0))
        if fill > 0 { add(root, cylinder(0.0006, 1), glow(color, opacity: fill), at: .zero) }
        return root
    }

    /// A flat ring in the XZ plane, radius 1 and 3% wide, seen from both sides: one mesh (it was
    /// 32 boxes, and shockwaves make a lot of rings).
    static let ringMesh: MeshResource = annulus(inner: 0.985, outer: 1.015, name: "ring")
    static let teamRingMesh: MeshResource = annulus(inner: 0.8, outer: 1.0, segments: 32, name: "teamRing")

    static func annulus(inner: Float, outer: Float, segments: Int = 48, name: String) -> MeshResource {
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        for (side, up) in [(0, Float(1)), (1, Float(-1))] {
            let base = UInt32(positions.count)
            for i in 0..<segments {
                let a = Float(i) / Float(segments) * 2 * .pi
                for r in [inner, outer] {
                    positions.append(SIMD3<Float>(sin(a) * r, 0, cos(a) * r))
                    normals.append(SIMD3<Float>(0, up, 0))
                }
            }
            for i in 0..<segments {
                let a0 = base + UInt32(2 * i), b0 = a0 + 1
                let a1 = base + UInt32(2 * ((i + 1) % segments)), b1 = a1 + 1
                indices += side == 0 ? [a0, b0, a1, a1, b0, b1] : [a0, a1, b0, a1, b1, b0]
            }
        }
        var d = MeshDescriptor(name: name)
        d.positions = MeshBuffers.Positions(positions)
        d.normals = MeshBuffers.Normals(normals)
        d.primitives = .triangles(indices)
        return (try? MeshResource.generate(from: [d])) ?? cylinder(0.0016, outer)
    }

    /// An open ring of wall, seen from inside: a panorama band round the viewer. `u` runs once
    /// round (left to right as you turn right), `v` from the bottom edge (0) to the top (1).
    static func band(radius: Float, bottom: Float, top: Float, segments: Int = 96, name: String) -> MeshResource {
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var uvs: [SIMD2<Float>] = []
        var indices: [UInt32] = []
        for i in 0...segments {
            let k = Float(i) / Float(segments)
            let a = k * 2 * .pi
            let out = SIMD3<Float>(sin(a), 0, cos(a))
            for (y, v) in [(bottom, Float(0)), (top, Float(1))] {
                positions.append(out * radius + SIMD3<Float>(0, y, 0))
                normals.append(-out)
                uvs.append(SIMD2<Float>(1 - k, v))
            }
        }
        for i in 0..<segments {
            let b0 = UInt32(2 * i), t0 = b0 + 1, b1 = b0 + 2, t1 = b0 + 3
            // Both windings: it's seen from inside whichever way the renderer culls.
            indices += [b0, t0, b1, b1, t0, t1, b0, b1, t0, b1, t1, t0]
        }
        var d = MeshDescriptor(name: name)
        d.positions = MeshBuffers.Positions(positions)
        d.normals = MeshBuffers.Normals(normals)
        d.textureCoordinates = MeshBuffers.TextureCoordinates(uvs)
        d.primitives = .triangles(indices)
        return (try? MeshResource.generate(from: [d])) ?? cylinder(top - bottom, radius)
    }

    /// A traffic lane: `count` short dashes of light spaced round a circle, each a small upright
    /// quad facing the middle (seen from both sides). One mesh, so a whole lane is one entity.
    static func dashRing(radius: Float, count: Int, length: Float, thickness: Float, name: String) -> MeshResource {
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        for i in 0..<count {
            let a = Float(i) / Float(count) * 2 * .pi
            let half = length / radius / 2
            let p0 = SIMD3<Float>(sin(a - half), 0, cos(a - half)) * radius
            let p1 = SIMD3<Float>(sin(a + half), 0, cos(a + half)) * radius
            let up = SIMD3<Float>(0, thickness / 2, 0)
            let base = UInt32(positions.count)
            positions += [p0 - up, p0 + up, p1 - up, p1 + up]
            let n = -SIMD3<Float>(sin(a), 0, cos(a))
            normals += [n, n, n, n]
            indices += [base, base + 1, base + 2, base + 2, base + 1, base + 3,
                        base, base + 2, base + 1, base + 2, base + 3, base + 1]
        }
        var d = MeshDescriptor(name: name)
        d.positions = MeshBuffers.Positions(positions)
        d.normals = MeshBuffers.Normals(normals)
        d.primitives = .triangles(indices)
        return (try? MeshResource.generate(from: [d])) ?? box(length, thickness, thickness)
    }

    static func bolt(_ color: UIColor) -> Entity {
        let root = Entity()
        // One opaque streak: a see-through halo on every shot in the air is overdraw for nothing.
        add(root, box(0.0018, 0.0018, 0.014), glow(color), at: .zero)
        return root
    }

    static func shell(_ color: UIColor) -> Entity {
        let root = Entity()
        add(root, sphere(0.0045), glow(color), at: .zero)
        add(root, sphere(0.0028), glow(.white), at: SIMD3<Float>(0, 0, 0.0025))
        return root
    }

    /// A column of light, 1 m tall and 1 m in radius, standing on its origin: scale it.
    static func beam(_ color: UIColor, opacity: Float = 0.5) -> Entity {
        let root = Entity()
        add(root, cylinder(1, 1), glow(color, opacity: opacity), at: SIMD3<Float>(0, 0.5, 0))
        add(root, cylinder(1, 0.35), glow(.white, opacity: min(1, opacity * 1.6)), at: SIMD3<Float>(0, 0.5, 0))
        return root
    }

    /// The finger-flick cue: a pulsing ring around a robot in the tutorial.
    static func flickCue() -> Entity {
        let root = ring(Palette.gold, fill: 0.08)
        root.name = "flickCue"
        return root
    }

    /// The tutorial's ghost fingertip: a bright dot with a halo.
    static func ghostFinger() -> Entity {
        let root = Entity()
        root.name = "ghostFinger"
        add(root, sphere(0.006), glow(.white), at: .zero)
        add(root, sphere(0.011), glow(Palette.gold, opacity: 0.4), at: .zero)
        return root
    }
}

extension UIColor {
    /// The same colour, darker (`k` of its brightness), fully opaque.
    func dimmed(_ k: CGFloat) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return UIColor(red: r * k, green: g * k, blue: b * k, alpha: 1)
    }
}
