import Foundation
import RealityKit
import UIKit
import simd

/// The slingshot on top of your core: three shockbots a battle, and no more after that. Take the one in the
/// pouch between thumb and index finger, pull it back toward you and let go. It flies the way you pulled
/// it from, further the further back you pull; dots show its path and a ring where it comes down.
extension Tuning {
    static let shockbots = 3
    static let shockbotRadius: Float = 0.0105
    /// What it does to the one it hits, to the rest of theirs round it, and a building's share.
    static let shockDamage: Float = 240
    static let shockBlast: Float = 110
    static let shockRadius: Float = 0.05
    static let shockStructureShare: Float = 0.6
    /// Pulled all the way it hits this much harder, and goes through shields.
    static let shockFullBoost: Float = 1.25

    /// How far from the bot your fingers can be and still take it (metres of your room).
    static let slingReach: Float = 0.055
    /// A pinch that was already closed takes it only right on the bot.
    static let slingTouch: Float = 0.02
    /// A hand moving faster than this is on its way somewhere else (m/s).
    static let slingSteady: Float = 0.7
    /// How far back you pull (metres of your room): the least that shoots, full power, and as far
    /// as the bands go.
    static let slingMinPull: Float = 0.02
    static let slingFullPull: Float = 0.11
    static let slingMaxPull: Float = 0.16
    /// How far the lightest and the longest shot fly (board units).
    static let slingNear: Float = 0.12
    static let slingFar: Float = 0.74
    /// One coming down this close to one of theirs goes for it.
    static let slingLock: Float = 0.05
    /// Pulled all the way it leaves the board, for something of theirs out in your room that's
    /// within this angle of where it points (radians).
    static let slingRoomCone: Float = 0.16
    /// Opening your fingers moves them, so the aim is the one from this long before (seconds).
    static let slingLookBack: Double = 0.05
    /// A hand ARKit loses for longer than this lets the bot down gently.
    static let slingLostHand: Float = 0.4
    /// Seconds for the next bot to jump up into the pouch.
    static let slingReload: Float = 0.45
    /// From this far off the bots watch your hand come (metres of your room).
    static let slingWatch: Float = 0.3
}

extension Layout {
    /// Where the pouch hangs, and the two tips its bands run from (board space).
    static var slingRest: SIMD3<Float> { coreSpot(.player) + SIMD3<Float>(0, 0.118, 0.016) }
    static func slingTip(_ side: Float) -> SIMD3<Float> { coreSpot(.player) + SIMD3<Float>(side * 0.027, 0.128, 0.01) }
    /// Where the next ones wait: on the floor, either side of your core. Up by the fork they looked like two more heads of it.
    static func slingWait(_ i: Int) -> SIMD3<Float> {
        coreSpot(.player) + SIMD3<Float>(i == 0 ? -0.07 : 0.07, Tuning.shockbotRadius, 0.016)
    }
}

/// What a shot goes for: one of theirs (by id), a supply crate, or the hole they burnt in your wall.
enum SlingMark: Equatable {
    case foe(Int)
    case crate
    case breach
}

/// Where the bot goes if you let go now.
struct SlingAim: Equatable {
    /// 0 for the lightest shot, 1 pulled all the way back.
    var power: Float
    var landing: SIMD3<Float>
    var mark: SlingMark?

    var isFull: Bool { Self.isFull(power) }
    static func isFull(_ power: Float) -> Bool { power >= 0.98 }
}

/// The slingshot and what's in it.
@MainActor
final class Sling {
    /// What's holding the pouch: this tracked hand (0 left, 1 right), or a look and a pinch.
    enum Grip: Equatable { case hand(Int), drag }

    let root = Entity()
    let pouch: Entity
    let bands: [ModelEntity]
    /// The light round each band.
    let rays = [Ray(), Ray()]
    /// The path, the ring where it comes down, and the brackets round something that isn't on the floor.
    let dots: [ModelEntity]
    let ring: Entity
    let reticle: Entity
    /// The light behind the one that's loaded: that's the one to take.
    let halo: Entity
    let bots: [Shockbot]

