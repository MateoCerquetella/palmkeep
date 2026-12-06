import Foundation
import RealityKit
import simd

/// The longbow, drawn with both hands: pinch your hands together to nock an arrow, pull one hand
/// back (the bow appears in the other), aim along the glowing arc, and open the drawing hand to
/// loose. A longer draw shoots harder and flatter. Arrows pierce the raiders they kill and can
/// bring kite raiders down out of the sky.
@MainActor
final class Longbow {
    final class Shot {
        let entity: Entity
        var position: SIMD3<Float>
        var velocity: SIMD3<Float>
        let origin: SIMD3<Float>
        var damage: Float
        var hit: Set<Entity.ID> = []
        var kills = 0
        var age: Float = 0
        /// Set once it sticks in the board: time left before it fades.
        var stuck: Float?

        init(entity: Entity, position: SIMD3<Float>, velocity: SIMD3<Float>, damage: Float) {
            self.entity = entity
            self.position = position
            self.velocity = velocity
            self.origin = position
            self.damage = damage
        }
    }

    /// Both hands pinched close together: an arrow is on the string.
    var nocked = false
    /// The hands have parted: we know which hand holds the bow and which draws.
    var drawn = false
    var front = 0
    var rear = 1
    var nockPoints: [SIMD3<Float>] = [.zero, .zero]
    /// Board-local aim of the current draw: where the arrow leaves, its direction and power (0...1).
    var aim: (from: SIMD3<Float>, direction: SIMD3<Float>, power: Float, draw: Float)?
    var cooldown: Float = 0
    var shots: [Shot] = []
    var hinted = false

    // Visuals, made on first use and parented to the board.
    var bow: Entity?
    var nockedArrow: Entity?
    var string: [Entity] = []
    var dots: [Entity] = []
    var landing: Entity?

    func hideAim() {
        bow?.isEnabled = false
        nockedArrow?.isEnabled = false
        string.forEach { $0.isEnabled = false }
        dots.forEach { $0.isEnabled = false }
        landing?.isEnabled = false
    }
}

extension Tuning {
    /// Pinch points closer than this nock an arrow.
    static let bowNock: Float = 0.06
    /// Hands at least this far apart loose an arrow on release; closer just lowers the bow.
    static let bowMinDraw: Float = 0.07
    static let bowFullDraw: Float = 0.3
    static let bowSpeed: (min: Float, max: Float) = (1.1, 3.4)
    /// Storybook gravity: a gentle arc you can read at table scale.
    static let bowGravity: Float = 3
    static let bowDamage: (min: Float, max: Float) = (26, 70)
    static let bowCooldown: Float = 0.45
    /// Damage carried on through a raider the arrow kills.
    static let bowPierce: Float = 0.6
    /// Bow model size on the hand (the USDZ is a 22 cm bow).
    static let bowScale: Float = 0.75
    static let bowArrowScale: Float = 2.2
}

extension GameController {
    func updateBow(dt: Float) {
        longbow.cooldown -= dt
        tickShots(dt: dt)
        guard let board else { return }
        let poses: [HandPose?] = [tracking.leftHand, tracking.rightHand]
        let free = combatEnabled && hands[0].grabbed == nil && hands[1].grabbed == nil
        guard free, let left = poses[0], let right = poses[1], hands[0].isPinching, hands[1].isPinching else {
            if longbow.nocked {
                if free, longbow.drawn, let aim = longbow.aim, aim.draw >= Tuning.bowMinDraw {
                    loose(from: aim.from, direction: aim.direction, power: aim.power)
                }
                endDraw()
            }
            return
        }
        let p = [board.convert(position: left.pinchPoint, from: nil), board.convert(position: right.pinchPoint, from: nil)]

        if !longbow.nocked {
            guard longbow.cooldown <= 0, simd_distance(p[0], p[1]) < Tuning.bowNock,
                  p[0].y > 0.02, p[1].y > 0.02 else { return }
            longbow.nocked = true
            longbow.drawn = false
            dropJavelins()
            longbow.nockPoints = p
            play(.grab, at: p[0])
            return
        }
        if !longbow.drawn {
            guard simd_distance(p[0], p[1]) > 0.035 else { return }
            // The hand that moved away from the nock point is drawing the string.
            let moved = [simd_distance(p[0], longbow.nockPoints[0]), simd_distance(p[1], longbow.nockPoints[1])]
            longbow.rear = moved[0] > moved[1] ? 0 : 1
            longbow.front = 1 - longbow.rear
            longbow.drawn = true
        }

        let from = p[longbow.front]
        let back = p[longbow.rear]
        let draw = simd_distance(from, back)
        guard draw > 1e-4 else { return }
        let direction = (from - back) / draw
        let power = min(max((draw - Tuning.bowMinDraw) / (Tuning.bowFullDraw - Tuning.bowMinDraw), 0), 1)
        longbow.aim = (from, direction, power, draw)
        showDraw(from: from, back: back, direction: direction, power: power, ready: draw >= Tuning.bowMinDraw)
    }

