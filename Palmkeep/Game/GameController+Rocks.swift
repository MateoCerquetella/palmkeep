import Foundation
import RealityKit
import UIKit
import simd

/// Rocks: a hand weapon that starts in your own base. A bin beside your core holds three. Pinch
/// one up between thumb and index finger, line it up with a robot until the brackets close on it,
/// and flick it off your thumb: the same snap as the finger flick (see FingerSnap), charged the
/// same way by holding it. Let go gently and it slides back into the bin.
extension Tuning {
    /// Rocks in the bin, and the seconds until the next one comes up.
    static let rocks = 3
    static let rockRecharge: Float = 8
    static let rockRadius: Float = 0.0105
    /// What a middling throw does, a charged one's multiple of it, and a building's share.
    static let rockDamage: Float = 85
    static let rockCharged: Float = 1.5
    static let rockStructureShare: Float = 0.4
    /// Thumb and index this close take a rock, this far apart let go of it (m). Wider than the
    /// flick's: there's a rock between your fingers.
    static let rockGrab: Float = 0.025
    static let rockRelease: Float = 0.04
    /// How far from a rock your pinch can be and still take it (m, in your room).
    static let rockReach: Float = 0.045
    /// How far to the side of your rock, as you see it, something can be and still be locked on (radians).
    static let rockCone: Float = 0.35
    /// Board units a second, plus this much more per point of power.
    static let rockSpeed: Float = 0.75
    static let rockSpeedGain: Float = 0.35
    /// The longest it takes to get there, however far (a sniper or a breach across the room).
    static let rockLongestFlight: Float = 0.9
    /// A hand ARKit loses for longer than this drops its rock (a fast snap can blur it for a moment).
    static let rockLostHand: Float = 0.3
}

extension Layout {
    /// The rock bin, at your core's right hand.
    static let rockBin = SIMD3<Float>(0.094, 0, 0.318)
    /// Where rock `i` sits in it (board space).
    static func rockCradle(_ i: Int) -> SIMD3<Float> {
        rockBin + SIMD3<Float>(Float(i - 1) * 0.019, 0.0135, 0)
    }
}

/// What a rock is aimed at: one of theirs (by id), a supply crate to set off, or the hole they've
/// burnt in your wall.
enum RockMark: Equatable {
    case foe(Int)
    case crate
    case breach
}

/// One of your rocks. The same three come round again: up into the bin, between your fingers,
/// through the air, smashed on a robot, and back underground until the next is due.
@MainActor
final class Rock {
    enum Place: Equatable {
        /// Smashed, or off the table: waiting its turn to come up.
        case gone
        /// In its cradle, or sliding into it.
        case bin
        /// Between the thumb and index finger of this hand (0 left, 1 right).
        case hand(Int)
        case air
    }

    /// The light in its cracks: cool in the bin, warm while it charges, hot once it has.
    enum Heat: Int { case cool, warm, hot }

    let entity: Entity
    /// Where it sits in the bin, and turned how: clear of the bin and of its neighbours.
    let cradle: SIMD3<Float>
    let rest: simd_quatf
    /// The same stone in each heat's colour, one shown at a time.
    private let looks: [Entity]
    /// Brackets round whatever it's locked on to.
    let reticle: Entity
    /// Its cradle's light, on while it's there to take.
    let light: Entity?
    private(set) var place = Place.bin
    /// Seconds in that place, and where it was when it got there: it slides, it never jumps.
    var time: Float = 1
    private(set) var from: SIMD3<Float>
    /// Seconds since its hand was last seen.
    var unseen: Float = 0

    var mark: RockMark? { didSet { if mark != oldValue { lockTime = 0 } } }
    /// Seconds locked on to it.
    var lockTime: Float = 0
    var velocity = SIMD3<Float>.zero
    /// Seconds left until it reaches its mark.
    var flight: Float = 0
    var power: Float = 1
    var charged = false
    var bounces = 0

