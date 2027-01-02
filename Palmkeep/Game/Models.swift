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
        // As bright as it says: toned down like the rest of the picture, gold turns to mustard.
        var material = UnlitMaterial(applyPostProcessToneMap: false)
        material.color = .init(tint: color)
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

    /// A torn bit of plating about 1 m across (scale it), in one of three shapes.
    static func scrap(_ k: Int) -> MeshResource {
        cached("scrap\(k % 3)") {
            var rng = SplitMix(seed: UInt64(41 + k % 3))
            // A flat box, each corner torn in by its own amount and each half of a face lit on its own.
            let corners = (0..<8).map { i in
                SIMD3<Float>((i & 1 == 0 ? -1 : 1) * Float.random(in: 0.2...0.62, using: &rng),
                             (i & 2 == 0 ? -1 : 1) * Float.random(in: 0.06...0.2, using: &rng),
                             (i & 4 == 0 ? -1 : 1) * Float.random(in: 0.25...0.75, using: &rng))
            }
            var positions: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = []
            for face in [[1, 3, 7, 5], [0, 4, 6, 2], [2, 6, 7, 3], [0, 1, 5, 4], [4, 5, 7, 6], [0, 2, 3, 1]] {
                for half in [[0, 1, 2], [0, 2, 3]] {
                    let p = half.map { corners[face[$0]] }
                    positions += p
                    normals += Array(repeating: simd_normalize(simd_cross(p[1] - p[0], p[2] - p[0])), count: 3)
                }
            }
            var d = MeshDescriptor(name: "scrap")
            d.positions = MeshBuffers.Positions(positions)
            d.normals = MeshBuffers.Normals(normals)
            d.primitives = .triangles((0..<UInt32(positions.count)).map { $0 })
            return (try? MeshResource.generate(from: [d])) ?? .generateBox(size: SIMD3<Float>(1, 0.3, 1.2), cornerRadius: 0)
        }
    }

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

    /// How many meshes, materials and shapes are kept to be used again (harness/Leaks, DemoSoak).
    static var kept: Int { meshCache.count + metalCache.count + glowCache.count + shapeCache.count }

    // MARK: - Table picking

    static func tableHighlight() -> Entity {
        let pad = ModelEntity(mesh: box(1, 0.004, 1), materials: [glow(Palette.cyan, opacity: 0.2)])
        interactive(pad, size: SIMD3<Float>(1, 0.01, 1))
        return pad
    }

    // MARK: - The board

    /// The board is a physical slab lying on your table: a graphite body with a chamfered edge,
    /// a brushed-metal rim, deck plates (a baked texture: seams, bolts, wear) enamelled blue on your
    /// half and red on theirs, and a recessed trench across the middle with a magenta light in
    /// its floor. Lit by the room (PBR) and casting a shadow onto the table, so it reads as an
    /// object rather than a projection. Few, opaque parts: no hairline grid, no stacked
    /// transparent layers (they cost overdraw, and the real table showing through them is what
    /// went soft when you leaned in).
    static func slab(_ arena: MapLayout) -> Entity {
        let slab = Entity()
        slab.name = "slab"
        // What lights up on each side hangs together: it goes out with that side's core (`Slab.light`).
        for team in [Team.player, .enemy] {
            let half = Entity()
            half.name = Slab.half(team)
            slab.addChild(half)
        }
        let w = Layout.halfWidth * 2
        let d = Layout.halfDepth * 2
        let t = Slab.thickness
        let deckDepth: Float = 0.006
        let rim = Slab.rim
        // A seam with a light in it parts your half from theirs; in Chrome Heights a gap does (Depths).
        let trench = arena == .heights ? 2 * Tuning.gapHalf : Slab.trench

        // Body: below the deck, out to the rim (which has its own if it's the modelled one).
        let out = Art.has("BoardRim") ? 0 : 2 * rim
        let body = add(slab, box(w + out, t - deckDepth, d + out, corner: 0.004), Slab.bodyMaterial,
                       at: SIMD3<Float>(0, -deckDepth - (t - deckDepth) / 2, 0))
        body.components.set(GroundingShadowComponent(castsShadow: true))

        // The deck, a half each, the arena's own picture across both.
        let half = Layout.halfDepth - trench / 2
        let skin = Profile.measure("deck pictures") { Slab.loadTextures(arena.skin) }
        for (team, tint) in [(Team.player, Slab.playerTint), (.enemy, Slab.enemyTint)] {
            let middle = -team.forward * (trench / 2 + half / 2)
            guard let holder = slab.findEntity(named: Slab.half(team)) else { continue }
            let floor: ModelEntity
            if let skin {
                floor = add(holder, Slab.sheet(width: w, from: middle - half / 2, to: middle + half / 2), Slab.deck(skin), at: .zero)
            } else {
                floor = add(holder, box(w, deckDepth, half), Slab.plain(tint), at: SIMD3<Float>(0, -deckDepth / 2, middle))
            }
            floor.name = "floor"
        }
        if arena == .docks, let edge = Slab.loadTextures("edge") {
            // The way off is along both long sides: they're painted for it.
            for sx: Float in [-1, 1] {
                let band = add(slab, .generatePlane(width: d, depth: Slab.edgeBand), Slab.edge(edge, length: d),
                               at: SIMD3<Float>(sx * (w / 2 - Slab.edgeBand / 2), 0.0003, 0))
                band.orientation = yawRotation(sx * .pi / 2)
            }
        }
        if trim(slab, arena: arena, w: w, d: d) { return slab }

        // Without the modelled rim: the trench, a lit floor and faintly lit walls.
        if arena != .heights {
            add(slab, box(w, 0.0006, trench), glow(Palette.magenta), at: SIMD3<Float>(0, -deckDepth + 0.0003, 0))
            for sign: Float in [-1, 1] {
                add(slab, box(w, deckDepth - 0.0008, 0.0006), Slab.trenchWall,
                    at: SIMD3<Float>(0, -deckDepth / 2 - 0.0004, sign * (trench / 2 - 0.0003)))
            }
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
        return slab
    }

    /// The rim round the deck and the seam across it, from the pieces in BoardRim: corners and blocks as they are, straight
    /// bars stretched to what's left between them. The near half in your colour, the far one in theirs.
    private static func trim(_ slab: Entity, arena: MapLayout, w: Float, d: Float) -> Bool {
        // (The slab's body casts the shadow.)
        guard let mine = Art.instance("BoardRim", team: .player, shadows: false), let theirs = Art.instance("BoardRim", team: .enemy, shadows: false),
              let bare = Art.instance("BoardRim", shadows: false) else { return false }
        func lay(_ name: String, of art: Entity, at p: SIMD3<Float>, turn: Float, length: Float? = nil, on holder: Entity? = nil) {
            guard let part = piece(name, of: art) else { return }
            part.position = p
            part.orientation = yawRotation(turn)
            // The straight pieces are modelled 100 mm long.
            if let length { part.scale.x = length / 0.1 }
            (holder ?? slab).addChild(part)
        }
        let arm: Float = 0.044, mid: Float = 0.022
        for (art, team, sz) in [(mine, Team.player, Float(1)), (theirs, .enemy, -1)] {
            let back: Float = sz > 0 ? 0 : .pi, holder = slab.findEntity(named: Slab.half(team))
            lay("RimBar", of: art, at: SIMD3<Float>(0, 0, sz * d / 2), turn: back, length: w - 2 * arm, on: holder)
            for sx: Float in [-1, 1] {
                // The corner piece is the near right one; quarter turns make the others.
                let turn: Float = sx > 0 ? (sz > 0 ? 0 : .pi / 2) : (sz > 0 ? -.pi / 2 : .pi)
                lay("RimCorner", of: art, at: SIMD3<Float>(sx * w / 2, 0, sz * d / 2), turn: turn, on: holder)
                lay("RimBlock", of: art, at: SIMD3<Float>(sx * w * 0.23, 0, sz * d / 2), turn: back, on: holder)
                let middle = (mid + d / 2 - arm) / 2
                lay("RimBar", of: art, at: SIMD3<Float>(sx * w / 2, 0, sz * middle), turn: sx * .pi / 2, length: d / 2 - arm - mid, on: holder)
                lay("RimBlock", of: art, at: SIMD3<Float>(sx * w / 2, 0, sz * middle), turn: sx * .pi / 2, on: holder)
            }
        }
        for sx: Float in [-1, 1] { lay("RimMid", of: bare, at: SIMD3<Float>(sx * w / 2, 0, 0), turn: sx * .pi / 2) }
        if arena != .heights { lay("MidSeam", of: bare, at: .zero, turn: 0, length: w) }
        return true
    }

    /// One piece of a model file that carries several, ready to place: its own origin at zero, on the game's axes. Each
    /// call is a new copy.
    static func piece(_ name: String, of art: Entity) -> Entity? {
        guard let part = art.findEntity(named: name) else { return nil }
        let copy = part.clone(recursive: true)
        part.parent?.addChild(copy)
        let holder = Entity()
        holder.name = name
        art.addChild(holder)
        holder.position = part.position(relativeTo: art)
        // (The part's own axes are Blender's, Z up.)
        holder.addChild(copy, preservingWorldTransform: true)
        holder.removeFromParent()
        holder.position = .zero
        return holder
    }

    /// Everything on the board but the slab, which comes and goes with a setting (`applyBoardLook`):
    /// "bareEdge" (an outline and a midline) stands in for it on your bare table.
    static func board() -> Entity {
        let board = Entity()
        board.name = "board"
        let w = Layout.halfWidth * 2
        let d = Layout.halfDepth * 2
        let trench = Slab.trench

        // Without the slab: where the board ends, the middle line and the lanes, drawn on your table.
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
        // A dim line down the middle of each lane, in each half's colour. Never on the slab: there they
        // read as unexplained stripes.
        for x in Layout.lanes {
            for (sign, color) in [(Float(1), Palette.cyan), (Float(-1), Palette.red)] {
                let from = trench / 2 + 0.03
                let to = Layout.halfDepth - 0.035
                add(bare, box(0.003, 0.0003, to - from), Slab.laneMaterial(color),
                    at: SIMD3<Float>(x, 0.00015, sign * (from + to) / 2))
            }
        }
        board.addChild(bare)

        // Deploy zones, lit while you carry a card: a clear line round where it may land.
        let zone = Entity()
        zone.name = "deployZone"
        // The light in them fades out across the line you may not cross, and where a push zone takes over there they add up to one.
        let fade: Float = 0.03
        let front = Layout.deployFront - fade / 2
        zone.addChild(patch(Palette.cyan, size: SIMD2<Float>(w, Layout.halfDepth - front), fade: fade, strength: 0.16,
                            at: SIMD3<Float>(0, 0.0016, (Layout.halfDepth + front) / 2)))
        zone.isEnabled = false
        board.addChild(zone)
        func edge(_ parent: Entity, _ points: [SIMD2<Float>]) {
            for (a, b) in zip(points, points.dropFirst()) {
                parent.addChild(rule(Palette.cyan, from: SIMD3<Float>(a.x, 0.0018, a.y), to: SIMD3<Float>(b.x, 0.0018, b.y)))
            }
        }
        let side = w / 2 - 0.006, near = Layout.halfDepth - 0.006, line = Layout.deployFront
        edge(zone, [SIMD2<Float>(-side, line), SIMD2<Float>(-side, near), SIMD2<Float>(side, near), SIMD2<Float>(side, line)])
        let (left, right, reach) = (Layout.lanes[0], Layout.lanes[2], Layout.pushWidth / 2)
        for (from, to) in [(-side, left - reach), (left + reach, right - reach), (right + reach, side)] where to > from {
            edge(zone, [SIMD2<Float>(from, line), SIMD2<Float>(to, line)])
        }
        for lane in [0, 2] {
            let x = Layout.lanes[lane], from = max(x - reach, -side), to = min(x + reach, side)
            // Where you may go on once their tower's down. Until then it's part of the line.
            let shut = Entity()
            shut.name = "frontLine\(lane)"
            edge(shut, [SIMD2<Float>(from, line), SIMD2<Float>(to, line)])
            zone.addChild(shut)
            let push = Entity()
            push.name = "pushZone\(lane)"
            push.addChild(patch(Palette.cyan, size: SIMD2<Float>(Layout.pushWidth - 0.01 + fade, Layout.deployFront - Layout.pushFront + fade), fade: fade,
                                strength: 0.16, at: SIMD3<Float>(x, 0.0016, (Layout.deployFront + Layout.pushFront) / 2)))
            edge(push, [SIMD2<Float>(from, line), SIMD2<Float>(from, Layout.pushFront), SIMD2<Float>(to, Layout.pushFront), SIMD2<Float>(to, line)])
            push.isEnabled = false
            board.addChild(push)
        }

        // Taps on the mat (deploys without hand tracking) need a target.
        interactive(board, size: SIMD3<Float>(w, 0.01, d), center: SIMD3<Float>(0, -0.004, 0), hover: false)
        return board
    }

    // MARK: - Board handles

    /// What you pinch to set the board up, outside a fight: a bracket on each corner to resize it
    /// (`handle-corner-<i>`), a bar on your edge to move it (`handle-move`) and beside that a knob to
    /// turn it (`handle-turn`). In metres: `layoutHandles` places them and keeps them that size.
    static func handles() -> Entity {
        let root = Entity()
        root.name = "handles"
        let mat = glow(Palette.white, opacity: 0.9)
        for (i, c) in GameController.boardCorners.enumerated() {
            let handle = Entity()
            handle.name = "handle-corner-\(i)"
            if let art = Art.instance("HandleCorner", team: .player) {
                // Built for the near right corner: its arms run left and away from you.
                art.orientation = yawRotation([-.pi / 2, 0, .pi / 2, .pi][i])
                handle.addChild(art)
            } else {
                let arm: Float = 0.032
                add(handle, box(arm, 0.006, 0.006, corner: 0.002), mat, at: SIMD3<Float>(-c.x * arm / 2, 0, 0))
                add(handle, box(0.006, 0.006, arm, corner: 0.002), mat, at: SIMD3<Float>(0, 0, -c.y * arm / 2))
            }
            interactive(handle, size: SIMD3<Float>(0.055, 0.035, 0.055), center: SIMD3<Float>(-c.x * 0.01, 0, -c.y * 0.01))
            root.addChild(handle)
        }
        let bar = Entity()
        bar.name = "handle-move"
        if let art = Art.instance("HandleBar", team: .player) {
            bar.addChild(art)
        } else {
            add(bar, box(0.1, 0.007, 0.011, corner: 0.0035), mat, at: .zero)
        }
        interactive(bar, size: SIMD3<Float>(0.12, 0.035, 0.04))
        root.addChild(bar)
        let knob = Entity()
        knob.name = "handle-turn"
        if let art = Art.instance("HandleTurn", team: .player) {
            knob.addChild(art)
        } else {
            add(knob, cylinder(0.006, 0.011), mat, at: .zero)
        }
        interactive(knob, size: SIMD3<Float>(0.04, 0.035, 0.04))
        root.addChild(knob)
        return root
    }

    // MARK: - Units and buildings

    /// A unit's model, tinted for its side. Returns the root (feet at the origin) and the visual
    /// child that carries the meshes.
    static func unit(_ card: CardKind, team: Team, art own: String? = nil) -> (root: Entity, visual: Entity, puppet: Puppet?) {
        let root = Entity()
        root.name = "unit"
        let visual = Entity()
        root.addChild(visual)
        let name = own.flatMap { Art.has($0) ? $0 : nil } ?? card.artName(for: team)
        var puppet: Puppet?
        if let art = Art.instance(name, team: team) {
            visual.addChild(art)
            puppet = Puppet(art, name: name)
            // A gunship's two fans turn (Combatant.tickVisual).
            for fan in ["FanL", "FanR"] where card == .gunship {
                let pivot = Entity()
                pivot.name = "fan"
                visual.addChild(pivot)
                hang(fan, of: art, on: pivot)
            }
        } else {
            add(visual, sphere(0.012), metal(team.color, roughness: 0.4), at: SIMD3<Float>(0, 0.014, 0))
            add(visual, sphere(0.004), glow(.white), at: SIMD3<Float>(0, 0.02, 0.009))
        }
        return (root, visual, puppet)
    }

    /// A side turret: that side's tower with a gunner standing on top who turns to aim.
    static func tower(_ team: Team) -> (root: Entity, head: Entity, puppet: Puppet?) {
        let root = Entity()
        root.name = "tower"
        let head = Entity()
        head.name = "towerHead"
        head.position = SIMD3<Float>(0, 0.072, 0)
        root.addChild(head)
        guard let tower = Art.instance(team == .player ? "GunTower" : "EnemyTower", team: team) else {
            add(root, cylinder(0.07, 0.016), metal(Palette.steel), at: SIMD3<Float>(0, 0.035, 0))
            add(head, box(0.014, 0.01, 0.026), metal(team.color, roughness: 0.3), at: SIMD3<Float>(0, 0.005, 0.006))
            return (root, head, nil)
        }
        root.addChild(tower)
        let name = team == .player ? "Gunner" : "Gunbot"
        guard let gunner = Art.instance(name, team: team) else { return (root, head, nil) }
        head.addChild(gunner)
        return (root, head, Puppet(gunner, name: name))
    }

    /// A base's core, and its heart, which turns and pulses: the cell in your reactor, the shard in their claw.
    static func core(_ team: Team) -> (root: Entity, heart: Entity) {
        let root = Entity()
        root.name = "core"
        let heart = Entity()
        heart.name = "coreHeart"
        root.addChild(heart)
        if let art = Art.instance(team == .player ? "Core" : "EnemyCore", team: team) {
            root.addChild(art)
            hang("CoreSpin", of: art, on: heart)
        } else {
            add(root, box(0.09, 0.09, 0.07, corner: 0.006), metal(Palette.steel), at: SIMD3<Float>(0, 0.045, 0))
            heart.position.y = 0.098
            add(heart, sphere(0.0095), glow(team.color), at: .zero)
        }
        return (root, heart)
    }

    /// Hangs a model's moving part on `pivot`, which has the game's axes. The part's own are Blender's, Z up:
    /// turning it by those tips it over. A model without that part just doesn't move.
    static func hang(_ name: String, of art: Entity, on pivot: Entity) {
        guard let part = art.findEntity(named: name) else { return }
        pivot.position = part.position(relativeTo: pivot.parent)
        pivot.addChild(part, preservingWorldTransform: true)
    }

    /// What a destroyed tower or core leaves, turned any way round so no two look the same. Built to the
    /// tower's size: a core's is that, bigger.
    static func wreck(of role: Combatant.Role) -> Entity {
        let root = Entity()
        root.name = "wreck"
        root.scale = SIMD3<Float>(repeating: role == .core ? 1.9 : 1)
        root.orientation = yawRotation(Float.random(in: 0..<2 * .pi))
        root.addChild(shade(0.054, 0.052))
        if let art = Art.instance("Wreck") {
            root.addChild(art)
        } else {
            for i in 0..<6 {
                let a = Float(i) * 1.1
                add(root, box(0.014, 0.01, 0.012), metal(Palette.smoke), at: SIMD3<Float>(cos(a) * 0.02, 0.005, sin(a) * 0.02),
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
        root.addChild(head)
        if let art = Art.instance("Turret", team: team) {
            root.addChild(art)
            hang("TurretHead", of: art, on: head)
            return (root, head)
        }
        add(root, cylinder(0.012, 0.016), metal(Palette.steel, roughness: 0.4), at: SIMD3<Float>(0, 0.006, 0))
        add(root, cylinder(0.02, 0.006), metal(Palette.steel), at: SIMD3<Float>(0, 0.02, 0))
        add(head, box(0.018, 0.012, 0.018, corner: 0.003), metal(team.color, roughness: 0.3, metallic: 0.5), at: .zero)
        add(head, box(0.004, 0.004, 0.02), metal(Palette.steel), at: SIMD3<Float>(-0.004, 0.001, 0.014))
        add(head, box(0.004, 0.004, 0.02), metal(Palette.steel), at: SIMD3<Float>(0.004, 0.001, 0.014))
        add(head, sphere(0.0025), glow(team.color), at: SIMD3<Float>(0, 0.004, 0.009))
        head.position = SIMD3<Float>(0, 0.034, 0)
        return (root, head)
    }

    /// Cargo the Foreman throws: a supply crate of theirs.
    static func cargo() -> Entity {
        let root = Entity()
        root.name = "cargo"
        if let art = Art.instance("SupplyCrate", team: .enemy) {
            art.scale = SIMD3<Float>(repeating: 1.2)
            root.addChild(art)
        } else {
            add(root, box(0.034, 0.022, 0.025, corner: 0.002), metal(Palette.red), at: SIMD3<Float>(0, 0.011, 0))
        }
        return root
    }

    // MARK: - Cards

    /// A card on your tray, in metres: the proportions of its picture.
    static let cardSize = SIMD2<Float>(0.060, 0.084)

    /// A card in your hand: a dark metal plate. Its face (`TrayCard`) is mounted on it.
    static func card() -> (root: Entity, face: Entity) {
        let root = Entity()
        let face = Entity()
        face.name = "cardFace"
        root.addChild(face)
        // A little of the plate shows all round the picture: that lights up when you look at the card.
        add(face, cutPlate(cardSize.x + 0.003, cardSize.y + 0.003, height: 0.0032, corner: 0.0075, bevel: 0.0009),
            metal(UIColor(red: 0.2, green: 0.21, blue: 0.26, alpha: 1), roughness: 0.32, metallic: 0.85), at: SIMD3<Float>(0, -0.0032, 0))
        // Pinch it directly, or look at it and pinch: both start a drag.
        interactive(root, size: SIMD3<Float>(0.064, 0.03, 0.088), center: SIMD3<Float>(0, 0.006, 0), hover: false)
        root.components.set(HoverEffectComponent(.highlight(.init(color: .white, strength: 2))))
        return (root, face)
    }

    /// The game's shape (`Cut`, on screen) as a plate lying on y = 0: its top left and bottom right corners cut off, seen from above
    /// with -z up, and its upper edge bevelled so it catches the light.
    static func cutPlate(_ width: Float, _ depth: Float, height: Float, corner c: Float, bevel: Float) -> MeshResource {
        cached("cut\(width),\(depth),\(height),\(c),\(bevel)") {
            let x = width / 2, z = depth / 2
            let foot = [SIMD2<Float>(-x + c, -z), SIMD2(x, -z), SIMD2(x, z - c), SIMD2(x - c, z), SIMD2(-x, z), SIMD2(-x, -z + c)]
            let out = foot.indices.map { i -> SIMD2<Float> in
                let d = simd_normalize(foot[(i + 1) % 6] - foot[i])
                return SIMD2(d.y, -d.x)
            }
            // The outline moved in by the bevel, for the top.
            let top = foot.indices.map { i -> SIMD2<Float> in
                let a = out[(i + 5) % 6], b = out[i]
                return foot[i] - (a + b) * (bevel / (1 + simd_dot(a, b)))
            }
            var positions: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = [], indices: [UInt32] = []
            func face(_ corners: [SIMD3<Float>], _ normal: SIMD3<Float>) {
                let base = UInt32(positions.count)
                positions += corners
                normals += Array(repeating: normal, count: corners.count)
                for k in 1..<UInt32(corners.count - 1) { indices += [base, base + k + 1, base + k] }
            }
            func at(_ p: SIMD2<Float>, _ y: Float) -> SIMD3<Float> { SIMD3<Float>(p.x, y, p.y) }
            for i in 0..<6 {
                let j = (i + 1) % 6, shoulder = height - bevel
                let side = SIMD3<Float>(out[i].x, 0, out[i].y)
                face([at(foot[i], 0), at(foot[j], 0), at(foot[j], shoulder), at(foot[i], shoulder)], side)
                face([at(foot[i], shoulder), at(foot[j], shoulder), at(top[j], height), at(top[i], height)], simd_normalize(side + SIMD3<Float>(0, 1, 0)))
            }
            face(top.map { at($0, height) }, SIMD3<Float>(0, 1, 0))
            face(foot.reversed().map { at($0, 0) }, SIMD3<Float>(0, -1, 0))
            var d = MeshDescriptor(name: "cutPlate")
            d.positions = MeshBuffers.Positions(positions)
            d.normals = MeshBuffers.Normals(normals)
            d.primitives = .triangles(indices)
            return (try? MeshResource.generate(from: [d])) ?? .generateBox(size: SIMD3<Float>(width, height, depth), cornerRadius: 0)
        }
    }

    /// What a robot is made of before it's there: light, but solid and shaded, so you can see which one it is.
    static func hologram(_ color: UIColor) -> PhysicallyBasedMaterial {
        let k = "hologram" + key(color)
        if let m = metalCache[k] { return m }
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: color.dimmed(0.5))
        m.emissiveColor = .init(color: color)
        m.emissiveIntensity = 0.4
        m.roughness = .init(floatLiteral: 0.3)
        m.metallic = .init(floatLiteral: 0)
        metalCache[k] = m
        return m
    }

    /// Everything on a model in one material: a robot made of light.
    static func paint(_ entity: Entity, _ material: any RealityKit.Material) {
        if var model = entity.components[ModelComponent.self] {
            model.materials = model.materials.map { _ in material }
            entity.components.set(model)
        }
        for child in entity.children { paint(child, material) }
    }

    /// The board's own lamps, so its robots have a lit side, a dark side and a bright edge whatever your room is like: a warm one
    /// over your left shoulder, a colder and stronger one from behind their base, low enough that the wet deck doesn't mirror it into
    /// your eyes. Out in Neon City the moon is the one behind them, and the first is white, or nothing out there would be.
    static func lamps(inCity: Bool) -> Entity {
        let lamps = Entity()
        lamps.name = "lamps"
        let shoulder = SIMD3<Float>(-0.7, 1.2, 0.8)
        for (from, color, lux) in inCity ? [(shoulder, UIColor(red: 0.95, green: 0.97, blue: 1, alpha: 1), Float(2500))]
                                         : [(shoulder, UIColor(red: 1, green: 0.93, blue: 0.84, alpha: 1), Float(1800)),
                                            (SIMD3<Float>(0.6, 0.36, -1.2), UIColor(red: 0.66, green: 0.82, blue: 1, alpha: 1), Float(3800))] {
            let lamp = Entity()
            lamp.components.set(DirectionalLightComponent(color: color, intensity: lux))
            lamps.addChild(lamp)
            lamp.look(at: .zero, from: from, relativeTo: lamps)
        }
        return lamps
    }

    // MARK: - Markers and effects

    /// Adds a picture lying on the deck to `parent`, `size` wide and deep and `y` above it.
    private static func lay(_ sprite: Sprite, _ color: UIColor, _ size: SIMD2<Float>, strength: Float = 1, y: Float, on parent: Entity) {
        guard let material = Sprites.material(sprite, tint: color, step: Sprites.step(strength)) else { return }
        add(parent, Sprites.card(sprite, frame: 0), material, at: SIMD3<Float>(0, y, 0), scale: SIMD3<Float>(size.x, size.y, 1),
            rotation: simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0)))
    }

    /// A target drawn on the deck in light, radius 1 (scale it in x and z), with a glow of strength `fill` inside.
    static func ring(_ color: UIColor, fill: Float = 0.3) -> Entity {
        let root = Entity()
        lay(.glow, color, SIMD2(2, 2), strength: fill, y: 0.0006, on: root)
        // Its circle is at nine tenths of the picture.
        lay(.mark, color, SIMD2(2, 2) / 0.9, y: 0.0008, on: root)
        return root
    }

    /// Where a blow is going to land, radius 1: a red ring as wide as it will reach, and inside it a disc that `fill`s it up as the
    /// blow comes. Full, it hits.
    static func warning() -> Entity {
        let root = Entity(), disc = Entity()
        lay(.fill, Palette.red, SIMD2(2, 2) / 0.94, y: 0.0006, on: disc)
        root.addChild(disc)
        lay(.mark, Palette.red, SIMD2(2, 2) / 0.9, y: 0.0008, on: root)
        fill(root, 0)
        return root
    }

    static func fill(_ warning: Entity, _ share: Float) {
        let k = min(max(share, 0.02), 1)
        warning.children.first?.scale = SIMD3<Float>(k, 1, k)
    }

    /// A lane something is about to cross the board in, `length` along x and `depth` across: hazard tape down both sides, arrows the
    /// way it comes (+x), and the same red, running down it (`fillLane`). At the end, it's there.
    static func lane(_ length: Float, depth: Float) -> Entity {
        let root = Entity(), red = Entity(), edge: Float = 0.006
        red.position = SIMD3<Float>(-length / 2, 0.0012, 0)
        add(red, box(1, 0.0004, 1), glow(Palette.red, opacity: 0.45), at: SIMD3<Float>(0.5, 0, 0), scale: SIMD3<Float>(1, 1, depth - 2 * edge))
        root.addChild(red)
        for side: Float in [-1, 1] {
            let strip = tape(length, depth: edge, lit: true)
            strip.position = SIMD3<Float>(0, 0.0014, side * (depth - edge) / 2)
            root.addChild(strip)
        }
        add(root, arrows(length, high: depth * 0.36), glow(Palette.hazard), at: SIMD3<Float>(0, 0.0018, 0))
        fillLane(root, 0, of: length)
        return root
    }

    static func fillLane(_ lane: Entity, _ share: Float, of length: Float) {
        lane.children.first?.scale.x = min(max(share, 0.001), 1) * length
    }

    /// Hazard tape on the deck, `length` along x and `depth` across: keep off, whoever you are. `lit`: it shines by itself.
    static func tape(_ length: Float, depth: Float, lit: Bool = false) -> Entity {
        let root = Entity()
        for (phase, color) in [(0, lit ? Palette.hazard : Palette.hazard.dimmed(0.62)), (1, UIColor(red: 0.04, green: 0.04, blue: 0.045, alpha: 1))] {
            add(root, stripes(length, depth, phase: phase), lit ? glow(color) : metal(color, roughness: 0.55, metallic: 0.1), at: .zero)
        }
        return root
    }

    /// Every other one (`phase` 0 or 1) of the slanted stripes of a strip like that, as wide as it's deep.
    private static func stripes(_ length: Float, _ depth: Float, phase: Int) -> MeshResource {
        cached("stripes\(length),\(depth),\(phase)") {
            let half = length / 2
            return flat((-1...Int(length / (2 * depth))).map { k in
                let x = Float(2 * k + phase) * depth - half
                return [(x, depth / 2), (x + depth, depth / 2), (x + 2 * depth, -depth / 2), (x + depth, -depth / 2)]
                    .map { SIMD3<Float>(min(max($0.0, -half), half), 0, $0.1) }
            }, name: "stripes")
        }
    }

    /// Chevrons lying flat, a hand's width of a robot apart, pointing along +x.
    private static func arrows(_ length: Float, high: Float) -> MeshResource {
        cached("arrows\(length),\(high)") {
            let gap: Float = 0.06, count = max(Int(length / gap), 1), h = high / 2, wide = high * 0.45
            return flat((0..<count).flatMap { k -> [[SIMD3<Float>]] in
                let tip = (Float(k) - Float(count - 1) / 2) * gap
                func at(_ x: Float, _ z: Float) -> SIMD3<Float> { SIMD3<Float>(tip + x, 0, z) }
                return [[at(-h, -h), at(0, 0), at(wide, 0), at(wide - h, -h)], [at(0, 0), at(-h, h), at(wide - h, h), at(wide, 0)]]
            }, name: "arrows")
        }
    }

    /// Shapes of four corners lying flat (counterclockwise from above), as one mesh.
    private static func flat(_ shapes: [[SIMD3<Float>]], name: String) -> MeshResource {
        var d = MeshDescriptor(name: name)
        d.positions = MeshBuffers.Positions(shapes.flatMap { $0 })
        d.normals = MeshBuffers.Normals(Array(repeating: SIMD3<Float>(0, 1, 0), count: shapes.count * 4))
        d.primitives = .triangles((0..<UInt32(shapes.count)).flatMap { k in [0, 1, 2, 0, 2, 3].map { k * 4 + $0 } })
        return (try? MeshResource.generate(from: [d])) ?? box(0.01, 0.0004, 0.01)
    }

    /// Scrap Ball's field, painted on the deck: the halfway line, the circle in the middle, and a box in front of each goal.
    static func fieldLines() -> Entity {
        let root = Entity(), wide: Float = 0.0022, r: Float = 0.055, box = SIMD2<Float>(0.105, 0.075)
        func line(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> [SIMD3<Float>] {
            let half = wide / 2, left = min(a.x, b.x) - half, right = max(a.x, b.x) + half, far = min(a.y, b.y) - half, near = max(a.y, b.y) + half
            return [SIMD3<Float>(left, 0, near), SIMD3<Float>(right, 0, near), SIMD3<Float>(right, 0, far), SIMD3<Float>(left, 0, far)]
        }
        var shapes = [line(SIMD2(-BallField.halfX, 0), SIMD2(-r, 0)), line(SIMD2(r, 0), SIMD2(BallField.halfX, 0))]
        for k in 0..<48 {
            let a = Float(k) / 48 * 2 * .pi, b = Float(k + 1) / 48 * 2 * .pi
            shapes.append([(r + wide / 2, a), (r + wide / 2, b), (r - wide / 2, b), (r - wide / 2, a)].map { SIMD3<Float>(cos($0.1) * $0.0, 0, -sin($0.1) * $0.0) })
        }
        for end: Float in [-1, 1] {
            let z = end * BallField.line, near = z - end * box.y
            shapes += [line(SIMD2(-box.x, z), SIMD2(-box.x, near)), line(SIMD2(box.x, z), SIMD2(box.x, near)), line(SIMD2(-box.x, near), SIMD2(box.x, near))]
        }
        add(root, flat(shapes, name: "fieldLines"), matte(UIColor(red: 0.78, green: 0.8, blue: 0.84, alpha: 1), roughness: 0.6), at: SIMD3<Float>(0, 0.0005, 0))
        return root
    }

    /// What a robot stands in: the dark under its feet, and its side's light spilling out round that. `lit`: a strong light. (One picture
    /// either way: in a crowd every layer under a robot is another seventy to draw.)
    static func stand(_ color: UIColor, radius: Float, lit: Bool = false) -> Entity {
        let root = Entity()
        lay(lit ? .lit : .stand, color, SIMD2(repeating: radius * 2), y: 0.0005, on: root)
        return root
    }

    /// The dark round the foot of something `width` wide and `depth` deep, or under something in the air.
    static func shade(_ width: Float, _ depth: Float, strength: Float = 1) -> Entity {
        let root = Entity()
        // The foot takes up this much of the picture.
        lay(.shade, .black, SIMD2(width, depth) / 0.72, strength: strength, y: 0.0004, on: root)
        return root
    }

    /// A line of light lying on the deck. `width` is its glow's.
    static func rule(_ color: UIColor, from a: SIMD3<Float>, to b: SIMD3<Float>, width: Float = 0.016, strength: Float = 1) -> Entity {
        let root = Entity()
        guard let light = Sprites.material(.line, tint: color, step: Sprites.step(strength)) else { return root }
        let length = max(simd_distance(a, b), 1e-5), way = (b - a) / length, up = SIMD3<Float>(0, 1, 0)
        add(root, Sprites.card(.line, frame: 0), light, at: (a + b) / 2, scale: SIMD3<Float>(width, length, 1),
            rotation: basisRotation(x: simd_cross(way, up), y: way, z: up))
        return root
    }

    /// A pool of light on the deck, `radius` wide.
    static func pool(_ color: UIColor, radius: Float, strength: Float = 0.9) -> Entity {
        let root = Entity()
        lay(.glow, color, SIMD2(repeating: radius * 2), strength: strength, y: 0.0007, on: root)
        return root
    }

    /// Light lying on the deck, even in the middle and fading out over `fade` at its edges.
    static func patch(_ color: UIColor, size: SIMD2<Float>, fade: Float, strength: Float, at p: SIMD3<Float>) -> Entity {
        let root = Entity()
        guard let light = Sprites.material(.glow, tint: color, step: Sprites.step(strength)) else { return root }
        // Nine pieces of the glow's picture: its corners, its edges, and its brightest point stretched over the middle.
        func cuts(_ length: Float) -> [Float] { [-length / 2, fade - length / 2, length / 2 - fade, length / 2] }
        let picture: [Float] = [0, 0.5, 0.5, 1]
        var d = MeshDescriptor(name: "patch")
        d.positions = MeshBuffers.Positions(cuts(size.y).flatMap { z in cuts(size.x).map { SIMD3<Float>($0, 0, z) } })
        d.normals = MeshBuffers.Normals(Array(repeating: SIMD3<Float>(0, 1, 0), count: 16))
        d.textureCoordinates = MeshBuffers.TextureCoordinates(picture.flatMap { v in picture.map { SIMD2<Float>($0, v) } })
        d.primitives = .triangles((0..<9).flatMap { k -> [UInt32] in
            let a = UInt32(k / 3 * 4 + k % 3)
            return [a, a + 4, a + 1, a + 1, a + 4, a + 5]
        })
        if let mesh = try? MeshResource.generate(from: [d]) { add(root, mesh, light, at: p) }
        return root
    }

    /// A picture that always faces you, `across` wide.
    static func facing(_ sprite: Sprite, _ color: UIColor, across: Float, strength: Float = 1) -> Entity {
        let root = Entity()
        if let light = Sprites.material(sprite, tint: color, step: Sprites.step(strength)) {
            add(root, Sprites.card(sprite, frame: 0), light, at: .zero, scale: SIMD3<Float>(across, across, 1))
        }
        root.components.set(BillboardComponent())
        return root
    }

    /// A whirl of light standing up, facing +z, `across` wide: white-hot in the middle.
    static func whirl(_ color: UIColor, across: Float) -> Entity {
        let root = Entity()
        for (sprite, tint, size, z) in [(Sprite.whirl, color, across, Float(0)), (.glow, .white, across * 0.34, 0.001)] {
            guard let light = Sprites.material(sprite, tint: tint, step: Sprites.step(1)) else { continue }
            add(root, Sprites.card(sprite, frame: 0), light, at: SIMD3<Float>(0, 0, z), scale: SIMD3<Float>(size, size, 1))
        }
        return root
    }

    /// A flat ring, seen from both sides.
    static func annulus(inner: Float, outer: Float, segments: Int = 48, name: String) -> MeshResource {
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        for (side, up) in [(0, Float(1)), (1, Float(-1))] {
            let base = UInt32(positions.count)
            for i in 0...segments {
                let a = Float(i) / Float(segments) * 2 * .pi
                for r in [inner, outer] {
                    positions.append(SIMD3<Float>(sin(a) * r, 0, cos(a) * r))
                    normals.append(SIMD3<Float>(0, up, 0))
                }
            }
            for i in 0..<segments {
                let a0 = base + UInt32(2 * i), b0 = a0 + 1
                let a1 = a0 + 2, b1 = a0 + 3
                indices += side == 0 ? [a0, b0, a1, a1, b0, b1] : [a0, a1, b0, a1, b1, b0]
            }
        }
        var d = MeshDescriptor(name: name)
        d.positions = MeshBuffers.Positions(positions)
        d.normals = MeshBuffers.Normals(normals)
        d.primitives = .triangles(indices)
        return (try? MeshResource.generate(from: [d])) ?? cylinder(0.0016, outer)
    }

    static func bolt(_ color: UIColor) -> Entity {
        let root = Entity()
        // One opaque streak: a see-through halo on every shot in the air is overdraw for nothing.
        add(root, box(0.0018, 0.0018, 0.014), glow(color), at: .zero)
        return root
    }

    /// A shell in the air, flying along +z: all light, white-hot at its heart, with a tail behind it.
    static func shell(_ color: UIColor) -> Entity {
        let root = Entity()
        root.addChild(facing(.glow, color, across: 0.045))
        root.addChild(facing(.glow, .white, across: 0.02))
        let tail = wake(color, length: shellTail)
        tail.name = "tail"
        root.addChild(tail)
        return root
    }
    static let shellTail: Float = 0.075

    /// A shaft of light 1 m tall and 1 m wide, standing on its origin: scale it. Two crossed cards, so it's there from
    /// every side.
    static func beam(_ color: UIColor) -> Entity {
        let root = Entity()
        guard let light = Sprites.material(.beam, tint: color, step: Sprites.step(1)) else { return root }
        for yaw in [Float(0), .pi / 2] { add(root, Sprites.card(.beam, frame: 0), light, at: .zero, rotation: yawRotation(yaw)) }
        return root
    }

    /// The light a car leaves behind it, `length` long, for one that flies along +z from the origin.
    static func wake(_ color: UIColor, length: Float) -> Entity {
        let root = beam(color)
        root.scale = SIMD3<Float>(0.012, length, 0.012)
        root.orientation = simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0))
        return root
    }

    /// The finger-flick cue: a pulsing ring around a robot in the tutorial.
    static func flickCue() -> Entity {
        let root = ring(Palette.gold, fill: 0.08)
        root.name = "flickCue"
        return root
    }

    /// The first lesson's light, which goes where your hand should.
    static func guide() -> Entity {
        let root = spark(Palette.gold, across: 0.12)
        root.name = "guide"
        return root
    }

    /// A small light in the air, white in the middle.
    static func spark(_ color: UIColor, across: Float) -> Entity {
        let root = Entity()
        root.addChild(facing(.glow, color, across: across))
        root.addChild(facing(.glow, .white, across: across * 0.4))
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
