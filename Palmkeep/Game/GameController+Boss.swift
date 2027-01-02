import Foundation
import RealityKit
import simd

/// Bosses fight back: every few seconds each does what only it can (the Foreman's throw and the Architect's turrets have files of
/// their own), after a warning in which a flick stops it. At half health they go into Overdrive.
extension GameController {
    /// `Combatant.windup`: what's left of the warning before its trick.
    func tickBosses(dt: Float) {
        for boss in combatants {
            guard let who = boss.boss else { continue }
            guard boss.isAlive else {
                dropTrick(boss)
                continue
            }
            // Anything that stuns it stops it: an EMP does as well as a finger.
            if boss.windup != nil && boss.state == .stunned { interrupt(boss) }
            if boss.windup == nil {
                guard boss.state == .moving || boss.state == .attacking, boss.rooted <= 0 else { continue }
                // On its feet and up to nothing else: the moment is its own.
                if !boss.enraged && boss.hp < boss.maxHP * Tuning.enrageAt {
                    enrage(boss, who)
                    continue
                }
                boss.bossClock += dt
            }
            switch who {
            case .foreman: tickForeman(boss, dt: dt)
            case .architect: tickArchitect(boss, dt: dt)
            case .overlord: tickOverlord(boss, dt: dt)
            }
        }
    }

    /// A boss runs on its base: as long as it's there their lamps are down to embers, and it's what burns brightest over on that side.
    /// It takes them one building at a time, and they come back the same way.
    func tickDrain(dt: Float) {
        drainWait -= dt
        guard drainWait <= 0, endTimer == nil else { return }
        let boss = combatants.first { $0.isBoss && $0.isAlive }
        let next = combatants.first { $0.team == .enemy && $0.isBaseBuilding && $0.isAlive && $0.isDrained != (boss != nil) }
        guard let next else { return }
        drainWait = Tuning.drainEvery
        next.drain(boss != nil)
        if let boss { effects.bolt(from: next.aimPoint, to: boss.aimPoint, color: next.team.color) }
        play(.shockCrackle, at: next.aimPoint)
    }

    /// Whether it's time for its next trick.
    func isDue(_ boss: Combatant, first: Float, every: Float) -> Bool {
        boss.bossClock >= (boss.tricks == 0 ? first : every + (level.district == 0 ? Tuning.bossSlack : 0))
    }

    /// The red ring that says where it's going to hurt, `radius` wide.
    func mark(_ boss: Combatant, on parent: Entity, at p: SIMD3<Float> = .zero, radius: Float) {
        boss.telegraph?.removeFromParent()
        let ring = Models.warning()
        ring.name = "bossMark"
        ring.position = p
        ring.scale = SIMD3<Float>(radius, 1, radius)
        parent.addChild(ring)
        boss.telegraph = ring
    }

    /// Puts away whatever it was up to.
    func dropTrick(_ boss: Combatant) {
        clearWarning(boss)
        dropHaul(boss)
        dropWorks(boss)
    }

    private func clearWarning(_ boss: Combatant) {
        boss.windup = nil
        boss.act = nil
        boss.telegraph?.removeFromParent()
        boss.telegraph = nil
        if let cue = boss.cue { removePopup(cue) }
        boss.cue = nil
    }

    /// Says over its head what it's up to, until that's over.
    func warn(_ boss: Combatant, _ text: String, _ detail: String, life: Float) {
        if let cue = boss.cue { removePopup(cue) }
        boss.cue = popup(text, over: boss, tone: .red, detail: detail, life: life)
    }

    /// It's done what it was going to do, and stands there for `rest` seconds.
    func finishTrick(_ boss: Combatant, rest: Float) {
        clearWarning(boss)
        boss.tricks += 1
        boss.rooted = rest
    }

    /// A flick landed on a boss that was up to something: it's off, and it reels. Returns whether it was.
    @discardableResult
    func interrupt(_ boss: Combatant) -> Bool {
        guard let who = boss.boss, boss.windup != nil else { return false }
        let saved: String
        switch who {
        case .foreman: saved = boss.haul?.isHolding == true ? "IT DROPPED WHAT IT HAD" : "NOTHING TO THROW"
        case .architect: saved = "NO TURRET"
        case .overlord: saved = "STOMP CANCELLED"
        }
        dropTrick(boss)
        boss.bossClock = 0
        boss.stun = max(boss.stun, Tuning.interruptStun)
        setState(boss, .stunned)
        boss.puppet?.once(.hit)
        stats.interrupts += 1
        popup("INTERRUPTED!", over: boss, tone: .gold, detail: saved, life: 1.4)
        effects.sparks(at: boss.aimPoint, color: Palette.gold, count: 14, speed: 0.18)
        play(.star, at: .zero)
        if slowMo.left <= 0 { slowMo = (0.35, 0.35) }
        return true
    }

