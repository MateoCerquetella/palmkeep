import Foundation
import RealityKit
import UIKit
import simd

/// A hole the Rogue AI burns into one of your real walls. Robots pour out of it and leap or fly
/// to the board until it closes; look at it and pinch (or touch it) to seal it early for a flick.
@MainActor
final class Breach {
    let entity: Entity
    let wall: Room.Wall
    /// Where on the board its robots land.
    let landing: SIMD3<Float>
    var age: Float = 0
    var waves = 0

    init(entity: Entity, wall: Room.Wall, landing: SIMD3<Float>) {
        self.entity = entity
        self.wall = wall
        self.landing = landing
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
        guard breachesOn, board != nil else { return }
        guard let breach else {
            if battleTime >= nextBreach {
                if aiAfford(Tuning.breachCost) { openBreach() } else { nextBreach = battleTime + 3 }
            }
            return
        }
        breach.age += dt
        // The rim turns and the heart pulses; it flickers while it's still cracking open.
        let spin = simd_quatf(angle: breach.age * 1.6, axis: SIMD3<Float>(0, 1, 0))
        breach.entity.findEntity(named: "breachRim")?.orientation = spin
        let opening = min(1, breach.age / Tuning.breachWarning)
        let pulse = 1 + 0.06 * sin(breach.age * 9)
        breach.entity.findEntity(named: "breachCore")?.scale = SIMD3<Float>(repeating: max(0.05, opening) * pulse)
        if breach.age < Tuning.breachWarning, Int(breach.age * 12) % 2 == 0 {
            effects.sparks(at: breach.wall.spot, color: Palette.magenta, count: 2, speed: 0.25)
        }
        let due = Tuning.breachWarning + Float(breach.waves) * Tuning.breachWaveGap
        if breach.waves < Tuning.breachWaves && breach.age >= due {
            breachWave(breach)
            breach.waves += 1
        }
        if breach.waves >= Tuning.breachWaves && breach.age >= due - Tuning.breachWaveGap + 1.2 {
            closeBreach(sealed: false)
        }
    }

    func openBreach() {
        guard let board, let wall = room.walls.randomElement() else { return }
        nextBreach = battleTime + Tuning.breachEvery + Float.random(in: -5...5)
        let s = max(boardScale, 0.01)
        let r = Tuning.breachSize / 2 / s
        let hole = Entity()
        hole.name = "breach"
        hole.position = wall.spot
        // Its flat face (local y) turned toward the room.
        hole.orientation = rotation(from: SIMD3<Float>(0, 1, 0), to: wall.normal)
        hole.scale = .one
        let core = Entity()
        core.name = "breachCore"
        Models.add(core, Models.cylinder(0.002, 1), Models.glow(UIColor(red: 0.02, green: 0, blue: 0.04, alpha: 1)),
                   at: .zero, scale: SIMD3<Float>(r, 1, r))
        Models.add(core, Models.cylinder(0.003, 1), Models.glow(Palette.magenta, opacity: 0.35),
                   at: SIMD3<Float>(0, 0.001, 0), scale: SIMD3<Float>(r * 0.7, 1, r * 0.7))
        hole.addChild(core)
        let rim = Models.ring(Palette.magenta, fill: 0)
        rim.name = "breachRim"
        rim.scale = SIMD3<Float>(r * 1.08, 1, r * 1.08)
        hole.addChild(rim)
        let outer = Models.ring(Palette.red, fill: 0)
        outer.scale = SIMD3<Float>(r * 1.25, 1, r * 1.25)
        hole.addChild(outer)
        // Look at it and pinch, or touch it, to seal it.
        Models.interactive(hole, size: SIMD3<Float>(r * 2.6, 0.04 / s, r * 2.6))
        board.addChild(hole)

        // Its robots land on the board's edge nearest it, no deeper than just past the middle.
        let edge = edgePoint(near: wall.spot)
        let landing = SIMD3<Float>(min(max(edge.x, -Layout.halfWidth + 0.03), Layout.halfWidth - 0.03), 0,
                                   min(max(edge.z, -Layout.halfDepth + 0.05), 0.06))
        breach = Breach(entity: hole, wall: wall, landing: landing)
        roomStats.breaches += 1
        effects.shockwave(at: wall.spot, radius: r * 1.6, color: Palette.magenta, life: 0.5)
        popup("WALL BREACH", at: SIMD3<Float>(0, 0.09, -0.05), style: .banner, tone: .magenta,
              detail: "PINCH IT TO SEAL · 1 FLICK", life: 2.2)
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

    /// Seals the breach: you pinched it (a flick charge) or it ran out of robots.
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
        breach.entity.removeFromParent()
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
