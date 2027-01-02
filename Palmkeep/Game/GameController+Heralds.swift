import Foundation
import RealityKit
import simd

extension Tuning {
    /// Your finger stirs a hologram from this near, and for how long its picture shakes.
    static let heraldReach: Float = 0.008
    static let heraldShake: Float = 0.45
}

/// One of those you're up against, made of light.
@MainActor
final class Herald {
    let root: Entity
    private let place: SIMD3<Float>
    private let half: Float
    private let tall: ClosedRange<Float>
    private let puppet: Puppet?
    private let flies: Bool
    private(set) var age: Float
    private var nextTaunt: Float
    /// What's left of a shake, and of going out.
    private var shake: Float = 0
    private var fade: Float?
    private var touched = false
    var isGone: Bool { fade.map { $0 <= 0 } ?? false }
    var isShaking: Bool { shake > 0 }

    /// Its middle (board space).
    var middle: SIMD3<Float> { place + SIMD3<Float>(0, (tall.lowerBound + tall.upperBound) / 2, 0) }

    init(_ card: CardKind, boss: Boss?, at place: SIMD3<Float>, after wait: Float) {
        let made = Models.unit(card, team: .enemy, art: boss?.artName)
        let scale = card.stats.scale * (boss?.size ?? 1), build = Combatant.builds[boss?.artName ?? card.artName(for: .enemy)]
        (root, puppet, flies, self.place) = (made.root, made.puppet, card.stats.flying, place)
        let up = flies ? (puppet == nil ? 0.05 * scale : Tuning.hover) : 0
        half = max((build?.half ?? 0) * scale, card.stats.radius)
        tall = up...(up + (build?.tall ?? 0.07) * scale)
        age = -wait
        nextTaunt = .random(in: 3.5...6.5)
        made.visual.scale = SIMD3<Float>(repeating: scale)
        made.visual.position.y = up
        Hologram.make(root, Palette.red)
        root.addChild(Models.pool(Palette.red, radius: half * 1.9, strength: 0.5))
        root.name = "herald"
        root.position = place
        root.isEnabled = false
    }

    func goOut() { if fade == nil { fade = 0.22 } }
    func taunt() { puppet?.once(.taunt) }

    /// `fingers`: where your hands are.
    func tick(_ dt: Float, eye: SIMD3<Float>, fingers: [Fingertip]) -> (arrives: Bool, stirred: Bool) {
        let arrives = age <= 0 && age + dt > 0
        age += dt
        guard age > 0 else { return (false, false) }
        root.isEnabled = true
        if arrives { puppet?.once(.taunt, blend: 0) }
        puppet?.tick(dt: dt)
        nextTaunt -= dt
        if nextTaunt <= 0 {
            nextTaunt = .random(in: 4...7)
            puppet?.once(.taunt)
        }
        if puppet?.busy ?? 0 <= 0 { puppet?.loop(flies ? .fly : .idle) }
        // Through it, but not if your hand was there all along.
        let near = fingers.contains { finger in
            let p = finger.nearest(to: middle)
            return simd_distance(p.xz, place.xz) < half + Tuning.heraldReach && p.y > tall.lowerBound - Tuning.heraldReach && p.y < tall.upperBound + Tuning.heraldReach
        }
        let stirred = near && !touched && age > 0.4 && fade == nil
        touched = near
        if stirred {
            shake = Tuning.heraldShake
            puppet?.once(.hit)
            nextTaunt = Tuning.heraldShake + 0.3
        }
        // It looks at you, wherever you are.
        let way = eye - place
        root.orientation = yawRotation(atan2(way.x, way.z))
        // It comes on like a screen: a line, then the whole picture; and goes out like one.
        var size = SIMD3<Float>(min(age / 0.12, 1), easeOutBack(min(max((age - 0.06) / 0.3, 0.02), 1)), min(age / 0.12, 1))
        root.position = place
        if shake > 0 {
            shake -= dt
            let k = max(shake, 0) / Tuning.heraldShake
            root.position.x += 0.004 * k * sin(age * 90)
            size *= SIMD3<Float>(1 + 0.16 * k * sin(age * 61), 1 - 0.1 * k * abs(sin(age * 47)), 1)
        }
        if let left = fade {
            fade = left - dt
            let k = max(left - dt, 0) / 0.22
            size *= SIMD3<Float>(1 + 0.3 * (1 - k), max(k * k, 0.01), 1)
        }
        root.scale = size
        return (arrives, stirred)
    }
}

/// While you read the brief, who you're up against stands on their half and has a go at you: the boss, or three of the mission's
/// robots, all in red light. Put a finger in one and its picture shakes.
extension GameController {
    /// They're the first faces on the brief, too.
    private var toFace: [(card: CardKind, boss: Boss?)] {
        if lab { return [] }
        if inRush { return Siege.warlords.map { (.titan, $0) } }
        if let boss = bossesToCome.first { return [(.titan, boss)] }
        return level.enemyDeck.filter { $0.role == .unit }.prefix(3).map { ($0, nil) }
    }

    func sendHeralds() {
        clearHeralds()
        // (At Scrap Ball they're standing there themselves.)
        guard let board, ball == nil else { return }
        let faces = toFace
        for (i, face) in faces.enumerated() {
            // The first in the middle, a step nearer to you; the others on either side of it. Warlords need more room, and the last one's the biggest.
            let x: Float = inRush ? [-0.12, 0.12, 0][i] : [0, -0.08, 0.08][i]
            let z: Float = inRush ? (i == 2 ? -0.2 : -0.15) : i == 0 ? -0.13 : -0.155
            let herald = Herald(face.card, boss: face.boss, at: SIMD3<Float>(x, 0, z), after: 0.5 + 0.14 * Float(i))
            board.addChild(herald.root)
            heralds.append(herald)
        }
    }

    func clearHeralds() {
        heralds.forEach { $0.root.removeFromParent() }
        heralds = []
    }

    /// The fight's on: they go out, one after the other.
    func dismissHeralds() {
        for herald in heralds {
            herald.goOut()
            if herald.root.isEnabled { effects.sparks(at: herald.middle, color: Palette.red, count: 9, speed: 0.2, size: 0.0015) }
        }
    }

    func tickHeralds(dt: Float) {
        guard !heralds.isEmpty else { return }
        let fingers = (0..<2).compactMap(handPose).flatMap { $0.touchPoints.map(fingertip) }
        for (i, herald) in heralds.enumerated() {
            let now = herald.tick(dt, eye: effects.eye, fingers: fingers)
            if now.arrives && i == 0 { play(level.boss?.who.voice ?? .foeReady, at: herald.middle) }
            if now.stirred {
                play(.glitch, at: herald.middle)
                effects.sparks(at: herald.middle, color: Palette.red, count: 6, speed: 0.16, size: 0.0014)
            }
        }
        heralds.removeAll { herald in
            guard herald.isGone else { return false }
            herald.root.removeFromParent()
            return true
        }
    }
}
