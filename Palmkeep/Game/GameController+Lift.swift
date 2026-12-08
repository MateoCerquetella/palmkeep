import Foundation
import RealityKit
import UIKit
import simd

/// Palm lift: lay a hand flat, palm up, on your troops and they climb aboard. Carry them
/// anywhere over the board and tip your hand (or turn it over) to set them down there. One lift,
/// then a long recharge, so it's a play you save for the moment that matters.
struct PalmLift {
    /// 0 left, 1 right.
    let hand: Int
    var riders: [Combatant]
    var time: Float = 0
}

extension Tuning {
    static let liftRecharge: Float = 40
    /// Palm-up hand within this of your troops (board units) picks them up.
    static let liftRadius: Float = 0.05
    static let liftMax = 4
    /// They hop off on their own after this long.
    static let liftCarry: Float = 8
    /// Hold the open palm on them this long first, so a passing hand doesn't scoop anyone.
    static let liftHold: Float = 0.3
    /// Palm facing up at least this much (the normal's y) to lift; below `liftTip` they hop off.
    static let liftPalmUp: Float = 0.7
    static let liftTip: Float = 0.25
    /// Fingers open: average fingertip-to-knuckle distance (meters).
    static let liftOpen: Float = 0.062
}

extension GameController {
    /// Not in the tutorial level.
    var liftUnlocked: Bool { gauntlet != nil || !level.tutorial }

    /// Which way the palm faces, in scene space (unit length).
    static func palmNormal(_ pose: HandPose, right: Bool) -> SIMD3<Float> {
        let a = pose.indexKnuckle - pose.wrist
        let b = pose.littleKnuckle - pose.wrist
        let n = right ? simd_cross(a, b) : simd_cross(b, a)
        return simd_length(n) > 1e-6 ? simd_normalize(n) : SIMD3<Float>(0, -1, 0)
    }

    static func palmCenter(_ pose: HandPose) -> SIMD3<Float> { (pose.wrist + pose.middleKnuckle) * 0.5 }

    func updateLift(dt: Float) {
        guard liftUnlocked else { return }
        if !liftReady {
            liftTimer += dt
            if liftTimer >= Tuning.liftRecharge {
                liftReady = true
                liftRefill = 0
                popup("LIFT READY", at: SIMD3<Float>(0, Layout.trayY + 0.03, Layout.trayZ), style: .callout, tone: .cyan, life: 1.2)
            } else {
                let refill = Double(liftTimer / Tuning.liftRecharge)
                if abs(refill - liftRefill) > 0.02 { liftRefill = refill }
            }
        }
        let poses = [tracking.leftHand, tracking.rightHand]
        if var lift = palmLift {
            lift.riders.removeAll { !$0.isAlive || $0.state != .carried }
            lift.time += dt
            palmLift = lift
            guard let pose = poses[lift.hand], !lift.riders.isEmpty else {
                dropRiders()
                return
            }
            let palm = local(GameController.palmCenter(pose))
            let up = GameController.palmNormal(pose, right: lift.hand == 1).y
            for c in lift.riders {
                c.position = palm + c.seat + SIMD3<Float>(0, 0.008, 0)
            }
            if up < Tuning.liftTip || lift.time >= Tuning.liftCarry { dropRiders() }
            return
        }
        guard liftReady else {
            liftHold = [0, 0]
            return
        }
        for i in 0..<2 {
            guard let pose = poses[i], pose.curl > Tuning.liftOpen,
                  GameController.palmNormal(pose, right: i == 1).y > Tuning.liftPalmUp else {
                liftHold[i] = 0
                continue
            }
            let palm = local(GameController.palmCenter(pose))
            guard Layout.inBounds(palm, margin: 0.02), palm.y < 0.07 else {
                liftHold[i] = 0
                continue
            }
            let near = combatants.filter {
                $0.team == .player && $0.role == .unit && $0.isTargetable && !$0.inRoom && !$0.stats.heavy
                    && simd_distance($0.flat, palm.xz) < Tuning.liftRadius + $0.stats.radius
            }
            guard !near.isEmpty else {
                liftHold[i] = 0
                continue
            }
            liftHold[i] += dt
            if liftHold[i] >= Tuning.liftHold {
                pickUp(near, hand: i, palm: palm)
                return
            }
        }
    }

    private func pickUp(_ units: [Combatant], hand: Int, palm: SIMD3<Float>) {
        let riders = units.sorted { simd_distance($0.flat, palm.xz) < simd_distance($1.flat, palm.xz) }.prefix(Tuning.liftMax)
        for (k, c) in riders.enumerated() {
            let a = Float(k) / Float(riders.count) * 2 * .pi
            c.seat = riders.count == 1 ? .zero : SIMD3<Float>(cos(a), 0, sin(a)) * 0.011
            c.target = nil
            c.stun = 0
            setState(c, .carried)
            effects.sparks(at: c.aimPoint, color: Palette.cyan, count: 3, speed: 0.08)
        }
        palmLift = PalmLift(hand: hand, riders: Array(riders))
        liftReady = false
        liftTimer = 0
        liftRefill = 0
        liftHold = [0, 0]
        roomStats.lifts += 1
        popup("ALL ABOARD", at: palm + SIMD3<Float>(0, 0.05, 0), style: .callout, tone: .cyan,
              detail: "TIP YOUR HAND TO DROP THEM", life: 1.6)
        play(.whoosh, at: palm)
    }

    /// Sets the riders down under the palm (kept on the board), a little dazed.
    func dropRiders() {
        guard let lift = palmLift else { return }
        palmLift = nil
        guard let first = lift.riders.first else { return }
        let center = lift.riders.reduce(SIMD3<Float>.zero) { $0 + $1.position - $1.seat } / Float(lift.riders.count)
        let spot = SIMD3<Float>(min(max(center.x, -Layout.halfWidth + 0.02), Layout.halfWidth - 0.02), 0,
                                min(max(center.z, -Layout.halfDepth + 0.02), Layout.halfDepth - 0.02))
        for c in lift.riders where c.isAlive {
            var p = spot + c.seat
            p.x = min(max(p.x, -Layout.halfWidth + 0.01), Layout.halfWidth - 0.01)
            p.z = min(max(p.z, -Layout.halfDepth + 0.01), Layout.halfDepth - 0.01)
            c.position = SIMD3<Float>(p.x, 0, p.z)
            c.seat = .zero
            c.stun = 0.35
            setState(c, .stunned)
        }
        effects.shockwave(at: SIMD3<Float>(spot.x, 0.002, spot.z), radius: 0.03, color: Palette.cyan, life: 0.3)
        effects.puff(at: spot, color: Palette.smoke, count: 4, size: 0.003, speed: 0.05)
        play(.thud, at: first.position)
    }
}
