// Crawlers: small robots that climb on your hands and jam them, played with simulated hands.
import Foundation
import RealityKit
import simd

extension HandPose {
    private func mapped(_ to: (SIMD3<Float>) -> SIMD3<Float>) -> HandPose {
        var pose = self
        let joints: [WritableKeyPath<HandPose, SIMD3<Float>>] = [
            \.wrist, \.thumbTip, \.indexTip, \.middleTip, \.ringTip, \.littleTip,
            \.indexKnuckle, \.middleKnuckle, \.ringKnuckle, \.littleKnuckle,
        ]
        for joint in joints { pose[keyPath: joint] = to(self[keyPath: joint]) }
        pose.forearm = forearm.map(to)
        pose.outline = outline.map { $0.map(to) }
        return pose
    }

    /// The whole hand somewhere else.
    func moved(_ by: SIMD3<Float>) -> HandPose { mapped { $0 + by } }

    /// The hand rolled over about its own length, as you'd turn it to look at the other side.
    func rolled(_ angle: Float) -> HandPose {
        let q = simd_quatf(angle: angle, axis: simd_normalize(middleKnuckle - wrist))
        return mapped { q.act($0 - wrist) + wrist }
    }

    /// Whether `p` is in the flesh of the palm: between its two outer bones, and not as far out as its skin.
    func isInside(_ p: SIMD3<Float>) -> Bool {
        let way = simd_normalize(middleKnuckle - wrist), row = littleKnuckle - indexKnuckle
        let side = simd_normalize(row - way * simd_dot(row, way))
        let k = simd_dot(p - wrist, way) / simd_distance(middleKnuckle, wrist)
        let edges = [indexKnuckle, littleKnuckle].map { simd_dot($0 - wrist, side) * k }, x = simd_dot(p - wrist, side)
        return k > 0.2 && k < 1 && x > edges.min()! && x < edges.max()! && abs(simd_dot(p - wrist, simd_cross(way, side))) < 0.0105
    }

    /// How far `p` is from the nearest bone.
    func gap(to p: SIMD3<Float>) -> Float {
        var least = Float.infinity
        for chain in outline + [[wrist, forearm ?? wrist]] {
            for (a, b) in zip(chain, chain.dropFirst()) {
                let way = b - a
                let k = min(max(simd_dot(p - a, way) / max(simd_dot(way, way), 1e-9), 0), 1)
                least = min(least, simd_distance(p, a + way * k))
            }
        }
        return least
    }
}

@MainActor
extension World {
    /// A whole hand, relaxed, its fingertips round board point `p`.
    func open(_ p: SIMD3<Float>) -> HandPose {
        var pose = HandPose(flickAt: world(p), loaded: false).withOutline()
        pose.forearm = pose.wrist + SIMD3(0, 0.05, 0.22)
        return pose
    }

    /// Hands held where they are, so many seconds or until something's happened.
    func keep(left: HandPose? = nil, right: HandPose? = nil, for seconds: Float, until done: () -> Bool = { false }) {
        for _ in 0..<max(1, Int(seconds / dt)) where !done() { step(left: left, right: right) }
    }

    /// Crawlers up on the deck round board point `p`.
    func crawlers(_ n: Int, by p: SIMD3<Float>, left: HandPose? = nil, right: HandPose? = nil) -> [Combatant] {
        let made = game.sendCrawlers(n)
        keep(left: left, right: right, for: 2) { made.allSatisfy { $0.inbound == nil } }
        for (k, c) in made.enumerated() { c.position = p + SIMD3((Float(k) - Float(n - 1) / 2) * 0.02, 0, 0) }
        return made
    }

    /// Crawlers on your right hand, over board point `p`: they get there by themselves.
    func jam(_ n: Int = 1, over p: SIMD3<Float>) -> (on: [Combatant], hand: HandPose) {
        let hand = open(p + SIMD3(0, 0.035, 0))
        let made = crawlers(n, by: p)
        keep(right: hand, for: 5) { game.clinging(to: 1).count == n }
        return (made, hand)
    }

    func says(_ text: String) -> Bool { game.popups.contains { $0.text.hasPrefix(text) } }
}

