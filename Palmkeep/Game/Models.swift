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

    // MARK: - The holo-table

    /// A dark steel mat with three glowing lanes, a magenta midline, each side's deploy zone and
    /// soft rim lights: reads as a game board on any real desk.
    static func board() -> Entity {
        let root = Entity()
        root.name = "board"
        let w = Layout.halfWidth * 2
        let d = Layout.halfDepth * 2

        // A plinth with some depth, so the board reads as a device sitting on your table.
        let panels = deck(root, width: w, depth: d)
        let mat = metal(Palette.deck, roughness: 0.45, metallic: 0.5)
        add(root, box(w + 0.016, 0.018, d + 0.016, corner: 0.004), mat, at: SIMD3<Float>(0, -0.009 - panels, 0))
        add(root, box(w + 0.02, 0.0016, d + 0.02, corner: 0.005), glow(Palette.magenta, opacity: 0.55),
            at: SIMD3<Float>(0, -0.012 - panels, 0))
        // Rim lights: your side cyan, theirs red, fading along the long edges.
        for (z, color) in [(d / 2 + 0.008, Palette.cyan), (-d / 2 - 0.008, Palette.red)] {
            add(root, box(w + 0.016, 0.0016, 0.0022), glow(color, opacity: 0.95), at: SIMD3<Float>(0, 0.0004, z))
        }
        for x in [-w / 2 - 0.008, w / 2 + 0.008] {
            for k in 0..<6 {
                let t = (Float(k) + 0.5) / 6
                let z = -d / 2 + t * d
                let color = t > 0.5 ? Palette.cyan : Palette.red
                let fade = abs(t - 0.5) * 2
                add(root, box(0.0022, 0.0016, d / 6 - 0.004), glow(color, opacity: 0.25 + 0.6 * fade), at: SIMD3<Float>(x, 0.0004, z))
            }
        }
        // Lanes: lighter strips with a dashed centre line.
        let laneMat = metal(UIColor(red: 0.13, green: 0.15, blue: 0.21, alpha: 1), roughness: 0.6, metallic: 0.3)
        let dash = glow(Palette.white, opacity: 0.22)
        for x in Layout.lanes {
            add(root, box(0.052, 0.0008, d - 0.05, corner: 0.0004), laneMat, at: SIMD3<Float>(x, 0.0004, 0))
            var z = -d / 2 + 0.05
            while z < d / 2 - 0.04 {
                add(root, box(0.0016, 0.0009, 0.012), dash, at: SIMD3<Float>(x, 0.0009, z))
                z += 0.03
            }
        }
        // A faint grid.
        let grid = glow(Palette.cyan, opacity: 0.06)
        var gz = -d / 2 + 0.06
        while gz < d / 2 - 0.02 {
            add(root, box(w - 0.01, 0.0003, 0.0008), grid, at: SIMD3<Float>(0, 0.0002, gz))
            gz += 0.06
        }
        // The midline.
        add(root, box(w, 0.0008, 0.014), glow(Palette.magenta, opacity: 0.28), at: SIMD3<Float>(0, 0.0005, 0))
        add(root, box(w, 0.001, 0.0024), glow(Palette.magenta, opacity: 0.9), at: SIMD3<Float>(0, 0.0007, 0))

        // Deploy zones, lit while you carry a card.
        let zone = Entity()
        zone.name = "deployZone"
        let depth = Layout.deployBack - Layout.deployFront
        add(zone, box(w - 0.004, 0.0006, depth), glow(Palette.cyan, opacity: 0.12),
            at: SIMD3<Float>(0, 0.0012, (Layout.deployBack + Layout.deployFront) / 2))
        zone.isEnabled = false
        root.addChild(zone)
        for lane in [0, 2] {
            let push = Entity()
            push.name = "pushZone\(lane)"
            let pd = Layout.deployFront - Layout.pushFront
            add(push, box(0.11, 0.0006, pd), glow(Palette.cyan, opacity: 0.12),
                at: SIMD3<Float>(Layout.lanes[lane], 0.0012, (Layout.deployFront + Layout.pushFront) / 2))
            push.isEnabled = false
            root.addChild(push)
        }

        dress(root)
        // Taps on the mat (deploys without hand tracking) need a target.
        interactive(root, size: SIMD3<Float>(w, 0.01, d), center: SIMD3<Float>(0, -0.004, 0), hover: false)
        return root
    }

    /// The play surface: Scifi Kit floor panels in gunmetal, laid edge to edge just under the lane
    /// markings, and a slim pylon at each corner. Without the art, the plain plinth top shows.
    /// Returns how deep the panels are (0 without the art), so the plinth sits under them.
    private static func deck(_ root: Entity, width w: Float, depth d: Float) -> Float {
        guard let template = Art.instance("DeckTile") else { return 0 }
        let bounds = template.visualBounds(relativeTo: nil)
        let size = max(bounds.extents.x, bounds.extents.z)
        guard size > 0.001 else { return 0 }
        let across = max(1, Int((w / size).rounded())), along = max(1, Int((d / size).rounded()))
        let scale = SIMD3<Float>(w / Float(across) / bounds.extents.x, 1, d / Float(along) / bounds.extents.z)
        let lift = -bounds.max.y - 0.0002
        let center = (bounds.min + bounds.max) / 2
        let tiles = Entity()
        tiles.name = "deckTiles"
        for i in 0..<across {
            for k in 0..<along {
                let tile = i == 0 && k == 0 ? template : template.clone(recursive: true)
                tile.scale = scale
                tile.position = SIMD3<Float>(-w / 2 + (Float(i) + 0.5) * w / Float(across) - center.x * scale.x, lift,
                                             -d / 2 + (Float(k) + 0.5) * d / Float(along) - center.z * scale.z)
                // Alternate the panel's turn so the seams don't line up into stripes.
                if (i + k) % 2 == 1 { tile.orientation = yawRotation(.pi) }
                tiles.addChild(tile)
            }
        }
        root.addChild(tiles)
        for (x, z) in [(-1, -1), (1, -1), (-1, 1), (1, 1)] as [(Float, Float)] {
            guard let pylon = Art.instance("DeckPylon") else { break }
            pylon.position = SIMD3<Float>(x * (w / 2 + 0.03), -0.018, z * (d / 2 - 0.02))
            pylon.orientation = yawRotation(x > 0 ? -.pi / 2 : .pi / 2)
            root.addChild(pylon)
            add(pylon, sphere(0.0035), glow(z > 0 ? Palette.cyan : Palette.red, opacity: 0.95), at: SIMD3<Float>(0, 0.072, 0))
        }
        return bounds.extents.y + 0.0002
    }

    /// Props along the long edges, between the outer lanes and the rim, when the art is there.
    private static func dress(_ root: Entity) {
        let names = Art.propNames.filter { Art.has($0) }
        guard !names.isEmpty else { return }
        let zs: [Float] = [-0.27, -0.19, -0.1, -0.03, 0.05, 0.12, 0.2, 0.28]
        var n = 0
        for side: Float in [-1, 1] {
            for (k, z) in zs.enumerated() where (k + (side > 0 ? 1 : 0)) % 2 == 0 || abs(z) < 0.15 {
                guard let prop = Art.instance(names[n % names.count]) else { continue }
                n += 1
                prop.position = SIMD3<Float>(side * 0.218, 0, z)
                prop.orientation = yawRotation(side > 0 ? -.pi / 2 : .pi / 2 + Float(k) * 0.4)
                prop.scale = SIMD3<Float>(repeating: 0.75)
                root.addChild(prop)
            }
        }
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
        add(ring, cylinder(0.0006, radius), glow(team.color, opacity: 0.32), at: .zero)
        add(ring, cylinder(0.0004, radius * 0.72), glow(.black, opacity: 0.5), at: SIMD3<Float>(0, 0.0002, 0))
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
        add(holder, box(width + 0.002, 0.004, 0.0006, corner: 0.0008), glow(.black, opacity: 0.65), at: .zero)
        let pivot = Entity()
        pivot.position = SIMD3<Float>(-width / 2, 0, 0.0005)
        holder.addChild(pivot)
        add(pivot, box(width, 0.0026, 0.0006), glow(team.color), at: SIMD3<Float>(width / 2, 0, 0))
        return (holder, pivot)
    }

    static func contactShadow(radius: Float) -> Entity {
        let holder = Entity()
        holder.name = "shadow"
        if let art = Art.instance("Shadow", shadows: false) {
            art.scale = SIMD3<Float>(repeating: radius)
            holder.addChild(art)
        } else {
            add(holder, cylinder(0.0004, radius * 0.8), glow(.black, opacity: 0.25), at: .zero)
        }
        holder.position.y = 0.0006
        return holder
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
        case .spell:
            let color = kind == .emp ? Palette.cyan : Palette.orange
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
        let segments = 32
        let rim = glow(color, opacity: 0.95)
        for i in 0..<segments {
            let a = Float(i) / Float(segments) * 2 * .pi
            add(root, box(2 * .pi / Float(segments) * 1.05, 0.0016, 0.03), rim,
                at: SIMD3<Float>(sin(a), 0.0008, cos(a)), rotation: yawRotation(a))
        }
        if fill > 0 { add(root, cylinder(0.0006, 1), glow(color, opacity: fill), at: .zero) }
        return root
    }

    static func bolt(_ color: UIColor) -> Entity {
        let root = Entity()
        add(root, box(0.0014, 0.0014, 0.014), glow(color), at: .zero)
        add(root, box(0.0028, 0.0028, 0.008), glow(color, opacity: 0.35), at: SIMD3<Float>(0, 0, -0.002))
        return root
    }

    static func shell(_ color: UIColor) -> Entity {
        let root = Entity()
        add(root, sphere(0.0032), glow(.white), at: .zero)
        add(root, sphere(0.0055), glow(color, opacity: 0.45), at: .zero)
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
