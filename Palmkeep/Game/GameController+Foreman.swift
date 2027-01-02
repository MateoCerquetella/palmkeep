import Foundation
import RealityKit
import simd

extension Tuning {
    /// The Foreman: seconds between throws, and before the first.
    static let throwEvery: Float = 7
    static let firstThrow: Float = 3.5
    /// Its grabbing clip: the claw has swung back and its magnet gets hold of a robot, the claw shuts, and it's up in the air.
    static let magnetOn: Float = 1.0
    static let clawShuts: Float = 1.3
    static let clawUp: Float = 2.0
    /// How far off the magnet can pull one in from.
    static let magnetReach: Float = 0.15
    /// It holds it up there, a ring growing on the building it's after. (In Overdrive it doesn't hang about.)
    static let hoistTime: Float = 1.2
    static let hoistTimeEnraged: Float = 0.6
    /// Into its throwing clip, the claw lets go; then it stands there till the clip's over.
    static let clawOpens: Float = 0.4
    static let throwRest: Float = 0.7
    /// What a throw does to a building, how fast it flies (m/s), and how wide the ring round the building gets (it starts at over half of
    /// that, or the building would hide it).
    static let throwDamage: Float = 140
    static let throwSpeed: Float = 0.7
    static let throwRing: Float = 0.062
    /// Cargo comes down to it from this high, in this long.
    static let cargoDrop: Float = 0.25
    static let cargoTime: Float = 0.45
}

/// What the Foreman's claw is busy with, from its first move to the throw.
struct Haul {
    /// One of your robots, or cargo of its own.
    var prey: Combatant?
    var cargo: Entity?
    /// The building it's after.
    var target: Combatant
    /// How long it holds it up, and seconds since its first move.
    let hoist: Float
    var time: Float = 0
    /// Where the magnet got hold of the robot.
    var from = SIMD3<Float>.zero

    var isHolding: Bool { time >= Tuning.clawShuts }
    var throwsAt: Float { Tuning.clawUp + hoist }
    var length: Float { throwsAt + Tuning.clawOpens }
}

/// The Foreman grabs one of your robots, holds it up and throws it at a building of yours. Flick it before the claw shuts and it
/// gets nothing; flick it while it's holding one and it drops it. In Overdrive, with no robot in reach, it has cargo sent down.
extension GameController {
    func tickForeman(_ boss: Combatant, dt: Float) {
        guard var haul = boss.haul, boss.windup != nil else {
            if isDue(boss, first: Tuning.firstThrow, every: Tuning.throwEvery) { reach(boss) }
            return
        }
        let before = haul.time, now = before + dt
        func passes(_ t: Float) -> Bool { before < t && now >= t }
        haul.time = now

        // Its building went down: the next one.
        if !haul.target.isAlive {
            guard let next = building(nearest: boss) else { return dropTrick(boss) }
            haul.target = next
        }
        if haul.cargo == nil, !(haul.prey.map { before < Tuning.magnetOn ? $0.isTargetable && inReach($0, of: boss) : $0.state == .gripped } ?? false) {
            // The robot it was after has gone: someone else, or it was all for nothing.
            guard before < Tuning.magnetOn, let other = prey(for: boss) else {
                dropTrick(boss)
                boss.puppet?.pace(1, busy: 0)
                boss.bossClock = Tuning.throwEvery - 1.5
                return
            }
            haul.prey = other
        }
        boss.haul = haul
        boss.windup = haul.length - now

        let shut = boss.point("grab", at: Tuning.clawShuts) ?? boss.position
        if now < Tuning.magnetOn {
            face(boss, toward: haul.prey?.position ?? haul.target.position, rate: 5 * dt)
            if let cargo = haul.cargo {
                let k = min(now / Tuning.cargoTime, 1)
                cargo.position = shut.flat + SIMD3<Float>(0, Tuning.cargoDrop * (1 - k * k), 0)
                if passes(Tuning.cargoTime) {
                    effects.puff(at: shut.flat, color: Palette.smoke, count: 6, size: 0.005, speed: 0.08)
                    play(.thud, at: shut)
                }
            }
        }
        if passes(Tuning.magnetOn), let prey = haul.prey {
            // The magnet has it.
            haul.from = prey.position
            setState(prey, .gripped)
            prey.target = nil
            prey.knock = .zero
            play(.zap, at: prey.position)
            boss.haul = haul
        }
        // Lightning between the claw and what it's pulling in, for as long as it pulls.
        if let prey = haul.prey, now >= Tuning.magnetOn, now < Tuning.clawShuts, beats(18, now, dt), let claw = boss.point("grab", at: now) {
            effects.bolt(from: claw, to: prey.aimPoint, color: boss.team.color, strikes: 1)
        }
        if passes(Tuning.clawShuts) {
            mark(boss, on: board ?? boss.entity, at: haul.target.position.flat, radius: Tuning.throwRing)
            effects.sparks(at: shut, color: Palette.orange, count: 8, speed: 0.16)
            warn(boss, haul.prey == nil ? "CARGO!" : "GOT ONE!", "FLICK IT BEFORE IT THROWS", life: 1.6)
            play(.clawGrab, at: shut)
        }
        if passes(Tuning.clawUp) { boss.act = .hoist }
        if passes(haul.throwsAt) {
            boss.act = nil
            boss.puppet?.once(.hurl, blend: 0.12)
        }
        if haul.isHolding { face(boss, toward: haul.target.position, rate: 4 * dt) }
        carry(haul, boss, shut: shut)
        // Whose turn it is to worry: the robot it's after, then the building.
        if let ring = boss.telegraph {
            ring.position = (haul.isHolding ? haul.target.position : haul.prey?.position ?? shut).flat
            Models.fill(ring, haul.isHolding ? (now - Tuning.clawShuts) / (haul.length - Tuning.clawShuts) : now / Tuning.clawShuts)
        }
        if now >= haul.length { hurl(boss, haul) }
    }

