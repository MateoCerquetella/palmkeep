import Foundation
import RealityKit
import UIKit
import simd

/// Neon claws: make a fist in a wave and three glowing blades slide out of your knuckles. Swipe
/// them through raiders to slash; slashes in quick succession build a rampage.
@MainActor
final class Claws {
    /// Per hand: three blades (index, middle, ring knuckle) and how far they're out (0...1).
    var blades: [[ModelEntity]] = [[], []]
    var extend: [Float] = [0, 0]
    /// When each raider was last cut, so one swipe hits it once.
    var lastCut: [Entity.ID: Double] = [:]
    var rampage = 0
    var lastSlash: Double = -10
}

extension Tuning {
    /// Blade length out of the knuckles (m, real-world size: they're on your hands).
    static let clawLength: Float = 0.075
    static let clawRadius: Float = 0.0011
    static let clawDamage: Float = 26
    /// The fist must move at least this fast (m/s) for a blade to cut.
    static let clawSpeed: Float = 0.35
    /// How close to a blade a raider's centre must be (m, at board scale 1, plus its size).
    static let clawReach: Float = 0.01
    /// Slashes this close together (s) keep a rampage going.
    static let rampageWindow: Double = 1.2
}

extension GameController {
    func updateClaws(dt: Float) {
        let poses: [HandPose?] = [tracking.leftHand, tracking.rightHand]
        for i in 0..<2 {
            let pose = poses[i]
            let out = combatEnabled && pose != nil && hands[i].isFist && hands[i].grabbed == nil
            let target: Float = out ? 1 : 0
            let step = dt * (out ? 7 : 10)
            claws.extend[i] += max(-step, min(step, target - claws.extend[i]))
            if out, claws.extend[i] > 0, claws.extend[i] <= step { play(.stab) }
            let blades = clawBlades(hand: i)
            guard let pose, claws.extend[i] > 0.01 else {
                blades.forEach { $0.isEnabled = false }
                continue
            }
            var forward = pose.middleKnuckle - pose.wrist
            guard simd_length(forward) > 1e-4 else { continue }
            forward = simd_normalize(forward)
            let length = Tuning.clawLength * claws.extend[i]
            var segments: [(SIMD3<Float>, SIMD3<Float>)] = []
            for (k, knuckle) in [pose.indexKnuckle, pose.middleKnuckle, pose.ringKnuckle].enumerated() {
                let base = knuckle + forward * 0.004
                let tip = base + forward * length
                let blade = blades[k]
                blade.isEnabled = true
                blade.position = (base + tip) / 2
                blade.orientation = rotation(from: SIMD3<Float>(0, 1, 0), to: forward)
                blade.scale = SIMD3<Float>(1, max(length, 1e-4), 1)
                segments.append((base, tip))
            }
            if claws.extend[i] > 0.85 { slash(hand: i, segments: segments) }
        }
    }

    private func slash(hand i: Int, segments: [(SIMD3<Float>, SIMD3<Float>)]) {
        guard let board else { return }
        let velocity = hands[i].fist.velocity(over: 0.05)
        // A swipe across the table, not a fist coming down (that's a slam).
        guard simd_length(velocity.flat) > Tuning.clawSpeed, abs(velocity.y) < simd_length(velocity.flat) else { return }
        let reach = Tuning.clawReach * boardScale
        for enemy in Array(enemies.values) where enemy.isAlive && enemy.state != .grabbed && enemy.state != .burrowing {
            if let last = claws.lastCut[enemy.entity.id], clock - last < 0.35 { continue }
            let c = enemy.worldCenter
            let near = segments.contains { distance(c, toSegment: $0.0, $0.1) < reach + 0.006 * enemy.kind.scale * boardScale }
            guard near else { continue }
            claws.lastCut[enemy.entity.id] = clock
            claws.rampage = clock - claws.lastSlash < Tuning.rampageWindow ? claws.rampage + 1 : 1
            claws.lastSlash = clock
            let local = board.convert(position: c, from: nil)
            effects.puff(at: local, color: Models.wardBlue, count: 6, size: 0.0025)
            play(.stab, at: local)
            surface(enemy, launched: true)
            damage(enemy, Tuning.clawDamage, reason: "SLASHED")
            if claws.rampage >= 3 {
                effects.floatText("RAMPAGE x\(claws.rampage)", at: local + SIMD3<Float>(0, 0.07, 0),
                                  color: Models.wardBlue, size: 0.016)
            }
            guard enemy.isAlive, !enemy.kind.isBoss else { continue }
            // Knocked along the swipe.
            var flat = velocity.flat
            if simd_length(flat) < 1e-3 { flat = SIMD3<Float>(0, 0, -1) }
            flat = simd_normalize(flat)
            launch(enemy, worldVelocity: (flat * 0.7 + SIMD3<Float>(0, 0.5, 0)) * enemy.kind.throwStrength * boardScale)
        }
        claws.lastCut = claws.lastCut.filter { clock - $0.value < 1 }
    }

    private func clawBlades(hand i: Int) -> [ModelEntity] {
        if claws.blades[i].count == 3, claws.blades[i][0].parent === root { return claws.blades[i] }
        claws.blades[i].forEach { $0.removeFromParent() }
        let material = Models.glow(Models.wardBlue, opacity: 0.95)
        claws.blades[i] = (0..<3).map { _ in
            let blade = ModelEntity(mesh: Models.cylinder(1, Tuning.clawRadius), materials: [material])
            blade.name = "claw"
            blade.isEnabled = false
            root.addChild(blade)
            return blade
        }
        return claws.blades[i]
    }
}

/// Shortest distance from `p` to the segment a-b.
func distance(_ p: SIMD3<Float>, toSegment a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
    let ab = b - a
    let t = simd_length_squared(ab) > 1e-8 ? min(max(simd_dot(p - a, ab) / simd_length_squared(ab), 0), 1) : 0
    return simd_distance(p, a + ab * t)
}