    func endDraw() {
        longbow.nocked = false
        longbow.drawn = false
        longbow.aim = nil
        longbow.hideAim()
    }

    static func bowVelocity(direction: SIMD3<Float>, power: Float) -> SIMD3<Float> {
        direction * (Tuning.bowSpeed.min + (Tuning.bowSpeed.max - Tuning.bowSpeed.min) * power)
    }

    // MARK: - Shooting

    private func loose(from: SIMD3<Float>, direction: SIMD3<Float>, power: Float) {
        guard let board else { return }
        let arrow = Models.arrow()
        arrow.scale = SIMD3<Float>(repeating: Tuning.bowArrowScale)
        board.addChild(arrow)
        let damage = Tuning.bowDamage.min + (Tuning.bowDamage.max - Tuning.bowDamage.min) * power
        let shot = Longbow.Shot(entity: arrow, position: from,
                                velocity: GameController.bowVelocity(direction: direction, power: power), damage: damage)
        orient(shot)
        longbow.shots.append(shot)
        longbow.cooldown = Tuning.bowCooldown
        play(.whoosh, at: from)
    }

    /// Flies any projectile entity (a thrown javelin) with the arrow physics and hit rules.
    func launchShot(_ entity: Entity, from: SIMD3<Float>, velocity: SIMD3<Float>, damage: Float) {
        let shot = Longbow.Shot(entity: entity, position: from, velocity: velocity, damage: damage)
        orient(shot)
        longbow.shots.append(shot)
    }

    private func orient(_ shot: Longbow.Shot) {
        let v = shot.velocity
        guard simd_length(v) > 1e-4, let board else { return }
        let up: SIMD3<Float> = abs(simd_normalize(v).y) > 0.95 ? SIMD3<Float>(0, 0, -1) : SIMD3<Float>(0, 1, 0)
        shot.entity.look(at: shot.position + v, from: shot.position, upVector: up, relativeTo: board, forward: .negativeZ)
    }

    private func tickShots(dt: Float) {
        var i = longbow.shots.count - 1
        while i >= 0 {
            let shot = longbow.shots[i]
            shot.age += dt
            if let left = shot.stuck {
                shot.stuck = left - dt
                if left - dt <= 0 || shot.age > 6 {
                    shot.entity.removeFromParent()
                    longbow.shots.remove(at: i)
                }
                i -= 1
                continue
            }
            let previous = shot.position
            shot.velocity.y -= Tuning.bowGravity * dt
            shot.position += shot.velocity * dt
            shot.entity.position = shot.position
            orient(shot)
            let stopped = strike(shot, from: previous, to: shot.position)
            if stopped {
                shot.entity.removeFromParent()
                longbow.shots.remove(at: i)
            } else if shot.position.y <= 0 && Arena.inBounds(shot.position) {
                // Thunk: it sticks in the board, slanted, and fades.
                shot.position.y = 0.004
                shot.entity.position = shot.position
                shot.stuck = 1.2
                effects.puff(at: shot.position, color: Models.dirt, count: 3, size: 0.002)
                play(.dig, at: shot.position)
            } else if shot.age > 4 || shot.position.y < -0.6 || !Arena.inBounds(shot.position, margin: 0.8) {
                shot.entity.removeFromParent()
                longbow.shots.remove(at: i)
            }
            i -= 1
        }
    }

