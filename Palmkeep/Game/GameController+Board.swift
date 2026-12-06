import Foundation
import RealityKit
import UIKit
import simd

/// Shape the board with your hands, contact shadows under every unit, and the finger flick.
@MainActor
final class BoardGrip {
    /// Set while both hands hold the three-finger grip: where it started.
    var start: (distance: Float, angle: Float, mid: SIMD3<Float>, scale: Float, yaw: Float, position: SIMD3<Float>)?
    var yaw: Float = 0
}

extension Tuning {
    static let boardScaleRange: ClosedRange<Float> = 0.4...2.5
    /// How close to the middle fingertip a raider must be to get flicked (at board scale 1).
    static let flickReach: Float = 0.045
    /// Middle fingertip speed that counts as a flick (m/s).
    static let flickSpeed: Float = 0.7
    static let flickDamage: Float = 18
}

extension GameController {
    var boardScale: Float { board?.scale.x ?? 1 }

    // MARK: - Board grip

    /// Both hands pinch thumb, index and middle together: spread them to make the board bigger,
    /// bring them together to shrink it, turn them to rotate it, move them to slide it along the
    /// table. Works in any phase; the size is remembered for next time.
    func updateBoardGrip() {
        guard let board else { return }
        let poses: [HandPose?] = [tracking.leftHand, tracking.rightHand]
        for i in 0..<2 {
            guard let pose = poses[i] else {
                hands[i].isGripping = false
                continue
            }
            // Hysteresis: opening the fingers a little more than the grip lets go.
            if hands[i].isGripping {
                if pose.pinchDistance > 0.045 || pose.middleThumb > 0.05 { hands[i].isGripping = false }
            } else if pose.isThreeFingerPinch {
                hands[i].isGripping = true
            }
        }
        guard hands[0].isGripping, hands[1].isGripping, let l = poses[0], let r = poses[1],
              hands[0].grabbed == nil, hands[1].grabbed == nil else {
            if grip.start != nil { endGrip() }
            return
        }
        let a = (l.thumbTip + l.indexTip + l.middleTip) / 3
        let b = (r.thumbTip + r.indexTip + r.middleTip) / 3
        let span = simd_length((b - a).flat)
        let angle = atan2(b.x - a.x, b.z - a.z)
        let mid = (a + b) / 2
        guard span > 0.03 else { return }
        if grip.start == nil {
            grip.start = (span, angle, mid, boardScale, grip.yaw, board.position)
            board.findEntity(named: "outline").map { $0.scale = SIMD3<Float>(1, 3, 1) }
            play(.grab)
        }
        guard let start = grip.start else { return }
        let scale = min(max(start.scale * span / start.distance, Tuning.boardScaleRange.lowerBound),
                        Tuning.boardScaleRange.upperBound)
        var turn = angle - start.angle
        while turn > .pi { turn -= 2 * .pi }
        while turn < -.pi { turn += 2 * .pi }
        grip.yaw = start.yaw + turn
        board.scale = SIMD3<Float>(repeating: scale)
        board.orientation = yawRotation(grip.yaw)
        let slide = (mid - start.mid).flat
        board.position = start.position + slide
        keepPanelSize()
        let percent = Int((scale * 100).rounded())
        let text = "Board \(percent)%"
        if toast != text { say(text, for: 0.6) }
    }

    private func endGrip() {
        grip.start = nil
        board?.findEntity(named: "outline").map { $0.scale = .one }
        boardSize = boardScale
    }

    /// The panel and its grab bar stay the same size in the room whatever the board's size.
    func keepPanelSize() {
        let inverse = SIMD3<Float>(repeating: 1 / max(boardScale, 0.01))
        hud?.scale = inverse
        hudHandle?.scale = inverse
    }

    /// Applies the saved (or slider) size to the current board.
    func applyBoardSize() {
        guard let board else { return }
        board.scale = SIMD3<Float>(repeating: boardSize)
        keepPanelSize()
    }

