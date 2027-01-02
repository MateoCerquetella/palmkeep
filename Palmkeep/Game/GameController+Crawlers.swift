import Foundation
import RealityKit
import UIKit
import simd

/// Crawlers: small spider robots that don't want your base, they want your hands. They come over the
/// edge of the board in twos and threes, run for the nearest hand wherever it is, crouch and leap: right
/// off the board if they have to. With no hand in sight they wait for one at your edge. Your robots and
/// guns leave them to you. While one is on a hand that hand does nothing: no flick, no slingshot, no
/// cards. Shake it off, or use your other hand: swat it, crush it between two fingers, or flick it away.
/// Left alone, it burns out.
extension Tuning {
    /// Board units a second: on the march, and after a hand.
    static let crawlerSpeed: Float = 0.11
    static let crawlerChase: Float = 0.155
    /// The leap (metres of your room): at a hand this near straight away, and this much further for every second they've
    /// been after one, as far as this. Pull your hand this far from where it was as they left, and they miss.
    static let crawlerPounce: Float = 0.13
    static let crawlerEager: Float = 0.12
    static let crawlerRange: Float = 0.8
    static let crawlerDodge: Float = 0.25
    /// Crouched before the leap (time to pull your hand away, or flick it), the leap, and what a metre adds to them (seconds).
    static let crawlerCrouch: Float = 0.3
    static let crawlerLeap: Float = 0.3
    static let crawlerFar: Float = 0.6
    /// On your hand: how fast it walks (m/s), how long it digs in at each stop, and when it burns out.
    static let crawlerWalk: Float = 0.07
    static let crawlerBite: ClosedRange<Float> = 0.9...1.6
    static let crawlerHold: Float = 10
    static let crawlersPerHand = 3
    /// A hand that just got rid of them is left alone this long.
    static let crawlerRest: Float = 2.5
    /// Its length on the board at scale 1, and on your hand whatever the board's size (metres).
    static let crawlerLength: Float = 0.024
    static let crawlerOnHand: ClosedRange<Float> = 0.022...0.03

    /// A shake: strokes faster than this (m/s), each turning back on the last, and how many it takes.
    static let shakeSpeed: Float = 0.45
    static let shakeStrokes: Float = 2.5
    /// Your other hand this fast and this near swats one; closing two fingers this near crushes it.
    static let swatSpeed: Float = 0.4
    static let swatReach: Float = 0.04
    static let crushReach: Float = 0.032
    /// How near its path your flicking finger has to pass one.
    static let knockReach: Float = 0.035

    /// The first pack, the next one after the last is dealt with, and what one costs the Rogue AI.
    static let firstCrawlers: Float = 20
    static let crawlersEvery: Float = 30
    static let crawlerCost: Float = 2
}

extension Level {
    /// Crawlers come after your hands from the third mission on.
    var hasCrawlers: Bool { id >= 3 && id != League.levelID }
}

/// What makes a robot a crawler: what it's doing about your hands.
@MainActor
final class Crawler {
    /// Which hand: 0 left, 1 right.
    enum Phase: Equatable { case loose, crouch(Int), leap(Int), on(Int) }

    private(set) var phase = Phase.loose
    /// Seconds in that phase.
    var time: Float = 0
    /// Seconds it's been after a hand.
    var hunt: Float = 0
    /// Where it leapt from and how it stood, where the hand was, and how long it's in the air (world).
    var from = SIMD3<Float>.zero
    var stance = yawRotation(0)
    var aim = SIMD3<Float>.zero
    var flight = Tuning.crawlerLeap
    /// Its spot on the hand: whose finger's line (0 index ... 3 little), and how far past the wrist
    /// toward that fingertip (metres; below 0 it's on the forearm). Where it's walking to on it.
    var finger = 0
    var reach: Float = 0
    var goal: Float = 0
    /// Which way it faces there: 0 the fingertip, pi the elbow.
    var heading: Float = 0
    /// How far round the hand it is from the back of it, and a little of its own (radians).
    var round: Float = 0
    var lean: Float = 0
    /// Seconds left of digging in, and whether that's round a finger.
    var bite: Float = 0
    var onFinger = false

    func enter(_ phase: Phase) {
        self.phase = phase
        time = 0
    }

    /// The hand it's after, or on.
    var hand: Int? {
        switch phase {
        case .loose: return nil
        case .crouch(let i), .leap(let i), .on(let i): return i
        }
    }
    var isOn: Bool { if case .on = phase { true } else { false } }
}

/// A hand being shaken: quick strokes, each turning back on the last.
struct Shake {
    private var stroke = SIMD3<Float>.zero
    private var strokes: Float = 0