    /// The nearest of your buildings still up.
    private func building(nearest boss: Combatant) -> Combatant? {
        combatants.filter { $0.team != boss.team && $0.isBaseBuilding && $0.isAlive }.min { boss.distance(to: $0) < boss.distance(to: $1) }
    }

    /// A robot it can lift: near enough, on the deck, and not one of the big ones.
    private func prey(for boss: Combatant) -> Combatant? {
        combatants.filter { $0.team != boss.team && $0.role == .unit && $0.isTargetable && !$0.isFlying && !$0.stats.heavy && !$0.inRoom
                && $0.hackedFrom == nil && inReach($0, of: boss) }
            .min { boss.distance(to: $0) < boss.distance(to: $1) }
    }

    private func inReach(_ c: Combatant, of boss: Combatant) -> Bool { simd_distance(c.flat, boss.flat) < Tuning.magnetReach }

    private func reach(_ boss: Combatant) {
        let prey = prey(for: boss)
        guard prey != nil || boss.enraged, let target = building(nearest: boss) else { return }
        var haul = Haul(prey: prey, target: target, hoist: boss.enraged ? Tuning.hoistTimeEnraged : Tuning.hoistTime)
        if prey == nil {
            let cargo = takeCargo(), spot = (boss.point("grab", at: Tuning.clawShuts) ?? boss.position).flat
            cargo.position = spot + SIMD3<Float>(0, Tuning.cargoDrop, 0)
            effects.beamIn(at: spot, color: Palette.red)
            haul.cargo = cargo
        }
        boss.haul = haul
        boss.windup = haul.length
        boss.bossClock = 0
        boss.blow = nil
        boss.puppet?.once(.grab, blend: 0.2)
        mark(boss, on: board ?? boss.entity, at: (prey?.position ?? target.position).flat, radius: 0.026)
        warn(boss, "GRAB!", "FLICK IT TO STOP IT", life: 1.2)
        play(.alarm, at: boss.position)
    }