    var grip: Grip?
    /// Open fingers are round the loaded bot, which swells a little (0 to 1).
    var isNear = false
    var swell: Float = 0
    /// The fingertip they're watching, on its way to them (board space). Without one they look at you.
    var watched: SIMD3<Float>?
    /// Seconds held, and seconds since its hand was last seen.
    var held: Float = 0
    var unseen: Float = 0
    /// Where your fingers were when they took it: board space, or for a drag the room's.
    var took = SIMD3<Float>.zero
    /// From where you saw them then to there (`Fingertip`: nothing, unless you're leaning in).
    var slip = SIMD3<Float>.zero
    /// They've moved enough since for this to be a pull.
    var isPulled = false
    /// The pouch's way from its rest (board units), and where it was over the last moments.
    var pull = SIMD3<Float>.zero
    var trail: [(time: Double, pull: SIMD3<Float>)] = []
    var aim: SlingAim?
    /// Seconds locked on to the mark (the brackets close in).
    var lockTime: Float = 0
    /// Seconds since it was let go. After a shot the empty pouch twangs; otherwise it goes back quietly.
    var loose: Float = 10
    var twangs = false
    /// How many thirds of the way back it is: each has its own sound. At the last it crackles, every so often.
    var notch = 0
    var nextCrackle: Float = 0
    var look = ""

    init() {
        root.name = "sling"
        let fork = Models.slingFork()
        fork.position = Layout.coreSpot(.player)
        root.addChild(fork)
        pouch = Models.slingPouch()
        root.addChild(pouch)
        bands = (0..<2).map { _ in ModelEntity(mesh: Models.box(1, 1, 1), materials: [Models.glow(Palette.gold)]) }
        dots = (0..<14).map { _ in ModelEntity(mesh: Models.sphere(0.0024), materials: [Models.glow(.white)]) }
        ring = Models.ring(Palette.gold, fill: 0.5)
        ring.name = "slingRing"
        reticle = Models.slingReticle()
        halo = Models.facing(.glow, Palette.gold, across: 0.075, strength: 0.8)
        halo.name = "slingHalo"
        bots = (0..<Tuning.shockbots).map { i in
            i == 0 ? Shockbot(place: .pouch, at: Layout.slingRest) : Shockbot(place: .waiting(i - 1), at: Layout.slingWait(i - 1))
        }
        (bands + rays.map(\.entity) + dots).forEach { root.addChild($0) }
        ([ring, reticle, halo] + bots.map(\.entity)).forEach { root.addChild($0) }
        (dots + [ring, reticle, halo]).forEach { $0.isEnabled = false }
    }

    /// The bot in the pouch, once it's settled there.
    var loaded: Shockbot? { bots.first { $0.place == .pouch && $0.time >= Tuning.slingReload } }
    /// The ones you still have.
    var left: Int { bots.filter { $0.place != .gone && $0.place != .air }.count }

    func letGo(shot: Bool = false) {
        twangs = shot
        grip = nil
        held = 0
        unseen = 0
        isPulled = false
        trail.removeAll()
        aim = nil
        notch = 0
        loose = 0
    }
}

extension GameController {
    /// The fight is live: the slingshot shoots.
    private var canShoot: Bool { phase == .battle && countdown == nil && endTimer == nil && !paused }

    /// This hand has the slingshot's pouch between its fingers.
    func isSlinging(_ hand: Int) -> Bool { sling?.grip == .hand(hand) }

    static let slingHint = "pinch the shockbot, pull back, let go"

    func buildSling() {
        clearSling()
        guard let board else { return }
        let made = Sling()
        board.addChild(made.root)
        sling = made
        drawSling(made, dt: 0)
    }

    func clearSling() {
        sling?.root.removeFromParent()
        sling = nil
    }

    /// Lets the pouch down without shooting (a pause, a card, the end of the fight).
    func dropSling() {
        guard let sling, sling.grip != nil else { return }
        sling.letGo()
        sling.loaded?.heat = .cool
    }

    // MARK: - Your fingers

    /// Each frame of the fight: what your hands do with the pouch.
    func updateSling(dt: Float) {
        let poses = [tracking.leftHand, tracking.rightHand]
        for i in 0..<2 {
            guard let pose = poses[i], let sling else { continue }
            let change = hands[i].change
            if sling.grip == .hand(i) {
                sling.unseen = 0
                if activeSlot != nil && sling.held < 0.4 {
                    // That pinch was for a card, not for the bot behind it.
                    dropSling()
                } else if change == .opened {
                    release(sling)
                } else {
                    pull(sling, to: seen(pose.pinchPoint) + sling.slip - Layout.slingRest, dt: dt)
                }
            } else if canTake(sling, hand: i, pose: pose, justClosed: change == .closed) {
                take(sling, hand: i, pose: pose)
            }
        }
        guard let sling else { return }
        let isNear = canShoot && activeSlot == nil && sling.grip == nil && sling.loaded != nil && (0..<2).contains { i in
            guard let pose = poses[i], !hands[i].pinch.isClosed, !isJammed(i) else { return false }
            return gapToSling(pose) < Tuning.slingReach
        }
        if isNear != sling.isNear {
            sling.isNear = isNear
            if sling.grip == nil { sling.loaded?.heat = isNear ? .warm : .cool }
            if isNear { play(.shockWake, at: Layout.slingRest) }
        }
        sling.swell += ((isNear ? 1 : 0) - sling.swell) * (1 - exp(-dt * 16))
        sling.watched = poses.compactMap { $0.map { seen($0.indexTip) } }.min { simd_distance($0, Layout.slingRest) < simd_distance($1, Layout.slingRest) }
            .flatMap { simd_distance($0, Layout.slingRest) * boardScale < Tuning.slingWatch ? $0 : nil }
        guard case .hand(let i)? = sling.grip, poses[i] == nil else { return }
        sling.unseen += dt
        if sling.unseen > Tuning.slingLostHand { dropSling() }
    }