    /// One frame. True once it's a real shake, not just a hand on its way somewhere.
    mutating func track(_ velocity: SIMD3<Float>, dt: Float) -> Bool {
        strokes = max(0, strokes - 1.5 * dt)
        let speed = simd_length(velocity)
        guard speed > Tuning.shakeSpeed else { return false }
        let way = velocity / speed
        if simd_dot(way, stroke) < 0.2 {
            strokes += 1
            stroke = way
        }
        return strokes > Tuning.shakeStrokes
    }
}

// MARK: - A hand to climb on

extension HandPose {
    /// What a crawler leaps at, and what swats one: fingertips, knuckles and wrist.
    var touchPoints: [SIMD3<Float>] {
        [thumbTip, indexTip, middleTip, ringTip, littleTip, indexKnuckle, middleKnuckle, ringKnuckle, littleKnuckle, wrist]
    }

    /// The middle of the hand, fingers and all: it moves with a wave and with a flick of the wrist.
    var middle: SIMD3<Float> { (indexKnuckle + littleKnuckle + indexTip + littleTip) * 0.25 }

    /// How far out from the bone the skin is, or the armour over it, on a hand the size of the model's: at the wrist, the knuckles, the
    /// joints after them and the fingertips, and what a metre up the forearm adds (metres; the glove's from tools/assets/own_gloves.py).
    private var girth: (wrist: Float, knuckle: Float, joint: Float, tip: Float, arm: Float) {
        gloved ? (0.0185, 0.0135, 0.0115, 0.0095, 0.28) : (0.02, 0.013, 0.0095, 0.008, 0.1)
    }
    private var size: Float { min(max(simd_distance(indexKnuckle, littleKnuckle) / GloveFit.span, 0.8), 1.25) }

    /// The joints from the wrist to a fingertip, and how far under the skin the bone runs at each (metres).
    private func line(_ finger: Int) -> [(at: SIMD3<Float>, deep: Float)] {
        let knuckle = [indexKnuckle, middleKnuckle, ringKnuckle, littleKnuckle][finger]
        let tip = [indexTip, middleTip, ringTip, littleTip][finger]
        // ARKit's two joints in between, when it gave us the whole hand (the outline starts with the thumb).
        let between = outline.count > finger + 1 ? Array(outline[finger + 1].suffix(3).dropLast()) : []
        let girth = girth, size = size
        return [(wrist, girth.wrist * size), (knuckle, girth.knuckle * size)] + between.map { (at: $0, deep: girth.joint * size) }
            + [(tip, girth.tip * size)]
    }

    /// How far past the wrist a finger's tip is, and its knuckle.
    func tipReach(_ finger: Int) -> Float {
        let line = line(finger)
        return zip(line, line.dropFirst()).reduce(0) { $0 + simd_distance($1.0.at, $1.1.at) }
    }
    func knuckleReach(_ finger: Int) -> Float {
        let line = line(finger)
        return simd_distance(line[0].at, line[1].at)
    }

    private func bone(_ finger: Int, _ reach: Float) -> (at: SIMD3<Float>, deep: Float) {
        if reach < 0 {
            // Up the forearm, thicker toward the elbow.
            let elbow = forearm ?? wrist - (middleKnuckle - wrist)
            return (wrist - simd_normalize(elbow - wrist) * reach, (girth.wrist - girth.arm * reach) * size)
        }
        let line = line(finger)
        var left = reach
        for (a, b) in zip(line, line.dropFirst()) {
            let length = max(simd_distance(a.at, b.at), 1e-5)
            if left <= length { return (lerp(a.at, b.at, left / length), a.deep + (b.deep - a.deep) * left / length) }
            left -= length
        }
        return line[line.count - 1]
    }

    /// The way the bone runs there, toward the fingertip: over a crawler's own length, so it bends over a joint.
    func boneWay(_ finger: Int, _ reach: Float) -> SIMD3<Float> {
        let ahead = min(reach + 0.009, tipReach(finger))
        return simd_normalize(bone(finger, ahead).at - bone(finger, ahead - 0.018).at)
    }

    /// The side of a bone that the back of the hand is on (on one hand, the palm: all it has to do is
    /// stay put as the hand turns and the fingers curl).
    private func back(of way: SIMD3<Float>) -> SIMD3<Float> {
        let ahead = simd_normalize(middleKnuckle - wrist)
        var side = littleKnuckle - indexKnuckle
        side = simd_normalize(side - ahead * simd_dot(side, ahead))
        let up = simd_cross(ahead, side)
        let curl = atan2(simd_dot(way, up), simd_dot(way, ahead))
        let back = up * cos(curl) - ahead * sin(curl)
        return simd_normalize(back - way * simd_dot(back, way))
    }

