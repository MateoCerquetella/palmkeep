import Foundation
import RealityKit
import UIKit
import simd

extension Tuning {
    /// Blows of your own hands it takes to charge your fist.
    static let slamCost = 8
    /// A hand coming down at least this fast (m/s), from this much higher up (metres) in the last quarter of a second, is a slam.
    static let slamSpeed: Float = 0.8
    static let slamDrop: Float = 0.08
    /// It counts this long before it lands (seconds): tracked hands are a little late, and this way you hear it when you feel it.
    static let slamEarly: Float = 0.03
    /// The lowest bone ARKit knows is never more than this over the table when your hand is on it, and a quick hand is sometimes
    /// seen this far under it (metres).
    static let slamSkin: Float = 0.03
    static let slamBelow: Float = 0.06
    /// How far beside the board you can hit your table (metres).
    static let slamReach: Float = 0.3
    /// What it does to one it throws (coming down hurts too), and to one too heavy for that.
    static let slamDamage: Float = 25
    static let slamHeavyDamage: Float = 70
    static let slamStun: Float = 1.3
    /// Your fist is up again before a pinch means anything (seconds).
    static let slamDeaf: Double = 0.35
    /// How it throws them: up, and away from your fist (board metres a second).
    static let slamUp: Float = 0.62
    static let slamAway: Float = 0.2
}

/// One hand on its way down.
struct Slam {
    private var motion = MotionSampler()
    private var track: [(t: Double, y: Float)] = []
    /// It has to come up again before the next one.
    private var spent = false

    /// One frame: the lowest point of your hand, and the height of what's under it (metres). True the moment it lands.
    mutating func track(_ low: SIMD3<Float>, over floor: Float, free: Bool, at time: Double) -> Bool {
        motion.add(low, at: time)
        track.append((time, low.y))
        track.removeAll { time - $0.t > 0.25 }
        let high = track.map(\.y).max() ?? low.y
        let fall = -motion.velocity(over: 0.045).y
        if spent {
            if low.y > floor + Tuning.slamSkin + 0.03 && fall < 0.2 { spent = false }
            return false
        }
        guard free, fall > Tuning.slamSpeed, high - low.y > Tuning.slamDrop,
              low.y - fall * Tuning.slamEarly < floor + Tuning.slamSkin, low.y > floor - Tuning.slamBelow else { return false }
        spent = true
        return true
    }

    mutating func cancel() {
        motion.reset()
        track.removeAll()
    }
}

/// Your fist on the table. Every blow your own hands land on a robot charges it (a flick, a shockbot), and so does every one that goes
/// over the edge. Charged, hit your table next to the board, or the board itself: a wave runs over it from your fist and throws every
/// robot of theirs that stands on it into the air. Or look at the fist in your tray and pinch.
extension GameController {
    var isFistCharged: Bool { fistCharge >= Tuning.slamCost }

    /// One more blow of yours, landed at `p`: it flies to the fist in your tray.
    func chargeFist(from p: SIMD3<Float>) {
        guard fistCharge < Tuning.slamCost, phase == .battle, endTimer == nil else { return }
        fistCharge += 1
        effects.darts(1, from: p, to: fistSpot, color: Palette.gold)
        guard isFistCharged else { return }
        play(.fistReady, at: fistSpot)
        // Said the first times, until you've done it. After that the sound and the gold are enough.
        if !Prefs.bool(Prefs.usedSlam, default: false), tutorialStep == nil {
            let hands = tracking.handTrackingAvailable
            remind(.slam, "FIST CHARGED", hands ? "slam your hand on the table" : "pinch the fist by your energy", life: 9)
        }
    }

    /// Where that is: at the right-hand end of the tray's panel, or of the one on your arm.
    var fistSpot: SIMD3<Float> {
        let half = mounted["tray"].map { $0.visualBounds(relativeTo: $0).max.x } ?? 0
        let aside = SIMD3<Float>((half > 0.05 ? half : 0.25) - 0.033, 0, 0.004)
        guard let arm = armTrayPose else { return Layout.energyBar + aside }
        return arm.position + arm.orientation.act(aside * arm.scale)
    }

    /// Hands that come down on your table. (With a card, the slingshot or a flick in them they're busy, and with a crawler on them no use.)
    func watchForSlam() {
        // It breathes in the corner of your eye until you use it.
        if isFistCharged, clock - fistBreath > 1.1 {
            fistBreath = clock
            effects.glow(at: fistSpot, color: Palette.gold)
        }
        for i in 0..<2 {
            guard let pose = handPose(i) else {
                hands[i].slam.cancel()
                continue
            }
            let low = pose.lowest
            // (In a fist your thumb is on your fingers too, and that's no pinch.)
            let holding = pose.curl > 0.05 && (hands[i].middle.loaded || pose.pinchDistance < 0.02)
            let busy = holding || activeSlot != nil || isSlinging(i) || isJammed(i)
            guard hands[i].slam.track(low, over: slamHeight, free: !busy, at: clock) else { continue }
            let p = local(low)
            guard nearBoard(p) else { continue }
            slammedAt = clock
            hands[i].middle.cancel()
            if isFistCharged { slam(at: p) } else { tremble(at: p) }
        }
    }

