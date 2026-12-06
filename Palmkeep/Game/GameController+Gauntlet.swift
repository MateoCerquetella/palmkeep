import Foundation
import RealityKit
import UIKit
import simd

/// The gauntlet: a ring on the back of your left hand that shows your powers charging and
/// switches the weapon your pinch conjures. Plus the two-handed capture that turns a raider to
/// your side, and thumbs up / thumbs down on the end screen.
@MainActor
final class Gauntlet {
    enum Weapon: String, CaseIterable {
        /// Pinch grabs raiders (the default).
        case hands
        /// Pinch in the air conjures a javelin; throw it. Pinching a raider still grabs it.
        case javelin

        var title: String {
            switch self {
            case .hands: return "Bare hands"
            case .javelin: return "Javelins"
            }
        }
    }

    /// A raider you turned: it fights for you for a while, then crumbles.
    final class Turned {
        let entity: Entity
        let visual: Entity
        let puppet: Puppet?
        let kind: EnemyKind
        var life: Float
        var attackTimer: Float = 0

        init(entity: Entity, visual: Entity, puppet: Puppet?, kind: EnemyKind, life: Float) {
            self.entity = entity
            self.visual = visual
            self.puppet = puppet
            self.kind = kind
            self.life = life
        }
    }

    var weapon: Weapon = .hands
    var ring: Entity?
    var ringDots: [ModelEntity] = []
    var ringGem: ModelEntity?
    var ringJavelin: Entity?
    /// Where the ring sits in the world this frame, nil when the left hand isn't tracked.
    var ringWorld: SIMD3<Float>?
    var touching = false
    var switchCooldown: Float = 0

    /// Javelins in hand, one slot per hand.
    var javelins: [Entity?] = [nil, nil]

    /// Capture in progress: the raider between your palms and how long you've held it.
    var captureTarget: Entity.ID?
    var captureHold: Float = 0
    var captureCooldown: Float = 0
    var captureRing: Entity?
    var turned: [Turned] = []

    /// End screen: thumbs up (+1) or down (-1) held for this long.
    var thumbs: Int = 0
    var thumbsHold: Float = 0
}

extension Tuning {
    static let ringTouch: Float = 0.024
    static let javelinMinSpeed: Float = 0.6
    static let javelinDamage: (base: Float, perSpeed: Float, max: Float) = (24, 14, 64)
    static let javelinScale: Float = 3.2
    static let captureReach: Float = 0.09
    static let captureHoldTime: Float = 0.9
    static let captureCooldown: Float = 6
    static let maxTurned = 3
    static let turnedLife: Float = 25
    static let turnedDamage: Float = 12
    static let turnedInterval: Float = 0.9
    static let turnedSpeed: Float = 0.034
    static let thumbsHoldTime: Float = 0.7
}

extension GameController {
    static let allyBlue = UIColor(red: 0.35, green: 0.75, blue: 1, alpha: 1)

    func updateGauntlet(dt: Float) {
        gauntlet.switchCooldown -= dt
        gauntlet.captureCooldown -= dt
        guard let board else { return }
        updateRing(board: board)
        updateJavelins(board: board)
        updateCapture(dt: dt, board: board)
        updateTurned(dt: dt)
        updateThumbs(dt: dt)
    }

    // MARK: - The ring

    /// Back of the hand: the side the knuckles' cross product points to (it flips between hands).
    static func backOfHand(_ pose: HandPose, left: Bool) -> (center: SIMD3<Float>, normal: SIMD3<Float>) {
        let n = simd_cross(pose.indexKnuckle - pose.wrist, pose.littleKnuckle - pose.wrist)
        let length = simd_length(n)
        let normal = length > 1e-6 ? n / length * (left ? 1 : -1) : SIMD3<Float>(0, 1, 0)
        let center = (pose.wrist + pose.indexKnuckle + pose.littleKnuckle) / 3
        return (center + normal * 0.018, normal)
    }

