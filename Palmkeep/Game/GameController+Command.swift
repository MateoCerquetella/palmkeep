import Foundation
import RealityKit
import UIKit
import simd

/// Take command of a tower: touch the archer on top with a fingertip, then point at raiders.
/// For a few seconds that tower fires fast, hard arrows at whatever you point to, at any range.
@MainActor
final class Command {
    var tower: Tower?
    var hand = 1
    var timeLeft: Float = 0
    var cooldown: Float = 0
    /// Board-space spot your finger points at, nil when you're not pointing at the board.
    var aim: SIMD3<Float>?
    var reticle: Entity?
    var touching = [false, false]
}

extension Tuning {
    static let commandTouch: Float = 0.03
    static let commandTime: Float = 8
    static let commandCooldown: Float = 15
    static let commandInterval: Float = 0.3
    static let commandDamage: Float = 1.5
    /// How close to where you point a raider must be to be picked.
    static let commandAimRadius: Float = 0.07
}

extension GameController {
    func updateCommand(dt: Float) {
        command.cooldown -= dt
        guard let board else { return }
        let reticle = commandReticle(on: board)
        let poses: [HandPose?] = [tracking.leftHand, tracking.rightHand]

        guard phase == .wave else {
            if command.tower != nil { endCommand() }
            reticle.isEnabled = false
            return
        }

        // Touch an archer to take command.
        for i in 0..<2 {
            guard let pose = poses[i] else {
                command.touching[i] = false
                continue
            }
            let tip = board.convert(position: pose.indexTip, from: nil)
            let touched = towers.first { simd_distance($0.top, tip) < Tuning.commandTouch }
            if let tower = touched, !command.touching[i], command.tower == nil {
                if command.cooldown > 0 {
                    say("The gunners need \(Int(command.cooldown.rounded(.up))) s before they take orders again.")
                } else {
                    command.tower = tower
                    command.hand = i
                    command.timeLeft = Tuning.commandTime
                    tower.cooldown = 0
                    effects.sparks(at: tower.top)
                    play(.build, at: tower.position)
                    say("You command the tower. Point at raiders!", for: 2)
                }
            }
            command.touching[i] = touched != nil
        }

        guard let tower = command.tower else {
            reticle.isEnabled = false
            return
        }
        command.timeLeft -= dt
        if command.timeLeft <= 0 || !towers.contains(where: { $0 === tower }) {
            endCommand()
            reticle.isEnabled = false
            return
        }

        // Point: a ray from the knuckle through the fingertip, down onto the board.
        command.aim = nil
        if let pose = poses[command.hand], pose.isPointing {
            let origin = board.convert(position: pose.indexKnuckle, from: nil)
            let tip = board.convert(position: pose.indexTip, from: nil)
            let d = tip - origin
            let length = simd_length(d)
            if length > 1e-4, d.y / length < -0.05 {
                let dir = d / length
                let t = (0.02 - origin.y) / dir.y
                let hit = origin + dir * t
                if t > 0, Arena.inBounds(hit) { command.aim = SIMD3<Float>(hit.x, 0, hit.z) }
            }
        }
        if let aim = command.aim {
            reticle.isEnabled = true
            reticle.position = SIMD3<Float>(aim.x, 0.0018, aim.z)
            let pulse = 1 + 0.15 * sin(Float(clock) * 9)
            reticle.scale = SIMD3<Float>(repeating: pulse)
        } else {
            reticle.isEnabled = false
        }
    }

    /// The target for a commanded tower: what you point at, else the nearest raider anywhere.
    func commandTarget() -> Enemy? {
        guard command.tower != nil else { return nil }
        let candidates = enemies.values.filter { $0.isAlive && !$0.stationary && $0.state != .grabbed
            && $0.state != .dead && $0.state != .burrowing }
        if let aim = command.aim {
            return candidates.filter { simd_length(($0.entity.position - aim).flat) < Tuning.commandAimRadius }
                .min { simd_length(($0.entity.position - aim).flat) < simd_length(($1.entity.position - aim).flat) }
        }
        guard let tower = command.tower else { return nil }
        return candidates.min { simd_distance($0.entity.position, tower.top) < simd_distance($1.entity.position, tower.top) }
    }

    func endCommand() {
        guard command.tower != nil else { return }
        command.tower = nil
        command.aim = nil
        command.cooldown = Tuning.commandCooldown
        if phase == .wave { say("The gunners fight on their own again.") }
    }

    private func commandReticle(on board: Entity) -> Entity {
        if let reticle = command.reticle, reticle.parent === board { return reticle }
        let reticle = Entity()
        reticle.name = "commandReticle"
        let ring = Models.wardRing()
        ring.scale = SIMD3<Float>(Tuning.commandAimRadius, 1, Tuning.commandAimRadius)
        Models.chargeWardRing(ring, progress: 1)
        reticle.addChild(ring)
        let dot = Models.marker(color: Models.gold, opacity: 0.8)
        dot.isEnabled = true
        dot.scale = SIMD3<Float>(0.006, 1, 0.006)
        reticle.addChild(dot)
        reticle.isEnabled = false
        board.addChild(reticle)
        command.reticle = reticle
        return reticle
    }
}