    var heat = Heat.cool {
        didSet {
            guard heat != oldValue else { return }
            for (i, look) in looks.enumerated() { look.isEnabled = i == heat.rawValue }
        }
    }

    init(entity: Entity, looks: [Entity], reticle: Entity, light: Entity?, cradle: SIMD3<Float>, rest: simd_quatf) {
        self.entity = entity
        self.looks = looks
        self.reticle = reticle
        self.light = light
        self.cradle = cradle
        self.rest = rest
        from = cradle
        for (i, look) in looks.enumerated() { look.isEnabled = i == 0 }
        reticle.isEnabled = false
        entity.position = cradle
        entity.orientation = rest
    }

    var position: SIMD3<Float> {
        get { entity.position }
        set { entity.position = newValue }
    }
    /// Sitting in the bin, there to be taken.
    var isReady: Bool { place == .bin && time > 0.25 }

    func move(to place: Place) {
        self.place = place
        time = 0
        from = position
        unseen = 0
        reticle.isEnabled = false
        entity.isEnabled = place != .gone
    }
}

extension GameController {
    /// The fight is live: rocks can be picked up and thrown.
    private var canThrow: Bool { phase == .battle && countdown == nil && endTimer == nil && !paused }

    func rock(inHand i: Int) -> Rock? { rocks.first { $0.place == .hand(i) } }

    // MARK: - The bin

    func buildRocks() {
        clearRocks()
        guard let board else { return }
        let bin = Models.rockBin()
        bin.position = Layout.rockBin
        // Look at it and pinch: a rock jumps to your fingers.
        Models.interactive(bin, size: SIMD3<Float>(0.068, 0.034, 0.05), center: SIMD3<Float>(0, 0.016, 0))
        board.addChild(bin)
        rockBin = bin
        rocks = (0..<Tuning.rocks).map { i in
            let made = Models.rock(i)
            let reticle = Models.rockReticle()
            board.addChild(made.root)
            board.addChild(reticle)
            return Rock(entity: made.root, looks: made.looks, reticle: reticle, light: bin.findEntity(named: "BinLight\(i)"),
                        cradle: Layout.rockCradle(i), rest: yawRotation(Float(i) * 1.9))
        }
        rockTimer = 0
    }

    func clearRocks() {
        rockBin?.removeFromParent()
        rockBin = nil
        for rock in rocks {
            rock.entity.removeFromParent()
            rock.reticle.removeFromParent()
        }
        rocks.removeAll()
    }

    /// Brings the next rock up through its hatch.
    private func raise(_ rock: Rock) {
        rock.position = rock.cradle - SIMD3<Float>(0, 0.026, 0)
        rock.entity.orientation = rock.rest
        rock.entity.scale = .one
        rock.heat = .cool
        rock.move(to: .bin)
    }

    /// Every rock back in the bin (the Room Lab's Refill).
    func refillRocks() {
        rockTimer = 0
        for rock in rocks where rock.place == .gone { raise(rock) }
    }

    /// Slides a rock back from your hand to its cradle, unthrown.
    private func putBack(_ rock: Rock) {
        rock.mark = nil
        rock.heat = .cool
        rock.move(to: .bin)
    }

    /// Lets go of any rock you're holding (a pause, the end of the fight).
    func dropRocks() {
        for i in 0..<2 {
            if let rock = rock(inHand: i) { putBack(rock) }
            hands[i].index.cancel()
        }
    }

    // MARK: - Your hands

    /// Each frame of the fight: the next rock on its way up, and what each hand does with one.
    func updateRocks(dt: Float) {
        if let next = rocks.first(where: { $0.place == .gone }) {
            rockTimer += dt
            if rockTimer >= Tuning.rockRecharge {
                rockTimer = 0
                raise(next)
            }
        } else {
            rockTimer = 0
        }
        let poses = [tracking.leftHand, tracking.rightHand]
        for i in 0..<2 { updateThrow(hand: i, pose: poses[i], dt: dt) }
    }