    private func updateRing(board: Entity) {
        makeRing(on: board)
        guard let ring = gauntlet.ring else { return }
        guard let left = tracking.leftHand, phase != .placing else {
            ring.isEnabled = false
            gauntlet.ringWorld = nil
            return
        }
        let back = GameController.backOfHand(left, left: true)
        gauntlet.ringWorld = back.center
        ring.isEnabled = true
        ring.position = board.convert(position: back.center, from: nil)
        let up = board.convert(direction: back.normal, from: nil)
        ring.orientation = rotation(from: SIMD3<Float>(0, 1, 0), to: up)

        // Six dots for the Stone Fist (left half), six for the Ward (right half).
        let fist = Int((1 - min(max(slamCooldown / Tuning.slamCooldown, 0), 1)) * 6 + 0.001)
        let ward = Int((1 - min(max(wardCooldown / Tuning.wardCooldown, 0), 1)) * 6 + 0.001)
        for (k, dot) in gauntlet.ringDots.enumerated() {
            dot.isEnabled = k < 6 ? k < fist : (k - 6) < ward
        }
        gauntlet.ringJavelin?.isEnabled = gauntlet.weapon == .javelin

        // Touch the ring with your other index finger to switch weapons.
        if let right = tracking.rightHand {
            let touching = simd_distance(right.indexTip, back.center) < Tuning.ringTouch
            if touching && !gauntlet.touching && gauntlet.switchCooldown <= 0 {
                cycleWeapon()
            }
            gauntlet.touching = touching
        } else {
            gauntlet.touching = false
        }
    }

    func cycleWeapon() {
        let all = Gauntlet.Weapon.allCases
        let next = all[(all.firstIndex(of: gauntlet.weapon)! + 1) % all.count]
        gauntlet.weapon = next
        gauntlet.switchCooldown = 0.5
        dropJavelins()
        if let ring = gauntlet.ring {
            effects.puff(at: ring.position, color: next == .javelin ? GameController.allyBlue : Models.gold,
                         count: 6, size: 0.002)
        }
        play(.grab)
        say(next == .javelin ? "Javelins: pinch the air to conjure one, then throw it." : "Bare hands: pinch and fling.",
            for: 2.5)
    }

    private func makeRing(on board: Entity) {
        guard gauntlet.ring?.parent !== board else { return }
        gauntlet.ring?.removeFromParent()
        let ring = Entity()
        ring.name = "gauntletRing"
        let band = ModelEntity(mesh: Models.cylinder(0.0012, 0.017), materials: [Models.matte(Models.darkStone, roughness: 0.4)])
        ring.addChild(band)
        let face = ModelEntity(mesh: Models.cylinder(0.0014, 0.0135), materials: [Models.matte(Models.stone, roughness: 0.5)])
        face.position.y = 0.0002
        ring.addChild(face)
        var dots: [ModelEntity] = []
        for k in 0..<12 {
            // Left arc (k < 6) is the Stone Fist, right arc the Ward.
            let a = Float.pi * (0.62 + 0.76 * Float(k % 6) / 5) * (k < 6 ? 1 : -1)
            let color = k < 6 ? Models.roof : GameController.allyBlue
            let dot = ModelEntity(mesh: Models.sphere(0.0019), materials: [Models.glow(color)])
            dot.position = SIMD3<Float>(sin(a) * 0.0152, 0.001, cos(a) * 0.0152)
            ring.addChild(dot)
            dots.append(dot)
        }
        let gem = ModelEntity(mesh: Models.sphere(0.0035), materials: [Models.glow(Models.gold)])
        gem.position.y = 0.0016
        ring.addChild(gem)
        let javelin = Models.arrow()
        javelin.scale = SIMD3<Float>(repeating: 0.85)
        javelin.orientation = simd_quatf(angle: .pi / 4, axis: SIMD3<Float>(0, 1, 0))
        javelin.position.y = 0.003
        ring.addChild(javelin)
        board.addChild(ring)
        gauntlet.ring = ring
        gauntlet.ringDots = dots
        gauntlet.ringGem = gem
        gauntlet.ringJavelin = javelin
        ring.isEnabled = false
    }

    // MARK: - Javelins

    /// Called when a hand starts pinching and didn't grab a raider.
    func conjureJavelin(hand i: Int, at point: SIMD3<Float>) {
        guard gauntlet.weapon == .javelin, combatEnabled, gauntlet.javelins[i] == nil, let board else { return }
        let javelin = Models.arrow()
        javelin.scale = SIMD3<Float>(repeating: Tuning.javelinScale)
        board.addChild(javelin)
        gauntlet.javelins[i] = javelin
        javelin.position = board.convert(position: point, from: nil)
        effects.puff(at: javelin.position,
                     color: GameController.allyBlue, count: 4, size: 0.002)
    }

