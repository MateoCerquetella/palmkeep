// The table slam: blows of your hands charge your fist, and your fist on your table throws their robots in the air.
import Foundation
import RealityKit
import simd

extension HandPose {
    /// A fist as you'd hit a table with it, its little finger down and its lowest bone at `p`. The thumb's on the fingers.
    init(fistAt p: SIMD3<Float>) {
        self.init(flickAt: p, loaded: false)
        wrist = p + SIMD3(0, 0.022, 0.085)
        (littleKnuckle, ringKnuckle) = (p, p + SIMD3(0, 0.019, -0.006))
        (middleKnuckle, indexKnuckle) = (p + SIMD3(0, 0.039, -0.009), p + SIMD3(0, 0.06, -0.006))
        (littleTip, ringTip) = (littleKnuckle + SIMD3(0.03, 0.002, 0.02), ringKnuckle + SIMD3(0.032, 0, 0.022))
        (middleTip, indexTip) = (middleKnuckle + SIMD3(0.033, 0, 0.022), indexKnuckle + SIMD3(0.032, -0.004, 0.02))
        thumbTip = indexTip + SIMD3(0.01, -0.008, -0.004)
    }

    /// An open hand, palm down, its lowest bone at `p`.
    init(slapAt p: SIMD3<Float>) {
        self.init(flickAt: p, loaded: false)
        wrist = p + SIMD3(0, 0.012, 0.1)
        (indexKnuckle, middleKnuckle) = (p + SIMD3(-0.022, 0.012, 0), p + SIMD3(0, 0.013, -0.004))
        (ringKnuckle, littleKnuckle) = (p + SIMD3(0.018, 0.011, 0), p + SIMD3(0.036, 0.008, 0.01))
        (indexTip, middleTip) = (p + SIMD3(-0.03, 0.002, -0.08), p + SIMD3(0, 0, -0.09))
        (ringTip, littleTip) = (p + SIMD3(0.024, 0.001, -0.082), p + SIMD3(0.05, 0.002, -0.06))
        thumbTip = p + SIMD3(-0.06, 0.004, 0.01)
    }
}

@MainActor
extension World {
    /// Your left hand comes down over board point `p` from `high` metres over your table, stops `stop` over it and goes up again.
    /// Whether that was a slam, and how long before it landed it counted as one (seconds).
    @discardableResult
    func pound(_ p: SIMD3<Float>, from high: Float = 0.26, speed: Float = 1.3, stop: Float = 0.012, floor: Float? = nil, other: HandPose? = nil,
               _ pose: (SIMD3<Float>) -> HandPose = { HandPose(fistAt: $0) }) -> (counted: Bool, early: Float) {
        var at = world(p)
        let table = floor ?? game.boardPose.position.y, before = game.slammedAt
        var early: Float = 0
        at.y = table + high
        // (Out of sight, and there it is: no hand gets from one place to the next in a frame.)
        for _ in 0..<3 { step(right: other) }
        for _ in 0..<24 { step(left: pose(at), right: other) }
        while at.y > table + stop {
            at.y = max(at.y - speed * dt, table + stop)
            step(left: pose(at), right: other)
            if game.slammedAt != before { early += dt }
        }
        for _ in 0..<8 { step(left: pose(at), right: other) }
        let counted = game.slammedAt != before
        for _ in 0..<20 {
            at.y += 0.5 * dt
            step(left: pose(at), right: other)
        }
        return (counted, early)
    }
}