    private func updateThrow(hand i: Int, pose: HandPose?, dt: Float) {
        guard let pose else {
            hands[i].isPinching = false
            guard let rock = rock(inHand: i) else { return }
            rock.unseen += dt
            if rock.unseen > Tuning.rockLostHand {
                hands[i].index.cancel()
                putBack(rock)
            }
            return
        }
        let was = hands[i].isPinching
        let pinching = pose.pinchDistance < (was ? Tuning.rockRelease : Tuning.rockGrab)
        hands[i].isPinching = pinching
        guard let rock = rock(inHand: i) else {
            // The moment your fingers close on one. Not while you're carrying a card.
            if pinching && !was && activeSlot == nil && canThrow, let near = nearestRock(to: pose.pinchPoint) { take(near, hand: i) }
            return
        }
        rock.unseen = 0
        if let snap = hands[i].index.track(pose.indexTip, held: pinching, free: !pinching, at: clock, dt: dt, threshold: snapThreshold) {
            throwRock(rock, velocity: snap.velocity, charge: snap.charge)
        } else if hands[i].index.isIdle || (activeSlot != nil && rock.time < 0.4) {
            // Let go without a snap; or that pinch was for a card, not for the rock beside it.
            hands[i].index.cancel()
            putBack(rock)
        } else if hands[i].index.loaded {
            carry(rock, pose: pose, charged: hands[i].index.isCharged)
        }
    }

    private func nearestRock(to world: SIMD3<Float>) -> Rock? {
        guard let board else { return nil }
        let reach = { (rock: Rock) in simd_distance(board.convert(position: rock.cradle, to: nil), world) }
        return rocks.filter { $0.isReady && reach($0) < Tuning.rockReach }.min { reach($0) < reach($1) }
    }

    private func take(_ rock: Rock, hand i: Int) {
        rock.mark = nil
        rock.move(to: .hand(i))
        // Held from this frame on, whatever the last thing that finger did.
        hands[i].index.cancel()
        hands[i].index.loaded = true
        hands[i].isPinching = true
        effects.puff(at: rock.cradle, color: Palette.stone, count: 3, size: 0.002, speed: 0.03)
        play(.rockPick, at: rock.cradle)
    }

    /// Between your fingertips, warming up, with brackets round what it will hit.
    private func carry(_ rock: Rock, pose: HandPose, charged: Bool) {
        let eye = viewer().eye
        let pinch = pose.pinchPoint
        // A touch toward your eyes, so your fingertips don't hide it.
        let toEye = simd_normalize(eye - pinch)
        let k = min(rock.time / 0.15, 1)
        rock.position = lerp(rock.from, local(pinch + toEye * Tuning.gloveLift), k * (2 - k))
        // A pebble's size in your hand, whatever the board's.
        let size = 1 + (min(max(1 / max(boardScale, 0.01), 0.6), 1.5) - 1) * k
        rock.entity.scale = SIMD3<Float>(repeating: size * (charged ? 1 + 0.06 * sin(Float(clock) * 18) : 1))
        rock.entity.orientation = facing(local(pinch) - local(pose.wrist)) * simd_quatf(angle: 0.5, axis: SIMD3<Float>(1, 0, 0))
        rock.heat = charged ? .hot : .warm
        rock.mark = rockMark(from: pinch, eye: eye, keeping: rock.mark)
        showReticle(of: rock, eye: local(eye))
    }

    // MARK: - Aiming

    /// Where a mark is now (board space), or nil once it's gone.
    private func spot(of mark: RockMark?) -> SIMD3<Float>? {
        switch mark {
        case .foe(let id): return combatants.first { $0.id == id && $0.isTargetable }?.aimPoint
        case .crate: return supply.flatMap { $0.landed ? $0.spot + SIMD3<Float>(0, 0.012, 0) : nil }
        case .breach: return breach?.wall.spot
        case nil: return nil
        }
    }