    /// Called when a hand stops pinching: a javelin in it flies if the hand was moving.
    func throwJavelin(hand i: Int) {
        guard let javelin = gauntlet.javelins[i], let board else { return }
        gauntlet.javelins[i] = nil
        let world = hands[i].pinch.velocity(over: 0.09) * 1.3 * feel.throwPower
        let velocity = board.convert(direction: world, from: nil)
        let speed = simd_length(velocity)
        guard combatEnabled, speed > Tuning.javelinMinSpeed else {
            effects.puff(at: javelin.position, color: GameController.allyBlue, count: 4, size: 0.002)
            javelin.removeFromParent()
            return
        }
        let capped = speed > 5 ? velocity * (5 / speed) : velocity
        let damage = min(Tuning.javelinDamage.base + Tuning.javelinDamage.perSpeed * speed, Tuning.javelinDamage.max)
        launchShot(javelin, from: javelin.position, velocity: capped, damage: damage)
        play(.whoosh, at: javelin.position)
    }

    func dropJavelins() {
        for i in gauntlet.javelins.indices {
            gauntlet.javelins[i]?.removeFromParent()
            gauntlet.javelins[i] = nil
        }
    }

    private func updateJavelins(board: Entity) {
        let poses: [HandPose?] = [tracking.leftHand, tracking.rightHand]
        for i in 0..<2 {
            guard let javelin = gauntlet.javelins[i] else { continue }
            guard let pose = poses[i] else {
                javelin.removeFromParent()
                gauntlet.javelins[i] = nil
                continue
            }
            // Held point-first, pointing away from the wrist.
            let at = board.convert(position: pose.pinchPoint, from: nil)
            var along = board.convert(direction: pose.pinchPoint - pose.wrist, from: nil)
            if simd_length(along) < 1e-4 { along = SIMD3<Float>(0, 0, -1) }
            along = simd_normalize(along)
            let up: SIMD3<Float> = abs(along.y) > 0.95 ? SIMD3<Float>(0, 0, -1) : SIMD3<Float>(0, 1, 0)
            javelin.look(at: at + along, from: at, upVector: up, relativeTo: board, forward: .negativeZ)
        }
    }

    // MARK: - Capture

    /// Palm center: between the wrist and the knuckles.
    static func palm(_ pose: HandPose) -> SIMD3<Float> {
        (pose.wrist + pose.indexKnuckle + pose.littleKnuckle) / 3
    }

    private func updateCapture(dt: Float, board: Entity) {
        makeCaptureRing(on: board)
        var target: Enemy?
        if combatEnabled, gauntlet.captureCooldown <= 0, gauntlet.turned.count < Tuning.maxTurned,
           !longbow.nocked, wardHold == 0,
           let l = tracking.leftHand, let r = tracking.rightHand,
           !hands[0].isPinching, !hands[1].isPinching, !hands[0].isFist, !hands[1].isFist,
           hands[0].grabbed == nil, hands[1].grabbed == nil, l.curl > 0.055, r.curl > 0.055 {
            let lp = GameController.palm(l)
            let rp = GameController.palm(r)
            var best = Float.greatestFiniteMagnitude
            for enemy in enemies.values where enemy.isAlive && canTurn(enemy) {
                let c = enemy.worldCenter
                let dl = simd_distance(lp, c)
                let dr = simd_distance(rp, c)
                guard dl < Tuning.captureReach * boardScale, dr < Tuning.captureReach * boardScale else { continue }
                // The palms cup it from opposite sides.
                guard simd_dot(simd_normalize(lp - c), simd_normalize(rp - c)) < -0.2 else { continue }
                if dl + dr < best {
                    best = dl + dr
                    target = enemy
                }
            }
        }

        // Let go of the previous one if the hands moved off it.
        if let id = gauntlet.captureTarget, id != target?.entity.id {
            enemies[id]?.spellbound = false
            gauntlet.captureHold = 0
        }
        gauntlet.captureTarget = target?.entity.id
        guard let enemy = target, let ring = gauntlet.captureRing else {
            gauntlet.captureRing?.isEnabled = false
            return
        }
        enemy.spellbound = true
        if gauntlet.captureHold == 0 { play(.grab, at: enemy.entity.position) }
        gauntlet.captureHold += dt
        let progress = min(gauntlet.captureHold / Tuning.captureHoldTime, 1)
        ring.isEnabled = true
        let p = enemy.entity.position
        ring.position = SIMD3<Float>(p.x, max(p.y, 0) + 0.0015, p.z)
        let r = 0.03 * (1 - 0.5 * progress)
        ring.scale = SIMD3<Float>(r, 1, r)
        if Float.random(in: 0...1) < dt * 20 {
            effects.puff(at: p + SIMD3<Float>(0, 0.02, 0), color: GameController.allyBlue, count: 1, size: 0.0018)
        }
        if progress >= 1 {
            turn(enemy)
            gauntlet.captureHold = 0
            gauntlet.captureTarget = nil
            ring.isEnabled = false
        }
    }

