import Foundation
import RealityKit
import UIKit
import simd

/// A hole the Rogue AI burns into one of your real walls. Robots pour out of it and leap or fly
/// to the board until it closes; look at it and pinch (or touch it) to seal it early for a flick,
/// or shoot a shockbot into it.
@MainActor
final class Breach {
    let entity: Entity
    let wall: Room.Wall
    /// Where on the board its robots land.
    let landing: SIMD3<Float>
    var age: Float = 0
    var waves = 0
    /// Radius of the opening (board units).
    let radius: Float
    /// Robots marching up the tunnel toward the opening (visual only: the real ones spawn as each
    /// reaches the mouth, where the portal clips the marcher away).
    var marchers: [(root: Entity, puppet: Puppet?, wave: Int)] = []

    init(entity: Entity, wall: Room.Wall, landing: SIMD3<Float>, radius: Float) {
        self.entity = entity
        self.wall = wall
        self.landing = landing
        self.radius = radius
    }
}

/// A breach that has closed: its portal shrinking shut from as far as it had opened, then a scorch mark that fades.
@MainActor
struct ClosedBreach {
    let entity: Entity
    /// How big each part was, and the share of it that's left once it's shut: of the scorch and the lightning a small burn
    /// mark, rather than a dark plate on your wall.
    let parts: [(part: Entity, was: Float, left: Float)]
    var age: Float = 0

    init(_ hole: Entity) {
        entity = hole
        parts = [("portalMouth", 0), ("portalHeat", 0), ("portalRim", 0), ("portalScorch", 0.25), ("portalCracks", 0.25)].compactMap { name, left in
            hole.findEntity(named: name).map { ($0, $0.scale.x, left) }
        }
    }
}

extension Tuning {
    static let firstBreach: Float = 30
    static let breachEvery: Float = 42
    /// Glowing and cracking before the first robots come through.
    static let breachWarning: Float = 2
    static let breachWaves = 3
    /// What a breach costs the Rogue AI.
    static let breachCost: Float = 4
    static let breachWaveGap: Float = 3.2
    /// Its size on the wall (meters across).
    static let breachSize: Float = 0.26
    /// How fast robots cross the room from a breach (board units a second).
    static let breachTravel: Float = 0.8
}

extension GameController {
    /// Breaches open from level 2 and in every Gauntlet round; never in the tutorial.
    var breachesOn: Bool { tutorialStep == nil && (gauntlet != nil || level.id >= 2) }

    func tickBreach(dt: Float) {
        tickClosedBreaches(dt: dt)
        guard breachesOn, board != nil else { return }
        guard let breach else {
            if battleTime >= nextBreach {
                if aiAfford(Tuning.breachCost) { openBreach() } else { nextBreach = battleTime + 3 }
            }
            return
        }
        breach.age += dt
        animateBreach(breach, dt: dt)
        let due = Tuning.breachWarning + Float(breach.waves) * Tuning.breachWaveGap
        if breach.waves < Tuning.breachWaves && breach.age >= due {
            retireMarchers(breach, wave: breach.waves)
            breachWave(breach)
            breach.waves += 1
        }
        if breach.waves >= Tuning.breachWaves && breach.age >= due - Tuning.breachWaveGap + 1.2 {
            closeBreach(sealed: false)
        }
    }

