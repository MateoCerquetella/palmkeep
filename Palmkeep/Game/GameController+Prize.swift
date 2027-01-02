import Foundation
import RealityKit
import simd

extension Tuning {
    /// A new card: how long after the core's last blast it comes, how much longer the results wait for it, and how long it takes to come
    /// up and to fly to its place on the panel.
    static let prizeWait: Float = 0.3
    static let prizeStay: Float = 2.4
    static let prizeRise: Float = 0.95
    static let prizeLeave: Float = 0.45
    /// How tall it is (board metres): as tall as it is on the panel.
    static let prizeHeight: Float = 0.153
}

/// The card a win has brought you, before the results say so.
@MainActor
final class Prize {
    let root: Entity
    let face: Entity
    /// Where it comes from.
    let from: SIMD3<Float>
    /// Since it began to come up. (Nil: not yet.)
    var age: Float?
    /// Since it set off for the panel.
    var leaving: Float?

    init(from p: SIMD3<Float>) {
        from = p
        (root, face) = Models.card()
        root.name = "prize"
        root.components.remove(InputTargetComponent.self)
        root.components.remove(CollisionComponent.self)
        root.components.remove(HoverEffectComponent.self)
        root.position = p
        root.isEnabled = false
        // Its back, which you see as it turns: a star in a gold frame.
        let size = Models.cardSize, gold = Models.metal(Palette.gold, roughness: 0.3, metallic: 0.9)
        let back = Entity()
        back.orientation = simd_quatf(angle: .pi, axis: SIMD3<Float>(0, 0, 1))
        back.position.y = -0.0032
        Models.add(back, Models.cutPlate(size.x - 0.006, size.y - 0.006, height: 0.0006, corner: 0.0065, bevel: 0.0002), gold, at: .zero)
        Models.add(back, Models.cutPlate(size.x - 0.0085, size.y - 0.0085, height: 0.0008, corner: 0.006, bevel: 0.0002), Models.metal(Palette.deck, roughness: 0.4, metallic: 0.6), at: .zero)
        let star = GameController.trophyStar(lit: true)
        star.orientation = simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0))
        star.scale = SIMD3<Float>(0.6, 0.6, 0.35)
        star.position.y = 0.0015
        back.addChild(star)
        root.addChild(back)
    }
}

/// It comes up out of what's left of their core in a shaft of gold light, turning, and hangs there for a moment. Then the results come, and
/// it goes to its place on them.
extension GameController {
    static let prizeSpot = SIMD3<Float>(0, 0.13, -0.13)

    /// As soon as the fight's decided: its picture takes a moment to be there.
    func bringPrize(_ card: CardKind, after wait: Float) {
        clearPrize()
        guard let board else { return }
        // Their core may still stand, if it was the clock that ended it: then off its roof.
        let core = combatants.first { $0.team == .enemy && $0.role == .core }
        let prize = Prize(from: Layout.coreSpot(.enemy) + SIMD3<Float>(0, core?.isAlive == true ? 0.11 : 0.02, 0))
        board.addChild(prize.root)
        self.prize = prize
        prizeCard = card
        effects.later(wait) { [weak self, weak prize] in
            guard let self, let prize, self.prize === prize, phase == .battle else { return }
            prize.age = 0
            effects.dawn(at: prize.from)
            play(.upgrade, at: prize.from)
            headline("NEW CARD", tone: .gold, detail: card.title(), life: Tuning.prizeStay)
        }
    }

    func clearPrize() {
        prize?.root.removeFromParent()
        prize = nil
        if prizeCard != nil { prizeCard = nil }
        mounted["face-prize"] = nil
    }

    func tickPrize(dt: Float) {
        guard let prize, var age = prize.age else { return }
        let landed = age < Tuning.prizeRise && age + dt >= Tuning.prizeRise
        age += dt
        prize.age = age
        prize.root.isEnabled = true
        // Fast out of the wreck, slower as it gets there, in an arc.
        let k = 1 - pow(1 - min(age / Tuning.prizeRise, 1), 3)
        var at = lerp(prize.from, Self.prizeSpot, k) + SIMD3<Float>(0, 0.06 * sin(.pi * k) + 0.003 * sin(age * 2.4), 0)
        var size = Tuning.prizeHeight / Models.cardSize.y * (0.15 + 0.85 * k)
        // Two turns, slower and slower, till it faces you; then it sways.
        let turn = 4 * Float.pi * pow(1 - k, 1.5) + 0.16 * sin(age * 1.9) * k
        var pose = cardFacing(from: at, eye: effects.eye) * simd_quatf(angle: turn, axis: SIMD3<Float>(0, 0, 1))
        if landed {
            effects.reveal(at: at)
            play(.star, at: at)
        }
        if phase == .results, prize.leaving == nil { prize.leaving = 0 }
        if let left = prize.leaving {
            prize.leaving = left + dt
            let t = min((left + dt) / Tuning.prizeLeave, 1), ease = t * t * (3 - 2 * t)
            // Where the panel shows it, left of what else you've won. (It stands up, like the panel.)
            let goal = mounted["panel"].map { $0.position + $0.orientation.act(SIMD3<Float>(-0.17, -0.01, 0.02)) } ?? at
            at = lerp(at, goal, ease)
            pose = simd_slerp(pose, panelTurn * simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(1, 0, 0)), ease)
            size *= 1 - 0.25 * ease
            if t >= 1 {
                effects.sparks(at: at, color: Palette.gold, count: 12, speed: 0.2, size: 0.0018)
                clearPrize()
                return
            }
        }
        prize.root.position = at
        prize.root.orientation = pose
        prize.root.scale = SIMD3<Float>(repeating: size)
    }
}
