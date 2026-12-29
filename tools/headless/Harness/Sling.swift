// The slingshot, played with simulated hands: close thumb and index finger on the rock, pull, let go.
import Foundation
import RealityKit

extension HandPose {
    /// Thumb and index finger either side of `p`, `gap` apart, the other fingers relaxed.
    init(holding p: SIMD3<Float>, gap: Float) {
        self.init(flickAt: p, loaded: false)
        thumbTip = p - SIMD3(0, gap / 2, 0)
        indexTip = p + SIMD3(0, gap / 2, 0)
    }
}

@MainActor
extension World {
    var sling: Sling { game.sling! }

    /// Fingers come round the rock in the pouch and close to `gap`.
    func takeRock(gap: Float = 0.01, at p: SIMD3<Float> = Layout.slingRest) {
        for _ in 0..<6 { step(right: HandPose(holding: world(p), gap: 0.06)) }
        for k in 1...8 { step(right: HandPose(holding: world(p), gap: 0.06 + (gap - 0.06) * Float(k) / 8)) }
        for _ in 0..<4 { step(right: HandPose(holding: world(p), gap: gap)) }
    }

    /// Draws the pouch to board point `p` and holds it there.
    func pullRock(to p: SIMD3<Float>, gap: Float = 0.01, hold: Float = 0.3) {
        for k in 1...12 { step(right: HandPose(holding: world(lerp(Layout.slingRest, p, Float(k) / 12)), gap: gap)) }
        for _ in 0..<Int(hold / dt) { step(right: HandPose(holding: world(p), gap: gap)) }
    }

    /// Opens the fingers where they are; `jerk` is how far the hand moves (board space) as it does.
    func letGo(at p: SIMD3<Float>, gap: Float = 0.01, jerk: SIMD3<Float> = .zero) {
        for k in 1...5 { step(right: HandPose(holding: world(p + jerk * Float(k) / 5), gap: gap + 0.05 * Float(k) / 5)) }
    }

    func waitForRock() {
        for _ in 0..<Int(2 / dt) where sling.rocks.contains(where: { $0.place == .air }) { step() }
    }

    /// The whole shot at board point `p`.
    func slingAt(_ p: SIMD3<Float>, full: Bool = false) {
        let back = game.slingDraw(for: p)
        let way = simd_normalize(back - Layout.slingRest)
        takeRock()
        pullRock(to: full ? Layout.slingRest + way * (0.13 / game.boardScale) : back)
        letGo(at: full ? Layout.slingRest + way * (0.13 / game.boardScale) : back)
        waitForRock()
    }

    /// One of theirs, standing still, with nothing special about it.
    func target(_ card: CardKind, at p: SIMD3<Float>, count: Int = 1) -> [Combatant] {
        let made = game.spawn(card, team: .enemy, at: p, cardLevel: 1, count: count)
        idle(0.7)
        for c in made {
            c.stats.speed = 0
            c.stats.damage = 0
            if c.shield { game.breakShield(c) }
            c.bomb = false
        }
        return made
    }

    /// An empty board: every robot gone, the buildings asleep, three fresh rocks.
    func quiet() {
        (game.nextBreach, game.nextNest, game.nextPod, game.nextEvent, game.nextSupply) = (.infinity, .infinity, .infinity, .infinity, .infinity)
        game.nextCrawlers = .infinity
        for c in game.combatants where c.isStructure { c.stun = 1000; game.setState(c, .stunned) }
        for c in game.combatants where c.role == .unit { game.kill(c, by: nil) }
        game.buildSling()
        idle(0.4)
    }
}

