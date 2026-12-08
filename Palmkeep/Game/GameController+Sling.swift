import Foundation
import RealityKit
import UIKit
import simd

/// The sling: the look-and-pinch twin of a finger flick. Look at one of their robots, pinch,
/// pull your hand back and let go: it flies the other way, as hard as you pulled. A short pull
/// is a lazy flick, a full one a sharp snap, and holding a full pull charges it, just as holding
/// a loaded finger does. It spends a flick charge like a flick, and the same grip resists it.
/// A dotted arc shows where the robot will come down while you aim.
extension Tuning {
    /// Hand travel (metres) for the weakest and the strongest sling.
    static let slingMin: Float = 0.015
    static let slingFull: Float = 0.09
    /// Below this pull, letting go does nothing (the pinch counts as a tap instead).
    static let slingDeadZone: Float = 0.02
    static let slingDots = 9
}

@MainActor
final class Sling {
    weak var unit: Combatant?
    /// Where the pinch started and where the hand is now (scene space).
    let start: SIMD3<Float>
    var hand: SIMD3<Float>
    /// Seconds held at a full pull.
    var full: Float = 0
    let aim: Entity
    let dots: [ModelEntity]

    init(unit: Combatant, start: SIMD3<Float>, aim: Entity, dots: [ModelEntity]) {
        self.unit = unit
        self.start = start
        hand = start
        self.aim = aim
        self.dots = dots
    }

    /// How far the hand has pulled back (metres, level).
    var pull: SIMD3<Float> { (start - hand).flat }
}

extension GameController {
    /// The same strength scale as a finger flick: 0.6 for a short pull, 2.4 for a full one.
    static func slingPower(pull: Float, charged: Bool) -> Float {
        let k = min(max((pull - Tuning.slingMin) / (Tuning.slingFull - Tuning.slingMin), 0), 1)
        return (0.6 + 1.8 * k) * (charged ? 1.35 : 1)
    }

    func startSling(_ unit: Combatant, at world: SIMD3<Float>) {
        guard let board, phase == .battle, !paused, countdown == nil, endTimer == nil, unit.isTargetable else { return }
        let aim = Entity()
        aim.name = "slingAim"
        var dots: [ModelEntity] = []
        for k in 0..<Tuning.slingDots {
            let size = 0.0028 - 0.0012 * Float(k) / Float(Tuning.slingDots)
            dots.append(Models.add(aim, Models.sphere(size), Models.glow(Palette.gold), at: .zero))
        }
        aim.isEnabled = false
        board.addChild(aim)
        sling = Sling(unit: unit, start: world, aim: aim, dots: dots)
        play(.cardLift, at: unit.position)
    }

    func pullSling(to world: SIMD3<Float>) {
        guard let s = sling else { return }
        s.hand = world
    }

    /// Keeps the aim on the robot as it walks; charges a full pull.
    func updateSling(dt: Float) {
        guard let s = sling else { return }
        guard let c = s.unit, c.isTargetable, phase == .battle, !paused else {
            cancelSling()
            return
        }
        let pull = simd_length(s.pull)
        s.full = pull >= Tuning.slingFull ? s.full + dt : 0
        let charged = s.full >= Tuning.flickChargeTime
        guard pull >= Tuning.slingDeadZone, let board else {
            s.aim.isEnabled = false
            c.visual.orientation = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
            return
        }
        // The arc it will fly: the same launch, under the same gravity, sampled until it lands.
        let dir = simd_normalize(board.convert(direction: s.pull, from: nil).flat + SIMD3<Float>(0, 0, 1e-6))
        let power = GameController.slingPower(pull: pull, charged: charged)
        s.aim.isEnabled = true
        if c.stats.heavy || (c.shield && !charged) {
            // Too heavy to throw (or shielded): the arc stops short, in red.
            for (k, dot) in s.dots.enumerated() {
                dot.position = c.aimPoint + dir * 0.006 * Float(k + 1)
                dot.model?.materials = [Models.glow(Palette.red)]
                dot.isEnabled = k < 3
            }
            return
        }
        let v = launchVelocity(c, along: dir, power: power)
        let color = charged ? Palette.magenta : Palette.gold
        let step: Float = 0.06
        var landed = false
        for (k, dot) in s.dots.enumerated() {
            let t = step * Float(k + 1)
            var p = c.position + SIMD3<Float>(0, 0.004, 0) + v * t
            p.y -= 0.5 * Tuning.gravity * t * t
            dot.isEnabled = !landed
            dot.position = p
            dot.model?.materials = [Models.glow(color)]
            if p.y < -0.01 { landed = true }
        }
        // The robot leans against the pull, like a stone in a sling.
        let lean = min(pull / Tuning.slingFull, 1) * 0.35
        let axis = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), dir) + SIMD3<Float>(1e-6, 0, 0))
        c.visual.orientation = simd_quatf(angle: -lean, axis: c.entity.orientation.inverse.act(axis))
    }

    func releaseSling() {
        guard let s = sling else { return }
        sling = nil
        s.aim.removeFromParent()
        guard let c = s.unit, let board else { return }
        c.visual.orientation = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
        let pull = simd_length(s.pull)
        // A pinch that barely moved is a tap: the tap gesture flicks it.
        guard pull >= Tuning.slingDeadZone else { return }
        lastSling = clock
        guard c.isTargetable, phase == .battle, countdown == nil, endTimer == nil else { return }
        guard flickCharges > 0 || zeroG else {
            popup("Recharging", at: c.aimPoint + SIMD3<Float>(0, 0.03, 0), style: .callout, tone: .magenta, life: 0.8)
            play(.nope, at: c.position)
            return
        }
        if !zeroG { flickCharges -= 1 }
        stats.flicks += 1
        let charged = s.full >= Tuning.flickChargeTime
        let dir = simd_normalize(board.convert(direction: s.pull, from: nil).flat + SIMD3<Float>(0, 0, 1e-6))
        let power = GameController.slingPower(pull: pull, charged: charged) * (zeroG ? Tuning.zeroGPower : 1)
        launch(c, along: dir, power: power, charged: charged)
        hitStop(charged ? 0.1 : 0.06)
        effects.sparks(at: c.aimPoint, color: charged ? Palette.magenta : Palette.gold, count: charged ? 12 : 6, speed: 0.2)
        play(.flick, at: c.position)
        if charged { play(.zap, at: c.position) }
    }

    func cancelSling() {
        guard let s = sling else { return }
        s.aim.removeFromParent()
        s.unit?.visual.orientation = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
        sling = nil
    }
}