    /// A slice across the hand where a finger's line meets it. Past the knuckles it's round. The palm is a slab with round edges, from the
    /// index finger's side to the little finger's: round one bone in there you'd be inside your hand.
    private struct Slice {
        /// The bone, and how far out the skin is.
        var at: SIMD3<Float>
        let deep: Float
        let back: SIMD3<Float>
        let side: SIMD3<Float>
        /// How far the slab goes on toward `side`, and the other way.
        var flats: (Float, Float) = (0, 0)

        /// Along the skin from the middle of the back to the middle of the palm, that way round.
        func half(_ flat: Float) -> Float { 2 * flat + .pi * deep }

        /// How far along it an angle is. Near the middle of either side it's what it would be round a bone: a little is a little.
        func along(_ angle: Float, _ flat: Float) -> Float {
            let near: Float = 0.6
            if angle <= near { return angle * deep }
            if angle >= .pi - near { return half(flat) - (.pi - angle) * deep }
            return near * deep + (angle - near) / (.pi - 2 * near) * (half(flat) - 2 * near * deep)
        }

        /// Where that is on the skin, and the way out of it.
        func skin(_ round: Float) -> (at: SIMD3<Float>, up: SIMD3<Float>) {
            let round = shortWay(from: 0, to: round)
            let flat = round < 0 ? flats.1 : flats.0, out = round < 0 ? -side : side
            let s = along(abs(round), flat)
            if s < flat { return (at + out * s + back * deep, back) }
            if s > half(flat) - flat { return (at + out * (half(flat) - s) - back * deep, -back) }
            let turn = (s - flat) / deep
            let up = back * cos(turn) + out * sin(turn)
            return (at + out * flat + up * deep, up)
        }
    }

    private func slice(_ finger: Int, _ reach: Float) -> Slice {
        let bone = bone(finger, reach), way = boneWay(finger, reach), back = back(of: way), side = simd_cross(way, back)
        let knuckle = max(knuckleReach(finger), 1e-4), k = min(max(reach / knuckle, 0), 1)
        // Gone a finger's width past the knuckles.
        let slab = min(max(1 - (reach - knuckle) / 0.012, 0), 1)
        guard slab > 0 else { return Slice(at: bone.at, deep: bone.deep, back: back, side: side) }
        // A palm is nearly as wide all the way down as at the knuckles; a wrist and the arm behind it only a little flat.
        var across = side, off: Float = 0
        let wide = simd_distance(littleKnuckle, indexKnuckle) / 2 * min(0.3 + 1.55 * k, 1)
        if reach > 0 {
            // Cut along the row of knuckles: the outer fingers' lines fan out, and square to them it would miss the hand's edges.
            let row = littleKnuckle - indexKnuckle, flat = simd_normalize(row - back * simd_dot(row, back))
            across = simd_normalize((simd_dot(flat, side) < 0 ? -flat : flat) * slab + side * (1 - slab))
            off = simd_dot(bone.at - lerp(wrist, (indexKnuckle + littleKnuckle) / 2, k), across)
        }
        var slice = Slice(at: bone.at, deep: bone.deep, back: back, side: across, flats: (max(wide - off, 0) * slab, max(wide + off, 0) * slab))
        // A glove's back is flat, however your knuckles lie under it.
        if gloved, reach > 0 { slice.at += back * simd_dot(lerp(wrist, middleKnuckle, k) - bone.at, back) * slab }
        return slice
    }

    /// Where a crawler stands on that line `round` the hand from its back, and the way out of the skin there.
    func footing(_ finger: Int, _ reach: Float, round: Float) -> (at: SIMD3<Float>, up: SIMD3<Float>) { slice(finger, reach).skin(round) }

    /// How far round the side facing `eye` is, for one that's `now` there. Nil looking along the bone, where there's no telling.
    func roundFacing(_ eye: SIMD3<Float>, _ finger: Int, _ reach: Float, from now: Float = 0) -> Float? {
        let way = boneWay(finger, reach), slice = slice(finger, reach)
        let to = eye - slice.at
        let out = to - way * simd_dot(to, way)
        guard simd_length(out) > 0.25 * simd_length(to) else { return nil }
        let facing = atan2(simd_dot(out, slice.side), simd_dot(out, slice.back))
        // You see all of a flat side from anywhere over it: it stays on the one it's on till you're well round to the other.
        let mine: Float = cos(now) < 0 ? .pi : 0
        let seen = abs(shortWay(from: mine, to: facing)) < 1.75 ? mine : mine + .pi
        return facing + shortWay(from: facing, to: seen) * min((slice.flats.0 + slice.flats.1) / (2 * slice.deep), 1)
    }