    /// Where what it has is now: on its way to the claw, or hanging from it.
    private func carry(_ haul: Haul, _ boss: Combatant, shut: SIMD3<Float>) {
        guard haul.time >= Tuning.magnetOn else { return }
        let claw: SIMD3<Float>
        if haul.time < Tuning.clawShuts {
            claw = shut
        } else if haul.time < Tuning.clawUp {
            claw = boss.point("grab", at: haul.time) ?? shut
        } else if haul.time < haul.throwsAt {
            let lap = boss.puppet?.length(of: .hoist) ?? 1
            claw = boss.point("hoist", at: (haul.time - Tuning.clawUp).truncatingRemainder(dividingBy: max(lap, 0.1))) ?? shut
        } else {
            claw = boss.point("hurl", at: haul.time - haul.throwsAt) ?? shut
        }
        if let prey = haul.prey {
            // By the chest, looking at who's got it.
            let at = SIMD3<Float>(claw.x, max(claw.y - 0.03 * prey.stats.scale, 0), claw.z)
            let k = min((haul.time - Tuning.magnetOn) / (Tuning.clawShuts - Tuning.magnetOn), 1)
            prey.position = k < 1 ? lerp(haul.from, at, k * k) : at
            prey.entity.orientation = simd_slerp(prey.entity.orientation, boss.entity.orientation * yawRotation(.pi), k)
        } else if haul.isHolding {
            haul.cargo?.position = SIMD3<Float>(claw.x, max(claw.y - 0.024, 0), claw.z)
            haul.cargo?.orientation = boss.entity.orientation
        }
    }

    /// The claw lets go.
    private func hurl(_ boss: Combatant, _ haul: Haul) {
        boss.haul = nil
        finishTrick(boss, rest: Tuning.throwRest)
        let from = boss.point("hurl", at: Tuning.clawOpens) ?? boss.aimPoint
        play(.clawThrow, at: from)
        if let prey = haul.prey {
            // It comes down on the building, and `crash` does the rest.
            let way = haul.target.position + SIMD3<Float>(0, 0.03, 0) - prey.position
            let time = min(max(simd_length(way) / Tuning.throwSpeed, 0.35), 0.8)
            prey.toss = Tuning.throwDamage * level.toughness
            prey.velocity = way / time + SIMD3<Float>(0, Tuning.gravity * time / 2, 0)
            prey.spin = SIMD3<Float>(1, 0.4, Float.random(in: -1...1)) * 13
            prey.bowled = []
            prey.age = 0
            setState(prey, .airborne)
            play(Sound.yelp, at: prey.position)
        } else if let cargo = haul.cargo {
            projectiles.append(Projectile(kind: .shell, team: boss.team, entity: cargo, from: cargo.position, to: haul.target.aimPoint, target: haul.target,
                                          damage: Tuning.throwDamage * level.toughness, splash: 0.03, targetsAir: false, speed: Tuning.throwSpeed, source: nil))
        }
    }

    /// Whatever it had, it hasn't now: a robot drops to the deck and shakes it off.
    func dropHaul(_ boss: Combatant) {
        guard let haul = boss.haul else { return }
        boss.haul = nil
        if let cargo = haul.cargo {
            effects.debris(at: cargo.position + SIMD3<Float>(0, 0.01, 0), color: boss.team.color, count: 6)
            retireShot(cargo)
        }
        guard let prey = haul.prey, prey.state == .gripped else { return }
        // (Held out past the edge or over a hole, it still comes down on the deck: you stopped the Foreman to save it.)
        let p = prey.position, r = prey.stats.radius, x = Layout.halfWidth - r, z = Layout.halfDepth - r
        let home = avoidPits(SIMD3<Float>(min(max(p.x, -x), x), 0, min(max(p.z, -z), z)), radius: r)
        prey.toss = 0
        prey.velocity = (home - p).flat / max((2 * max(p.y, 0) / Tuning.gravity).squareRoot(), 0.05)
        prey.spin = .zero
        prey.bowled = []
        prey.age = 0
        setState(prey, .airborne)
    }

    /// A robot thrown at a building gets there: it takes a piece out of it and bounces off.
    func crash(_ c: Combatant, into building: Combatant) {
        c.toss = nil
        c.velocity = c.velocity.flat * -0.35 + SIMD3<Float>(0, 0.3, 0)
        effects.explosion(at: c.aimPoint, size: 0.02, color: building.team.opponent.color)
        effects.debris(at: c.aimPoint, color: building.team.color, count: 8, size: 0.005)
        rattle(0.7)
        play(.bigExplode, at: building.position)
    }

    /// A crate of theirs, from the ones already thrown if there is one.
    private func takeCargo() -> Entity {
        if let spare = spareShots["cargo"]?.popLast() {
            spare.isEnabled = true
            return spare
        }
        let crate = Models.cargo()
        board?.addChild(crate)
        return crate
    }
}