    func openBreach() {
        // Only a wall you can see from your seat: a portal behind you or off at your shoulder is
        // one you'd miss, and turning round mid-fight is no fun.
        let ahead = room.walls.filter { inFront($0.spot) }
        guard let board, let wall = (ahead.isEmpty ? room.walls.filter { inFront($0.spot, within: 89) } : ahead).randomElement() else {
            nextBreach = battleTime + Tuning.breachEvery
            return
        }
        nextBreach = battleTime + Tuning.breachEvery + Float.random(in: -5...5)
        let s = max(boardScale, 0.01)
        let r = Tuning.breachSize / 2 / s
        let hole: Entity
        if let spare = sparePortal, abs(spare.radius - r) < 1e-5 {
            hole = spare.entity
            hole.name = spare.name
            sparePortal = nil
        } else {
            hole = Models.breachPortal(radius: r)
        }
        hole.position = wall.spot
        hole.orientation = wallFrame(wall.normal)
        // Look at it and pinch, or touch it, to seal it.
        Models.interactive(hole, size: SIMD3<Float>(r * 2.6, r * 2.6, 0.04 / s))
        board.addChild(hole)
        // Its robots land on the board's edge nearest it, no deeper than just past the middle.
        let edge = edgePoint(near: wall.spot)
        let landing = SIMD3<Float>(min(max(edge.x, -Layout.halfWidth + 0.03), Layout.halfWidth - 0.03), 0,
                                   min(max(edge.z, -Layout.halfDepth + 0.05), 0.06))
        breach = Breach(entity: hole, wall: wall, landing: landing, radius: r)
        roomStats.breaches += 1
        effects.shockwave(at: wall.spot, radius: r * 1.6, color: Palette.magenta, life: 0.5)
        popup(inCity ? "BREACH" : "WALL BREACH", at: SIMD3<Float>(0, 0.09, -0.05), style: .banner, tone: .magenta,
              detail: "TAP IT (1 FLICK) OR SHOOT A SHOCKBOT IN TO SEAL IT", life: 2.2)
        popup("BREACH", at: wall.spot + wall.normal * 0.02 + SIMD3<Float>(0, r + 0.02, 0), style: .callout, tone: .magenta, life: 2.5)
        play(.alarm, at: wall.spot)
        play(.zap, at: wall.spot)
    }

    /// Robots come through: a pair of scrappers leaping, or a drone flying in.
    private func breachWave(_ breach: Breach) {
        let flying = breach.waves == 1 && level.id >= 3
        let card: CardKind = flying ? .drones : .scrappers
        let made = spawn(card, team: .enemy, at: breach.landing, cardLevel: 1, toughness: level.toughness,
                         count: flying ? 1 : 2, fromRoom: true)
        for (k, c) in made.enumerated() {
            let from = breach.wall.spot + breach.wall.normal * 0.02 + SIMD3<Float>(Float(k) * 0.012 - 0.006, 0, 0)
            let to = c.position
            let duration = min(max(simd_distance(from, to) / Tuning.breachTravel, 0.7), 2.6) + Float(k) * 0.15
            let arc: Float = flying ? 0.04 : 0.1 + simd_distance(from, to) * 0.2
            c.inbound = (from: from, to: to, time: 0, duration: duration, arc: arc)
            c.position = from
            face(c, toward: to)
        }
        effects.sparks(at: breach.wall.spot, color: Palette.magenta, count: 8, speed: 0.3)
        effects.shockwave(at: breach.wall.spot, radius: Tuning.breachSize / max(boardScale, 0.01) * 0.6,
                          color: Palette.red, life: 0.3)
        play(.whoosh, at: breach.wall.spot)
    }

    /// Seals the breach (you pinched it for a flick charge, or put a shockbot into it), or it ran out of robots.
    func closeBreach(sealed: Bool) {
        guard let breach else { return }
        if sealed {
            roomStats.sealed += 1
            effects.shockwave(at: breach.wall.spot, radius: Tuning.breachSize / max(boardScale, 0.01), color: Palette.cyan, life: 0.45)
            effects.sparks(at: breach.wall.spot, color: Palette.cyan, count: 14, speed: 0.3)
            popup("SEALED", at: breach.wall.spot + breach.wall.normal * 0.03, style: .callout, tone: .cyan, life: 1.6)
            play(.zap, at: breach.wall.spot)
        } else {
            effects.puff(at: breach.wall.spot, color: Palette.smoke, count: 6, size: 0.01, speed: 0.05)
        }
        for m in breach.marchers { m.root.removeFromParent() }
        breach.marchers.removeAll()
        // Shuts, then leaves a scorch that fades (tickClosedBreaches); no longer pinchable.
        breach.entity.components.remove(CollisionComponent.self)
        breach.entity.components.remove(InputTargetComponent.self)
        breach.entity.name = "breachClosed"
        closedBreaches.append(ClosedBreach(breach.entity))
        self.breach = nil
    }