    /// What your rock is lined up with: the thing nearest to it as you see it. Side to side counts
    /// in full; up and down only a third, so holding it higher reaches further without having to be exact.
    private func rockMark(from hand: SIMD3<Float>, eye: SIMD3<Float>, keeping current: RockMark?) -> RockMark? {
        guard let board else { return nil }
        func angles(_ p: SIMD3<Float>) -> SIMD2<Float> {
            let d = p - eye
            return SIMD2<Float>(atan2(d.x, -d.z), atan2(d.y, simd_length(d.flat)))
        }
        let aim = angles(hand)
        var best: (mark: RockMark, off: Float)?
        func consider(_ mark: RockMark, at p: SIMD3<Float>, handicap: Float) {
            let to = angles(board.convert(position: p, to: nil))
            var across = abs(to.x - aim.x)
            if across > .pi { across = 2 * .pi - across }
            guard across < Tuning.rockCone else { return }
            var off = simd_length(SIMD2<Float>(across, (to.y - aim.y) * 0.35)) + handicap
            // The one it's on keeps it unless another is clearly better: the brackets don't flicker.
            if mark == current { off *= 0.7 }
            if off < best?.off ?? .infinity { best = (mark, off) }
        }
        for c in combatants where c.team == .enemy && c.isTargetable {
            // Robots before buildings.
            consider(.foe(c.id), at: c.aimPoint, handicap: c.isStructure ? 0.1 : 0)
        }
        if let crate = supply, let at = spot(of: .crate) {
            // Worth a rock when the blast would catch some of theirs.
            let catches = combatants.contains {
                $0.team == .enemy && $0.role == .unit && $0.isTargetable && simd_distance($0.flat, crate.ground) < Tuning.supplyBlastRadius
            }
            consider(.crate, at: at, handicap: catches ? 0 : 0.2)
        }
        if let breach { consider(.breach, at: breach.wall.spot, handicap: 0) }
        return best?.mark
    }

    private func showReticle(of rock: Rock, eye: SIMD3<Float>) {
        guard let mark = rock.mark, let goal = spot(of: mark) else {
            rock.reticle.isEnabled = false
            return
        }
        var size: Float = 0.02
        switch mark {
        case .foe(let id):
            if let c = combatants.first(where: { $0.id == id }) { size = c.isStructure ? 0.04 : max(c.stats.radius * 1.7, 0.018) }
        case .crate:
            size = 0.026
        case .breach:
            size = breach?.radius ?? 0.05
        }
        // Closes in on a new mark.
        let k = min(rock.lockTime / 0.14, 1)
        rock.reticle.isEnabled = true
        rock.reticle.position = goal + simd_normalize(eye - goal) * size
        rock.reticle.scale = SIMD3<Float>(repeating: size * (1.9 - 0.9 * k * (2 - k)))
    }

    // MARK: - The throw

    /// Snapped off your thumb: at what it's locked on to, or the way your finger went.
    func throwRock(_ rock: Rock, velocity: SIMD3<Float>, charge: Float) {
        guard let board else { return }
        var way = board.convert(direction: velocity, from: nil).flat
        way = simd_length(way) > 1e-4 ? simd_normalize(way) : SIMD3<Float>(0, 0, -1)
        // Snapped away from it: that one's not meant.
        if let goal = spot(of: rock.mark), simd_dot(way, simd_normalize((goal - rock.position).flat + SIMD3<Float>(0, 0, -1e-4))) < -0.3 {
            rock.mark = nil
        }
        let charged = charge >= 1
        toss(rock, way: way, power: GameController.flickPower(speed: simd_length(velocity), charged: charged), charged: charged)
    }