    func canTurn(_ enemy: Enemy) -> Bool {
        guard !enemy.kind.isBoss, enemy.kind != .brute else { return false }
        switch enemy.state {
        case .walking, .attackingKeep, .attackingWall, .idle: return true
        default: return false
        }
    }

    /// The raider switches sides: it leaves the horde (no reward, no chain) and fights for you.
    func turn(_ enemy: Enemy) {
        guard enemy.isAlive, let board else { return }
        removeEnemy(enemy)
        let entity = enemy.entity
        entity.components.remove(PhysicsBodyComponent.self)
        entity.components.remove(CollisionComponent.self)
        entity.components.remove(InputTargetComponent.self)
        enemy.healthFill?.parent?.removeFromParent()
        enemy.mound?.removeFromParent()
        enemy.visual.isEnabled = true
        enemy.visual.orientation = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
        enemy.visual.scale = SIMD3<Float>(repeating: enemy.kind.scale)
        var p = entity.position
        p.y = 0
        entity.position = p
        board.addChild(entity)
        let halo = Models.marker(color: GameController.allyBlue, opacity: 0.8)
        halo.isEnabled = true
        halo.position.y = 0.0012
        halo.scale = SIMD3<Float>(0.022, 1, 0.022) * enemy.kind.scale
        entity.addChild(halo)
        let ally = Gauntlet.Turned(entity: entity, visual: enemy.visual, puppet: enemy.puppet, kind: enemy.kind,
                                   life: Tuning.turnedLife)
        ally.puppet?.once(.cheer, speed: 1.6)
        gauntlet.turned.append(ally)
        gauntlet.captureCooldown = Tuning.captureCooldown
        effects.puff(at: p + SIMD3<Float>(0, 0.02, 0), color: GameController.allyBlue, count: 12, size: 0.003)
        effects.floatText("TURNED!", at: p + SIMD3<Float>(0, 0.06, 0), color: GameController.allyBlue, size: 0.016)
        play(.chain, at: p)
        earn(.turncoat)
    }

    private func updateTurned(dt: Float) {
        var i = gauntlet.turned.count - 1
        while i >= 0 {
            let ally = gauntlet.turned[i]
            ally.puppet?.tick(dt: dt)
            ally.life -= combatEnabled ? dt : dt * 4
            if ally.life <= 0 {
                // Its borrowed time is up: it crumbles.
                ally.puppet?.once(.die, speed: 1.5)
                effects.corpse(ally.visual, at: ally.visual.position(relativeTo: effects.root),
                               orientation: ally.visual.orientation(relativeTo: effects.root), scale: ally.visual.scale)
                effects.puff(at: ally.entity.position + SIMD3<Float>(0, 0.015, 0), color: GameController.allyBlue,
                             count: 6, size: 0.0025)
                ally.entity.removeFromParent()
                gauntlet.turned.remove(at: i)
                i -= 1
                continue
            }
            fight(ally, dt: dt)
            i -= 1
        }
    }