    /// Pinched (or touched) the breach.
    func sealBreach() {
        guard breach != nil, phase == .battle, countdown == nil, endTimer == nil else { return }
        guard flickCharges > 0 || zeroG else {
            popup("RECHARGING", at: breach!.wall.spot + breach!.wall.normal * 0.03, style: .callout, tone: .magenta, life: 0.8)
            play(.nope, at: breach!.wall.spot)
            return
        }
        if !zeroG { flickCharges -= 1 }
        closeBreach(sealed: true)
    }

    // MARK: - Arriving from the room

    /// A robot crossing the room to the board: flown along an arc, then on its feet.
    func tickInbound(_ c: Combatant, dt: Float) {
        guard var trip = c.inbound else { return }
        trip.time += dt
        let k = min(1, trip.time / trip.duration)
        var p = lerp(trip.from, trip.to, k)
        p.y += sin(k * .pi) * trip.arc
        c.position = p
        if k < 1 {
            c.inbound = trip
            return
        }
        c.inbound = nil
        c.position = trip.to
        effects.puff(at: trip.to + SIMD3<Float>(0, 0.003, 0), color: Palette.smoke, count: 4, size: 0.003, speed: 0.05)
        if !c.isFlying { play(.thud, at: trip.to) }
        setState(c, .moving)
    }
}

// MARK: - The portal

extension Tuning {
    /// Once the cracks have spread, the wall gives way over this long.
    static let portalOpen: Float = 0.9
    static let portalClose: Float = 0.5
    /// The scorch left on the wall fades over this long.
    static let scorchLife: Float = 2.5
    /// A marcher's walk up the tunnel to the mouth (seconds).
    static let marchTime: Float = 1.6
    /// Bits of debris spiralling into a breach.
    static let portalMotes = 8
}

extension GameController {
    /// Local +Z out of the wall into the room, +Y up: the portal's frame.
    func wallFrame(_ normal: SIMD3<Float>) -> simd_quatf {
        let n = simd_normalize(normal)
        // Yaw +Z round to the normal's heading, then tilt it up or down (walls are near vertical).
        let yaw = simd_quatf(angle: atan2(n.x, n.z), axis: SIMD3<Float>(0, 1, 0))
        let pitch = simd_quatf(angle: -asin(max(-1, min(1, n.y))), axis: SIMD3<Float>(1, 0, 0))
        return yaw * pitch
    }