    /// Thumb and index finger have just closed on the bot, or a closed pinch is right on it.
    private func canTake(_ sling: Sling, hand i: Int, pose: HandPose, justClosed: Bool) -> Bool {
        guard canShoot, activeSlot == nil, sling.loaded != nil, !hands[i].middle.loaded, hands[i].pinch.isClosed else { return false }
        // A hand takes over from the look-and-pinch the same fingers just began.
        guard sling.grip == nil || sling.grip == .drag && sling.held < 0.25 else { return false }
        let off = gapToSling(pose)
        guard simd_length(hands[i].reach.velocity()) < Tuning.slingSteady,
              justClosed ? off < Tuning.slingReach : off < Tuning.slingTouch && pose.pinchDistance < 0.02 else { return false }
        guard !isJammed(i) else {
            jamHint(i)
            return false
        }
        return true
    }

    /// How far those fingers are from the bot that's loaded (metres).
    private func gapToSling(_ pose: HandPose) -> Float {
        simd_distance(fingertip(pose.pinchPoint).nearest(to: Layout.slingRest), Layout.slingRest) * boardScale
    }

    private func take(_ sling: Sling, hand i: Int, pose: HandPose) {
        let fingers = fingertip(pose.pinchPoint), at = fingers.nearest(to: Layout.slingRest)
        take(sling, .hand(i), at: at)
        sling.slip = at - fingers.seen
    }

    private func take(_ sling: Sling, _ grip: Sling.Grip, at p: SIMD3<Float>) {
        sling.letGo()
        sling.grip = grip
        sling.took = p
        effects.sparks(at: Layout.slingRest, color: Palette.cyan, count: 3, speed: 0.08, size: 0.001)
        play(.shockGrab, at: Layout.slingRest)
    }

    /// The system says you're pinching the pouch. From your lap (look at it, pinch, pull) it's the
    /// same shot by drag; with your fingers right there, it's your hand's.
    func dragSling(on entity: Entity, to world: SIMD3<Float>) {
        guard let sling else { return }
        if sling.grip == nil {
            guard canShoot, activeSlot == nil, isEntity(entity, inside: sling.pouch), sling.loaded != nil, !refusesPinch() else { return }
            let poses = [tracking.leftHand, tracking.rightHand]
            let near = (0..<2).filter { i in !hands[i].middle.loaded && (poses[i].map { gapToSling($0) < Tuning.slingReach } ?? false) }
            if let i = near.min(by: { poses[$0]!.pinchDistance < poses[$1]!.pinchDistance }), let pose = poses[i] {
                hands[i].pinch.close(at: pose.pinchDistance)
                take(sling, hand: i, pose: pose)
                return
            }
            take(sling, .drag, at: world)
        }
        guard sling.grip == .drag else { return }
        var way = local(world) - local(sling.took)
        // From your lap, down is back.
        way.z += 0.8 * max(0, -way.y)
        way.y *= 0.4
        pull(sling, to: way, dt: 1.0 / 60)
    }

    /// The system's pinch is over: so is a drag. A hand's own pinch is over once its fingers have parted at all.
    func endSlingDrag() {
        pinchRefused = false
        guard let sling else { return }
        switch sling.grip {
        case .drag: release(sling)
        case .hand(let i) where hands[i].pinch.isOpening: release(sling)
        default: break
        }
    }

    /// Pinched and let go without a pull: how it's done.
    func tapSling() {
        guard canShoot, let sling else { return }
        if sling.left == 0 {
            popup("NO SHOCKBOTS LEFT", at: Layout.slingRest + SIMD3<Float>(0, 0.045, 0), style: .callout, tone: .magenta, detail: "three a battle", life: 1.4)
            play(.nope, at: Layout.slingRest)
        } else {
            popup("PULL IT BACK", at: Layout.slingRest + SIMD3<Float>(0, 0.045, 0), style: .callout, tone: .cyan, detail: Self.slingHint, life: 2)
        }
    }