    private func enrage(_ boss: Combatant, _ who: Boss) {
        boss.enraged = true
        boss.stats.speed *= Tuning.enrageSpeed
        // (Its next one's nearly due.)
        boss.bossClock = max(boss.bossClock, 3.5)
        headline("OVERDRIVE", tone: .red, detail: who.overdrive, life: 2)
        play(who.voice, at: boss.position)
        // It stops and roars about it.
        if let puppet = boss.puppet {
            puppet.once(.taunt, blend: 0.2)
            boss.rooted = puppet.length(of: .taunt)
        }
        effects.shockwave(at: SIMD3<Float>(boss.position.x, 0.002, boss.position.z), radius: 0.05, color: Palette.magenta, life: 0.5)
        if who == .overlord { callEscorts(boss) }
    }
}

// MARK: - The Overlord

extension Tuning {
    /// Seconds from one building a boss draws on to the next.
    static let drainEvery: Float = 0.3

    /// Seconds between stomps (in Overdrive, less), and before the first.
    static let stompEvery: Float = 8
    static let stompEveryEnraged: Float = 5
    static let firstStomp: Float = 4
    /// The red ring grows this long before the stomp lands.
    static let stompWindup: Float = 1.3
    /// The last of it is the hammer coming down; before that it goes up, slowly. Then it stands a moment.
    static let stompFall: Float = 0.11
    static let stompRest: Float = 0.7
    static let stompRadius: Float = 0.075
    static let stompDamage: Float = 70
    static let stompKnock: Float = 0.025
    static let stompStun: Float = 0.9
}

extension GameController {
    private func tickOverlord(_ boss: Combatant, dt: Float) {
        guard let left = boss.windup else {
            if isDue(boss, first: Tuning.firstStomp, every: boss.enraged ? Tuning.stompEveryEnraged : Tuning.stompEvery) { windUp(boss) }
            return
        }
        if let ring = boss.telegraph { Models.fill(ring, 1 - left / Tuning.stompWindup) }
        boss.windup = left - dt
        if left > Tuning.stompFall && left - dt <= Tuning.stompFall { boss.puppet?.pace(1, busy: Tuning.stompFall + Tuning.stompRest) }
        if left - dt <= 0 { stomp(boss) }
    }

    private func windUp(_ boss: Combatant) {
        boss.bossClock = 0
        boss.windup = Tuning.stompWindup
        boss.blow = nil
        if let puppet = boss.puppet, let contact = Combatant.blows[puppet.name]?.time {
            puppet.once(.attack, speed: (contact - Tuning.stompFall) / (Tuning.stompWindup - Tuning.stompFall), blend: 0.2)
        }
        mark(boss, on: boss.entity, radius: Tuning.stompRadius)
        warn(boss, "STOMP!", "FLICK IT TO STOP IT", life: 1.2)
        play(.alarm, at: boss.position)
    }

    private func stomp(_ boss: Combatant) {
        finishTrick(boss, rest: Tuning.stompRest)
        let at = SIMD3<Float>(boss.position.x, 0.002, boss.position.z)
        effects.shockwave(at: at, radius: Tuning.stompRadius, color: Palette.red, life: 0.45)
        effects.puff(at: at, color: Palette.stone, count: 10, size: 0.006, speed: 0.1)
        effects.scorch(at: at, radius: Tuning.stompRadius * 0.6)
        rattle(0.7)
        play(.bigExplode, at: boss.position)
        let toughness = level.toughness
        for u in combatants where u.team != boss.team && u.role == .unit && u.isTargetable && !u.stats.flying {
            let away = (u.position - boss.position).flat
            let d = simd_length(away)
            guard d <= Tuning.stompRadius + u.stats.radius else { continue }
            let dir = d > 1e-4 ? away / d : SIMD3<Float>(0, 0, 1)
            shove(u, by: dir * Tuning.stompKnock)
            damage(u, Tuning.stompDamage * toughness, from: boss, team: boss.team)
            if u.isAlive {
                u.stun = max(u.stun, Tuning.stompStun)
                setState(u, .stunned)
            }
        }
        if slowMo.left <= 0 { slowMo = (0.2, 0.5) }
    }

    private func callEscorts(_ boss: Combatant) {
        for side: Float in [-1, 1] {
            var spot = boss.position + SIMD3<Float>(0.04 * side, 0, -0.02)
            spot.x = min(max(spot.x, -Layout.halfWidth + 0.02), Layout.halfWidth - 0.02)
            spot.z = min(max(spot.z, -Layout.halfDepth + 0.02), Layout.halfDepth - 0.02)
            _ = spawn(.scrappers, team: boss.team, at: spot, cardLevel: 1, toughness: level.toughness, count: 2)
        }
    }
}