    /// Cracks spread, then the opening widens; robots march up the tunnel ahead of each wave.
    func animateBreach(_ breach: Breach, dt: Float) {
        guard let board else { return }
        let hole = breach.entity
        let crack = min(1, breach.age / (Tuning.breachWarning * 0.45))
        for name in ["portalScorch", "portalCracks"] { hole.findEntity(named: name)?.scale = SIMD3<Float>(repeating: max(0.001, crack)) }
        let open = min(1, max(0, (breach.age - Tuning.breachWarning * 0.35) / Tuning.portalOpen))
        let ease = 1 - (1 - open) * (1 - open)
        hole.findEntity(named: "portalMouth")?.scale = SIMD3<Float>(max(0.001, ease), max(0.001, ease), 1)
        // The vortex winds up from nothing while the cracks spread, a beat ahead of the hole.
        let grow = min(1, breach.age / (Tuning.breachWarning * 0.35 + Tuning.portalOpen))
        let wound = 1 - (1 - grow) * (1 - grow) * (1 - grow)
        hole.findEntity(named: "portalRim")?.scale = SIMD3<Float>(repeating: max(0.001, wound))
        hole.findEntity(named: "portalHeat")?.scale = SIMD3<Float>(repeating: max(0.001, wound))
        spinVortex(hole, pull: (breach.radius, breach.age), age: breach.age, dt: dt, rate: 1)
        if breach.age < Tuning.breachWarning, Int(breach.age * 14) % 2 == 0 {
            let a = Float.random(in: 0..<(2 * .pi))
            let p = hole.convert(position: SIMD3<Float>(cos(a), sin(a), 0.1) * breach.radius * 1.3, to: board)
            effects.sparks(at: p, color: Palette.magenta, count: 2, speed: 0.2)
        }
        // Each wave's robots start up the tunnel `marchTime` before they're due.
        let next = breach.waves
        if next < Tuning.breachWaves, !breach.marchers.contains(where: { $0.wave == next }),
           breach.age >= Tuning.breachWarning + Float(next) * Tuning.breachWaveGap - Tuning.marchTime,
           let world = hole.findEntity(named: "portalWorld") {
            let flying = next == 1 && level.id >= 3
            for k in 0..<(flying ? 1 : 2) {
                let made = Models.unit(flying ? .drones : .scrappers, team: .enemy)
                made.root.position = SIMD3<Float>((Float(k) - 0.5) * breach.radius * 0.5,
                                                  flying ? -breach.radius * 0.1 : -breach.radius * 0.55, -breach.radius * 6)
                made.visual.scale = SIMD3<Float>(repeating: flying ? 1 : 0.85)
                made.puppet?.loop(flying ? .fly : .walk, speed: 1.4)
                world.addChild(made.root)
                breach.marchers.append((made.root, made.puppet, next))
            }
        }
        for m in breach.marchers {
            m.puppet?.tick(dt: dt)
            let due = Tuning.breachWarning + Float(m.wave) * Tuning.breachWaveGap
            let k = min(1, max(0, 1 - (due - breach.age) / Tuning.marchTime))
            m.root.position.z = -breach.radius * 6 * (1 - k) + breach.radius * 0.2 * k
        }
    }

    /// Turns the storm (its inner layer faster, the way matter speeds up as it falls in) and walks the sparks in along
    /// the spiral, shrinking, until the dark swallows them and they start again at the edge. Everything flows inward:
    /// it turns clockwise as you face the wall.
    /// `pull`: how wide the hole is and how far the storm has turned, every `dt * rate` so far added up (time times the rate
    /// would throw the sparks about when the rate changes). Nil, for a breach that's closing, leaves them where they are.
    /// With Reduce Motion on the storm hangs still, and the lightning hardly flickers.
    func spinVortex(_ hole: Entity, pull: (radius: Float, turned: Float)?, age: Float, dt: Float, rate: Float) {
        let z = SIMD3<Float>(0, 0, 1), still = UIAccessibility.isReduceMotionEnabled
        for (name, speed) in [("portalSwirlOuter", Float(1.1)), ("portalSwirlInner", Float(2.6))] where !still {
            guard let arm = hole.findEntity(named: name) else { continue }
            arm.orientation = simd_quatf(angle: -dt * speed * rate, axis: z) * arm.orientation
        }
        // Lightning is another picture eighteen times a second: all the time while it's opening, now and then after.
        let flicker: Float = still ? 2 : 18
        if Int(age * flicker) != Int((age - dt) * flicker), let cracks = hole.findEntity(named: "portalCracks"), cracks.isEnabled {
            for case let arc as ModelEntity in cracks.children {
                arc.isEnabled = age < Tuning.breachWarning || Int.random(in: 0..<4) == 0
                arc.model?.mesh = Sprites.card(.arcs, frame: .random(in: 0..<Sprite.arcs.frames))
                arc.orientation = simd_quatf(angle: .random(in: 0..<(2 * .pi)), axis: z)
            }
        }
        guard let (r, turned) = pull, let motes = hole.findEntity(named: "portalHeat") else { return }
        let n = Float(Tuning.portalMotes)
        for (k, mote) in motes.children.enumerated() {
            let phase = Float(k) / n
            var p = turned * 0.45 + phase
            p -= p.rounded(.down)
            let fall = p * p
            let rho = r * (1.85 - 0.9 * fall)
            let theta = phase * 2 * .pi * 2.3 - p * 2.6 - turned * 0.4
            mote.position = SIMD3<Float>(cos(theta) * rho, sin(theta) * rho, 0.0025)
            // Out of nothing at the edge, and into nothing at the end.
            mote.scale = SIMD3<Float>(repeating: max(0.0001, r * 0.3 * (1 - 0.8 * fall) * min(1, p * 8, (1 - p) * 8)))
        }
    }