    private func toss(_ rock: Rock, way: SIMD3<Float>, power: Float, charged: Bool) {
        rock.power = power * (zeroG ? Tuning.zeroGPower : 1)
        rock.charged = charged
        rock.bounces = 0
        let speed = Tuning.rockSpeed + Tuning.rockSpeedGain * rock.power
        if let goal = spot(of: rock.mark) {
            rock.flight = min(max(simd_distance(goal, rock.position) / speed, 0.1), Tuning.rockLongestFlight)
        } else {
            rock.mark = nil
            rock.velocity = way * speed + SIMD3<Float>(0, 0.25, 0)
        }
        rock.move(to: .air)
        rock.entity.scale = .one
        stats.rocks += 1
        if !Prefs.bool(Prefs.threwRock, default: false) { UserDefaults.standard.set(true, forKey: Prefs.threwRock) }
        effects.sparks(at: rock.position, color: charged ? Palette.magenta : Palette.gold, count: charged ? 8 : 4, speed: 0.12)
        play(.flick, at: rock.position)
        if charged { play(.zap, at: rock.position) }
    }

    /// Look at the bin and pinch: a rock jumps into the hand that pinched.
    func pinchRocks(on entity: Entity) {
        guard canThrow, activeSlot == nil, let rockBin, isEntity(entity, inside: rockBin),
              rock(inHand: 0) == nil, rock(inHand: 1) == nil, let ready = rocks.first(where: \.isReady) else { return }
        let gaps = [tracking.leftHand, tracking.rightHand].map { $0?.pinchDistance ?? .infinity }
        let i = gaps[0] < gaps[1] ? 0 : 1
        if gaps[i] < Tuning.rockGrab { take(ready, hand: i) }
    }

    /// Without hand tracking: tap the bin, and a rock goes at the robot closest to your core.
    func tapRocks() {
        guard canThrow, !tracking.handTrackingAvailable else { return }
        let foes = combatants.filter { $0.team == .enemy && $0.role == .unit && $0.isTargetable }
        guard let rock = rocks.first(where: \.isReady), let foe = foes.max(by: { $0.position.z < $1.position.z }) else {
            play(.nope, at: Layout.rockBin)
            return
        }
        rock.mark = .foe(foe.id)
        toss(rock, way: SIMD3<Float>(0, 0, -1), power: 1, charged: false)
    }

    // MARK: - In the air

    /// Every rock that isn't in your hand: settling into the bin, or flying.
    func moveRocks(dt: Float) {
        for rock in rocks {
            rock.time += dt
            rock.lockTime += dt
            switch rock.place {
            case .air:
                fly(rock, dt: dt)
            case .bin where rock.time < 0.4:
                let k = min(rock.time / 0.3, 1)
                rock.position = lerp(rock.from, rock.cradle, k * k * (3 - 2 * k))
                rock.entity.orientation = simd_slerp(rock.entity.orientation, rock.rest, k)
                rock.entity.scale += (.one - rock.entity.scale) * k
            default:
                break
            }
            if let light = rock.light, light.isEnabled != rock.isReady { light.isEnabled = rock.isReady }
        }
    }