/// A palm is a slab, not a bundle of sticks: what's on it is never in it, wherever you look from and however it gets round.
@MainActor
func crawlerFooting() {
    print("Crawlers' footing")
    let w = World()
    w.setUp(level: 5)
    let bent = HandPose(flickAt: SIMD3(0, 1, 0), loaded: false).withOutline(), flat = HandPose(palmAt: SIMD3(0, 0.12, 0.1), up: false, in: w).withOutline()
    var gloved = flat
    gloved.gloved = true
    for (name, hand) in [("a bent hand", bent), ("a flat hand", flat), ("a glove", gloved)] {
        var sunk = 0, leap: Float = 0, facing = true, stays = true, near = true
        for finger in 0..<4 {
            let knuckle = hand.knuckleReach(finger), tip = hand.tipReach(finger)
            for reach in stride(from: Float(-0.05), to: tip - 0.012, by: 0.004) {
                var last = hand.footing(finger, reach, round: -.pi).at
                for k in 1...314 {
                    let p = hand.footing(finger, reach, round: -.pi + Float(k) * 0.02).at
                    // (At the knuckles a curled finger turns down out of it.)
                    if reach < knuckle - 0.009, hand.isInside(p) { sunk += 1 }
                    (leap, last) = (max(leap, simd_distance(p, last)), p)
                }
                // Your eye all the way round it, and it on either side.
                let way = hand.boneWay(finger, reach), top = hand.footing(finger, reach, round: 0)
                for k in 0..<24 {
                    let out = simd_quatf(angle: Float(k) * .pi / 12, axis: way).act(top.up)
                    for now: Float in [0, .pi] {
                        guard let seen = hand.roundFacing(top.at + out * 0.4, finger, reach, from: now) else { facing = false; continue }
                        let foot = hand.footing(finger, reach, round: seen)
                        if simd_dot(foot.up, out) < cos(1.85) { facing = false }
                        if reach > knuckle * 0.7, reach < knuckle, now == 0, simd_dot(top.up, out) > 0.05, abs(seen) > 0.001 { stays = false }
                    }
                }
            }
            // Turned over, the outer two fingers' go round their own edge, not the whole hand.
            if finger == 0 || finger == 3 {
                let way = hand.wayRound(finger, 0.05, from: 0, to: .pi)
                let across = (0...20).map { simd_distance(hand.footing(finger, 0.05, round: way * Float($0) / 20).at, hand.footing(finger, 0.05, round: 0).at) }
                near = near && across.max()! < 0.045
            }
        }
        check(sunk == 0, "on \(name) they're never in the palm (\(sunk) places)")
        check(leap < 0.0045, "and there are no gaps on the way round (\(leap * 1000) mm at most)")
        check(facing && stays, "they're on a side you can see, and stay there while you can")
        check(near, "one by an edge goes round that edge")
    }

    // The same with a real one, on a hand that turns over.
    let g = w.game
    w.tracking.injectHandsAuthorized(true)
    defer { w.tracking.injectHandsAuthorized(false) }
    g.ai.enabled = false
    w.fight()
    w.quiet()
    let c = w.crawlers(1, by: SIMD3(0, 0, 0.06))[0]
    w.keep(right: flat, for: 6) { g.isJammed(1) }
    guard g.isJammed(1), let crawler = c.crawler else { return check(false, "one gets on a flat hand") }
    (crawler.finger, crawler.reach, crawler.goal, crawler.lean, crawler.bite) = (2, 0.05, 0.05, 0, 100)
    w.keep(right: flat, for: 1)
    func height(_ pose: HandPose) -> Float { c.entity.position(relativeTo: nil).y - lerp(pose.wrist, pose.middleKnuckle, 0.55).y }
    let before = height(flat)
    var sunk = 0, over = flat
    for k in 1...Int(1.6 / dt) {
        over = flat.rolled(min(Float(k) * dt, 1) * .pi)
        w.step(right: over)
        if over.isInside(c.entity.position(relativeTo: nil)) { sunk += 1 }
    }
    check(before > 0.012 && height(over) > 0.012 && sunk == 0,
          "turn your hand over and it runs round the edge to the top again (\(before * 1000) mm, then \(height(over) * 1000) mm over the bone, \(sunk) frames in it)")
}