    /// The marchers of a wave reach the mouth: the real robots take over from here.
    func retireMarchers(_ breach: Breach, wave: Int) {
        for m in breach.marchers where m.wave == wave { m.root.removeFromParent() }
        breach.marchers.removeAll { $0.wave == wave }
    }

    func tickClosedBreaches(dt: Float) {
        guard !closedBreaches.isEmpty else { return }
        for i in closedBreaches.indices.reversed() {
            closedBreaches[i].age += dt
            let c = closedBreaches[i]
            let shut = min(1, c.age / Tuning.portalClose)
            for (part, was, left) in c.parts {
                let size = max(0.001, was * (1 - (1 - left) * shut * shut))
                part.scale = SIMD3<Float>(size, size, part.name == "portalMouth" ? 1 : size)
            }
            // Collapsing, it spins up.
            spinVortex(c.entity, pull: nil, age: c.age, dt: dt, rate: 1 + 3 * shut)
            if shut >= 1 { c.entity.findEntity(named: "portalWorld")?.removeFromParent() }
            let fade = max(0, 1 - (c.age - Tuning.portalClose) / Tuning.scorchLife)
            if c.age > Tuning.portalClose { c.entity.components.set(OpacityComponent(opacity: fade)) }
            if fade <= 0 {
                c.entity.removeFromParent()
                closedBreaches.remove(at: i)
            }
        }
    }

    func clearClosedBreaches() {
        for c in closedBreaches { c.entity.removeFromParent() }
        closedBreaches.removeAll()
    }
}

extension Models {
    /// A hole torn in your wall: white-hot at its edge, with a storm of light streaming into it (two pictures of it that
    /// turn at different speeds), lightning over the plaster round it and sparks falling in. Through the dark (a
    /// RealityKit portal) a tunnel falls away into the Rogue AI's side.
    /// Local +Z points out of the wall; `r` is the opening's radius (board units).
    static func breachPortal(radius r: Float) -> Entity {
        let hole = Entity()
        hole.name = "breach"
        // Discs and rings are built flat (XZ): stand them up in the wall's plane.
        let upright = simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(1, 0, 0))

        /// A picture on the wall, `across` wide.
        func hang(_ sprite: Sprite, _ color: UIColor, on parent: Entity, across: Float, z: Float, strength: Float = 1) {
            guard let material = Sprites.material(sprite, tint: color, step: Sprites.step(strength)) else { return }
            add(parent, Sprites.card(sprite, frame: 0), material, at: SIMD3<Float>(0, 0, z), scale: SIMD3<Float>(across, across, 1))
        }

        let scorch = Entity()
        scorch.name = "portalScorch"
        scorch.scale = SIMD3<Float>(repeating: 0.001)
        hang(.scorch, UIColor(white: 0.03, alpha: 1), on: scorch, across: r * 4.4, z: 0.0006, strength: 0.9)
        hole.addChild(scorch)
        let cracks = Entity()
        cracks.name = "portalCracks"
        cracks.scale = SIMD3<Float>(repeating: 0.001)
        for z in [Float(0.0026), 0.003] { hang(.arcs, UIColor(red: 0.8, green: 0.4, blue: 1, alpha: 1), on: cracks, across: r * 3.8, z: z) }
        hole.addChild(cracks)