    private func fight(_ ally: Gauntlet.Turned, dt: Float) {
        let here = ally.entity.position
        let foe = enemies.values
            .filter { $0.isAlive && !$0.spellbound }
            .filter { $0.state == .walking || $0.state == .idle || $0.state.isAttacking }
            .min { simd_distance($0.entity.position, here) < simd_distance($1.entity.position, here) }
        guard let foe, simd_distance(foe.entity.position.flat, here.flat) < 0.3 else {
            ally.puppet?.loop(.idle)
            return
        }
        let offset = (foe.entity.position - here).flat
        let distance = simd_length(offset)
        ally.entity.orientation = facing(offset)
        let reach: Float = 0.012 + 0.008 * (ally.kind.scale + foe.kind.scale)
        if distance > reach {
            ally.entity.position = here + offset / distance * min(Tuning.turnedSpeed * dt, distance - reach)
            ally.puppet?.loop(.walk, speed: 1.1)
            ally.attackTimer = 0
            return
        }
        ally.puppet?.loop(.attack, speed: max(0.8, (ally.puppet?.length(of: .attack) ?? 1) / Tuning.turnedInterval))
        ally.attackTimer += dt
        if ally.attackTimer >= Tuning.turnedInterval {
            ally.attackTimer = 0
            damage(foe, Tuning.turnedDamage, reason: "BETRAYED")
            play(.stab, at: foe.entity.position)
        }
    }

    private func makeCaptureRing(on board: Entity) {
        guard gauntlet.captureRing?.parent !== board else { return }
        gauntlet.captureRing?.removeFromParent()
        let ring = Models.marker(color: GameController.allyBlue, opacity: 0.55)
        board.addChild(ring)
        gauntlet.captureRing = ring
    }

    func clearGauntlet() {
        dropJavelins()
        for ally in gauntlet.turned { ally.entity.removeFromParent() }
        gauntlet.turned.removeAll()
        if let id = gauntlet.captureTarget { enemies[id]?.spellbound = false }
        gauntlet.captureTarget = nil
        gauntlet.captureHold = 0
        gauntlet.captureRing?.isEnabled = false
        gauntlet.thumbsHold = 0
        gauntlet.thumbs = 0
    }

    // MARK: - Thumbs up / thumbs down

    /// +1 for a thumbs up, -1 for a thumbs down, 0 otherwise: fingers curled, thumb out and
    /// pointing up or down.
    static func thumbs(_ pose: HandPose) -> Int {
        guard pose.curl < 0.052, simd_distance(pose.thumbTip, pose.indexKnuckle) > 0.05 else { return 0 }
        let rise = pose.thumbTip.y - max(pose.indexKnuckle.y, pose.wrist.y)
        if rise > 0.035 { return 1 }
        let drop = min(pose.indexKnuckle.y, pose.wrist.y) - pose.thumbTip.y
        if drop > 0.035 { return -1 }
        return 0
    }

    private func updateThumbs(dt: Float) {
        guard phase == .victory || phase == .defeat else {
            gauntlet.thumbsHold = 0
            gauntlet.thumbs = 0
            return
        }
        let votes = [tracking.leftHand, tracking.rightHand].compactMap { $0 }.map(GameController.thumbs)
        let vote = votes.contains(1) ? 1 : (votes.contains(-1) ? -1 : 0)
        if vote == 0 || vote != gauntlet.thumbs {
            gauntlet.thumbs = vote
            gauntlet.thumbsHold = 0
            thumbsProgress = 0
            return
        }
        gauntlet.thumbsHold += dt
        thumbsProgress = Double(min(gauntlet.thumbsHold / Tuning.thumbsHoldTime, 1)) * Double(vote)
        guard gauntlet.thumbsHold >= Tuning.thumbsHoldTime else { return }
        gauntlet.thumbsHold = 0
        gauntlet.thumbs = 0
        thumbsProgress = 0
        if vote > 0 {
            restart()
        } else {
            resetToPlacement()
        }
    }
}

/// Shortest rotation taking unit vector `a` to unit vector `b`.
func rotation(from a: SIMD3<Float>, to b: SIMD3<Float>) -> simd_quatf {
    let axis = simd_cross(a, b)
    let s = simd_length(axis)
    let angle = atan2(s, simd_dot(a, b))
    if s > 1e-6 { return simd_quatf(angle: angle, axis: axis / s) }
    return simd_dot(a, b) > 0 ? simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
                              : simd_quatf(angle: .pi, axis: SIMD3<Float>(1, 0, 0))
}
