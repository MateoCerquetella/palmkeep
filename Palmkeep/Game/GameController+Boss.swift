import Foundation
import RealityKit
import simd

extension Tuning {
    /// Seconds between stomps (Overdrive: faster), and before the first.
    static let stompEvery: Float = 8
    static let stompEveryEnraged: Float = 5
    static let firstStomp: Float = 4
    /// The red ring grows this long before the stomp lands: flick the boss in time to stop it.
    static let stompWindup: Float = 1.3
    static let stompRadius: Float = 0.075
    static let stompDamage: Float = 70
    static let stompKnock: Float = 0.025
    static let stompStun: Float = 0.9
    /// A flick that interrupts the windup stuns the boss this long.
    static let interruptStun: Float = 1.6
    static let enrageAt: Float = 0.5
    static let enrageSpeed: Float = 1.25
}

/// Bosses fight back: a telegraphed stomp you can interrupt with a flick, and an Overdrive at
/// half health that calls in escorts.
extension GameController {
    func tickBossAbilities(dt: Float) {
        for boss in combatants where boss.isBoss {
            guard boss.isAlive else {
                boss.telegraph?.removeFromParent()
                boss.telegraph = nil
                continue
            }
            if !boss.enraged && boss.hp < boss.maxHP * Tuning.enrageAt { enrage(boss) }
            if let left = boss.windup {
                let k = 1 - max(0, left) / Tuning.stompWindup
                boss.telegraph?.scale = SIMD3<Float>(Tuning.stompRadius * (0.25 + 0.75 * k), 1, Tuning.stompRadius * (0.25 + 0.75 * k))
                boss.windup = left - dt
                if left - dt <= 0 { stomp(boss) }
                continue
            }
            guard boss.state == .moving || boss.state == .attacking else { continue }
            boss.bossClock += dt
            // The first district's boss stomps less often: it's where you learn to flick one.
            let slack: Float = level.district == 0 ? 3 : 0
            let every = boss.stompCount == 0 ? Tuning.firstStomp : (boss.enraged ? Tuning.stompEveryEnraged : Tuning.stompEvery) + slack
            if boss.bossClock >= every { windUp(boss) }
        }
    }

    func windUp(_ boss: Combatant) {
        boss.bossClock = 0
        boss.windup = Tuning.stompWindup
        boss.telegraph?.removeFromParent()
        let ring = Entity()
        ring.name = "stompTelegraph"
        Models.add(ring, Models.cylinder(0.0006, 1), Models.glow(Palette.red, opacity: 0.35), at: SIMD3<Float>(0, 0.0015, 0))
        Models.add(ring, Models.cylinder(0.0012, 1), Models.glow(Palette.red, opacity: 0.9), at: SIMD3<Float>(0, 0.0012, 0),
                   scale: SIMD3<Float>(1.04, 1, 1.04))
        ring.scale = SIMD3<Float>(Tuning.stompRadius * 0.25, 1, Tuning.stompRadius * 0.25)
        boss.entity.addChild(ring)
        boss.telegraph = ring
        popup("STOMP!", at: boss.aimPoint + SIMD3<Float>(0, 0.05, 0), style: .callout, tone: .red, detail: "FLICK IT TO STOP IT", life: 1.2)
        play(.alarm, at: boss.position)
    }

    func stomp(_ boss: Combatant) {
        boss.windup = nil
        boss.stompCount += 1
        boss.telegraph?.removeFromParent()
        boss.telegraph = nil
        let at = SIMD3<Float>(boss.position.x, 0.002, boss.position.z)
        effects.shockwave(at: at, radius: Tuning.stompRadius, color: Palette.red, life: 0.45)
        effects.puff(at: at, color: Palette.smoke, count: 10, size: 0.006, speed: 0.1)
        play(.bigExplode, at: boss.position)
        let toughness = level.toughness
        for u in combatants where u.team != boss.team && u.role == .unit && u.isTargetable && !u.stats.flying {
            let away = (u.position - boss.position).flat
            let d = simd_length(away)
            guard d <= Tuning.stompRadius + u.stats.radius else { continue }
            let dir = d > 1e-4 ? away / d : SIMD3<Float>(0, 0, 1)
            var p = u.position + dir * Tuning.stompKnock
            p.x = min(max(p.x, -Layout.halfWidth + 0.01), Layout.halfWidth - 0.01)
            p.z = min(max(p.z, -Layout.halfDepth + 0.01), Layout.halfDepth - 0.01)
            u.position = p
            damage(u, Tuning.stompDamage * toughness, from: boss, team: boss.team, label: true)
            if u.isAlive {
                u.stun = max(u.stun, Tuning.stompStun)
                setState(u, .stunned)
            }
        }
        if slowMo.left <= 0 { slowMo = (0.2, 0.5) }
    }

    /// A flick landed on the boss mid-windup: no stomp, and it reels.
    /// Returns whether it did interrupt.
    @discardableResult
    func interruptStomp(_ boss: Combatant) -> Bool {
        guard boss.isBoss, boss.windup != nil else { return false }
        boss.windup = nil
        boss.bossClock = 0
        boss.telegraph?.removeFromParent()
        boss.telegraph = nil
        boss.stun = max(boss.stun, Tuning.interruptStun)
        setState(boss, .stunned)
        stats.interrupts += 1
        popup("INTERRUPTED!", at: boss.aimPoint + SIMD3<Float>(0, 0.05, 0), style: .callout, tone: .gold, detail: "STOMP CANCELLED", life: 1.4)
        effects.sparks(at: boss.aimPoint, color: Palette.gold, count: 14, speed: 0.18)
        play(.star, at: .zero)
        if slowMo.left <= 0 { slowMo = (0.35, 0.35) }
        return true
    }

    func enrage(_ boss: Combatant) {
        boss.enraged = true
        boss.stats.speed *= Tuning.enrageSpeed
        boss.bossClock = max(boss.bossClock, Tuning.stompEveryEnraged - 1.5)
        popup("OVERDRIVE", at: SIMD3<Float>(0, 0.09, -0.1), style: .banner, tone: .red,
              detail: level.district == 0 ? "IT'S FASTER NOW" : "IT CALLED FOR BACKUP", life: 2)
        play(.roar, at: boss.position)
        effects.shockwave(at: SIMD3<Float>(boss.position.x, 0.002, boss.position.z), radius: 0.05, color: Palette.magenta, life: 0.5)
        // Escorts from the second district on.
        for side: Float in level.district == 0 ? [] : [-1, 1] {
            var spot = boss.position + SIMD3<Float>(0.04 * side, 0, -0.02)
            spot.x = min(max(spot.x, -Layout.halfWidth + 0.02), Layout.halfWidth - 0.02)
            spot.z = min(max(spot.z, -Layout.halfDepth + 0.02), Layout.halfDepth - 0.02)
            _ = spawn(.scrappers, team: boss.team, at: spot, cardLevel: 1, toughness: level.toughness, count: 2)
        }
    }
}