@MainActor
func crawlerChecks() {
    print("Crawlers")
    let w = World()
    let g = w.game
    defer {
        w.tracking.injectHandsAuthorized(false)
        g.difficulty = .normal
    }
    let up = SIMD3<Float>(0, 1, 0)

    // When they come.
    w.setUp(level: 5)
    check(!g.crawlersCome, "without hand tracking there are none")
    w.tracking.injectHandsAuthorized(true)
    let levels = (1...4).filter { w.setUp(level: $0); return g.crawlersCome }
    check(levels == [3, 4], "they start at level 3 (\(levels))")
    w.idle(2)
    check(g.unitStock["Crawler"]?.count == 3, "a pack is built during the brief")
    g.tutorialStep = 0
    check(!g.crawlersCome, "never in the tutorial")
    g.tutorialStep = nil
    for (level, difficulty, n) in [(3, Difficulty.normal, 2), (6, .easy, 2), (6, .normal, 3)] {
        g.difficulty = difficulty
        w.setUp(level: level)
        g.ai.enabled = false
        w.fight()
        w.quiet()
        g.nextCrawlers = Tuning.firstCrawlers
        g.battleTime = Tuning.firstCrawlers - 0.1
        g.ai.energy = Tuning.crawlerCost - 0.5
        w.idle(0.5)
        let broke = w.enemies.count
        g.ai.energy = 6
        w.idle(3.5)
        let pack = w.enemies.filter { $0.crawler != nil }
        check(broke == 0 && pack.count == n && g.ai.energy == 6 - Tuning.crawlerCost,
              "level \(level) on \(difficulty.rawValue): \(n) of them once the Rogue AI can pay (\(broke), then \(pack.count))")
        check(w.says("CRAWLERS") && g.nextCrawlers > g.battleTime + Tuning.crawlersEvery - 0.1, "it says so, and no more come while they're about")
    }
    g.difficulty = .normal

    // With no hand in sight they come to your edge and wait for one. Your base is nothing to them.
    w.quiet()
    let base = g.combatants.filter { $0.team == .player && $0.isStructure }
    let whole = base.map(\.hp)
    let pair = g.sendCrawlers(2)
    check(pair.count == 2 && pair.allSatisfy { abs($0.inbound?.from.x ?? 0) > Layout.halfWidth },
          "they come up over the side of the board")
    check(ProcessInfo.processInfo.environment["NO_ART"] == "1"
          || pair.allSatisfy { $0.visual.findEntity(named: "asset:Crawler") != nil && $0.stats.scale == 1 }, "they're their own model, full size")
    var swung = false, shot = false
    for _ in 0..<Int(15 / dt) {
        w.step()
        swung = swung || pair.contains { $0.state == .attacking || $0.target != nil }
        shot = shot || g.combatants.contains { $0.team == .player && $0.target?.crawler != nil }
    }
    check(pair.allSatisfy { $0.isAlive && $0.position.z > Layout.halfDepth - 0.05 && $0.guarding }, "with no hand in sight they wait at your edge")
    check(!swung && base.map(\.hp) == whole, "and never touch your base")
    check(!shot && pair.allSatisfy { $0.hp == $0.maxHP }, "and your guns leave them to you")
    for c in pair { (c.maxHP, c.hp) = (1e6, 1e6) }
    // One out of reach: they stay on the board, at the spot nearest it.
    let far = w.open(SIMD3(-1.25, 0.3, 0.2))
    w.keep(right: far, for: 4)
    check(!g.isJammed(1) && pair.allSatisfy { $0.isAlive && $0.position.x < 0.08 - Layout.halfWidth && $0.guarding }, "a hand out of reach has them waiting at the edge nearest it")
    // One in your lap, off the board altogether.
    let lap = w.open(SIMD3(0.05, -0.12, Layout.halfDepth + 0.36))
    var waited: Float = 0
    while waited < 8 && g.clinging(to: 1).count < 2 {
        w.step(right: lap)
        waited += dt
    }
    check(g.clinging(to: 1).count == 2 && waited < 5, "a hand in your lap they leap at from the edge (after \(waited) s)")
    check(pair.allSatisfy { ($0.crawler?.flight ?? 0) > 0.45 }, "a long leap takes longer, so you see it coming (\(pair.map { $0.crawler?.flight ?? 0 }) s)")
    check(base.map(\.hp) == whole, "still not a scratch on your base")

    // High over the middle of the board.
    w.quiet()
    let above = w.open(SIMD3(0, 0.4, 0))
    let jumper = w.crawlers(1, by: SIMD3(0.15, 0, -0.2), right: above)[0]
    w.keep(right: above, for: 6) { g.isJammed(1) }
    check(g.isJammed(1) && jumper.state == .latched, "a hand high over the board they get to as well")
    // Pulled away while one's in the air.
    w.quiet()
    let still = w.crawlers(1, by: SIMD3(0, 0, 0.3), right: lap)[0]
    w.keep(right: lap, for: 6) { if case .leap? = still.crawler?.phase { true } else { false } }
    w.keep(right: lap, for: 0.15)
    w.keep(right: lap.moved(SIMD3(0.3, 0.05, 0.05)), for: 1.5)
    check(!g.isJammed(1) && (still.state == .falling || !still.isAlive), "pull it away from a long leap and it ends on your floor")

    // After a hand.
    w.quiet()
    UserDefaults.standard.removeObject(forKey: Prefs.freedHand)
    let rest = w.open(SIMD3(0.02, 0.035, 0.05))
    let hunter = w.crawlers(1, by: SIMD3(-0.16, 0, -0.06))[0]
    var phases: [Crawler.Phase] = []
    var chase: Float = 0
    while chase < 6 && !g.isJammed(1) {
        w.step(right: rest)
        chase += dt
        if let phase = hunter.crawler?.phase, phase != phases.last { phases.append(phase) }
    }
    check(phases == [.loose, .crouch(1), .leap(1), .on(1)] && chase > 0.6 && chase < 3,
          "it runs at your hand, crouches, leaps and has it (\(phases), \(chase) s)")
    check(w.says("HAND JAMMED") && !g.isJammed(0) && !hunter.isTargetable, "and the game says so")
    // (Your right one: out to its right.)
    let wrist = g.handPose(1)!.wrist, right = simd_normalize(simd_cross(wrist - g.viewer().eye, SIMD3<Float>(0, 1, 0)))
    let label = g.besideWrist(1).map { w.world($0) } ?? wrist
    check(simd_dot(label - wrist, right) > 0.1, "beside your wrist, not over your fingers (\(label - wrist))")
    // (From here your right tower stands in the way of a label at your wrist.)
    let eye = w.local(g.viewer().eye), spot = w.local(label), tower = Layout.turretSpot(.player, lane: 2)
    let past = lerp(spot, eye, (tower.z - spot.z) / (eye.z - spot.z))
    check(past.y > 0.15 || abs(past.x - tower.x) > 0.08, "and nothing on the board stands in front of it (\(past - tower))")
    func film() -> Bool { g.popups.contains { $0.style == .hint && $0.lesson == .shake } }
    check(film(), "the first time, with a film of how to get it off")
    for k in 0..<Int(1.5 / dt) where g.isJammed(1) { w.step(right: rest.moved(SIMD3(0.05 * sin(Float(k) * dt * 8 * .pi), 0, 0))) }
    check(!g.isJammed(1) && !film(), "it's off, and so is the film")
    w.quiet()
    _ = w.crawlers(1, by: SIMD3(-0.05, 0, 0))
    w.keep(right: rest, for: 6) { g.isJammed(1) }
    check(g.isJammed(1) && !film(), "from then on you know")

    // Two packs at once after one hand (Room Lab's button does that): there's room for three.
    w.quiet()
    let mob = w.crawlers(5, by: SIMD3(-0.06, 0, 0))
    for (k, one) in mob.enumerated() { one.position = SIMD3(Float(k) * 0.03 - 0.05, 0, 0.05) }
    var together = 0
    w.keep(right: rest, for: 4) {
        together = max(together, mob.filter { $0.state == .latched }.count)
        return false
    }
    check(together == Tuning.crawlersPerHand, "five after one hand, and only \(Tuning.crawlersPerHand) go for it (\(together))")

    // On it, wherever it goes.
    w.quiet()
    let c = w.crawlers(1, by: SIMD3(-0.05, 0, 0))[0]
    w.keep(right: rest, for: 6) { g.isJammed(1) }
    var least = Float.infinity, most: Float = 0, walked: Set<Int> = []
    for k in 0..<Int(6 / dt) {
        let t = Float(k) * dt
        let pose = rest.moved(SIMD3(0.1 * sin(t * 2.5), 0.06 - 0.06 * cos(t * 1.7), 0.05 * sin(t * 2)))
        w.step(right: pose)
        let gap = pose.gap(to: c.entity.position(relativeTo: nil))
        (least, most) = (min(least, gap), max(most, gap))
        walked.insert(Int((c.crawler!.reach * 100).rounded()))
    }
    check(g.isJammed(1) && least > 0.005 && most < 0.035, "it stays on your skin as your hand moves (\(least * 1000) to \(most * 1000) mm off the bone)")
    check(walked.count > 3, "walking about on it (\(walked.sorted()) cm past the wrist)")
    let size = c.entity.scale.x * g.boardScale * Tuning.crawlerLength
    check(size > 0.0219 && size < 0.0301, "\(size * 1000) mm long there")
    g.paused = true
    let lifted = rest.moved(SIMD3(-0.15, 0.1, 0.05))
    w.step(right: lifted)
    check(lifted.gap(to: c.entity.position(relativeTo: nil)) < 0.035, "with the game paused it still rides along")
    g.paused = false
    w.step()
    check(!c.entity.isEnabled && g.isJammed(1), "a hand out of sight hides it")
    w.step(right: rest)
    check(c.entity.isEnabled && rest.gap(to: c.entity.position(relativeTo: nil)) < 0.035, "and it's still there when the hand is back")
    w.keep(right: rest, for: Tuning.crawlerHold)
    check(!g.isJammed(1) && !c.isAlive, "left alone, it burns out")

    // Boards of every size: the same crawler on your hand.
    for board: Float in [0.5, 2.2] {
        w.setUp(level: 4)
        g.setBoardSize(board)
        g.ai.enabled = false
        w.fight()
        w.quiet()
        let (on, hand) = w.jam(over: SIMD3(0, 0, 0.05))
        w.step(right: hand)
        let long = on[0].entity.scale.x * board * Tuning.crawlerLength
        check(g.isJammed(1) && long > 0.0219 && long < 0.0301, "a board at \(board): \(long * 1000) mm long on your hand")
    }

    // What a jammed hand can't do.
    w.setUp(level: 4)
    g.setBoardSize(1)
    g.ai.enabled = false
    w.fight()
    w.quiet()
    let robot = w.target(.scrappers, at: SIMD3(0.12, 0, 0.05), count: 1)[0]
    /// One hand snaps its middle finger to the right beside that robot; the other stays where it is.
    func snap(_ i: Int, other: HandPose?) {
        let near = w.world(robot.aimPoint + SIMD3(-0.02, 0, 0)), way = w.board.convert(direction: SIMD3(1, 0, 0), to: nil)
        func hands(_ pose: HandPose) { w.step(left: i == 0 ? pose : other, right: i == 1 ? pose : other) }
        for _ in 0..<70 { hands(HandPose(flickAt: near, loaded: true).withOutline()) }
        for k in 1...6 { hands(HandPose(flickAt: near + way * (0.02 * Float(k)), loaded: false).withOutline()) }
    }
    var jam = w.jam(over: SIMD3(-0.12, 0, 0.1))
    w.keep(right: jam.hand, for: 1.8)
    let charges = g.flickCharges
    snap(1, other: nil)
    check(g.isJammed(1) && robot.state != .airborne && g.flickCharges == charges && w.says("HAND JAMMED"), "a jammed hand can't flick, and it costs nothing")
    w.keep(right: jam.hand, for: 1)
    snap(0, other: jam.hand)
    check(robot.flicked && g.flickCharges == charges - 1, "your other hand still can")

    w.quiet()
    jam = w.jam(over: SIMD3(0, 0, 0.1))
    w.keep(right: jam.hand, for: 0.8)
    w.takeBot()
    check(g.isJammed(1) && w.sling.grip == nil && w.sling.left == 3, "it can't take the slingshot")
    w.keep(right: jam.hand, for: 0.8)
    let pouch = w.world(Layout.slingRest)
    for k in 0...8 { w.step(left: HandPose(holding: pouch, gap: 0.06 - 0.00625 * Float(k)), right: jam.hand) }
    check(w.sling.grip == .hand(0), "your other hand can")
    g.dropSling()

    w.quiet()
    jam = w.jam(over: SIMD3(0, 0, 0.1))
    let card = g.cards[0]!.root, lift = w.world(SIMD3(0, 0.06, 0.2))
    w.step(right: HandPose(pinchAt: jam.hand.indexTip))
    g.handleDrag(on: card, to: lift)
    g.handleTap(on: card, worldPoint: lift)
    check(g.isJammed(1) && g.activeSlot == nil, "it can't pick up or tap a card")
    g.handleDragEnded(on: card)
    w.keep(left: w.open(SIMD3(-0.2, 0.2, 0.3)), right: jam.hand, for: 0.3)
    w.step(left: HandPose(pinchAt: lift), right: jam.hand)
    g.handleDrag(on: card, to: lift)
    check(g.activeSlot == 0 && g.carryingHand == 0, "your other hand can")
    g.cancelDrag()

    // Landing on a hand that's busy.
    w.quiet()
    g.energy = 10
    let over = SIMD3<Float>(0.03, 0.05, 0.08), carrying = HandPose(pinchAt: w.world(over)).withOutline()
    w.keep(right: w.open(over), for: 0.3)
    w.step(right: carrying)
    g.handleDrag(on: card, to: w.world(over))
    check(g.activeSlot == 0 && g.carryingHand == 1, "a card in your hand")
    _ = w.crawlers(1, by: SIMD3(0.03, 0, 0), right: carrying)
    w.keep(right: carrying, for: 4) { g.isJammed(1) }
    g.handleDrag(on: card, to: w.world(over))
    check(g.isJammed(1) && g.activeSlot == nil && g.hand[0] != nil && g.energy == 10, "goes back to the tray when one lands on it")
    g.handleDragEnded(on: card)
    w.quiet()
    w.takeBot()
    let grip = HandPose(holding: pouch, gap: 0.01).withOutline()
    _ = w.crawlers(1, by: SIMD3(0.06, 0, 0.34), right: grip)
    let slinging = w.sling.grip
    w.keep(right: grip, for: 4) { g.isJammed(1) }
    check(slinging == .hand(1) && g.isJammed(1) && w.sling.grip == nil && w.sling.left == 3, "and you let go of the slingshot, shockbot and all")

    // Getting rid of them.
    w.quiet()
    jam = w.jam(3, over: SIMD3(0, 0, 0))
    check(g.clinging(to: 1).count == 3, "three fit on a hand")
    let fourth = w.crawlers(1, by: SIMD3(0.02, 0, 0.02), right: jam.hand)[0]
    w.keep(right: jam.hand, for: 1.5)
    check(fourth.state != .latched, "a fourth doesn't")
    w.quiet()
    jam = w.jam(2, over: SIMD3(0, 0, 0))
    /// The right hand along a path from where it is.
    func wave(_ seconds: Float, _ path: (Float) -> SIMD3<Float>) {
        for k in 0..<Int(seconds / dt) where g.isJammed(1) { w.step(right: jam.hand.moved(path(Float(k) * dt))) }
    }
    wave(1.6) { t in
        // Over to the slingshot in half a second, a breath, and back.
        let k = t < 0.5 ? t / 0.5 : t < 1 ? 1 : max(0, 1 - (t - 1) / 0.5)
        return SIMD3(0, 0.1, 0.3) * (k * k * (3 - 2 * k))
    }
    check(g.clinging(to: 1).count == 2, "reaching across the board and back doesn't shake them off")
    wave(1.5) { SIMD3(0.04 * sin($0 * 2 * .pi), 0, 0) }
    check(g.clinging(to: 1).count == 2, "nor does a slow wave")
    let before = g.stats.crawlers
    var shaken: Float = 0
    wave(1.5) { shaken = $0; return SIMD3(0.05 * sin($0 * 8 * .pi), 0, 0) }
    check(!g.isJammed(1) && shaken < 0.8 && jam.on.allSatisfy { $0.state == .airborne || !$0.isAlive } && w.says("SHAKEN OFF ×2"),
          "a real shake does, both at once (\(shaken) s)")
    check(g.stats.crawlers == before + 2, "and they count")
    w.idle(3)

    w.quiet()
    jam = w.jam(over: SIMD3(0, 0, 0))
    wave(1.5) { SIMD3(0, 0.05 * sin($0 * 8 * .pi), 0) }
    check(!g.isJammed(1), "up and down works too")
    let next = w.crawlers(1, by: SIMD3(0, 0, 0), right: jam.hand)[0]
    next.position = .zero
    next.stun = 0.2
    g.setState(next, .stunned)
    let free = g.hands[1].rest
    g.hands[1].rest = 1
    w.keep(right: jam.hand, for: 0.9)
    let left = g.isJammed(1)
    next.position = .zero
    w.keep(right: jam.hand, for: 3) { g.isJammed(1) }
    check(free > 0 && !left && g.isJammed(1), "a hand that's just got rid of them gets a rest, then they're back")

    // With your other hand.
    func onto() -> (Combatant, SIMD3<Float>) {
        w.quiet()
        jam = w.jam(over: SIMD3(0, 0, 0.02))
        w.keep(right: jam.hand, for: 0.2)
        jam.on[0].crawler!.bite = 5
        w.step(right: jam.hand)
        return (jam.on[0], jam.on[0].entity.position(relativeTo: nil))
    }
    /// The other hand comes up to a spot at an easy pace.
    func reach(_ pose: HandPose) {
        for k in 0...60 { w.step(left: pose.moved(SIMD3(-0.18, 0.05, 0) * (1 - Float(k) / 60)), right: jam.hand) }
    }
    var (bug, at) = onto()
    reach(HandPose(flickAt: at + up * 0.02, loaded: false).withOutline())
    check(g.isJammed(1), "a slow touch does nothing")
    w.keep(right: jam.hand, for: 0.3)
    for k in 0...24 where g.isJammed(1) {
        w.step(left: HandPose(flickAt: at + SIMD3(-0.2 + 0.013 * Float(k), 0.01, 0), loaded: false).withOutline(), right: jam.hand)
    }
    check(!g.isJammed(1) && w.says("SWATTED") && (bug.state == .airborne || !bug.isAlive), "a slap sends it flying")
    w.idle(2)

    (bug, at) = onto()
    reach(HandPose(holding: at, gap: 0.05).withOutline())
    for k in 0...8 { w.step(left: HandPose(holding: at, gap: 0.05 - 0.005 * Float(k)).withOutline(), right: jam.hand) }
    check(!g.isJammed(1) && !bug.isAlive && w.says("CRUSHED"), "two fingers closed on it crush it")
    w.idle(2)

    (bug, at) = onto()
    var flicking = HandPose(flickAt: at + SIMD3(-0.015, 0, 0), loaded: true)
    reach(flicking)
    w.keep(left: flicking, right: jam.hand, for: 0.3)
    let stock = g.flickCharges
    for _ in 1...5 {
        flicking.middleTip += SIMD3(0.018, 0, 0)
        w.step(left: flicking, right: jam.hand)
    }
    check(!g.isJammed(1) && w.says("KNOCKED OFF") && g.flickCharges == stock, "a flick knocks it off, and costs no charge")
    w.idle(2)

    (bug, at) = onto()
    g.handleTap(on: bug.visual, worldPoint: at)
    check(!g.isJammed(1) && (bug.state == .airborne || !bug.isAlive), "so does a tap with your free hand")
    w.idle(2)

    // Too quick for it.
    w.quiet()
    let hand = w.open(SIMD3(0, 0.035, 0))
    let slow = w.crawlers(1, by: .zero, right: nil)[0]
    slow.position = .zero
    w.keep(right: hand, for: 4) { if case .leap? = slow.crawler?.phase { true } else { false } }
    w.keep(right: hand.moved(SIMD3(0.35, 0.1, 0)), for: 0.5)
    check(!g.isJammed(1) && slow.crawler?.phase == .loose && (slow.isAlive || slow.state == .falling), "pull your hand away as it leaps and it misses")

    // The end of the fight.
    w.quiet()
    jam = w.jam(2, over: SIMD3(0, 0, 0))
    let held = g.clinging(to: 1).count
    let shaker = g.stats.crawlers
    g.finish(won: true)
    check(held == 2 && !g.isJammed(1) && !g.handJammed && jam.on.allSatisfy { !$0.isAlive }, "the fight's end frees your hands, and the tray says so")
    w.keep(right: jam.hand, for: 3)
    check(g.phase == .results && g.progress.counters["crawlers"] == shaker, "and your count is kept (\(shaker))")

    // Last Stand has no Rogue AI to pay for them: from the third wave they just come.
    w.setUp(level: 6)
    g.progress.stars = Dictionary(uniqueKeysWithValues: Campaign.levels.map { ($0.id, 3) })
    g.startSiege()
    w.fight()
    w.quiet()
    g.ai.energy = 0
    g.nextCrawlers = 0
    w.idle(0.5)
    let early = w.enemies.contains { $0.crawler != nil }
    g.siege?.wave = 3
    w.idle(0.5)
    check(!early && w.enemies.contains { $0.crawler != nil }, "in Last Stand they come from wave three")
    g.siege = nil

    // The Room Lab: only when you ask.
    w.setUp(level: 6)
    g.startLab()
    w.fight()
    w.idle(Tuning.firstCrawlers + 5)
    let unasked = g.stats.crawlerPacks
    g.labCrawlers()
    check(unasked == 0 && w.enemies.filter { $0.crawler != nil }.count == 3, "in the Room Lab a button sends three")
    g.lab = false
}

