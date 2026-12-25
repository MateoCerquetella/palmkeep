// The rock throw, played with simulated hands: pinch one out of the bin, line it up, snap it off.
import Foundation
import RealityKit

@MainActor
extension World {
    /// Where to hold a rock (scene space) so that, from your seat, it covers board point `p`.
    func aim(at p: SIMD3<Float>) -> SIMD3<Float> {
        let eye = game.viewer().eye
        return eye + (world(p) - eye) * 0.55
    }

    /// An open hand comes over rock `i` and closes on it.
    func pickRock(_ i: Int) {
        let cradle = world(Layout.rockCradle(i))
        for _ in 0..<4 { step(right: HandPose(flickAt: cradle, loaded: false)) }
        for _ in 0..<4 { step(right: HandPose(pinchAt: cradle)) }
    }

    /// Holds it lined up with board point `p`.
    func holdRock(at p: () -> SIMD3<Float>, for seconds: Float) {
        for _ in 0..<max(1, Int(seconds / dt)) { step(right: HandPose(pinchAt: aim(at: p()))) }
    }

    /// Snaps the index finger off the thumb, moving `way` (board space).
    func snapRock(from p: SIMD3<Float>, way: SIMD3<Float> = SIMD3(0, 0.3, -1), speed: Float = 2) {
        let v = board.convert(direction: simd_normalize(way), to: nil) * speed
        for k in 1...6 { step(right: HandPose(flickAt: p + v * dt * Float(k), loaded: false)) }
    }