    // MARK: - Contact shadows

    /// A soft shadow under every raider and ally, shrinking as it flies.
    func syncShadows() {
        guard let board else { return }
        var alive = Set<Entity.ID>()
        var units: [(Entity, Float)] = enemies.values.filter(\.isAlive).map { ($0.entity, 0.014 * $0.kind.scale) }
        units += gauntlet.turned.map { ($0.entity, 0.014 * $0.kind.scale) }
        for (entity, radius) in units {
            alive.insert(entity.id)
            let shadow: Entity
            if let existing = unitShadows[entity.id] {
                shadow = existing
            } else {
                shadow = Models.contactShadow(radius: 1)
                board.addChild(shadow)
                unitShadows[entity.id] = shadow
            }
            let p = entity.position(relativeTo: board)
            let height = max(p.y, 0)
            let fade = max(0.3, 1 - height * 5)
            shadow.isEnabled = p.y > -0.05 && Arena.inBounds(p, margin: -0.05)
            shadow.position = SIMD3<Float>(p.x, 0.0006, p.z)
            shadow.scale = SIMD3<Float>(repeating: radius * fade)
        }
        for (id, shadow) in unitShadows where !alive.contains(id) {
            shadow.removeFromParent()
            unitShadows[id] = nil
        }
    }

    // MARK: - Finger flick

    /// Hold your middle finger against your thumb next to a raider and snap it out: the raider
    /// goes flying the way your finger moved. Off the table is the end of it.
    func updateFlick(hand i: Int, pose: HandPose, dt: Float) {
        let held = pose.middleThumb < 0.022 && pose.pinchDistance > 0.03
        if held {
            hands[i].flickLoaded = true
            hands[i].flickWindow = nil
            return
        }
        if hands[i].flickLoaded && pose.middleThumb > 0.03 {
            hands[i].flickLoaded = false
            hands[i].flickWindow = 0
        }
        guard var window = hands[i].flickWindow else { return }
        window += dt
        hands[i].flickWindow = window > 0.25 ? nil : window
        let velocity = hands[i].middle.velocity(over: 0.05)
        let speed = simd_length(velocity)
        guard speed > Tuning.flickSpeed else { return }
        hands[i].flickWindow = nil
        fingerFlick(at: pose.middleTip, velocity: velocity)
    }

    /// Flicks every raider close to `tip` along `velocity` (world space).
    func fingerFlick(at tip: SIMD3<Float>, velocity: SIMD3<Float>) {
        guard let board else { return }
        let reach = Tuning.flickReach * boardScale
        let direction = simd_normalize(velocity)
        let ahead = tip + direction * reach * 0.5
        var flicked = 0
        for enemy in Array(enemies.values) where enemy.isAlive && enemy.state != .grabbed && enemy.state != .burrowing {
            let c = enemy.worldCenter
            guard min(simd_distance(c, tip), simd_distance(c, ahead)) < reach + 0.006 * enemy.kind.scale else { continue }
            flicked += 1
            surface(enemy, launched: true)
            damage(enemy, Tuning.flickDamage, reason: "FLICKED")
            guard enemy.isAlive, !enemy.kind.isBoss else { continue }
            // Mostly along the table, with a little lift; heavy raiders barely budge.
            var flat = direction.flat
            if simd_length(flat) < 1e-3 { flat = board.convert(direction: SIMD3<Float>(0, 0, -1), to: nil) }
            flat = simd_normalize(flat)
            let power = min(max(simd_length(velocity), 1), 3) * enemy.kind.throwStrength
            let launchVelocity = (flat * 2.2 + SIMD3<Float>(0, 0.9, 0)) * power * boardScale
            launch(enemy, worldVelocity: launchVelocity)
            enemy.thrownByHand = true
        }
        if flicked > 0 {
            effects.puff(at: board.convert(position: tip, from: nil), color: .white, count: 4, size: 0.002)
            play(.whoosh, at: board.convert(position: tip, from: nil))
        }
    }
}