    /// From one side to another by whichever edge is nearer (radians, less than zero the other way round).
    func wayRound(_ finger: Int, _ reach: Float, from a: Float, to b: Float) -> Float {
        let slice = slice(finger, reach), whole = slice.half(slice.flats.0) + slice.half(slice.flats.1)
        func place(_ round: Float) -> Float {
            let round = shortWay(from: 0, to: round)
            return round < 0 ? -slice.along(-round, slice.flats.1) : slice.along(round, slice.flats.0)
        }
        let on = place(b) - place(a), there = on < 0 ? on + whole : on
        let turn = shortWay(from: a, to: b), ahead = turn < 0 ? turn + 2 * .pi : turn
        return there <= whole - there ? ahead : ahead - 2 * .pi
    }
}

/// The short way round from one angle to another.
private func shortWay(from a: Float, to b: Float) -> Float { atan2(sin(b - a), cos(b - a)) }

extension GameController {
    func handPose(_ i: Int) -> HandPose? { dressed(i == 0 ? tracking.leftHand : tracking.rightHand) }

    /// A hand with its glove on, if you wear them.
    private func dressed(_ pose: HandPose?) -> HandPose? {
        guard var pose, wearsGloves else { return pose }
        pose.gloved = true
        return pose
    }

    /// What each hand is doing this frame, for everything that asks after.
    func trackHands(dt: Float) {
        for i in 0..<2 {
            hands[i].rest = max(0, hands[i].rest - dt)
            hands[i].change = nil
            hands[i].isShaken = false
            guard let pose = handPose(i) else { continue }
            hands[i].reach.add(pose.pinchPoint, at: clock)
            hands[i].change = hands[i].pinch.track(pose.pinchDistance, dt: dt)
            if hands[i].change == .closed { hands[i].closedAt = clock }
            hands[i].palm.add(pose.middle, at: clock)
            hands[i].isShaken = hands[i].shake.track(hands[i].palm.velocity(over: 0.04), dt: dt)
        }
    }

    // MARK: - Where they come from

    /// They come after hands, so only when the game can see yours; never in the tutorial or the first two levels.
    var crawlersCome: Bool {
        guard tracking.handTrackingAvailable, tutorialStep == nil else { return false }
        return lab || siege != nil && !inRush || gauntlet != nil || level.hasCrawlers
    }

    func tickCrawlers() {
        guard crawlersCome else { return }
        if combatants.contains(where: { $0.crawler != nil && $0.isAlive }) {
            nextCrawlers = max(nextCrawlers, battleTime + Tuning.crawlersEvery)
            return
        }
        // Not in the first round of a run, nor the first two waves.
        guard battleTime >= nextCrawlers, (gauntlet?.round ?? 2) >= 2, (siege?.wave ?? 3) >= 3 else { return }
        // Last Stand's waves have no Rogue AI behind them to pay for it.
        if siege != nil || aiAfford(Tuning.crawlerCost) {
            sendCrawlers(level.district == 0 || difficulty == .easy ? 2 : 3)
        } else {
            nextCrawlers = battleTime + 3
        }
    }

    /// Up over one side of the board, about halfway along it.
    @discardableResult
    func sendCrawlers(_ n: Int) -> [Combatant] {
        let side: Float = Bool.random() ? 1 : -1
        let middle = Float.random(in: -0.12...0.02)
        var made: [Combatant] = []
        for k in 0..<n {
            let z = middle + (Float(k) - Float(n - 1) / 2) * 0.036
            let spot = avoidPits(SIMD3<Float>(side * (Layout.halfWidth - 0.022), 0, z), radius: 0.012)
            guard let c = spawn(.scrappers, team: .enemy, at: spot, cardLevel: 1, toughness: level.toughness, count: 1,
                                fromRoom: true, art: "Crawler").first else { continue }
            c.crawler = Crawler()
            c.stats.speed = Tuning.crawlerSpeed
            // Until its own model is in: a scrapper half the size.
            c.stats.scale = Art.has("Crawler") ? 1 : 0.5
            // Off the table is the end of one, whatever the level.
            c.survivedFall = true
            c.healthBar?.holder.position.y = 0.02
            Models.interactive(c.entity, size: SIMD3<Float>(0.03, 0.024, 0.03), center: SIMD3<Float>(0, 0.01, 0), hover: false)
            c.inbound = (from: SIMD3<Float>(side * (Layout.halfWidth + 0.012), -0.02, z), to: spot,
                         time: 0, duration: 0.45 + 0.12 * Float(k), arc: 0.014)
            made.append(c)
        }
        stats.crawlerPacks += 1
        let edge = SIMD3<Float>(side * Layout.halfWidth, 0.03, middle)
        play(.crawlerSkitter, at: edge)
        if stats.crawlerPacks == 1 {
            popup("CRAWLERS", at: edge, style: .callout, tone: .red, detail: "they jump on your hands", life: 2.4)
        }
        return made
    }