@MainActor
func slamChecks() {
    print("Table slam")
    let w = quietFight(level: 5)
    let g = w.game
    w.hush()
    w.tracking.injectHandsAuthorized(true)
    defer { w.tracking.injectHandsAuthorized(false) }
    UserDefaults.standard.removeObject(forKey: Prefs.usedSlam)
    defer { UserDefaults.standard.removeObject(forKey: Prefs.usedSlam) }
    /// Everybody of theirs off the board, and nothing in the air.
    func clear() {
        for c in g.combatants where c.role == .unit { g.kill(c, by: nil) }
        w.idle(2.2)
    }
    clear()
    check(g.fistCharge == 0 && !g.isFistCharged, "a fight starts with nothing in your fist")

    // What your hands hit goes into your fist.
    let robot = w.target(.scrappers, at: SIMD3(0, 0, 0))[0]
    (g.flickCharges, robot.maxHP, robot.hp) = (2, 5000, 5000)
    g.tapFlick(robot)
    check(g.fistCharge == 1, "a flicked robot is a blow for your fist (\(g.fistCharge))")
    // (Before it comes down: it might go into the gap.)
    clear()
    g.launch(w.target(.scrappers, at: SIMD3(Layout.halfWidth - 0.02, 0, 0.15))[0], along: SIMD3(1, 0, 0), power: 1)
    for _ in 0..<Int(3 / dt) where g.stats.ringOuts == 0 { w.step() }
    check(g.stats.ringOuts == 1 && g.fistCharge == 2, "and one that goes over the edge is another (\(g.fistCharge))")
    let foe = w.target(.crusher, at: SIMD3(0.05, 0, 0.05))[0]
    w.slingAt(foe.position)
    check(g.stats.shockbots == 1 && g.fistCharge == 3, "so is a shockbot that hits (\(g.fistCharge))")
    clear()
    check(!g.popups.contains { $0.text == "FIST CHARGED" }, "nothing's said until it's full")

    // Before it's charged they only feel it.
    var weak = w.target(.troopers, at: SIMD3(-0.06, 0, 0.02))[0]
    let hp = weak.hp
    var hit = w.pound(SIMD3(0, 0, Layout.halfDepth + 0.06))
    check(hit.counted && g.stats.slams == 0 && weak.hp == hp && weak.state != .airborne && g.fistCharge == 3,
          "not charged, your fist shakes the board and that's all")
    while !g.isFistCharged { g.chargeFist(from: SIMD3(0, 0.02, 0)) }
    check(g.fistCharge == Tuning.slamCost && g.popups.contains { $0.text == "FIST CHARGED" && $0.lesson == .slam },
          "full, it says what it's for the first time, with a film")
    g.chargeFist(from: .zero)
    check(g.fistCharge == Tuning.slamCost, "and holds no more than one slam")

    // What isn't a slam.
    w.idle(0.5)
    check(!w.pound(SIMD3(0, 0, 0.4), speed: 0.5).counted, "a hand put down on the table isn't one")
    check(!w.pound(SIMD3(0, 0, 0.4), stop: 0.12).counted, "nor one that stops in the air")
    check(!w.pound(SIMD3(0, 0, 0.4), from: 0.06).counted, "nor a rap of your knuckles")
    check(!w.pound(SIMD3(Layout.halfWidth + 0.6 / g.boardScale, 0, 0)).counted, "nor one on the couch beside you")
    check(!w.pound(SIMD3(0, 0, 0.4)) { HandPose(pinchAt: $0 + SIMD3(0, 0, 0)) }.counted, "nor a hand that holds something")
    check(!w.pound(SIMD3(0, 0, 0.4)) { HandPose(flickAt: $0, loaded: true) }.counted, "nor one wound up for a flick")
    check(g.stats.slams == 0 && g.isFistCharged, "and your fist's still charged")
    clear()

    // The real thing.
    weak = w.target(.troopers, at: SIMD3(-0.06, 0, 0.02))[0]
    let small = w.target(.scrappers, at: SIMD3(0.08, 0, -0.1))[0], heavy = w.target(.crusher, at: SIMD3(0.14, 0, 0.1))[0]
    let drone = w.target(.drones, at: SIMD3(-0.14, 0, -0.12))[0]
    let own = g.spawn(.troopers, team: .player, at: SIMD3(0.02, 0, 0.2), cardLevel: 1, count: 1).first!
    w.idle(0.7)
    own.stats.speed = 0
    for c in [weak, small, heavy, drone, own] { (c.maxHP, c.hp, c.cooldown) = (5000, 5000, 60) }
    g.addShield(weak)
    let towers = g.combatants.filter(\.isStructure).map(\.hp), place = heavy.position
    var inAir: [ObjectIdentifier: Float] = [:], thrown: Set<ObjectIdentifier> = [], slowed = false, t: Float = 0, started = false, deaf = false
    w.seen = { game in
        if game.stats.slams == 1 { (started, deaf) = (true, started ? deaf : game.refusesTap() && game.refusesPinch()) }
        guard started else { return }
        t += dt
        if game.slowMo.left > 0 && abs(game.slowMo.scale - 0.4) < 0.01 { slowed = true }
        for c in [weak, small] where c.state == .airborne && inAir[ObjectIdentifier(c)] == nil { inAir[ObjectIdentifier(c)] = t }
        // (Whoever came in meanwhile goes up as well.)
        for c in game.combatants where c.team == .enemy && c.state == .airborne { thrown.insert(ObjectIdentifier(c)) }
    }
    hit = w.pound(SIMD3(-0.1, 0, Layout.halfDepth + 0.05))
    check(hit.counted && g.stats.slams == 1 && g.fistCharge == 0, "charged, your fist on the table next to the board is a slam")
    check(deaf && !g.refusesTap(), "a pinch the system sees in your fist as it lands does nothing, and right after that they work again")
    check(hit.early > 0.02 && hit.early < 0.06, "it counts as it lands: tracked hands are a few frames late (\(Int(hit.early * 1000)) ms)")
    check(g.popups.contains { $0.text == "TABLE SLAM" && $0.style == .headline } && !g.popups.contains { $0.lesson == .slam },
          "it's over the scoreboard, and the hint has gone")
    w.idle(0.6)
    let near = inAir[ObjectIdentifier(weak)] ?? 99, far = inAir[ObjectIdentifier(small)] ?? 99
    check(near < far && far < 1, "a wave throws their robots up, one after the other (\(near) s, \(far) s)")
    check(slowed, "and with them in the air time takes a breath")
    check(!weak.shield && weak.hp < 5000 && small.hp < 5000, "it breaks their shields and hurts")
    check(heavy.state == .stunned && heavy.hp == 5000 - Tuning.slamHeavyDamage && simd_distance(heavy.position, place) > 0.005, "a Crusher reels (\(heavy.state), \(heavy.hp))")
    check(drone.hp == 5000 && own.hp == 5000 && own.state != .airborne && g.combatants.filter(\.isStructure).map(\.hp) == towers,
          "what flies, what's yours and what's built doesn't mind")
    check(thrown.count >= 2 && g.stats.bestSlam == thrown.count, "it counts how many it threw (\(g.stats.bestSlam) of \(thrown.count))")
    w.idle(3)
    check([weak, small].allSatisfy { $0.isAlive && $0.state != .airborne && Layout.inBounds($0.position, margin: 0) } && g.stats.ringOuts == 1,
          "thrown more up than along, from the middle they come down on the board")
    w.seen = nil

    // Once per blow: a hand that stays down, or bounces, is one slam.
    g.fistCharge = Tuning.slamCost
    w.pound(SIMD3(0, 0, 0.4)) { HandPose(slapAt: $0) }
    check(g.stats.slams == 2, "an open hand will do as well")
    g.fistCharge = Tuning.slamCost
    w.idle(1)
    check(g.stats.slams == 2, "one blow is one slam")

    // On the board itself, standing on a table or hanging in the air.
    w.pound(SIMD3(0.1, 0, 0.05))
    check(g.stats.slams == 3, "on the board will do too")
    w.idle(2)

    // A crawler on a hand flies off it.
    let jam = w.jam(over: SIMD3(0.1, 0, 0.1))
    let caught = g.isJammed(1)
    g.fistCharge = Tuning.slamCost
    w.pound(SIMD3(-0.1, 0, Layout.halfDepth + 0.05), other: jam.hand)
    check(caught && g.stats.slams == 4 && !g.isJammed(1), "your fist on the table shakes a crawler off your other hand")

    // No table to hit, or no hands to see: the fist in your tray does the same.
    clear()
    g.fistCharge = 0
    g.pinchFist()
    check(g.popups.contains { $0.text == "NOT CHARGED" }, "pinched too early the fist in your tray says what it needs")
    weak = w.target(.troopers, at: SIMD3(0, 0, 0.1))[0]
    weak.maxHP = 5000
    weak.hp = 5000
    g.fistCharge = Tuning.slamCost
    let n = g.stats.slams
    g.pinchFist()
    w.idle(0.5)
    check(g.stats.slams == n + 1 && weak.hp < 5000 && g.fistCharge == 0, "charged, it slams the table for you")
    g.fistCharge = Tuning.slamCost
    g.playNext()
    g.prepareLevel(5)
    check(g.fistCharge == 0, "and the next fight starts with an empty one")
}