    private func fly(_ rock: Rock, dt: Float) {
        let p = rock.position
        if let goal = spot(of: rock.mark) {
            // Kept on course as its mark walks: the lob that lands on it in the time that's left.
            let left = max(rock.flight, dt)
            rock.velocity = (goal - p) / left + SIMD3<Float>(0, Tuning.gravity * left / 2, 0)
            rock.flight -= dt
        } else {
            rock.mark = nil
        }
        rock.velocity.y -= Tuning.gravity * dt
        var next = p + rock.velocity * dt
        rock.entity.orientation = simd_quatf(angle: 16 * dt, axis: simd_normalize(SIMD3<Float>(rock.velocity.z, 0.3, -rock.velocity.x)))
            * rock.entity.orientation
        if Int(rock.time * 40) % 2 == 0 { effects.trail(at: p, color: rock.charged ? Palette.magenta : Palette.stone) }

        if let c = firstInPath(from: p, to: next) {
            rock.position = next
            strike(c, with: rock)
            return
        }
        if rock.mark == .breach && rock.flight <= 0 {
            rock.position = next
            smash(rock)
            closeBreach(sealed: true)
            return
        }
        if let crate = supply, crate.landed, min(p.y, next.y) < 0.04,
           distanceToSegment(crate.ground, p.xz, next.xz) < 0.018 + Tuning.rockRadius {
            smash(rock)
            bombCrate(against: .enemy)
            return
        }
        if next.y < Tuning.rockRadius && p.y >= Tuning.rockRadius * 0.5 && onSolidGround(next) {
            // It bounces once, then breaks.
            rock.bounces += 1
            next.y = Tuning.rockRadius
            rock.mark = nil
            rock.velocity = SIMD3<Float>(rock.velocity.x * 0.6, -rock.velocity.y * 0.4, rock.velocity.z * 0.6)
            effects.puff(at: next, color: Palette.stone, count: 3, size: 0.0025, speed: 0.04)
            play(.thud, at: next)
            if rock.bounces > 1 {
                rock.position = next
                smash(rock)
                return
            }
        }
        rock.position = next
        // Off the board, or down a pit.
        if next.y < -0.12 || rock.time > 3 { rock.move(to: .gone) }
    }

    /// The first of theirs a rock runs into on its way from `a` to `b`: a robot is a ball round its
    /// middle, a building as tall as it looks.
    private func firstInPath(from a: SIMD3<Float>, to b: SIMD3<Float>) -> Combatant? {
        let ab = b - a
        let along = max(simd_length_squared(ab), 1e-9)
        return combatants.filter { c in
            guard c.team == .enemy, c.isTargetable else { return false }
            let reach = c.stats.radius + Tuning.rockRadius
            if c.isStructure { return min(a.y, b.y) < c.aimPoint.y + 0.015 && distanceToSegment(c.flat, a.xz, b.xz) < reach }
            let t = min(max(simd_dot(c.aimPoint - a, ab) / along, 0), 1)
            return simd_distance(c.aimPoint, a + ab * t) < reach
        }
        .min { simd_distance($0.aimPoint, a) < simd_distance($1.aimPoint, a) }
    }

    /// A rock lands on one of theirs: it hurts, and whoever's still standing takes it like a flick
    /// (light robots go flying, heavy ones stagger, a shield takes it unless it's charged).
    private func strike(_ c: Combatant, with rock: Rock) {
        var way = rock.velocity.flat
        way = simd_length(way) > 1e-4 ? simd_normalize(way) : SIMD3<Float>(0, 0, -1)
        smash(rock)
        hitStop(rock.charged ? 0.1 : 0.05)
        if rock.charged { chargedShock(at: SIMD3<Float>(c.position.x, 0, c.position.z), team: c.team, sparing: c) }
        if c.bomb {
            stats.rockKills += 1
            detonate(c, flicked: true)
            return
        }
        // Out in your room (on a perch, on its cable) the knock is what does it.
        if !c.inRoom && !(c.shield && !rock.charged) {
            let hit = Tuning.rockDamage * (0.7 + 0.3 * rock.power) * (rock.charged ? Tuning.rockCharged : 1)
                * (flickDamage / Tuning.flickDamage) * (c.isStructure ? Tuning.rockStructureShare : 1)
            damage(c, hit, from: nil, team: .player)
        }
        guard c.role == .unit else { return }
        if c.isAlive {
            launch(c, along: way, power: max(rock.power * 0.7, 0.8), charged: rock.charged)
        } else {
            stats.rockKills += 1
        }
    }