    /// Hits every raider the arrow passes through this frame. Returns true when it stopped in one.
    private func strike(_ shot: Longbow.Shot, from a: SIMD3<Float>, to b: SIMD3<Float>) -> Bool {
        let candidates = enemies.values
            .filter { $0.isAlive && !shot.hit.contains($0.entity.id) }
            .filter { $0.state != .grabbed && $0.state != .burrowing }
            .sorted { simd_distance($0.entity.position, a) < simd_distance($1.entity.position, a) }
        for enemy in candidates {
            let base = enemy.entity.position
            let center = base + SIMD3<Float>(0, 0.022 * enemy.kind.scale, 0)
            guard pierces(a, b, feet: base, height: 0.046 * enemy.kind.scale,
                          radius: 0.006 + 0.008 * enemy.kind.scale) else { continue }
            shot.hit.insert(enemy.entity.id)
            let flying = enemy.state == .flying || enemy.state == .hovering
            let range = simd_distance(shot.origin, center)
            if enemy.hp <= shot.damage && !enemy.kind.isBoss {
                shot.kills += 1
                let (label, bonus): (String, Int)
                if flying {
                    (label, bonus) = ("SKY SHOT", 4)
                    earn(.skyShot)
                } else if shot.kills >= 2 {
                    (label, bonus) = ("SKEWERED", 3)
                } else if range > 0.35 {
                    (label, bonus) = ("LONG SHOT", 5)
                } else {
                    (label, bonus) = ("SHOT", 0)
                }
                kill(enemy, reason: label, bonus: bonus)
                effects.puff(at: center, color: Models.gold, count: 4, size: 0.0022)
                shot.damage *= Tuning.bowPierce
            } else {
                damage(enemy, shot.damage, reason: "SHOT")
                effects.puff(at: center, color: Models.gold, count: 3, size: 0.002)
                play(.stab, at: center)
                return true
            }
        }
        return false
    }

    /// Does the segment a-b pass through a standing body: an upright cylinder from `feet`?
    private func pierces(_ a: SIMD3<Float>, _ b: SIMD3<Float>, feet: SIMD3<Float>, height: Float, radius: Float) -> Bool {
        // Closest approach to the body's vertical axis, measured across the board.
        let ab = (b - a).flat
        let length2 = simd_length_squared(ab)
        let t = length2 > 1e-10 ? min(max(simd_dot((feet - a).flat, ab) / length2, 0), 1) : 0
        let q = a + (b - a) * t
        return simd_length((q - feet).flat) < radius && q.y > feet.y - 0.003 && q.y < feet.y + height
    }

    // MARK: - Aim visuals

    private func showDraw(from: SIMD3<Float>, back: SIMD3<Float>, direction: SIMD3<Float>, power: Float, ready: Bool) {
        guard let board else { return }
        makeBowVisuals(on: board)
        guard let bow = longbow.bow, let arrow = longbow.nockedArrow, let landing = longbow.landing else { return }
        let up: SIMD3<Float> = abs(direction.y) > 0.95 ? SIMD3<Float>(0, 0, -1) : SIMD3<Float>(0, 1, 0)

        bow.isEnabled = true
        bow.look(at: from + direction, from: from, upVector: up, relativeTo: board, forward: .negativeZ)

        // The string runs from the bow's tips to the drawing hand.
        let tips = [SIMD3<Float>(0, 0.108, 0.034), SIMD3<Float>(0, -0.108, 0.034)]
            .map { bow.convert(position: $0, to: board) }
        for (k, tip) in tips.enumerated() {
            stretch(longbow.string[k], from: tip, to: back)
        }

        arrow.isEnabled = true
        let length = 0.028 * Tuning.bowArrowScale
        let center = back + direction * (length / 2)
        arrow.look(at: center + direction, from: center, upVector: up, relativeTo: board, forward: .negativeZ)

        // The arc the arrow will fly, until it meets the board or leaves the table.
        var p = from
        var v = GameController.bowVelocity(direction: direction, power: power)
        var shown = 0
        var landed: SIMD3<Float>?
        for step in 0..<90 where shown < longbow.dots.count {
            v.y -= Tuning.bowGravity * 0.01
            p += v * 0.01
            if p.y <= 0 {
                if Arena.inBounds(p) { landed = SIMD3<Float>(p.x, 0.0015, p.z) }
                break
            }
            if !Arena.inBounds(p, margin: 0.15) { break }
            if step % 3 == 2 {
                longbow.dots[shown].isEnabled = ready
                longbow.dots[shown].position = p
                shown += 1
            }
        }
        for k in shown..<longbow.dots.count { longbow.dots[k].isEnabled = false }
        if let landed, ready {
            landing.isEnabled = true
            landing.position = landed
            let r = 0.012 + 0.004 * sin(Float(clock) * 10)
            landing.scale = SIMD3<Float>(r, 1, r)
        } else {
            landing.isEnabled = false
        }
    }