        // The storm opens and collapses as one. The hole's edge is halfway out in its picture.
        let vortex = Entity()
        vortex.name = "portalRim"
        vortex.scale = SIMD3<Float>(repeating: 0.001)
        for (name, color, z, strength) in [("portalSwirlOuter", UIColor(red: 0.62, green: 0.16, blue: 1, alpha: 1), Float(0.0016), Float(1)),
                                           ("portalSwirlInner", UIColor(red: 1, green: 0.5, blue: 0.86, alpha: 1), 0.0024, 0.75)] {
            let spin = Entity()
            spin.name = name
            hang(.vortex, color, on: spin, across: r * 4, z: z, strength: strength)
            vortex.addChild(spin)
        }
        hole.addChild(vortex)

        // Debris caught in the pull: the animation walks each one in along a spiral until it's gone.
        let motes = Entity()
        motes.name = "portalHeat"
        motes.scale = SIMD3<Float>(repeating: 0.001)
        for _ in 0..<Tuning.portalMotes { hang(.glow, UIColor(red: 1, green: 0.6, blue: 0.95, alpha: 1), on: motes, across: r * 0.3, z: 0) }
        hole.addChild(motes)

        // The world on the far side: a tunnel falling away into the dark, faint violet ribs that die
        // out within a few steps, and the Rogue AI's light, small and far.
        let world = Entity()
        world.name = "portalWorld"
        world.components.set(WorldComponent())
        let depth = r * 7
        // The tunnel, seen from inside (a cylinder turned inside out by its negative scale).
        add(world, cylinder(1, 1), glow(UIColor(red: 0.01, green: 0.005, blue: 0.02, alpha: 1)),
            at: SIMD3<Float>(0, 0, -depth / 2 - 0.0005), scale: SIMD3<Float>(-r * 0.99, depth, r * 0.99), rotation: upright)
        // Open rings, not capped cylinders: a cap would be a solid disc hiding everything behind it.
        for k in 1...6 {
            let fade = CGFloat(pow(1 - Float(k) / 7, 2.2))
            let band = UIColor(red: 0.02 + 0.6 * fade, green: 0.01 + 0.08 * fade, blue: 0.04 + 0.8 * fade, alpha: 1)
            add(world, portalRib, glow(band), at: SIMD3<Float>(0, 0, -Float(k) * depth / 7),
                scale: SIMD3<Float>(r * 0.98, 1, r * 0.98), rotation: upright)
        }
        add(world, box(1, 1, 1), glow(UIColor(red: 0.04, green: 0.03, blue: 0.05, alpha: 1)),
            at: SIMD3<Float>(0, -r * 0.6, -depth / 2), scale: SIMD3<Float>(r * 0.9, r * 0.05, depth))
        add(world, sphere(1), glow(UIColor(red: 1, green: 0.3, blue: 0.55, alpha: 1)),
            at: SIMD3<Float>(0, 0, -depth + r * 0.2), scale: SIMD3<Float>(repeating: r * 0.12))
        add(world, sphere(1), glow(UIColor(red: 0.6, green: 0.1, blue: 0.7, alpha: 1), opacity: 0.3),
            at: SIMD3<Float>(0, 0, -depth + r * 0.25), scale: SIMD3<Float>(repeating: r * 0.3))
        hole.addChild(world)

        // The opening: a disc that shows the world behind it, clipped at the wall's plane.
        // The holder opens and closes (its scale animates); the disc inside is sized to the hole.
        let mouth = Entity()
        mouth.name = "portalMouth"
        mouth.position = SIMD3<Float>(0, 0, 0.002)
        mouth.scale = SIMD3<Float>(0.001, 0.001, 1)
        let disc = ModelEntity(mesh: portalDisc, materials: [PortalMaterial()])
        disc.name = "portalDisc"
        var portal = PortalComponent(target: world)
        portal.clippingMode = .plane(.positiveZ)
        disc.components.set(portal)
        disc.scale = SIMD3<Float>(r, r, 1)
        mouth.addChild(disc)
        hole.addChild(mouth)
        return hole
    }

    /// Shared by every breach, built once.
    static let portalRib = annulus(inner: 0.86, outer: 1.0, name: "portalRib")
    /// A round window of radius 1, facing +Z.
    static let portalDisc: MeshResource = .generatePlane(width: 2, height: 2, cornerRadius: 1)
}