    // MARK: - After a hand

    /// The ones on that hand.
    func clinging(to hand: Int) -> [Combatant] { combatants.filter { $0.state == .latched && $0.crawler?.phase == .on(hand) } }

    /// One of them is on that hand: it can't do anything else.
    func isJammed(_ hand: Int) -> Bool { combatants.contains { $0.state == .latched && $0.crawler?.phase == .on(hand) } }

    /// The part of that hand nearest to it (really: in the scene), and how far off that is. Nil out of ARKit's sight.
    private func nearest(of hand: Int, to c: Combatant) -> (at: SIMD3<Float>, off: Float)? {
        guard let pose = handPose(hand) else { return nil }
        let p = c.entity.position(relativeTo: nil)
        return pose.touchPoints.map { (at: $0, off: simd_distance($0, p)) }.min { $0.off < $1.off }
    }

    /// The nearest hand it could go for: with room on it, and not one that just got rid of some.
    private func prey(of c: Combatant) -> (hand: Int, at: SIMD3<Float>, off: Float)? {
        (0..<2).compactMap { i in
            // (One that's crouched to go has its place.)
            let takers = combatants.filter { $0.crawler?.hand == i && ($0.state == .latched || $0.state == .moving) }
            guard hands[i].rest <= 0, takers.count < Tuning.crawlersPerHand, let near = nearest(of: i, to: c) else { return nil }
            return (i, near.at, near.off)
        }.min { $0.off < $1.off }
    }

    /// Loose on the board: it runs to the spot nearest your hand, crouches and leaps. False for one you've hacked, which
    /// fights like any other robot of yours; theirs never go for anything but your hands.
    func stalk(_ c: Combatant, _ crawler: Crawler, dt: Float) -> Bool {
        guard c.team == .enemy else { return false }
        c.target = nil
        setState(c, .moving)
        guard endTimer == nil else {
            c.guarding = true
            return true
        }
        crawler.time += dt
        if case .crouch(let i) = crawler.phase {
            // Down low, facing you, before it goes.
            guard let near = nearest(of: i, to: c), hands[i].rest <= 0, near.off < Tuning.crawlerRange * 1.2 else {
                crawler.enter(.loose)
                return true
            }
            c.guarding = true
            c.squash = Combatant.squashTime * 0.8
            face(c, toward: seen(near.at), rate: 14 * dt)
            if crawler.time >= Tuning.crawlerCrouch * (1 + near.off) { leap(c, crawler, at: i) }
            return true
        }
        let prey = prey(of: c)
        // With no hand to go for: your edge of the board, one side of the core or the other.
        let to = prey.map { seen($0.at) } ?? SIMD3<Float>(c.id % 2 == 0 ? 0.09 : -0.09, 0, Layout.halfDepth)
        let edge: Float = 0.014
        let spot = avoidPits(SIMD3<Float>(min(max(to.x, edge - Layout.halfWidth), Layout.halfWidth - edge), 0,
                                          min(max(to.z, edge - Layout.halfDepth), Layout.halfDepth - edge)), radius: c.stats.radius)
        let there = simd_distance(c.flat, spot.xz) < 0.012
        c.stats.speed = prey == nil ? Tuning.crawlerSpeed : Tuning.crawlerChase
        c.guarding = there
        if there { face(c, toward: prey == nil ? local(viewer().eye) : to, rate: 8 * dt) } else { walk(c, toward: spot, dt: dt) }
        guard let prey else { return true }
        crawler.hunt += dt
        // As near as it'll get, it goes for it from there.
        if prey.off < (there ? Tuning.crawlerRange : min(Tuning.crawlerPounce + Tuning.crawlerEager * crawler.hunt, Tuning.crawlerRange)) {
            crawler.enter(.crouch(prey.hand))
            play(.crawlerSkitter, at: c.position)
        }
        return true
    }

    private func leap(_ c: Combatant, _ crawler: Crawler, at i: Int) {
        guard let pose = handPose(i) else { return }
        crawler.from = c.entity.position(relativeTo: nil)
        crawler.stance = c.entity.orientation(relativeTo: nil)
        // For the nearest part of the hand.
        var best = Float.infinity
        for finger in 0..<4 {
            let tip = pose.tipReach(finger)
            for k in 0..<6 {
                let reach = (tip - 0.012) * Float(k) / 5
                let off = simd_distance(pose.footing(finger, reach, round: 0).at, crawler.from)
                if off < best { (best, crawler.finger, crawler.reach) = (off, finger, reach) }
            }
        }
        crawler.goal = crawler.reach
        crawler.heading = Bool.random() ? 0 : .pi
        crawler.lean = Float.random(in: -0.5...0.5)
        crawler.round = (pose.roundFacing(viewer().eye, crawler.finger, crawler.reach) ?? 0) + crawler.lean
        crawler.aim = pose.footing(crawler.finger, crawler.reach, round: crawler.round).at
        crawler.flight = Tuning.crawlerLeap + Tuning.crawlerFar * simd_distance(crawler.aim, crawler.from)
        crawler.hunt = 0
        crawler.enter(.leap(i))
        c.guarding = false
        setState(c, .latched)
        play(.crawlerSkitter, at: c.position)
    }