    /// A unit cylinder along Y, placed and scaled to span two points.
    private func stretch(_ segment: Entity, from a: SIMD3<Float>, to b: SIMD3<Float>) {
        let d = b - a
        let length = simd_length(d)
        guard length > 1e-5 else {
            segment.isEnabled = false
            return
        }
        segment.isEnabled = true
        segment.position = (a + b) / 2
        let axis = simd_cross(SIMD3<Float>(0, 1, 0), d / length)
        let s = simd_length(axis)
        let angle = atan2(s, simd_dot(SIMD3<Float>(0, 1, 0), d / length))
        segment.orientation = s > 1e-6 ? simd_quatf(angle: angle, axis: axis / s)
                                       : simd_quatf(angle: d.y < 0 ? .pi : 0, axis: SIMD3<Float>(1, 0, 0))
        segment.scale = SIMD3<Float>(1, length, 1)
    }

    private func makeBowVisuals(on board: Entity) {
        guard longbow.bow == nil || longbow.bow?.parent !== board else { return }
        longbow.hideAim()
        [longbow.bow, longbow.nockedArrow, longbow.landing].forEach { $0?.removeFromParent() }
        (longbow.string + longbow.dots).forEach { $0.removeFromParent() }

        let bow = Models.longbow()
        bow.scale = SIMD3<Float>(repeating: Tuning.bowScale)
        board.addChild(bow)
        longbow.bow = bow
        let arrow = Models.arrow()
        arrow.scale = SIMD3<Float>(repeating: Tuning.bowArrowScale)
        board.addChild(arrow)
        longbow.nockedArrow = arrow
        longbow.string = (0..<2).map { _ in
            let s = ModelEntity(mesh: Models.cylinder(1, 0.0006), materials: [Models.glow(Models.wardBlue, opacity: 0.95)])
            board.addChild(s)
            return s
        }
        longbow.dots = (0..<14).map { _ in
            let d = ModelEntity(mesh: Models.sphere(0.0016), materials: [Models.glow(Models.wardBlue, opacity: 0.85)])
            board.addChild(d)
            return d
        }
        let landing = Models.marker(color: Models.wardBlue, opacity: 0.5)
        board.addChild(landing)
        longbow.landing = landing
        longbow.hideAim()
    }

    #if DEBUG
    /// Demo screenshots (no hands in the simulator): hold a full draw at `from` aimed at `target`,
    /// or loose it.
    func demoDraw(from: SIMD3<Float>, at target: SIMD3<Float>, loose shoot: Bool) {
        let direction = simd_normalize(target - from)
        let back = from - direction * Tuning.bowFullDraw * 0.8
        if shoot {
            loose(from: from, direction: direction, power: 1)
            longbow.hideAim()
        } else {
            showDraw(from: from, back: back, direction: direction, power: 0.85, ready: true)
        }
    }
    #endif

    func clearBow() {
        endDraw()
        longbow.shots.forEach { $0.entity.removeFromParent() }
        longbow.shots.removeAll()
    }
}
