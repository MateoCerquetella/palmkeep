import Foundation
import RealityKit
import UIKit
import simd

/// A hole the Rogue AI burns into one of your real walls. Robots pour out of it and leap or fly
/// to the board until it closes; look at it and pinch (or touch it) to seal it early for a flick,
/// or shoot a rock into it.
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

/// A breach that has closed: its portal shrinking shut, then a scorch mark that fades.
struct ClosedBreach {
    let entity: Entity
    var age: Float = 0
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
        popup("WALL BREACH", at: SIMD3<Float>(0, 0.09, -0.05), style: .banner, tone: .magenta,
              detail: "TAP IT (1 FLICK) OR THROW A ROCK IN TO SEAL IT", life: 2.2)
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

    /// Seals the breach (you pinched it for a flick charge, or put a rock into it), or it ran out of robots.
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
        closedBreaches.append(ClosedBreach(entity: breach.entity))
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
        hole.findEntity(named: "portalCracks")?.scale = SIMD3<Float>(repeating: max(0.001, crack))
        let open = min(1, max(0, (breach.age - Tuning.breachWarning * 0.35) / Tuning.portalOpen))
        let ease = 1 - (1 - open) * (1 - open)
        hole.findEntity(named: "portalMouth")?.scale = SIMD3<Float>(max(0.001, ease), max(0.001, ease), 1)
        // The vortex winds up from nothing while the cracks spread, a beat ahead of the hole.
        let grow = min(1, breach.age / (Tuning.breachWarning * 0.35 + Tuning.portalOpen))
        let wound = 1 - (1 - grow) * (1 - grow) * (1 - grow)
        hole.findEntity(named: "portalRim")?.scale = SIMD3<Float>(repeating: max(0.001, wound))
        hole.findEntity(named: "portalHeat")?.scale = SIMD3<Float>(repeating: max(0.001, wound))
        spinVortex(hole, radius: breach.radius, age: breach.age, dt: dt, rate: 1)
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

    /// The marchers of a wave reach the mouth: the real robots take over from here.
    /// Turns the spiral arms (the inner ones faster, the way matter speeds up as it falls in) and
    /// walks the debris in along the spiral, shrinking, until the dark swallows it and it starts
    /// again at the edge. Everything flows inward: the arms turn clockwise as you face the wall.
    /// `radius` nil (a breach closing) leaves the debris where it is.
    func spinVortex(_ hole: Entity, radius: Float?, age: Float, dt: Float, rate: Float) {
        let z = SIMD3<Float>(0, 0, 1)
        for (name, speed) in [("portalSwirlOuter", Float(1.1)), ("portalSwirlInner", Float(2.6))] {
            guard let arm = hole.findEntity(named: name) else { continue }
            arm.orientation = simd_quatf(angle: -dt * speed * rate, axis: z) * arm.orientation
        }
        guard let r = radius, let motes = hole.findEntity(named: "portalHeat") else { return }
        let n = Float(Tuning.portalMotes)
        for (k, mote) in motes.children.enumerated() {
            let phase = Float(k) / n
            var p = age * 0.45 * rate + phase
            p -= p.rounded(.down)
            let fall = p * p
            let rho = r * (1.85 - 0.9 * fall)
            let theta = phase * 2 * .pi * 2.3 - p * 2.6 - age * 0.4 * rate
            mote.position = SIMD3<Float>(cos(theta) * rho, sin(theta) * rho, 0.0025)
            mote.scale = SIMD3<Float>(repeating: max(0.0001, r * 0.075 * (1 - 0.85 * fall)))
        }
    }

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
            let k = max(0.001, 1 - shut * shut)
            c.entity.findEntity(named: "portalMouth")?.scale = SIMD3<Float>(k, k, 1)
            c.entity.findEntity(named: "portalHeat")?.scale = SIMD3<Float>(repeating: k)
            c.entity.findEntity(named: "portalRim")?.scale = SIMD3<Float>(repeating: k)
            // The scorch pulls in with it, to a small burn mark rather than a dark plate on your wall.
            c.entity.findEntity(named: "portalScorch")?.scale = SIMD3<Float>(repeating: 0.25 + 0.75 * k)
            // Collapsing, it spins up.
            spinVortex(c.entity, radius: nil, age: c.age, dt: dt, rate: 1 + 3 * shut)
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
    /// A black hole torn in your wall: a hole of pure dark with a thin white-hot ring at its edge,
    /// two spiral arms of glowing matter swirling into it (they spin, fast near the edge and slow
    /// further out), bits of debris spiralling in and vanishing, violet cracks in the plaster round
    /// it. Through the dark (a RealityKit portal) a tunnel falls away into the Rogue AI's side.
    /// Local +Z points out of the wall; `r` is the opening's radius (board units).
    static func breachPortal(radius r: Float) -> Entity {
        let hole = Entity()
        hole.name = "breach"
        // Discs and rings are built flat (XZ): stand them up in the wall's plane.
        let upright = simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(1, 0, 0))