    /// The pouch follows your fingers, as far as the bands go.
    private func pull(_ sling: Sling, to way: SIMD3<Float>, dt: Float) {
        let scale = max(boardScale, 0.01)
        let limit = Tuning.slingMaxPull / scale
        let length = simd_length(way)
        let goal = length > limit ? way * (limit / length) : way
        // Steadies a trembling hand without lagging behind it.
        sling.pull += (goal - sling.pull) * (sling.held == 0 ? 0.5 : 1 - exp(-dt / 0.035))
        sling.held += dt
        sling.trail.append((clock, sling.pull))
        sling.trail.removeAll { clock - $0.time > 0.3 }
        if case .hand? = sling.grip {
            // Taking it a little off centre is not a pull.
            sling.isPulled = sling.isPulled || simd_distance(way + Layout.slingRest, sling.took) * scale > Tuning.slingMinPull
        } else {
            sling.isPulled = true
        }
        let before = sling.aim
        sling.aim = sling.isPulled ? slingAim(pull: sling.pull, keeping: before?.mark) : nil
        sling.lockTime = sling.aim?.mark == before?.mark ? sling.lockTime + dt : 0
        let notch = sling.aim.map { $0.isFull ? 3 : Int($0.power * 3) } ?? 0
        if notch > sling.notch { play([.shockCharge1, .shockCharge2, .shockCharge3][notch - 1], at: Layout.slingRest) }
        sling.notch = notch
        sling.loaded?.heat = sling.aim.map { $0.isFull ? .hot : .warm } ?? .cool
    }

    // MARK: - The shot

    /// Where the bot goes if you let go of a pull like this (board units, from the pouch's rest).
    /// Nil if it's barely pulled, or pushed forward: then letting go just puts it down.
    func slingAim(pull: SIMD3<Float>, keeping current: SlingMark? = nil) -> SlingAim? {
        let metres = simd_length(pull) * boardScale
        guard metres > Tuning.slingMinPull else { return nil }
        // Pulled down more than back, it's steadier with a little more "back" in it.
        let back = pull.flat + SIMD3<Float>(0, 0, 0.25 * max(0, -pull.y))
        guard simd_length(back) > 1e-4 else { return nil }
        let way = -simd_normalize(back)
        guard way.z < -0.2 else { return nil }
        let power = min((metres - Tuning.slingMinPull) / (Tuning.slingFullPull - Tuning.slingMinPull), 1)
        let from = Layout.slingRest.flat
        // Never past the edge of the board.
        let inside: Float = 0.012
        var far = Tuning.slingNear + (Tuning.slingFar - Tuning.slingNear) * power
        far = min(far, (from.z + Layout.halfDepth - inside) / -way.z)
        if abs(way.x) > 1e-3 { far = min(far, (Layout.halfWidth - inside) / abs(way.x)) }
        let landing = from + way * far
        return SlingAim(power: power, landing: landing, mark: slingMark(at: landing, way: way, power: power, keeping: current))
    }

    /// Something of theirs right where it would come down, or, pulled all the way, out in your room dead ahead.
    private func slingMark(at landing: SIMD3<Float>, way: SIMD3<Float>, power: Float, keeping current: SlingMark?) -> SlingMark? {
        var best: (mark: SlingMark, off: Float)?
        func consider(_ mark: SlingMark, off: Float, within limit: Float) {
            guard off < limit else { return }
            // The one it's on keeps it unless another is clearly better: the brackets don't flicker.
            let off = mark == current ? off * 0.7 : off
            if off < best?.off ?? .infinity { best = (mark, off) }
        }
        let theirs = combatants.filter { $0.team == .enemy && $0.isTargetable }
        // A sniper or a breach comes before whatever of theirs stands in line with it: only a full pull reaches it.
        if SlingAim.isFull(power) {
            func aside(_ p: SIMD3<Float>) -> Float {
                let to = (p - Layout.slingRest).flat
                return simd_length(to) < 1e-4 ? .infinity : acos(min(max(simd_dot(simd_normalize(to), way), -1), 1))
            }
            for c in theirs where c.inRoom { consider(.foe(c.id), off: aside(c.aimPoint), within: Tuning.slingRoomCone) }
            if let breach { consider(.breach, off: aside(breach.wall.spot), within: Tuning.slingRoomCone) }
            if let best { return best.mark }
        }
        for c in theirs where !c.inRoom {
            // Robots before the buildings behind them.
            let off = max(0, simd_distance(c.flat, landing.xz) - c.stats.radius) + (c.isStructure ? 0.015 : 0)
            consider(.foe(c.id), off: off, within: Tuning.slingLock)
        }
        if let crate = supply, crate.landed {
            let catches = theirs.contains { $0.role == .unit && simd_distance($0.flat, crate.ground) < Tuning.supplyBlastRadius }
            consider(.crate, off: simd_distance(crate.ground, landing.xz) + (catches ? 0 : 0.02), within: Tuning.slingLock)
        }
        return best?.mark
    }