/// Whole fights with your hands resting at the board's edge: do crawlers get to them, through everything that goes on there?
@MainActor
func crawlerFights() {
    print("Crawlers in real fights")
    let runs = max(1, Int(ProcessInfo.processInfo.environment["RUNS"] ?? "") ?? 2)
    var all = (sent: 0, on: 0)
    for level in [3, 5, 8, 10, 12] {
        var sent: Set<Int> = [], on: Set<Int> = [], waits: [Float] = [], started: [Int: Float] = [:]
        var wins = 0, seconds = 0
        for run in 0..<runs {
            let w = World()
            w.setUp(level: level)
            w.tracking.injectHandsAuthorized(true)
            let g = w.game
            let left = w.open(SIMD3(-0.13, 0.03, 0.43)), right = w.open(SIMD3(0.13, 0.03, 0.43))
            // Two seconds after one has hold of you, you shake it off.
            var jammed: [Double?] = [nil, nil]
            w.resting = { now in
                for c in g.combatants where c.crawler != nil && c.team == .enemy {
                    let id = run * 100_000 + c.id
                    if sent.insert(id).inserted { started[id] = g.battleTime }
                    if c.crawler!.isOn, on.insert(id).inserted { waits.append(g.battleTime - started[id]!) }
                }
                @MainActor func pose(_ i: Int, _ rest: HandPose) -> HandPose {
                    jammed[i] = g.isJammed(i) ? jammed[i] ?? now : nil
                    guard let since = jammed[i], now - since > 2 else { return rest }
                    return rest.moved(SIMD3(Float(sin((now - since) * 28)) * 0.04, 0, 0))
                }
                return (pose(0, left), pose(1, right))
            }
            let r = play(level: level, style: .skilled, in: w)
            wins += r.won ? 1 : 0
            seconds += r.seconds
        }
        waits.sort()
        print("  mission \(level): \(sent.count) came in \(runs) fights, \(on.count) got to a hand"
              + (waits.isEmpty ? "" : ", after \(Int(waits[waits.count / 2].rounded())) s as a rule") + "; won \(wins), \(seconds / runs) s")
        all = (all.sent + sent.count, all.on + on.count)
    }
    check(all.sent > 0 && all.on * 4 >= all.sent * 3, "most of them get to your hands (\(all.on) of \(all.sent))")
}