        // Scorch and cracks on the wall.
        // Built from shared unit meshes, scaled: a breach opening mid-fight builds no new mesh.
        let scorch = Entity()
        scorch.name = "portalScorch"
        add(scorch, cylinder(0.0006, 1), glow(UIColor(red: 0.03, green: 0.02, blue: 0.04, alpha: 1)),
            at: SIMD3<Float>(0, 0, 0.0006), scale: SIMD3<Float>(r * 1.5, 1, r * 1.5), rotation: upright)
        hole.addChild(scorch)
        let cracks = Entity()
        cracks.name = "portalCracks"
        cracks.scale = SIMD3<Float>(repeating: 0.001)
        var seed: UInt64 = 0x5EED
        for k in 0..<9 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let a = Float(k) / 9 * 2 * .pi + Float((seed >> 40) & 0xFF) / 255 * 0.5
            let length = r * (0.45 + Float((seed >> 32) & 0xFF) / 255 * 0.55)
            let mid = SIMD3<Float>(cos(a), sin(a), 0) * (r * 1.25 + length / 2)
            add(cracks, box(1, 1, 0.0008), glow(UIColor(red: 0.75, green: 0.25, blue: 1, alpha: 1)),
                at: mid + SIMD3<Float>(0, 0, 0.0012), scale: SIMD3<Float>(length, r * 0.03, 1),
                rotation: simd_quatf(angle: a, axis: SIMD3<Float>(0, 0, 1)))
        }
        hole.addChild(cracks)

        // The vortex (it opens and collapses as one): a soft halo, two spiral arms that spin, and
        // the photon ring hugging the edge of the dark.
        let vortex = Entity()
        vortex.name = "portalRim"
        vortex.scale = SIMD3<Float>(repeating: 0.001)
        add(vortex, portalHalo, glow(UIColor(red: 0.85, green: 0.2, blue: 0.9, alpha: 1), opacity: 0.2),
            at: SIMD3<Float>(0, 0, 0.0014), scale: SIMD3<Float>(r * 1.25, 1, r * 1.25), rotation: upright).name = "portalHalo"
        for (name, mesh, color, z) in [
            ("portalSwirlOuter", portalSwirlOuter, UIColor(red: 0.8, green: 0.15, blue: 0.95, alpha: 1), Float(0.0017)),
            ("portalSwirlInner", portalSwirlInner, UIColor(red: 1, green: 0.55, blue: 0.85, alpha: 1), Float(0.0019)),
        ] {
            let spin = Entity()
            spin.name = name
            spin.position = SIMD3<Float>(0, 0, z)
            add(spin, mesh, glow(color), at: .zero, scale: SIMD3<Float>(r, 1, r), rotation: upright)
            vortex.addChild(spin)
        }
        add(vortex, portalRimHot, glow(UIColor(red: 1, green: 0.92, blue: 1, alpha: 1)),
            at: SIMD3<Float>(0, 0, 0.0021), scale: SIMD3<Float>(r, 1, r), rotation: upright)
        hole.addChild(vortex)

        // Debris caught in the pull: the animation walks each one in along a spiral until it's gone.
        let motes = Entity()
        motes.name = "portalHeat"
        motes.scale = SIMD3<Float>(repeating: 0.001)
        for k in 0..<Tuning.portalMotes {
            let shade: CGFloat = k % 2 == 0 ? 1 : 0.7
            let m = add(motes, box(1, 1, 1), glow(UIColor(red: shade, green: 0.4 * shade, blue: 0.95 * shade, alpha: 1)),
                        at: .zero, scale: SIMD3<Float>(repeating: r * 0.07))
            m.name = "portalMote\(k)"
        }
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
    static let portalRimHot = annulus(inner: 0.97, outer: 1.04, name: "portalRimHot")
    static let portalHalo = annulus(inner: 0.9, outer: 1.6, name: "portalHeatHalo")
    static let portalRib = annulus(inner: 0.86, outer: 1.0, name: "portalRib")
    static let portalSwirlOuter = spiral(arms: 3, turns: 0.85, inner: 0.95, outer: 1.95, width: 0.2, name: "portalSwirlOuter")
    static let portalSwirlInner = spiral(arms: 4, turns: 0.6, inner: 0.95, outer: 1.4, width: 0.12, name: "portalSwirlInner")
    /// A round window of radius 1, facing +Z.
    static let portalDisc: MeshResource = .generatePlane(width: 2, height: 2, cornerRadius: 1)

    /// Flat spiral arms in the XZ plane (seen from both sides): each sweeps `turns` of a circle
    /// from `outer` in to `inner`, widest in its middle and thinning to a wisp at both ends.
    static func spiral(arms: Int, turns: Float, inner: Float, outer: Float, width: Float, steps: Int = 28,
                       name: String) -> MeshResource {
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        for (side, up) in [(0, Float(1)), (1, Float(-1))] {
            for arm in 0..<arms {
                let base = UInt32(positions.count)
                for i in 0...steps {
                    let t = Float(i) / Float(steps)
                    let r = outer + (inner - outer) * t
                    let a = Float(arm) / Float(arms) * 2 * .pi + t * turns * 2 * .pi
                    let half = width * 0.5 * sin(t * .pi) * (0.6 + 0.4 * (1 - t))
                    for rr in [max(0, r - half), r + half] {
                        positions.append(SIMD3<Float>(sin(a) * rr, 0, cos(a) * rr))
                        normals.append(SIMD3<Float>(0, up, 0))
                    }
                }
                for i in 0..<steps {
                    let a0 = base + UInt32(2 * i), b0 = a0 + 1, a1 = a0 + 2, b1 = a0 + 3
                    indices += side == 0 ? [a0, b0, a1, a1, b0, b1] : [a0, a1, b0, a1, b1, b0]
                }
            }
        }
        var d = MeshDescriptor(name: name)
        d.positions = MeshBuffers.Positions(positions)
        d.normals = MeshBuffers.Normals(normals)
        d.primitives = .triangles(indices)
        return (try? MeshResource.generate(from: [d])) ?? annulus(inner: inner, outer: outer, name: name)
    }
}