    /// Where a mark is now (board space), or nil once it's gone.
    private func spot(of mark: SlingMark?) -> SIMD3<Float>? {
        switch mark {
        case .foe(let id): return combatants.first { $0.id == id && $0.isTargetable }?.aimPoint
        case .crate: return supply.flatMap { $0.landed ? $0.spot + SIMD3<Float>(0, 0.012, 0) : nil }
        case .breach: return breach?.wall.spot
        case nil: return nil
        }
    }

    private func release(_ sling: Sling) {
        let then = clock - Tuning.slingLookBack
        let pull = sling.trail.last { $0.time <= then }?.pull ?? sling.trail.first?.pull ?? .zero
        guard canShoot, sling.isPulled, let bot = sling.loaded, let aim = slingAim(pull: pull, keeping: sling.aim?.mark) else {
            dropSling()
            return
        }
        sling.letGo(shot: true)
        shoot(bot, aim)
    }

    /// Without fingers (the checks, the demo): the bot in the pouch at one of theirs.
    @discardableResult
    func shootBot(at c: Combatant, full: Bool = false) -> Bool {
        guard canShoot, let sling, let bot = sling.loaded, c.isTargetable else { return false }
        sling.pull = SIMD3<Float>(0, 0, 0.08)
        sling.letGo(shot: true)
        shoot(bot, SlingAim(power: full ? 1 : 0.5, landing: c.position.flat, mark: .foe(c.id)))
        return true
    }

    private func shoot(_ bot: Shockbot, _ aim: SlingAim) {
        let from = Layout.slingRest
        bot.mark = aim.mark
        bot.goal = spot(of: aim.mark) ?? aim.landing
        bot.full = aim.isFull
        bot.flight = Self.flightTime(from: from, to: bot.goal)
        bot.velocity = Self.lob(from: from, to: bot.goal, in: bot.flight)
        bot.position = from
        bot.move(to: .air)
        bot.heat = aim.isFull ? .hot : .warm
        stats.shockbots += 1
        if !Prefs.bool(Prefs.usedSling, default: false) { UserDefaults.standard.set(true, forKey: Prefs.usedSling) }
        effects.launch(at: from, color: bot.heat.color, strong: aim.isFull)
        play(.shockLaunch, at: from)
    }

    /// A lob: longer for a longer way, and straighter for something across your room.
    static func flightTime(from a: SIMD3<Float>, to b: SIMD3<Float>) -> Float {
        let d = simd_distance(a.flat, b.flat)
        return Layout.inBounds(b, margin: 0.02) ? 0.36 + 0.42 * d : min(max(d / 1.5, 0.45), 1)
    }

    static func lob(from a: SIMD3<Float>, to b: SIMD3<Float>, in time: Float) -> SIMD3<Float> {
        (b - a) / time + SIMD3<Float>(0, Tuning.gravity * time / 2, 0)
    }

    // MARK: - In the air

    /// The bots in flight, the next one into the pouch, and the slingshot itself.
    func moveSling(dt: Float) {
        guard let sling else { return }
        for bot in sling.bots {
            bot.time += dt
            if bot.place == .air { fly(bot, dt: dt) }
        }
        sling.loose += dt
        if sling.grip == nil, sling.loose > 0.2, !sling.bots.contains(where: { $0.place == .pouch }),
           let next = sling.bots.first(where: { if case .waiting = $0.place { true } else { false } }) {
            next.move(to: .pouch)
            play(.shockHop, at: Layout.slingRest)
        }
        drawSling(sling, dt: dt)
    }

    private func fly(_ bot: Shockbot, dt: Float) {
        let p = bot.position
        // Kept on course as its mark walks: the lob that lands on it in the time that's left.
        if let now = spot(of: bot.mark) { bot.goal = now } else { bot.mark = nil }
        let left = max(bot.flight, dt)
        bot.velocity = Self.lob(from: p, to: bot.goal, in: left)
        bot.flight -= dt
        // Halfway between the speed it has and the speed it will have: exact for a lob.
        let next = bot.flight <= 0 ? bot.goal : p + bot.velocity * dt - SIMD3<Float>(0, Tuning.gravity * dt * dt / 2, 0)
        bot.tumble(dt: dt)
        if beats(Effects.streaksPerSecond, bot.time, dt) { effects.streak(at: p, velocity: bot.velocity, color: bot.heat.color) }
        if beats(bot.full ? 16 : 9, bot.time, dt) { effects.stunSparks(at: p, color: bot.heat.color) }
        bot.position = next
        if let c = firstInPath(from: p, to: next) {
            crash(bot, on: c)
        } else if bot.flight <= 0 {
            crash(bot, on: nil)
        }
    }