@MainActor
func pinchChecks() {
    print("Fingers")
    /// Plays a list of gaps (metres), each for 0.1 s, moving evenly from one to the next.
    func play(_ gaps: [Float]) -> [Pinch.Change] {
        var pinch = Pinch()
        var seen: [Pinch.Change] = []
        for (a, b) in zip(gaps, gaps.dropFirst()) {
            for k in 1...9 { if let c = pinch.track(a + (b - a) * Float(k) / 9, dt: dt) { seen.append(c) } }
        }
        return seen
    }
    check(play([0.06, 0.06, 0.01, 0.01, 0.05]) == [.closed, .opened], "fingertips together, then apart: a pinch")
    check(play([0.06, 0.06, 0.034, 0.034, 0.06]) == [.closed, .opened], "closed on the sides of a rock (3.4 cm apart) counts too")
    check(play([0.06, 0.012, 0.012, 0.031]) == [.closed, .opened], "a small opening is enough to let go")
    check(play([0.03, 0.03, 0.028, 0.032, 0.03]) == [], "a relaxed hand, fingers 3 cm apart, isn't pinching")
    check(play([0.06, 0.012] + (0..<12).map { $0 % 2 == 0 ? 0.016 : 0.01 }) == [.closed], "trembling fingers don't let go")
    check(play([0.06, 0.012] + (0..<40).map { 0.012 + Float($0) * 0.0004 }) == [.closed], "nor does a grip that slowly slackens")
}