    /// The whole move at a robot; runs until the rock has landed.
    func throwRock(at c: Combatant, from i: Int = 1, hold: Float = 0.3) {
        pickRock(i)
        holdRock(at: { c.aimPoint }, for: hold)
        snapRock(from: aim(at: c.aimPoint))
        for _ in 0..<Int(1.5 / dt) where game.rocks[i].place == .air { step() }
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

    /// An empty board: every robot gone, the buildings asleep.
    func quiet() {
        (game.nextBreach, game.nextNest, game.nextPod, game.nextEvent, game.nextSupply) = (.infinity, .infinity, .infinity, .infinity, .infinity)
        for c in game.combatants where c.isStructure { c.stun = 1000; game.setState(c, .stunned) }
        for c in game.combatants where c.role == .unit { game.kill(c, by: nil) }
        idle(0.3)
    }
}

@MainActor
func rockChecks() {
    print("Rocks")
    let w = World()
    w.setUp(level: 2)
    let g = w.game
    g.ai.enabled = false
    func ready() -> Int { g.rocks.filter(\.isReady).count }
    /// In its cradle, turned the way it fits there.
    func lies(_ rock: Rock) -> Bool {
        simd_distance(rock.position, rock.cradle) < 1e-3 && abs((rock.entity.orientation.vector * rock.rest.vector).sum()) > 0.9999
    }
    func lit() -> Int { (0..<Tuning.rocks).filter { g.rockBin?.findEntity(named: "BinLight\($0)")?.isEnabled == true }.count }
    check(g.rockBin?.parent === g.board && g.rocks.count == Tuning.rocks && Layout.inBounds(Layout.rockBin, margin: -0.03),
          "a bin of \(Tuning.rocks) rocks stands in your base while you read the brief")
    let turret = Layout.turretSpot(.player, lane: 2)
    check(simd_distance(Layout.rockBin, Layout.coreSpot(.player)) > 0.09 && simd_distance(Layout.rockBin, turret) > 0.08,
          "clear of your core and your turret")
    w.fight()
    w.quiet()
    check(ready() == Tuning.rocks && lit() == Tuning.rocks, "all three are there to take, their lights on")

    // The move itself.
    let robot = w.target(.scrappers, at: SIMD3(-0.05, 0, 0.0)).first!
    let flicks = g.flickCharges
    w.pickRock(1)
    check(g.rock(inHand: 1) === g.rocks[1] && ready() == 2 && lit() == 2, "closing thumb and index finger on a rock picks it up")
    w.holdRock(at: { robot.aimPoint }, for: 0.35)
    let held = w.world(g.rocks[1].position)
    check(simd_distance(held, w.aim(at: robot.aimPoint)) < 0.03, "it stays between your fingertips")
    check(g.rocks[1].mark == .foe(robot.id) && g.rocks[1].reticle.isEnabled, "lined up with a robot, the brackets close on it")
    check(g.rocks[1].heat == .warm, "it warms up as you hold it")
    w.snapRock(from: w.aim(at: robot.aimPoint))
    check(g.rocks[1].place == .air && g.stats.rocks == 1, "a snap of the index finger throws it")
    w.idle(1)
    check(!robot.isAlive && g.stats.rockKills == 1, "and it kills the robot (hp \(robot.hp))")
    check(g.flickCharges == flicks && g.stats.flicks == 0, "without spending a flick")
    check(g.rocks[1].place == .gone && !g.rocks[1].entity.isEnabled && lit() == 2, "the rock is smashed; its light is off")
    w.idle(Tuning.rockRecharge)
    check(ready() == Tuning.rocks && lit() == Tuning.rocks && lies(g.rocks[1]),
          "a new one comes up in \(Int(Tuning.rockRecharge)) s")

    // Same feel as the flick: harder snap, harder throw; held, it's charged.
    let far = w.target(.troopers, at: SIMD3(0.12, 0, -0.22)).first!
    w.pickRock(0)
    w.holdRock(at: { far.aimPoint }, for: Tuning.flickChargeTime + 0.1)
    check(g.rocks[0].heat == .hot && g.hands[1].index.isCharged, "held as long as a flick, it's charged")
    w.snapRock(from: w.aim(at: far.aimPoint), speed: 3)
    check(g.rocks[0].charged && g.rocks[0].place == .air, "and goes out charged")
    let walker = far
    walker.stats.speed = 0.06
    w.idle(1)
    check(!walker.isAlive || walker.state == .airborne || walker.state == .falling, "it reaches a robot at the far end, even one on the move")

    // Let go without a snap and it goes back.
    w.quiet()
    let calm = w.target(.scrappers, at: SIMD3(0, 0, 0.05)).first!
    let thrown = g.stats.rocks
    let taken = g.rocks.firstIndex(where: \.isReady)!
    w.pickRock(taken)
    w.holdRock(at: { calm.aimPoint }, for: 0.3)
    let at = w.aim(at: calm.aimPoint)
    for k in 0...45 {
        var pose = HandPose(pinchAt: at)
        pose.indexTip += SIMD3(-0.05, 0, 0) * min(Float(k) / 40, 1)
        w.step(right: pose)
    }
    w.idle(0.6)
    check(g.stats.rocks == thrown && calm.isAlive && g.rocks[taken].isReady && lies(g.rocks[taken]), "let go gently, it slides back into the bin")

    // ARKit losing the hand: a blink keeps it, longer drops it.
    w.pickRock(taken)
    w.holdRock(at: { calm.aimPoint }, for: 0.2)
    for _ in 0..<9 { w.step() }
    check(g.rock(inHand: 1) != nil, "a blink in hand tracking doesn't drop it")
    w.idle(0.4)
    check(g.rock(inHand: 1) == nil && g.rocks[taken].place == .bin, "a hand gone for good does")

    // A hand that isn't at the bin, or is already pinching, takes nothing.
    for _ in 0..<5 { w.step(right: HandPose(pinchAt: w.world(SIMD3(-0.1, 0.02, 0.1)))) }
    for k in 0..<12 { w.step(right: HandPose(pinchAt: w.world(lerp(SIMD3(-0.1, 0.02, 0.1), Layout.rockCradle(1), Float(k) / 10)))) }
    check(g.rock(inHand: 1) == nil, "a pinch made elsewhere and dragged over the bin takes nothing")
    w.idle(0.2)

    // Pinching for a card beside the bin: the rock lets go.
    w.pickRock(taken)
    g.dragCard(0, to: w.world(GameController.cardHome(0)))
    w.step(right: HandPose(pinchAt: w.world(Layout.rockCradle(1))))
    check(g.rock(inHand: 1) == nil && g.activeSlot == 0, "if that pinch was for a card, you get the card")
    g.cancelDrag()
    w.idle(0.5)

    // One hand holds a rock, the other flicks.
    w.quiet()
    let pair = [w.target(.scrappers, at: SIMD3(-0.15, 0, 0.1)).first!, w.target(.scrappers, at: SIMD3(0.12, 0, -0.1)).first!]
    w.pickRock(taken)
    let near = w.world(pair[0].aimPoint + SIMD3(0.02, 0, 0))
    let hold = { HandPose(pinchAt: w.aim(at: pair[1].aimPoint)) }
    for _ in 0..<10 { w.step(left: HandPose(flickAt: near, loaded: true), right: hold()) }
    for k in 1...6 {
        w.step(left: HandPose(flickAt: near + w.board.convert(direction: SIMD3(-1, 0, 0), to: nil) * (0.02 * Float(k)), loaded: false), right: hold())
    }
    check(pair[0].state == .airborne || pair[0].state == .falling, "your other hand can flick while you hold one")
    check(g.rock(inHand: 1) != nil && !g.hands[1].middle.loaded, "and the hand with the rock doesn't load a flick")
    w.idle(0.6)

    // What it does to the tougher ones.
    w.quiet()
    g.refillRocks()
    w.idle(0.5)
    let crusher = w.target(.crusher, at: SIMD3(0.05, 0, 0.05)).first!
    w.throwRock(at: crusher)
    check(crusher.isAlive && crusher.hp < crusher.maxHP && crusher.state == .stunned, "a heavy robot is hurt and staggers")
    g.kill(crusher, by: nil)
    let shielded = w.target(.troopers, at: SIMD3(0, 0, 0.05)).first!
    g.addShield(shielded)
    w.throwRock(at: shielded, from: 0)
    check(!shielded.shield && shielded.hp == shielded.maxHP && shielded.isAlive, "a shield takes the first rock")
    w.idle(0.8)
    g.addShield(shielded)
    w.throwRock(at: shielded, from: 2, hold: Tuning.flickChargeTime + 0.1)
    check(!shielded.isAlive || (!shielded.shield && shielded.state == .airborne), "a charged one goes straight through")
    w.quiet()
    g.refillRocks()
    w.idle(0.5)
    let drone = w.target(.drones, at: SIMD3(0.1, 0, 0)).first!
    w.throwRock(at: drone)
    w.idle(1)
    check(!drone.isAlive, "drones too: it goes up after them")
    let carrier = w.target(.scrappers, at: SIMD3(0, 0, -0.05)).first!
    let friend = w.target(.troopers, at: SIMD3(0.035, 0, -0.05)).first!
    g.addBomb(carrier)
    w.throwRock(at: carrier, from: 0)
    check(!carrier.isAlive && !friend.isAlive && g.stats.bombTosses == 1, "a bomb carrier goes off among its friends")

    // Another robot in the way takes it instead; brackets prefer robots to buildings.
    w.quiet()
    g.refillRocks()
    w.idle(0.5)
    let back = w.target(.scrappers, at: SIMD3(0, 0, -0.1)).first!
    w.pickRock(1)
    w.holdRock(at: { back.aimPoint }, for: 0.2)
    check(g.rocks[1].mark == .foe(back.id), "it locks on to the robot, not the core behind it")
    w.snapRock(from: w.aim(at: back.aimPoint))
    // Stood right in front of it as the rock comes down.
    let blocker = g.spawn(.crusher, team: .enemy, at: back.position + SIMD3(0, 0, 0.045), cardLevel: 1).first!
    g.setState(blocker, .moving)
    blocker.stats.speed = 0
    for _ in 0..<Int(1.2 / dt) where g.rocks[1].place == .air { w.step() }
    check(back.isAlive && blocker.hp < blocker.maxHP, "a big one stepping in front of it takes the hit")
    w.quiet()

    // A supply crate with one of theirs beside it.
    g.refillRocks()
    g.nextSupply = g.battleTime
    w.step()
    g.nextSupply = .infinity
    w.idle(0.8)
    if let crate = g.supply {
        let looter = w.target(.troopers, at: crate.spot + SIMD3(0, 0, -0.055)).first!
        looter.stun = 5
        g.setState(looter, .stunned)
        w.pickRock(0)
        w.holdRock(at: { crate.spot + SIMD3(0, 0.012, 0) }, for: 0.2)
        check(g.rocks[0].mark == .crate, "it locks on to a supply crate with a robot beside it")
        w.snapRock(from: w.aim(at: crate.spot + SIMD3(0, 0.012, 0)))
        for _ in 0..<Int(1.2 / dt) where g.rocks[0].place == .air { w.step() }
        check(g.supply == nil && g.stats.crateBombs == 1 && !looter.isAlive, "and sets it off, robot and all")
    } else { check(false, "a crate drops to throw at") }

    // Off the table: gone, and it comes round again.
    g.refillRocks()
    w.idle(0.5)
    g.rocks[2].move(to: .hand(1))
    g.rocks[2].position = SIMD3(0.2, 0.05, 0.1)
    g.throwRock(g.rocks[2], velocity: w.board.convert(direction: SIMD3(1, 0, 0), to: nil) * 3, charge: 0)
    w.idle(2)
    check(g.rocks[2].place == .gone, "thrown off the table, it's gone")
    w.idle(Tuning.rockRecharge * 3)
    check(ready() == Tuning.rocks, "and comes round again")

    // Look at the bin and pinch from your lap: it jumps to your fingers.
    let lap = w.world(SIMD3(0.2, -0.05, 0.6))
    for _ in 0..<3 { w.step(right: HandPose(flickAt: lap, loaded: false)) }
    w.tracking.injectHandsAuthorized(true)
    w.step(right: HandPose(pinchAt: lap))
    g.pinchRocks(on: g.rockBin!)
    for _ in 0..<20 { w.step(right: HandPose(pinchAt: lap)) }
    check(g.rock(inHand: 1).map { simd_distance(w.world($0.position), lap) < 0.03 } ?? false, "look at the bin and pinch, and one jumps to your fingers")
    g.pinchRocks(on: g.rockBin!)
    check(ready() == 2, "one rock a pinch")
    g.handleTap(on: g.rockBin!, worldPoint: w.world(Layout.rockBin))
    check(g.rocks.allSatisfy { $0.place != .air } && ready() == 2, "with your hands tracked, a tap doesn't throw one by itself")

    // A pause and the end of the fight take it out of your hand.
    g.pause()
    check(g.rock(inHand: 1) == nil, "pausing drops it")
    g.resume()
    w.tracking.injectHandsAuthorized(false)
    w.idle(0.5)

    // Without hand tracking: tap the bin.
    let target = w.target(.scrappers, at: SIMD3(0.05, 0, 0.1)).first!
    let other = w.target(.scrappers, at: SIMD3(0.05, 0, -0.2)).first!
    g.handleTap(on: g.rockBin!, worldPoint: w.world(Layout.rockBin))
    w.idle(1)
    check(!target.isAlive && other.isAlive, "without hand tracking, a tap on the bin throws one at the robot nearest your core")

    // Robots walk round the bin.
    let friendly = g.spawn(.troopers, team: .player, at: Layout.rockBin + SIMD3(0.004, 0, 0), cardLevel: 1, count: 1).first!
    w.idle(1)
    check(simd_distance(friendly.flat, Layout.rockBin.xz) > 0.025, "your robots don't stand in the bin")
    check(!g.canDeploy(.turret, at: Layout.rockBin, team: .player) && g.canDeploy(.troopers, at: Layout.rockBin, team: .player),
          "and you can't build a turret on it")

    w.pickRock(g.rocks.firstIndex(where: \.isReady)!)
    check(g.rock(inHand: 1) != nil, "one more in hand")
    if let core = w.base(.enemy, .core) { g.damage(core, core.hp + 1, from: nil, team: .player) }
    w.step()
    check(g.rock(inHand: 1) == nil, "the end of the fight drops it")
    // The results come up with a robot over the board, another past its edge, and a rock, all in the air.
    let over = w.target(.scrappers, at: SIMD3(0, 0, 0)).first!, past = w.target(.scrappers, at: SIMD3(0, 0, -0.1)).first!
    for (c, x) in [(over, Float(0)), (past, -0.6)] {
        g.launch(c, along: SIMD3(-1, 0, 0), power: 2)
        c.position = SIMD3(x, 0.05, 0)
        c.velocity = .zero
    }
    g.rocks[0].move(to: .air)
    g.endTimer = 0.001
    w.step()
    check(g.phase == .results && over.position.y == 0 && past.entity.parent == nil && g.rocks[0].place == .gone,
          "nothing hangs in the air behind the results")
    w.idle(3)
    let bins = { g.board!.children.filter { $0.name == "rockBin" || $0.name == "rock" || $0.name == "rockReticle" }.count }
    g.prepareLevel(3)
    check(bins() == 1 + 2 * Tuning.rocks, "the next battle starts with one fresh bin (\(bins()))")
}

/// Rocks reach what your fingers can't: a sniper on your shelf, a breach in your wall.
@MainActor
func rockRoomChecks() {
    print("Rocks across the room")
    let w = World()
    w.setUp(level: 6)
    let g = w.game
    g.ai.enabled = false
    w.fight()
    w.quiet()
    g.placeNest()
    w.idle(0.7)
    if let sniper = g.nest?.sniper {
        w.throwRock(at: sniper)
        w.idle(2.5)
        check(!sniper.isAlive && g.roomStats.snipers == 1 && g.nest == nil, "a rock knocks a sniper off its perch")
    } else { check(false, "a sniper to throw at") }
    g.openBreach()
    w.idle(0.3)
    if let breach = g.breach {
        let flicks = g.flickCharges
        w.pickRock(0)
        w.holdRock(at: { breach.wall.spot }, for: 0.3)
        check(g.rocks[0].mark == .breach, "it locks on to a wall breach")
        w.snapRock(from: w.aim(at: breach.wall.spot))
        for _ in 0..<Int(1.5 / dt) where g.rocks[0].place == .air { w.step() }
        check(g.breach == nil && g.roomStats.sealed == 1 && g.flickCharges == flicks, "and seals it, for no flick")
    } else { check(false, "a breach to throw at") }
}