    /// The real height your hand stops at: what the board stands on, or the board itself when it hangs in the air.
    private var slamHeight: Float { boardFloats ? board?.position.y ?? boardPose.position.y : boardPose.position.y }

    private func nearBoard(_ p: SIMD3<Float>) -> Bool {
        let reach = Tuning.slamReach / max(boardScale, 0.01)
        return abs(p.x) < Layout.halfWidth + reach && p.z > -Layout.halfDepth - reach * 0.5 && p.z < Layout.halfDepth + reach
    }

    /// Not charged yet: they feel it all the same.
    private func tremble(at p: SIMD3<Float>) {
        rattle(0.5)
        play(.thud, at: p)
        for c in combatants where c.role == .unit && c.isTargetable && !c.isFlying && !c.inRoom { c.squash = Combatant.squashTime }
        hopBall(from: p, hard: 0.4)
    }

    /// The fist in your tray, pinched.
    func pinchFist() {
        guard phase == .battle, !paused, countdown == nil, endTimer == nil, activeSlot == nil else { return }
        guard isFistCharged else {
            popup("NOT CHARGED", at: fistSpot + SIMD3<Float>(0, 0.03, 0), tone: .magenta, detail: "flick robots to charge it", life: 1.4)
            play(.nope, at: fistSpot)
            return
        }
        slam(at: SIMD3<Float>(0, 0, Layout.halfDepth - 0.02))
    }

    /// Your fist lands at `p` (board space), on the board or beside it.
    func slam(at p: SIMD3<Float>) {
        guard phase == .battle, countdown == nil, endTimer == nil else { return }
        fistCharge = 0
        stats.slams += 1
        if !Prefs.bool(Prefs.usedSlam, default: false) { UserDefaults.standard.set(true, forKey: Prefs.usedSlam) }
        for hint in popups where hint.lesson == .slam { removePopup(hint.id) }
        // On the deck, or on your table beside it.
        let fist = SIMD3<Float>(p.x, Layout.inBounds(p, margin: Slab.rim) ? 0 : -deckLift, p.z)
        play(.slam, at: fist)
        rattle(1.7)
        effects.slam(at: fist)
        hitStop(0.07)
        // Shaken off, whichever hand they're on.
        for c in combatants where c.state == .latched { knockOff(c, along: SIMD3<Float>(Float.random(in: -0.5...0.5), 0.4, -1)) }
        var thrown = 0
        // (Whoever's still out in your room isn't on it.)
        for c in combatants where c.isAlive && !c.isFlying && !c.inRoom {
            let off = (c.position - fist).flat, far = simd_length(off)
            let away = far > 0.01 ? off / far : SIMD3<Float>(0, 0, -1)
            if c.team == .enemy && c.role == .unit && c.isTargetable && !c.stats.heavy { thrown += 1 }
            effects.later(Effects.slamReaches(far)) { [weak self] in self?.heave(c, away: away) }
        }
        hopBall(from: fist, hard: 1)
        stats.bestSlam = max(stats.bestSlam, thrown)
        // With them all in the air, time takes a breath.
        if thrown > 0 { effects.later(0.16) { [weak self] in self?.slowMo = (0.45, 0.4) } }
        headline("TABLE SLAM", tone: .gold, detail: thrown > 1 ? "\(thrown) robots in the air" : nil, life: 1.6)
    }

    /// The wave gets to one of them.
    private func heave(_ c: Combatant, away: SIMD3<Float>) {
        guard phase == .battle, c.isAlive, !c.inRoom, c.state != .airborne, c.state != .falling else { return }
        effects.puff(at: c.position + SIMD3<Float>(0, 0.003, 0), color: Palette.smoke, count: 3, size: 0.003, speed: 0.05)
        // Yours, and what's built on it, only hop.
        guard c.team == .enemy, c.role == .unit, c.isTargetable else {
            c.squash = Combatant.squashTime
            return
        }
        breakShield(c)
        if c.stats.heavy {
            c.squash = Combatant.squashTime
            // (The Foreman drops what it has, and a stomp comes to nothing.)
            if !interrupt(c) {
                c.stun = max(c.stun, c.isBoss ? Tuning.slamStun / 2 : Tuning.slamStun)
                setState(c, .stunned)
                shove(c, by: away * 0.012)
            }
            damage(c, Tuning.slamHeavyDamage, from: nil, team: .player)
            return
        }
        damage(c, Tuning.slamDamage, from: nil, team: .player)
        guard c.isAlive else { return }
        launch(c, along: away, power: 0.6)
        // Up more than along: from the middle of the board it comes down on the board.
        c.velocity = away * Tuning.slamAway + SIMD3<Float>(0, Tuning.slamUp * Float.random(in: 0.9...1.1), 0)
    }
}

extension HandPose {
    /// What gets to the table first.
    var lowest: SIMD3<Float> { touchPoints.min { $0.y < $1.y } ?? middle }
}