@MainActor
func slingChecks() {
    print("The slingshot")
    let w = World()
    w.setUp(level: 2)
    let g = w.game
    g.ai.enabled = false
    let rest = Layout.slingRest
    func places() -> [Rock.Place] { w.sling.rocks.map(\.place) }
    check(w.sling.root.parent === g.board && places() == [.pouch, .cup(0), .cup(1)] && Tuning.rocks == 3,
          "a slingshot stands on your core: one rock in the pouch, two behind it")
    check(simd_distance(rest.xz, Layout.coreSpot(.player).xz) < 0.02 && rest.y > 0.1, "right on top of it")
    w.fight()
    w.quiet()

    // Taking it.
    for _ in 0..<20 { w.step(right: HandPose(holding: w.world(rest), gap: 0.05)) }
    check(w.sling.grip == nil, "an open hand round the rock doesn't take it")
    check(w.sling.rocks[0].entity.scale.x > 1.1 && w.sling.rocks[0].heat == .warm, "but it swells and warms up, so you know you're on it")
    w.takeRock()
    check(w.sling.grip == .hand(1) && w.sling.aim == nil, "closing thumb and index finger on it does")
    /// So many metres of your room back from the pouch's rest.
    func pulled(_ metres: Float, x: Float = 0) -> SIMD3<Float> { rest + SIMD3(x, -0.01, metres) / g.boardScale }
    let back = pulled(0.05)
    w.pullRock(to: back)
    check(simd_distance(w.sling.pouch.position, back) < 0.002 && simd_distance(w.sling.rocks[0].position, back) < 0.002,
          "the pouch and its rock stay between your fingers")
    let near = w.sling.aim
    check(near.map { abs($0.landing.x) < 0.01 && $0.landing.z < 0 } ?? false && w.sling.ring.isEnabled && w.sling.dots.allSatisfy(\.isEnabled),
          "pulled straight back, a path and a ring show it going straight ahead")
    w.pullRock(to: pulled(0.08))
    check(w.sling.aim!.landing.z < near!.landing.z - 0.15, "further back flies further")
    w.pullRock(to: pulled(0.05, x: 0.04))
    check(w.sling.aim!.landing.x < -0.1, "pulled to your right, it flies to the left")
    w.pullRock(to: rest + SIMD3(0, 0, 0.3))
    check(w.sling.aim!.isFull && w.sling.rocks[0].heat == .hot && simd_length(w.sling.pull) * g.boardScale < Tuning.slingMaxPull + 0.001,
          "all the way back is full power, and the bands go no further")

    // Letting go.
    let robots = w.target(.troopers, at: SIMD3(0, 0, -0.06), count: 3)
    let spot = SIMD3<Float>(0, 0, -0.06)
    let flicks = g.flickCharges
    w.pullRock(to: g.slingDraw(for: spot))
    let seen = w.sling.aim!
    check(seen.mark != nil && w.sling.reticle.isEnabled, "near a robot, brackets close on it")
    w.letGo(at: g.slingDraw(for: spot))
    check(places()[0] == .air && g.stats.rocks == 1 && w.sling.grip == nil, "opening your fingers shoots it")
    w.waitForRock()
    check(robots.allSatisfy { !$0.isAlive } && g.stats.rockKills == 3, "it takes out the squad it lands in (\(robots.map(\.hp)))")
    check(g.flickCharges == flicks && g.stats.flicks == 0, "without spending a flick")
    w.idle(0.8)
    check(places() == [.gone, .pouch, .cup(1)] && w.sling.loaded === w.sling.rocks[1], "the next rock hops into the pouch")

    // What you saw is what you get, even when opening your fingers jerks your hand.
    w.quiet()
    for (p, jerk) in [(SIMD3<Float>(0.08, 0, -0.12), SIMD3<Float>(0.015, 0.01, -0.02)), (SIMD3(-0.15, 0, 0.05), SIMD3(-0.02, 0, 0.01)), (SIMD3(0, 0, -0.3), .zero)] {
        w.takeRock()
        let from = g.slingDraw(for: p)
        w.pullRock(to: from)
        let shown = w.sling.aim!.mark == nil ? w.sling.aim!.landing : p
        let rock = w.sling.loaded!
        w.letGo(at: from, jerk: jerk)
        check(rock.place == .air && simd_distance(rock.goal.flat, shown) < 0.02, "it goes where the ring was (\(rock.goal.flat) for \(shown))")
        w.waitForRock()
        w.idle(0.8)
    }
    check(w.sling.left == 0 && w.sling.look == "empty", "three rocks, and the slingshot is empty")
    w.idle(40)
    check(w.sling.left == 0 && places() == [.gone, .gone, .gone], "no more come back this battle")
    w.takeRock()
    check(w.sling.grip == nil, "so there's nothing to take")
    g.handleTap(on: w.sling.pouch, worldPoint: w.world(rest))
    check(g.popups.contains { $0.text == "NO ROCKS LEFT" }, "and it says so")

    // Held by its sides, the way you'd hold a real one.
    w.quiet()
    w.takeRock(gap: 0.034)
    check(w.sling.grip == .hand(1), "held by its sides, fingers 3.4 cm apart, it's yours too")
    w.pullRock(to: g.slingDraw(for: spot), gap: 0.034)
    w.letGo(at: g.slingDraw(for: spot), gap: 0.034)
    check(places()[0] == .air, "and it shoots the same")
    w.idle(1.5)

    // Not a shot.
    w.takeRock()
    w.letGo(at: rest)
    w.idle(0.9)
    check(places()[1] == .pouch && g.stats.rocks == 5 && simd_distance(w.sling.pouch.position, rest) < 0.001, "taken and let go without a pull, it stays")
    w.takeRock()
    w.pullRock(to: rest + SIMD3(0, 0, -0.08))
    check(w.sling.aim == nil && !w.sling.ring.isEnabled, "pushed toward them, it isn't aimed")
    w.letGo(at: rest + SIMD3(0, 0, -0.08))
    w.idle(0.9)
    check(places()[1] == .pouch && g.stats.rocks == 5, "and letting go puts it back")
    w.takeRock(at: rest + SIMD3(0.03, 0.02, 0.02) / g.boardScale)
    w.letGo(at: rest + SIMD3(0.03, 0.02, 0.02) / g.boardScale)
    check(places()[1] == .pouch && g.stats.rocks == 5, "taking it a little off centre isn't a pull either")
    w.idle(0.9)

    // Hands on their way past.
    for k in 0..<40 { w.step(right: HandPose(holding: w.world(rest + SIMD3(0.1, 0, 0.1) * (Float(k) / 20 - 1)), gap: 0.03)) }
    check(w.sling.grip == nil, "a relaxed hand passing over it takes nothing")
    for _ in 0..<3 { w.step(right: HandPose(holding: w.world(rest + SIMD3(0.2, 0, 0)), gap: 0.06)) }
    for k in 0..<9 { w.step(right: HandPose(holding: w.world(rest + SIMD3(0.2, 0, 0)), gap: 0.06 - 0.006 * Float(k))) }
    for k in 0..<18 { w.step(right: HandPose(holding: w.world(rest + SIMD3(0.2 - 0.02 * Float(k), 0, 0)), gap: 0.012)) }
    check(w.sling.grip == nil, "nor does a pinch made elsewhere and carried across it")
    w.idle(0.3)

    // ARKit losing the hand.
    w.takeRock()
    w.pullRock(to: g.slingDraw(for: spot))
    for _ in 0..<12 { w.step() }
    check(w.sling.grip == .hand(1), "a blink in hand tracking doesn't drop it")
    for _ in 0..<40 { w.step() }
    w.idle(0.8)
    check(w.sling.grip == nil && places()[1] == .pouch && g.stats.rocks == 5, "a hand gone for good lets it down without shooting")

    // A pinch meant for a card.
    w.takeRock()
    g.dragCard(0, to: w.world(GameController.cardHome(0)))
    w.step(right: HandPose(holding: w.world(rest), gap: 0.01))
    check(w.sling.grip == nil && g.activeSlot == 0, "if that pinch was for a card, you get the card")
    g.cancelDrag()
    w.idle(0.9)

    // One hand pulls, the other flicks.
    let close = w.target(.scrappers, at: SIMD3(-0.15, 0, 0.1)).first!
    w.takeRock()
    let hold = { HandPose(holding: w.world(rest + SIMD3(0, 0, 0.05)), gap: 0.01) }
    let tip = w.world(close.aimPoint + SIMD3(0.02, 0, 0))
    for _ in 0..<10 { w.step(left: HandPose(flickAt: tip, loaded: true), right: hold()) }
    for k in 1...6 {
        w.step(left: HandPose(flickAt: tip + w.board.convert(direction: SIMD3(-1, 0, 0), to: nil) * (0.02 * Float(k)), loaded: false), right: hold())
    }
    check(close.state == .airborne || close.state == .falling, "your other hand can flick while you pull")
    check(w.sling.grip == .hand(1) && !g.hands[1].middle.loaded, "and the hand on the slingshot doesn't load a flick")
    w.idle(1)

    // What it does.
    w.quiet()
    let crusher = w.target(.crusher, at: SIMD3(0.05, 0, 0.0)).first!
    let bystander = w.target(.scrappers, at: SIMD3(0.09, 0, 0.0)).first!
    let away = w.target(.scrappers, at: SIMD3(-0.15, 0, -0.1)).first!
    w.slingAt(crusher.position)
    check(crusher.isAlive && crusher.hp <= crusher.maxHP - 200 && crusher.state == .stunned, "a Crusher is badly hurt and staggers (\(Int(crusher.hp)) of \(Int(crusher.maxHP)))")
    check(!bystander.isAlive && away.hp == away.maxHP, "the blast takes the small one beside it, and nobody further off")
    w.idle(0.9)
    let walker = w.target(.troopers, at: SIMD3(-0.1, 0, -0.2)).first!
    walker.stats.speed = 0.05
    w.slingAt(walker.position)
    check(!walker.isAlive, "it lands on a robot on the move")
    w.idle(0.9)
    let drone = w.target(.drones, at: SIMD3(0.1, 0, -0.1)).first!
    w.slingAt(drone.position)
    check(!drone.isAlive, "and on a drone in the air")
    w.quiet()
    let shielded = w.target(.hazmat, at: SIMD3(0, 0, -0.05)).first!
    g.addShield(shielded)
    w.slingAt(shielded.position)
    check(!shielded.shield && shielded.isAlive && shielded.hp == shielded.maxHP, "a shield takes a rock")
    w.idle(0.9)
    g.addShield(shielded)
    // Full power flies as far as it goes, so it stands where that is: by their edge, clear of the core.
    shielded.position = SIMD3(0.1, 0, -0.33)
    w.slingAt(shielded.position, full: true)
    check(!shielded.isAlive, "pulled all the way back, a rock goes straight through it")
    w.quiet()
    let tower = w.base(.enemy, .tower(lane: 0))!
    let whole = tower.hp
    w.slingAt(tower.position)
    check(tower.hp < whole - 100 && tower.hp > whole * 0.8, "a turret takes a dent (\(Int(whole - tower.hp)))")
    w.idle(0.9)
    let carrier = w.target(.scrappers, at: SIMD3(0, 0, -0.05)).first!
    let friend = w.target(.hazmat, at: SIMD3(0.055, 0, -0.05)).first!
    g.addBomb(carrier)
    w.slingAt(carrier.position)
    check(!carrier.isAlive && !friend.isAlive && g.stats.bombTosses == 1, "a bomb carrier goes off among its friends")

    // A supply crate with one of theirs beside it.
    w.quiet()
    g.nextSupply = g.battleTime
    w.step()
    g.nextSupply = .infinity
    w.idle(0.8)
    if let crate = g.supply {
        let looter = w.target(.troopers, at: crate.spot + SIMD3(0, 0, -0.055)).first!
        looter.stun = 5
        g.setState(looter, .stunned)
        w.slingAt(crate.spot)
        check(g.supply == nil && g.stats.crateBombs == 1 && !looter.isAlive, "it sets off a supply crate, robot and all")
    } else { check(false, "a crate drops to shoot at") }

    // From your lap: look at the pouch, pinch and pull.
    w.quiet()
    w.tracking.injectHandsAuthorized(false)
    let lap = w.world(SIMD3(0.1, 0.05, 0.7))
    func drag(_ way: SIMD3<Float>) {
        for k in 0...12 { g.dragSling(on: w.sling.pouch, to: lap + way * Float(k) / 12); w.step() }
        for _ in 0..<12 { g.dragSling(on: w.sling.pouch, to: lap + way); w.step() }
    }
    drag(w.board.convert(direction: SIMD3(0, 0, 0.07), to: nil))
    check(w.sling.grip == .drag && w.sling.aim.map { abs($0.landing.x) < 0.01 && $0.landing.z < 0.05 } ?? false, "looking at it and pinching pulls it too")
    g.endSlingDrag()
    check(places()[0] == .air, "and letting go shoots")
    w.idle(1.5)
    drag(SIMD3(0, -0.09, 0))
    check(w.sling.aim.map { abs($0.landing.x) < 0.01 && $0.landing.z < 0 } ?? false, "with your hand in your lap, down is back")
    g.endSlingDrag()
    w.idle(1.5)
    g.dragSling(on: w.sling.pouch, to: lap)
    w.step()
    g.endSlingDrag()
    g.handleTap(on: w.sling.pouch, worldPoint: w.world(rest))
    check(w.sling.left == 1 && g.popups.contains { $0.text == "PULL IT BACK" }, "a tap says what to do and keeps the rock")
    w.idle(0.9)
    // The system sees a pinch the fingertips didn't show: the hand right there has it.
    w.tracking.injectHandsAuthorized(true)
    for _ in 0..<6 { w.step(right: HandPose(holding: w.world(rest), gap: 0.04)) }
    g.dragSling(on: w.sling.pouch, to: w.world(rest))
    w.step(right: HandPose(holding: w.world(rest), gap: 0.04))
    check(w.sling.grip == .hand(1), "a pinch only the system saw still gives it to the hand that's there")
    for _ in 0..<3 { w.step(right: HandPose(holding: w.world(rest), gap: 0.04)) }
    w.pullRock(to: g.slingDraw(for: spot), gap: 0.04)
    for k in 1...2 { w.step(right: HandPose(holding: w.world(g.slingDraw(for: spot)), gap: 0.04 + 0.005 * Float(k))) }
    g.endSlingDrag()
    check(places()[2] == .air, "and the end of that pinch lets go")
    w.idle(1)
    w.tracking.injectHandsAuthorized(false)

    // Boards of any size.
    for size: Float in [0.6, 1.6] {
        g.setBoardSize(size)
        w.quiet()
        w.takeRock()
        w.pullRock(to: rest + SIMD3(0, 0, Tuning.slingFullPull / size))
        check(w.sling.aim.map { $0.landing.z < -Layout.halfDepth + 0.03 } ?? false, "on a board at \(Int(size * 100))%, the same pull reaches the far edge")
        w.letGo(at: rest)
        w.idle(0.8)
    }
    g.setBoardSize(1)

    // A pause and the end of the fight take it out of your hand; the next battle brings three more.
    w.quiet()
    w.takeRock()
    g.pause()
    check(w.sling.grip == nil, "pausing lets go of it")
    g.resume()
    w.idle(0.5)
    w.takeRock()
    if let core = w.base(.enemy, .core) { g.damage(core, core.hp + 1, from: nil, team: .player) }
    w.step()
    check(w.sling.grip == nil, "the end of the fight does too")
    // The results come up with a robot over the board, another past its edge, and a rock, all in the air.
    let over = w.target(.scrappers, at: SIMD3(0, 0, 0)).first!, past = w.target(.scrappers, at: SIMD3(0, 0, -0.1)).first!
    for (c, x) in [(over, Float(0)), (past, -0.6)] {
        g.launch(c, along: SIMD3(-1, 0, 0), power: 2)
        c.position = SIMD3(x, 0.05, 0)
        c.velocity = .zero
    }
    w.sling.rocks[1].goal = SIMD3(0, 0.3, 0)
    w.sling.rocks[1].flight = 5
    w.sling.rocks[1].move(to: .air)
    g.endTimer = 0.001
    w.step()
    check(g.phase == .results && over.position.y == 0 && past.entity.parent == nil && w.sling.rocks[1].place == .gone,
          "nothing hangs in the air behind the results")
    w.idle(3)
    g.prepareLevel(3)
    check(g.board!.children.filter { $0.name == "sling" }.count == 1 && places() == [.pouch, .cup(0), .cup(1)], "the next battle starts with three rocks")
    w.fight()
    if let core = w.base(.player, .core) { g.damage(core, core.hp + 1, from: nil, team: .enemy) }
    check(g.sling == nil && !g.board!.children.contains { $0.name == "sling" }, "it goes down with your core")
}