    /// The first of theirs a bot runs into on its way from `a` to `b`: a robot is a ball round its
    /// middle, a building as tall as it looks.
    private func firstInPath(from a: SIMD3<Float>, to b: SIMD3<Float>) -> Combatant? {
        let ab = b - a
        let along = max(simd_length_squared(ab), 1e-9)
        return combatants.filter { c in
            guard c.team == .enemy, c.isTargetable else { return false }
            let reach = c.stats.radius + Tuning.shockbotRadius
            if c.isStructure { return min(a.y, b.y) < c.aimPoint.y + 0.015 && distanceToSegment(c.flat, a.xz, b.xz) < reach }
            let t = min(max(simd_dot(c.aimPoint - a, ab) / along, 0), 1)
            return simd_distance(c.aimPoint, a + ab * t) < reach
        }
        .min { simd_distance($0.aimPoint, a) < simd_distance($1.aimPoint, a) }
    }

    /// It lands: hard on whatever it hits, and lightning through the rest of theirs round it.
    /// Whoever is still standing is thrown (heavy ones stagger, a shield takes it unless the pull was full).
    private func crash(_ bot: Shockbot, on struck: Combatant?) {
        let p = bot.position
        let full = bot.full
        let color = bot.heat.color
        let mark = bot.mark
        var way = bot.velocity.flat
        way = simd_length(way) > 1e-4 ? simd_normalize(way) : SIMD3<Float>(0, 0, -1)
        bot.mark = nil
        bot.move(to: .gone)
        if struck == nil && mark == nil && inPit(p) {
            // Straight down the hole: nothing to hit.
            play(.fall, at: p)
            depths?.burst(at: SIMD3<Float>(p.x, -Tuning.reactorDepth, p.z), size: 0.012)
            return
        }
        var struckAt: [SIMD3<Float>] = []
        defer { effects.shock(at: p, radius: Tuning.shockRadius, color: color, to: struckAt) }
        rattle(full ? 0.5 : 0.3)
        play(.shockHit, at: p)
        hitStop(full ? 0.1 : 0.06)
        if mark == .breach {
            closeBreach(sealed: true)
            return
        }
        if let crate = supply, crate.landed, simd_distance(crate.ground, p.xz) < Tuning.shockRadius { bombCrate(against: .enemy) }

        let boost = (flickDamage / Tuning.flickDamage) * (full ? Tuning.shockFullBoost : 1)
        // The ring you saw was round the one you aimed at: so is the blast, not round the spot on its shoulder that it hit.
        let heart = struck.flatMap { $0.isStructure ? nil : $0.aimPoint } ?? p
        var kills = 0
        for c in combatants where c.team == .enemy && c.isTargetable {
            let hit = c === struck
            if !hit {
                // The blast is a ball on the board: a drone over it is out of reach, a sniper on your shelf too.
                let off = c.isStructure ? simd_distance(c.flat, heart.xz) : simd_distance(c.aimPoint, heart)
                guard !c.inRoom, off - c.stats.radius < Tuning.shockRadius else { continue }
            }
            struckAt.append(c.aimPoint)
            if c.role == .unit { chargeFist(from: c.aimPoint) }
            if c.bomb {
                kills += 1
                detonate(c, flicked: true)
                continue
            }
            var out = hit ? way : (c.position - heart).flat
            out = simd_length(out) > 1e-4 ? simd_normalize(out) : way
            // Out in your room (on a perch, on its cable) the knock is what does it.
            if !c.inRoom && (full || !c.shield) {
                damage(c, (hit ? Tuning.shockDamage : Tuning.shockBlast) * boost * (c.isStructure ? Tuning.shockStructureShare : 1), from: nil, team: .player)
            }
            guard c.role == .unit else { continue }
            if c.isAlive {
                launch(c, along: out, power: hit ? 1.4 : 0.9, charged: full)
            } else {
                kills += 1
            }
        }
        stats.shockKills += kills
        if kills > 1 { popup("SHOCKED ×\(kills)", at: p + SIMD3<Float>(0, 0.045, 0), style: .callout, tone: .gold) }
    }

    // MARK: - What you see