    /// Leaping at a hand, or on it: walking up and down it, digging in, and in the end burning out.
    func updateLatched(_ c: Combatant, dt: Float) {
        guard let crawler = c.crawler, let i = crawler.hand else { return setState(c, .moving) }
        crawler.time += dt
        let pose = handPose(i)
        guard crawler.isOn else {
            guard let pose, simd_distance(pose.footing(crawler.finger, crawler.reach, round: crawler.round).at, crawler.aim) < Tuning.crawlerDodge else {
                miss(c)
                return
            }
            if crawler.time >= crawler.flight { latch(c, crawler, on: i) }
            return
        }
        guard crawler.time < Tuning.crawlerHold else {
            burnOut(c, on: i)
            return
        }
        // Out of ARKit's sight it just holds on.
        guard let pose else { return }
        if crawler.bite > 0 {
            if Int(crawler.bite / 0.4) != Int((crawler.bite - dt) / 0.4) {
                effects.sparks(at: c.position, color: Palette.red, count: 3, speed: 0.1)
                play(.crawlerBite, at: c.position)
            }
            crawler.bite -= dt
            if crawler.bite <= 0 { wander(crawler, over: pose, hand: i) }
            return
        }
        let gap = crawler.goal - crawler.reach
        let turning = (gap >= 0 ? 0 : .pi) - crawler.heading
        crawler.heading += min(max(turning, -10 * dt), 10 * dt)
        guard abs(turning) < 0.6 else { return }
        let step = Tuning.crawlerWalk * dt
        if abs(gap) > step {
            crawler.reach += gap > 0 ? step : -step
        } else {
            crawler.reach = crawler.goal
            crawler.bite = .random(in: Tuning.crawlerBite)
            crawler.onFinger = crawler.reach > pose.knuckleReach(crawler.finger) + 0.01
        }
    }

    /// Its next stop: somewhere else on the hand, clear of the others on it.
    private func wander(_ crawler: Crawler, over pose: HandPose, hand i: Int) {
        // The fingers' lines meet at the wrist: that's where it can take another.
        if crawler.reach < 0.004 { crawler.finger = Int.random(in: 0...3) }
        let others = combatants.compactMap(\.crawler).filter { $0 !== crawler && $0.hand == i }
            .map { pose.footing($0.finger, $0.goal, round: 0).at }
        let tip = pose.tipReach(crawler.finger)
        func room(_ reach: Float) -> Float {
            let p = pose.footing(crawler.finger, reach, round: 0).at
            return min(others.map { simd_distance($0, p) }.min() ?? 1, abs(reach - crawler.reach))
        }
        crawler.goal = (0..<4).map { _ in Float.random(in: -0.05...max(tip - 0.012, 0)) }.max { room($0) < room($1) } ?? 0
    }

    /// It has you.
    private func latch(_ c: Combatant, _ crawler: Crawler, on i: Int) {
        let first = !isJammed(i)
        crawler.enter(.on(i))
        crawler.bite = .random(in: Tuning.crawlerBite)
        c.squash = Combatant.squashTime
        hands[i].middle.cancel()
        if isSlinging(i) { dropSling() }
        if carryingHand == i {
            cancelDrag()
            pinchRefused = true
        }
        effects.sparks(at: c.position, color: Palette.red, count: 6, speed: 0.14)
        play(.crawlerLatch, at: c.position)
        guard first else { return }
        hush("CRAWLERS")
        let knows = Prefs.bool(Prefs.freedHand, default: false)
        popup("HAND JAMMED", at: besideWrist(i) ?? c.position + SIMD3<Float>(0, 0.03, 0), style: .callout, tone: .red, detail: knows ? "shake it off" : nil, life: 1.8)
        if !knows { remind(.shake, "SHAKE IT OFF", "or slap it with your other hand", life: Tuning.crawlerHold) }
    }