/// It reaches what your fingers can't: a sniper on your shelf, a breach in your wall.
@MainActor
func slingRoomChecks() {
    print("The slingshot across the room")
    let w = World()
    w.setUp(level: 6)
    let g = w.game
    g.ai.enabled = false
    w.fight()
    w.quiet()
    /// Pulled right back, pointed at `p`.
    func draw(at p: SIMD3<Float>) -> SIMD3<Float> {
        Layout.slingRest - simd_normalize((p - Layout.slingRest).flat) * (0.13 / g.boardScale)
    }
    g.placeNest()
    w.idle(0.7)
    if let sniper = g.nest?.sniper {
        // In front of you, where the slingshot points.
        let way = (sniper.aimPoint - Layout.slingRest).flat
        if simd_normalize(way).z > -0.25 { sniper.position = SIMD3(sniper.position.x, sniper.position.y, -0.5) }
        w.takeRock()
        w.pullRock(to: draw(at: sniper.aimPoint))
        check(w.sling.aim?.mark == .foe(sniper.id), "pulled right back and pointed at a sniper, it locks on")
        w.letGo(at: draw(at: sniper.aimPoint))
        w.waitForRock()
        w.idle(2.5)
        check(!sniper.isAlive && g.roomStats.snipers == 1 && g.nest == nil, "and knocks it off its perch")
    } else { check(false, "a sniper to shoot at") }
    if let back = g.room.walls.first(where: { $0.normal.z > 0.9 }) { g.room.walls = [back] }
    g.openBreach()
    w.idle(0.3)
    if let breach = g.breach {
        let flicks = g.flickCharges
        w.takeRock()
        w.pullRock(to: draw(at: breach.wall.spot))
        check(w.sling.aim?.mark == .breach, "it locks on to a wall breach")
        w.letGo(at: draw(at: breach.wall.spot))
        w.waitForRock()
        check(g.breach == nil && g.roomStats.sealed == 1 && g.flickCharges == flicks, "and seals it, for no flick")
    } else { check(false, "a breach to shoot at") }
}