    /// The pouch, its bands, the bots, and while you aim, where the next one goes.
    private func drawSling(_ sling: Sling, dt: Float) {
        // Let go: it settles back, twanging past the fork after a shot.
        if sling.grip == nil { sling.pull = sling.loose < 0.8 ? sling.pull * exp(-9 * dt) : .zero }
        let way = sling.grip == nil && sling.twangs ? sling.pull * cos(sling.loose * 42) : sling.pull
        let at = Layout.slingRest + way
        // It hangs facing you, and turns the way it's pulled.
        let z = simd_normalize(way + SIMD3<Float>(0, 0, 0.012 + max(0, -way.z)))
        var x = simd_cross(SIMD3<Float>(0, 1, 0), z)
        x = simd_length(x) > 1e-3 ? simd_normalize(x) : SIMD3<Float>(1, 0, 0)
        let turn = basisRotation(x: x, y: simd_cross(z, x), z: z)
        sling.pouch.position = at
        sling.pouch.orientation = turn
        for (band, side) in zip(sling.bands, [Float(-1), 1]) {
            let a = Layout.slingTip(side), b = at + x * (side * 0.0108) + z * 0.001
            let length = simd_distance(a, b)
            band.position = (a + b) / 2
            band.orientation = rotation(from: SIMD3<Float>(0, 0, 1), to: (b - a) / max(length, 1e-5))
            // A strap, standing on its edge. Stretched, it gets narrower.
            let wide = 0.0042 * min(1, 0.02 / max(length, 0.02) + 0.55)
            band.scale = SIMD3<Float>(0.0011, wide, length)
            sling.rays[side < 0 ? 0 : 1].draw(from: a, to: b, width: 0.016, eye: effects.eye)
        }
        let watched = sling.watched ?? effects.eye
        for bot in sling.bots {
            // (They all wake up for a hand on its way to them.)
            if case .waiting = bot.place { bot.wait(watching: watched, keen: 0, dozing: sling.watched == nil, dt: dt) }
            guard bot.place == .pouch else { continue }
            let k = min(bot.time / Tuning.slingReload, 1), eased = k * k * (3 - 2 * k)
            bot.position = lerp(bot.from, at, eased) + SIMD3<Float>(0, 0.045 * sin(k * .pi), 0)
            bot.entity.scale = SIMD3<Float>(repeating: 1 + 0.18 * sling.swell)
            if k < 1 {
                bot.hop(eased, dt: dt)
            } else if sling.grip == nil {
                // Its turn: it can't sit still.
                bot.position.y += 0.0018 * abs(sin(Float(clock.truncatingRemainder(dividingBy: 200)) * 3.4)) * (1 - sling.swell)
                bot.wait(watching: watched, keen: sling.swell, dt: dt)
            } else {
                bot.charge(facing: turn, power: sling.aim?.power ?? 0, dt: dt)
                if bot.heat == .hot { strain(sling, bot, dt: dt) }
            }
        }
        drawAim(sling)
        let calls = sling.grip == nil && sling.loaded != nil && canShoot
        if sling.halo.isEnabled != calls { sling.halo.isEnabled = calls }
        if calls {
            sling.halo.position = at
            sling.halo.scale = SIMD3<Float>(repeating: 1 + 0.14 * sin(Float(clock.truncatingRemainder(dividingBy: 200)) * 3.4) + 0.3 * sling.swell)
        }
        let look = sling.left == 0 ? "empty" : sling.aim.map { $0.isFull ? "full" : "aim" } ?? "ready"
        guard look != sling.look else { return }
        sling.look = look
        let color = ["empty": Palette.smoke, "full": Palette.magenta][look] ?? Palette.gold
        for band in sling.bands { band.model?.materials = [Models.glow(color)] }
        for ray in sling.rays {
            ray.entity.isEnabled = look != "empty"
            ray.paint(color, strength: look == "ready" ? 0.6 : 1)
        }
        for dot in sling.dots {
            dot.children.first?.removeFromParent()
            dot.addChild(Models.facing(.glow, color, across: 0.017))
        }
    }

    /// As charged as it gets: it trembles in your fingers, and sparks jump off it.
    private func strain(_ sling: Sling, _ bot: Shockbot, dt: Float) {
        bot.position += SIMD3<Float>(.random(in: -1...1), .random(in: -1...1), .random(in: -1...1)) * 0.0003
        sling.nextCrackle -= dt
        guard sling.nextCrackle < 0 else { return }
        sling.nextCrackle = .random(in: 0.12...0.3)
        effects.stunSparks(at: bot.position, color: bot.heat.color)
        play(.shockCrackle, at: bot.position)
    }