    /// Every frame, paused or not: the ones at a hand or on it stay with it as it moves.
    func poseCrawlers(dt: Float) {
        guard board != nil, combatants.contains(where: { $0.state == .latched }) else { return }
        let eye = viewer().eye
        let size = min(max(boardScale * Tuning.crawlerLength, Tuning.crawlerOnHand.lowerBound), Tuning.crawlerOnHand.upperBound)
        let grown = size / Tuning.crawlerLength * realMetre
        for c in combatants where c.state == .latched {
            guard let crawler = c.crawler, let i = crawler.hand else { continue }
            guard let pose = dressed(drawnHands[i]) else {
                if crawler.isOn && c.entity.isEnabled { c.entity.isEnabled = false }
                continue
            }
            if !c.entity.isEnabled { c.entity.isEnabled = true }
            // It keeps to the side of your hand you see, running round the edge to it as you turn your hand over.
            if let seen = pose.roundFacing(eye, crawler.finger, crawler.reach, from: crawler.round) {
                let way = pose.wayRound(crawler.finger, crawler.reach, from: crawler.round, to: seen + crawler.lean)
                crawler.round += min(max(way, -5 * dt), 5 * dt)
            }
            let foot = pose.footing(crawler.finger, crawler.reach, round: crawler.round)
            let way = pose.boneWay(crawler.finger, crawler.reach)
            let ahead = way * cos(crawler.heading) + simd_cross(foot.up, way) * sin(crawler.heading)
            var at = foot.at
            var stance = basisRotation(x: simd_cross(foot.up, ahead), y: foot.up, z: ahead)
            var k: Float = 1
            if !crawler.isOn {
                k = min(crawler.time / crawler.flight, 1)
                at = lerp(crawler.from, foot.at, k) + SIMD3<Float>(0, sin(k * .pi) * (0.03 + 0.2 * simd_distance(crawler.from, crawler.aim)), 0)
                stance = simd_slerp(crawler.stance, stance, k * k)
            }
            c.position = seen(at)
            c.entity.setOrientation(stance, relativeTo: nil)
            c.entity.scale = SIMD3<Float>(repeating: 1 + (grown - 1) * k)
        }
    }

    // MARK: - Getting rid of them

    /// What your hands do about the ones on them.
    func fightCrawlers() {
        let jammed = isJammed(0) || isJammed(1)
        if jammed != handJammed { handJammed = jammed }
        for i in 0..<2 where isJammed(i) {
            let moving = hands[i].palm.velocity(over: 0.05)
            if hands[i].isShaken {
                shakeOff(i, along: moving)
                continue
            }
            guard let other = handPose(1 - i) else { continue }
            let swing = hands[1 - i].palm.velocity(over: 0.05) - moving
            for c in clinging(to: i) {
                let p = c.entity.position(relativeTo: nil)
                if hands[1 - i].change == .closed, simd_distance(other.pinchPoint, p) < Tuning.crushReach {
                    letGo(c)
                    kill(c, by: nil)
                    freed(1, "CRUSHED", from: i, at: c.position)
                } else if simd_length(swing) > Tuning.swatSpeed, other.touchPoints.contains(where: { simd_distance($0, p) < Tuning.swatReach }) {
                    throwOff(c, along: swing, power: min(max(simd_length(swing) * 1.8, 1.4), 2.4))
                    play(.punch, at: c.position)
                    freed(1, "SWATTED", from: i, at: c.position)
                }
            }
        }
    }

    /// All of them off that hand at once, the way it was going.
    private func shakeOff(_ i: Int, along way: SIMD3<Float>) {
        let off = clinging(to: i)
        for c in off { throwOff(c, along: rotateY(way, by: .random(in: -0.5...0.5)), power: 1.9) }
        hands[i].shake = Shake()
        play(.whoosh, at: off[0].position)
        freed(off.count, "SHAKEN OFF", from: i, at: off[0].position)
    }

    /// A flick at one on your other hand, anywhere from the thumb the finger left to where it is by
    /// now: off it goes, and it costs no charge.
    func flickOff(hand i: Int, from thumb: SIMD3<Float>, to tip: SIMD3<Float>, velocity: SIMD3<Float>) -> Bool {
        let sweep = tip - thumb
        let near = clinging(to: i).map { c -> (c: Combatant, off: Float) in
            let p = c.entity.position(relativeTo: nil)
            let k = min(max(simd_dot(p - thumb, sweep) / max(simd_length_squared(sweep), 1e-6), 0), 1)
            return (c, simd_distance(p, thumb + sweep * k))
        }.min { $0.off < $1.off }
        guard let near, near.off < Tuning.knockReach else { return false }
        knockOff(near.c, along: velocity)
        return true
    }

    /// Flicked, or tapped with your free hand.
    func knockOff(_ c: Combatant, along way: SIMD3<Float>) {
        guard let i = c.crawler?.hand else { return }
        throwOff(c, along: way, power: 2.2)
        effects.sparks(at: c.position, color: Palette.gold, count: 6, speed: 0.2)
        play(.flick, at: c.position)
        freed(1, "KNOCKED OFF", from: i, at: c.position)
    }