    /// It breaks: shards, dust, and a crack.
    private func smash(_ rock: Rock) {
        let p = rock.position
        effects.debris(at: p, color: Palette.stone, count: 7, size: 0.0035)
        effects.puff(at: p, color: Palette.stone, count: 4, size: 0.003, speed: 0.06)
        effects.sparks(at: p, color: rock.charged ? Palette.magenta : Palette.gold, count: rock.charged ? 10 : 4, speed: 0.16)
        play(.rockHit, at: p)
        rock.mark = nil
        rock.move(to: .gone)
    }
}

// MARK: - Models

extension Models {
    /// Rock `i`, in each heat's colour (our own model, tools/assets/own_models.py).
    static func rock(_ i: Int) -> (root: Entity, looks: [Entity]) {
        let root = Entity()
        root.name = "rock"
        let looks = [Palette.cyan, Palette.gold, Palette.magenta].map { color -> Entity in
            let look: Entity
            if let art = Art.instance("Rock\(i + 1)") {
                Art.tint(art, to: color)
                look = art
            } else {
                look = Entity()
                add(look, sphere(Tuning.rockRadius), matte(Palette.stone), at: .zero)
                add(look, box(0.0016, 2.05, 0.0016), glow(color), at: .zero, scale: SIMD3<Float>(1, Tuning.rockRadius, 1))
            }
            root.addChild(look)
            return look
        }
        return (root, looks)
    }

    /// The bin they come up in, open toward you, with a light for each rock.
    static func rockBin() -> Entity {
        let root = Entity()
        root.name = "rockBin"
        if let art = Art.instance("RockBin", team: .player) {
            root.addChild(art)
            return root
        }
        add(root, box(0.062, 0.006, 0.044, corner: 0.002), metal(Palette.steel), at: SIMD3<Float>(0, 0.003, 0))
        add(root, box(0.062, 0.018, 0.005, corner: 0.002), metal(Palette.steel), at: SIMD3<Float>(0, 0.009, -0.02))
        for i in 0..<Tuning.rocks {
            let light = add(root, box(0.01, 0.0012, 0.0016), glow(Palette.cyan), at: SIMD3<Float>(Float(i - 1) * 0.019, 0.0064, 0.02))
            light.name = "BinLight\(i)"
        }
        return root
    }

    /// Lock-on brackets, radius 1, turned to face you.
    static func rockReticle() -> Entity {
        let root = Entity()
        root.name = "rockReticle"
        root.components.set(BillboardComponent())
        add(root, reticleMesh, glow(Palette.gold), at: .zero)
        return root
    }

    /// Four corners of a square, facing +z.
    private static let reticleMesh: MeshResource = {
        let arm: Float = 0.45, thick: Float = 0.11
        var positions: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        func bar(_ a: SIMD2<Float>, _ b: SIMD2<Float>) {
            let lo = pointwiseMin(a, b), hi = pointwiseMax(a, b)
            let base = UInt32(positions.count)
            positions += [SIMD3<Float>(lo.x, lo.y, 0), SIMD3<Float>(hi.x, lo.y, 0), SIMD3<Float>(hi.x, hi.y, 0), SIMD3<Float>(lo.x, hi.y, 0)]
            indices += [base, base + 1, base + 2, base, base + 2, base + 3]
        }
        for sx: Float in [-1, 1] {
            for sy: Float in [-1, 1] {
                let corner = SIMD2<Float>(sx, sy)
                bar(corner, corner - SIMD2<Float>(sx * arm, sy * thick))
                bar(corner - SIMD2<Float>(0, sy * thick), corner - SIMD2<Float>(sx * thick, sy * arm))
            }
        }
        var d = MeshDescriptor(name: "rockReticle")
        d.positions = MeshBuffers.Positions(positions)
        d.normals = MeshBuffers.Normals(positions.map { _ in SIMD3<Float>(0, 0, 1) })
        d.primitives = .triangles(indices)
        return (try? MeshResource.generate(from: [d])) ?? box(2, 2, 0.01)
    }()
}