    /// Dots running along the path, and one mark at the end of it: a ring on the floor as wide as the blast, or brackets round
    /// something in the air or on your wall. It closes in on what it's going for.
    private func drawAim(_ sling: Sling) {
        guard let aim = sling.aim else {
            if sling.ring.isEnabled || sling.reticle.isEnabled || sling.dots[0].isEnabled {
                (sling.dots + [sling.ring, sling.reticle]).forEach { $0.isEnabled = false }
            }
            return
        }
        let from = Layout.slingRest
        let mark = spot(of: aim.mark)
        let goal = mark ?? aim.landing
        let time = Self.flightTime(from: from, to: goal)
        let v = Self.lob(from: from, to: goal, in: time)
        let run = Float(clock * 1.6).truncatingRemainder(dividingBy: 1)
        for (i, dot) in sling.dots.enumerated() {
            let k = (Float(i) + run) / Float(sling.dots.count)
            let t = k * time
            dot.isEnabled = true
            dot.position = from + v * t - SIMD3<Float>(0, Tuning.gravity * t * t / 2, 0)
            // Fades in at the fork and out at the end.
            dot.scale = SIMD3<Float>(repeating: (1 - 0.45 * k) * min(1, k * 8, (1 - k) * 8))
        }
        var size: Float?
        switch aim.mark {
        case .foe(let id):
            if let c = combatants.first(where: { $0.id == id }), c.isFlying || c.inRoom { size = max(c.stats.radius * 1.7, 0.018) }
        case .breach:
            size = breach?.radius ?? 0.05
        default:
            break
        }
        let k = min(sling.lockTime / 0.14, 1), closing = 1.9 - 0.9 * k * (2 - k)
        let onFloor = size == nil && Layout.inBounds(goal, margin: 0.02)
        if sling.ring.isEnabled != onFloor { sling.ring.isEnabled = onFloor }
        sling.ring.position = SIMD3<Float>(goal.x, 0.002, goal.z)
        let wide = Tuning.shockRadius * (mark == nil ? 1 : closing)
        sling.ring.scale = SIMD3<Float>(wide, 1, wide)
        if sling.reticle.isEnabled != (size != nil) { sling.reticle.isEnabled = size != nil }
        guard let size, let mark else { return }
        let eye = local(viewer().eye)
        sling.reticle.position = mark + simd_normalize(eye - mark) * size
        sling.reticle.scale = SIMD3<Float>(repeating: size * closing)
    }
}

#if DEBUG
extension GameController {
    /// For the checks and the demo: where to draw the pouch back to (board space) so its bot
    /// comes down at `p`.
    func slingDraw(for p: SIMD3<Float>) -> SIMD3<Float> {
        let to = (p - Layout.slingRest).flat
        let power = (simd_length(to) - Tuning.slingNear) / (Tuning.slingFar - Tuning.slingNear)
        let metres = Tuning.slingMinPull + power * (Tuning.slingFullPull - Tuning.slingMinPull)
        return Layout.slingRest - simd_normalize(to) * (metres / max(boardScale, 0.01))
    }
}
#endif

// MARK: - Models

extension Models {
    /// The fork, standing on your core: its origin is the core's. Its lamps are gold, like everything that's for your hands.
    /// Without the model, two posts.
    static func slingFork() -> Entity {
        let root = Entity()
        root.name = "slingFork"
        if let art = Art.instance("Sling") {
            Art.tint(art, to: Palette.gold)
            root.addChild(art)
            return root
        }
        for side: Float in [-1, 1] {
            let tip = Layout.slingTip(side) - Layout.coreSpot(.player)
            add(root, box(0.005, 0.045, 0.005, corner: 0.001), metal(Palette.steel), at: tip - SIMD3<Float>(0, 0.022, 0))
        }
        return root
    }

    /// The pouch the bot sits in, and what you look at to pinch it from your lap.
    static func slingPouch() -> Entity {
        let root = Entity()
        root.name = "slingPouch"
        if let art = Art.instance("SlingPouch") {
            Art.tint(art, to: Palette.gold)
            root.addChild(art)
        } else {
            add(root, box(0.02, 0.013, 0.002, corner: 0.001), matte(Palette.steel), at: SIMD3<Float>(0, 0, 0.0095))
        }
        interactive(root, size: SIMD3<Float>(0.046, 0.042, 0.042))
        return root
    }

    /// Lock-on brackets, radius 1, turned to face you.
    static func slingReticle() -> Entity {
        let root = Entity()
        root.name = "slingReticle"
        root.components.set(BillboardComponent())
        add(root, reticleMesh, glow(Palette.gold), at: .zero)
        return root
    }

    /// Four corners of a square, facing +z.
    private static let reticleMesh: MeshResource = {
        let arm: Float = 0.45, thick: Float = 0.07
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
        var d = MeshDescriptor(name: "slingReticle")
        d.positions = MeshBuffers.Positions(positions)
        d.normals = MeshBuffers.Normals(positions.map { _ in SIMD3<Float>(0, 0, 1) })
        d.primitives = .triangles(indices)
        return (try? MeshResource.generate(from: [d])) ?? box(2, 2, 0.01)
    }()
}