    /// Off the hand, on its feet and its own size again.
    private func letGo(_ c: Combatant) {
        c.crawler?.enter(.loose)
        c.entity.isEnabled = true
        c.entity.scale = .one
        c.entity.orientation = facing(c.entity.orientation.act(SIMD3<Float>(0, 0, 1)))
    }

    private func throwOff(_ c: Combatant, along way: SIMD3<Float>, power: Float) {
        letGo(c)
        let dir = (board?.convert(direction: way, from: root) ?? way).flat
        launch(c, along: simd_length(dir) > 1e-4 ? simd_normalize(dir) : SIMD3<Float>(0, 0, -1), power: power)
    }

    /// Your hand had gone by the time it got there.
    private func miss(_ c: Combatant) {
        letGo(c)
        c.velocity = c.entity.orientation.act(SIMD3<Float>(0, 0, 0.08))
        c.spin = SIMD3<Float>(8, 0, 0)
        c.bowled = []
        c.age = 0
        setState(c, .airborne)
    }

    private func burnOut(_ c: Combatant, on i: Int) {
        if c.entity.isEnabled {
            letGo(c)
            kill(c, by: nil)
        } else {
            // On a hand that's out of sight: gone with no fuss.
            c.entity.removeFromParent()
            setState(c, .dead)
        }
        clear(i)
    }

    /// The last one's off that hand: it gets a rest from them, and the film of how to do it goes.
    private func clear(_ i: Int) {
        guard !isJammed(i) else { return }
        hands[i].rest = Tuning.crawlerRest
        for p in popups where p.lesson == .shake { removePopup(p.id) }
    }

    private func freed(_ n: Int, _ word: String, from i: Int, at p: SIMD3<Float>) {
        stats.crawlers += n
        if !Prefs.bool(Prefs.freedHand, default: false) { UserDefaults.standard.set(true, forKey: Prefs.freedHand) }
        clear(i)
        hitStop(0.06)
        popup(n > 1 ? "\(word) ×\(n)" : word, at: p + SIMD3<Float>(0, 0.03, 0), style: .callout, tone: .cyan, life: 1)
    }

    /// The fight's over: they let go of your hands.
    func clearHands() {
        for c in combatants where c.state == .latched {
            letGo(c)
            kill(c, by: nil)
        }
        pinchRefused = false
        handJammed = false
    }

    // MARK: - What a jammed hand can't do

    /// The hand behind the system's pinch: whichever closed last, just now. Nil if neither did.
    var pinchingHand: Int? {
        [0, 1].filter { handPose($0) != nil && clock - hands[$0].closedAt < 1 }.max { hands[$0].closedAt < hands[$1].closedAt }
    }

    /// Picking something up with a jammed hand does nothing, until it lets go and pinches again.
    func refusesPinch() -> Bool {
        if pinchRefused || clock - slammedAt < Tuning.slamDeaf { return true }
        guard let i = pinchingHand, isJammed(i) else { return false }
        pinchRefused = true
        jamHint(i)
        return true
    }

    /// The same for a tap, which is over as soon as it's made.
    func refusesTap() -> Bool {
        if clock - slammedAt < Tuning.slamDeaf { return true }
        guard let i = pinchingHand, isJammed(i) else { return false }
        jamHint(i)
        return true
    }

    /// Notes whose hand a card is in.
    func noteCarryingHand() { carryingHand = pinchingHand }

    /// Why nothing happened, by that hand.
    func jamHint(_ i: Int) {
        guard clock - lastJamHint > 1.6, let p = besideWrist(i) else { return }
        lastJamHint = clock
        popup("HAND JAMMED", at: p, style: .callout, tone: .red, detail: "shake it off", life: 1.2)
        play(.nope, at: p)
    }

    /// Where a label about that hand goes: out beside it as you see it (over the hand, the fingers hide it), and nearer to you, in
    /// front of what stands on the board.
    func besideWrist(_ i: Int) -> SIMD3<Float>? {
        guard let pose = handPose(i) else { return nil }
        let toYou = viewer().eye - pose.wrist, far = simd_length(toYou)
        let right = simd_cross(SIMD3<Float>(0, 1, 0), toYou)
        guard far > 1e-3, simd_length(right) > 1e-3 else { return seen(pose.wrist) }
        let out = simd_normalize(right) * (i == 0 ? -0.13 : 0.13)
        return seen(pose.wrist + out + toYou / far * min(0.12, far * 0.3) + SIMD3<Float>(0, 0.05, 0))
    }
}
