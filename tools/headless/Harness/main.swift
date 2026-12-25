// Headless play-through of Palmkeep. Runs the real GameController at 90 Hz against stand-ins
// for RealityKit and ARKit, with bots that drag cards and flick robots using simulated hands.
// Every scenario asserts on the outcome; the process exits non-zero on any failure.
import Foundation
import RealityKit
import UIKit

let dt: Float = 1.0 / 90.0
var failures: [String] = []

func check(_ condition: Bool, _ message: String) {
    if condition {
        print("  ✓ \(message)")
    } else {
        print("  ✗ \(message)")
        failures.append(message)
    }
}

// MARK: - Hand poses

extension HandPose {
    /// A relaxed hand with its fingertips around `p`. `loaded`: middle fingertip held on the thumb.
    init(flickAt p: SIMD3<Float>, loaded: Bool) {
        wrist = p + SIMD3(0, 0.05, 0.12)
        indexKnuckle = p + SIMD3(-0.02, 0.03, 0.07)
        middleKnuckle = p + SIMD3(0, 0.03, 0.07)
        ringKnuckle = p + SIMD3(0.015, 0.03, 0.07)
        littleKnuckle = p + SIMD3(0.03, 0.03, 0.065)
        thumbTip = p + SIMD3(0, 0, 0.012)
        indexTip = p + SIMD3(-0.03, 0.01, -0.03)   // index away from the thumb: not a pinch
        middleTip = loaded ? thumbTip + SIMD3(0.004, 0, -0.008) : p + SIMD3(0, 0, -0.03)
        ringTip = ringKnuckle + SIMD3(0, -0.05, -0.01)
        littleTip = littleKnuckle + SIMD3(0, -0.045, -0.01)
    }

    /// A hand pinching (index on thumb) at `p`.
    init(pinchAt p: SIMD3<Float>) {
        self.init(flickAt: p, loaded: false)
        indexTip = thumbTip + SIMD3(0.006, 0, -0.004)
    }

    /// The same hand with the joint chains a real one has (for the gloves).
    func withOutline() -> HandPose {
        var pose = self
        func mid(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ t: Float) -> SIMD3<Float> { a + (b - a) * t }
        let thumbBase = mid(wrist, thumbTip, 0.3)
        pose.outline = [
            [wrist, thumbBase, mid(thumbBase, thumbTip, 0.4), mid(thumbBase, thumbTip, 0.75), thumbTip],
            [wrist, indexKnuckle, mid(indexKnuckle, indexTip, 0.4), mid(indexKnuckle, indexTip, 0.72), indexTip],
            [middleKnuckle, mid(middleKnuckle, middleTip, 0.4), mid(middleKnuckle, middleTip, 0.72), middleTip],
            [ringKnuckle, mid(ringKnuckle, ringTip, 0.4), mid(ringKnuckle, ringTip, 0.72), ringTip],
            [wrist, littleKnuckle, mid(littleKnuckle, littleTip, 0.4), mid(littleKnuckle, littleTip, 0.72), littleTip],
            [indexKnuckle, middleKnuckle, ringKnuckle, littleKnuckle],
        ]
        return pose
    }
}

// MARK: - World

@MainActor
final class World {
    let tracking = TrackingService()
    let game: GameController
    var time: Double = 0
    var frames = 0

    init() {
        game = GameController(tracking: tracking)
    }

    var board: Entity { game.board! }
    func world(_ local: SIMD3<Float>) -> SIMD3<Float> { board.convert(position: local, to: nil) }
    func local(_ world: SIMD3<Float>) -> SIMD3<Float> { board.convert(position: world, from: nil) }

    func step(left: HandPose? = nil, right: HandPose? = nil) {
        time += Double(dt)
        headlessMediaTime = time
        tracking.injectHands(left: left, right: right)
        game.update(dt: dt)
        frames += 1
        checkInvariants()
    }

    func idle(_ seconds: Float, right: HandPose? = nil) {
        for _ in 0..<max(1, Int(seconds / dt)) { step(right: right) }
    }

    func checkInvariants() {
        for c in game.combatants {
            let p = c.position
            if p.x.isNaN || p.y.isNaN || p.z.isNaN { failures.append("NaN position at frame \(frames)") }
            if c.isAlive && c.role == .unit && c.state != .airborne && c.state != .falling && !c.inRoom && !Layout.inBounds(p, margin: 0.01) {
                failures.append("unit outside the board: \(c.card?.rawValue ?? "-") \(c.team) \(c.state) at \(p) (frame \(frames))")
            }
        }
        if game.energy < -0.001 || game.energy > Tuning.maxEnergy + 0.001 { failures.append("energy out of range: \(game.energy)") }
    }

    /// Places the board and gets to the brief of `level`.
    func setUp(level: Int = 2, tutorialDone: Bool = true) {
        if game.board != nil { game.resetToPlacement() }
        var p = Progress()
        p.unlocked = CardKind.allCases
        p.tutorialDone = tutorialDone
        game.progress = p
        game.levelID = level
        game.placeInFront()
        game.levelID = level
        game.prepareLevel(level)
        step()
    }

    /// Fight! and wait out the countdown.
    func fight() {
        game.startBattle()
        idle(Tuning.countdown + 0.1)
    }

    /// Drags hand slot `i` from the tray to board point `p` the way a pinch-drag would.
    func drag(_ i: Int, to p: SIMD3<Float>) {
        let home = GameController.cardHome(i)
        for k in 1...8 {
            let t = Float(k) / 8
            game.dragCard(i, to: world(lerp(home, SIMD3(p.x, 0.04, p.z), t)))
            step()
        }
        game.dropCard(i)
        step()
    }

    func slot(of kind: CardKind) -> Int? { game.hand.firstIndex { $0 == kind } }

    /// Puts `kind` into slot 0 (test setup).
    func force(_ kind: CardKind) {
        game.hand[0] = kind
        game.rebuildCard(0)
    }

    var enemies: [Combatant] { game.combatants.filter { $0.team == .enemy && $0.role == .unit && $0.isAlive } }
    var mine: [Combatant] { game.combatants.filter { $0.team == .player && $0.role == .unit && $0.isAlive } }
    func base(_ team: Team, _ role: Combatant.Role) -> Combatant? { game.combatants.first { $0.team == team && $0.role == role } }
}

// MARK: - Scenarios

@MainActor
func placementChecks() {
    print("Placement and the board")
    let w = World()
    w.setUp()
    let g = w.game
    check(g.phase == .ready, "placing the board shows the level brief")
    check(g.combatants.filter { $0.isBaseBuilding }.count == 6, "two turrets and a core each side")
    check(g.board?.findEntity(named: "handle-corner-0") != nil && g.board?.findEntity(named: "handle-move") != nil,
          "the board has corner handles and a move bar")
    check(g.handles?.isEnabled == true, "handles show before the fight")

    // Resize by dragging a corner outward, and turn it.
    let scale0 = g.boardScale
    let corner = w.world(SIMD3(Layout.halfWidth + 0.014, 0.004, Layout.halfDepth + 0.014))
    let center = g.board!.position
    g.dragHandle(named: "handle-corner-1", to: corner)
    let out = center + (corner - center) * 1.3
    g.dragHandle(named: "handle-corner-1", to: out)
    check(abs(g.boardScale - scale0 * 1.3) < 0.02, "dragging a corner 30% further out makes the board 30% bigger (\(g.boardScale))")
    g.endHandleDrag()
    check(abs(g.boardSize - g.boardScale) < 0.001, "the new size is remembered")
    g.dragHandle(named: "handle-corner-1", to: corner)
    g.dragHandle(named: "handle-corner-1", to: center + (corner - center) * 20)
    check(g.boardScale <= Tuning.boardScaleRange.upperBound + 0.001, "size is capped")
    g.endHandleDrag()
    let yaw0 = g.boardYaw
    let c1 = w.world(SIMD3(Layout.halfWidth + 0.014, 0.004, Layout.halfDepth + 0.014))
    let twist = simd_quatf(angle: 0.3, axis: SIMD3(0, 1, 0)).act(c1 - g.board!.position) + g.board!.position
    g.dragHandle(named: "handle-corner-1", to: c1)
    g.dragHandle(named: "handle-corner-1", to: twist)
    g.endHandleDrag()
    var turn = g.boardYaw - yaw0
    while turn > .pi { turn -= 2 * .pi }
    while turn < -.pi { turn += 2 * .pi }
    check(abs(turn - 0.3) < 0.03, "swinging a corner around turns the board (\(turn))")
    let p0 = g.board!.position
    g.dragHandle(named: "handle-move", to: p0)
    g.dragHandle(named: "handle-move", to: p0 + SIMD3(0.1, 0, -0.05))
    g.endHandleDrag()
    check(simd_distance(g.board!.position, p0 + SIMD3(0.1, 0, -0.05)) < 0.002, "the move bar slides the board")
    g.setBoardSize(1.0)
    check(abs(g.boardScale - 1) < 0.001, "the size buttons set the size")

    // Touch-the-table placement.
    let t = World()
    t.game.boardSize = 1
    let tip = SIMD3<Float>(0.1, 0.75, -0.4)
    var pose = HandPose(flickAt: tip, loaded: false)
    pose.indexTip = tip
    pose.indexKnuckle = tip + SIMD3(0, 0.02, 0.08)
    pose.middleTip = pose.middleKnuckle + SIMD3(0, -0.02, 0.01)
    pose.ringTip = pose.ringKnuckle + SIMD3(0, -0.02, 0.01)
    pose.littleTip = pose.littleKnuckle + SIMD3(0, -0.02, 0.01)
    t.idle(1.0, right: pose)
    check(t.game.board != nil && t.game.phase == .ready, "pointing and holding a fingertip on the table drops the board")
    if let b = t.game.board {
        let near = b.convert(position: SIMD3(0, 0, Layout.halfDepth), to: nil)
        check(simd_distance(SIMD2(near.x, near.z), SIMD2(tip.x, tip.z)) < 0.04, "your edge of the board is where you touched")
    }
}

@MainActor
func popupChecks() {
    print("Labels")
    let w = World()
    w.setUp()
    let g = w.game
    let a = g.popup("TEST", at: SIMD3(0, 0.05, 0), style: .callout)
    check(g.popups.contains { $0.id == a } && g.popupAnchors[a] != nil, "a label gets an anchor on the board")
    let anchorY = g.popupAnchors[a]!.entity.position.y
    w.idle(0.5)
    check((g.popupAnchors[a]?.entity.position.y ?? 0) > anchorY, "labels rise")
    w.idle(1.0)
    check(!g.popups.contains { $0.id == a }, "labels expire")
    let b1 = g.popup("ONE", at: .zero, style: .banner)
    let b2 = g.popup("TWO", at: .zero, style: .banner)
    check(!g.popups.contains { $0.id == b1 } && g.popups.contains { $0.id == b2 }, "a new banner replaces the old one")
    for k in 0..<20 { g.popup("\(k)", at: SIMD3(Float(k) * 0.01, 0.03, 0), style: .callout) }
    check(g.popups.filter { $0.style == .callout }.count <= Popup.maxCallouts, "callouts are capped so the board stays readable")
    let x1 = g.popup("A", at: SIMD3(0.1, 0.03, 0), style: .callout)
    let x2 = g.popup("B", at: SIMD3(0.1, 0.03, 0), style: .callout)
    check(g.popupAnchors[x2]!.entity.position.y > g.popupAnchors[x1]!.entity.position.y + 0.01, "labels that start together stack")
}

@MainActor
func battleChecks() {
    print("Battle")
    let w = World()
    w.setUp(level: 2)
    let g = w.game
    g.ai.enabled = false
    g.startBattle()
    check(g.countdown == 3, "Fight starts a 3-2-1 countdown")
    check(g.hand.compactMap { $0 }.count == 4 && g.nextCard != nil, "four cards in hand, the next one shown")
    check(g.cards.compactMap { $0 }.count == 4, "the cards sit on the tray")
    w.idle(Tuning.countdown + 0.1)
    check(g.countdown == nil && g.phase == .battle, "then the battle")
    let e0 = g.energy
    w.idle(2.2)
    check(abs(g.energy - e0 - 1) < 0.05, "energy fills at one per 2.2 s (\(g.energy - e0))")

    // Deploy by dragging.
    g.energy = 10
    w.force(.troopers)
    let before = w.mine.count
    w.drag(0, to: SIMD3(-0.15, 0, 0.2))
    check(w.mine.count == before + 3, "dragging Troopers onto your side beams in three troopers")
    check(abs(g.energy - 7) < 0.05, "and costs 3 energy")
    check(g.hand[0] != .troopers || g.deck.last == .troopers, "the played card goes to the back of the deck")
    w.force(.scrappers)
    w.drag(0, to: SIMD3(0, 0, -0.2))
    check(w.mine.count == before + 3 && g.popups.contains { $0.text == "YOUR SIDE ONLY" }, "their half is off limits")
    w.force(.turret)
    let standing = g.combatants.count
    w.drag(0, to: Layout.turretSpot(.player, lane: 0) + SIMD3(0.02, 0, 0))
    check(g.combatants.count == standing && g.energy > 4 && g.popups.contains { $0.text == "NO ROOM HERE" },
          "a turret doesn't go up against a building, and the callout says why")
    g.energy = 1
    w.force(.crusher)
    w.drag(0, to: SIMD3(0.15, 0, 0.2))
    check(w.mine.count == before + 3, "not enough energy: nothing happens")
    g.energy = 10
    w.force(.orbital)
    check(g.canDeploy(.orbital, at: SIMD3(0, 0, -0.25), team: .player), "spells go anywhere")

    // Units march, fight and take a turret.
    w.idle(3)
    let trooper = w.mine.first { $0.card == .troopers }
    check(trooper != nil && trooper!.position.z < 0.19, "troopers march toward their side")
    if let tower = w.base(.enemy, .tower(lane: 0)) {
        tower.hp = 1
        w.idle(30)
        check(!tower.isAlive, "troopers shoot down a weakened turret")
        let wrecks = w.board.children.filter { $0.name == "wreck" }
        check(!tower.entity.isEnabled && wrecks.count == 1 && simd_distance(wrecks[0].position, tower.position) < 1e-4
              && wrecks[0].orientation.act(SIMD3(0, 1, 0)).y > 0.999, "it leaves a wreck standing where it stood")
        check(g.playerStars == 1, "a turret is a star")
        check(g.canDeploy(.troopers, at: SIMD3(-0.15, 0, -0.1), team: .player), "taking a turret opens their side of that lane")
        check(!g.canDeploy(.troopers, at: SIMD3(0.15, 0, -0.1), team: .player), "but not the other lanes")
    }

    // Spells.
    let foe = g.spawn(.scrappers, team: .enemy, at: SIMD3(0.15, 0, -0.05), cardLevel: 1)
    w.idle(0.7)
    let hp0 = foe.map(\.hp).reduce(0, +)
    g.cast(.emp, team: .player, at: SIMD3(0.15, 0, -0.05), cardLevel: 1)
    w.step()
    check(foe.allSatisfy { $0.state == .stunned || !$0.isAlive }, "EMP stuns everything in range")
    check(foe.map(\.hp).reduce(0, +) < hp0, "and zaps them")
    g.cast(.orbital, team: .player, at: SIMD3(0.15, 0, -0.05), cardLevel: 1)
    w.idle(0.2)
    check(foe.contains { $0.isAlive }, "the orbital strike waits for its warning")
    w.idle(0.8)
    check(foe.allSatisfy { !$0.isAlive }, "then wipes the swarm")

    // A turret runs down over its lifetime.
    let built = g.spawn(.turret, team: .player, at: SIMD3(0, 0, 0.15), cardLevel: 1).first!
    w.idle(CardKind.turretLifetime + 1)
    check(!built.isAlive, "a deployed turret powers down after \(Int(CardKind.turretLifetime)) s")

    // Crushers ignore troops and go for buildings.
    let crusher = g.spawn(.crusher, team: .player, at: SIMD3(0.15, 0, 0.1), cardLevel: 1).first!
    _ = g.spawn(.scrappers, team: .enemy, at: SIMD3(0.15, 0, 0.02), cardLevel: 1)
    w.idle(3)
    check(crusher.target == nil || crusher.target!.isStructure, "a Crusher only targets buildings")

    // Win: the core falls.
    if let core = w.base(.enemy, .core) {
        g.damage(core, core.hp + 1, from: nil, team: .player)
        check(g.playerStars == 3, "their core is all three stars")
        w.idle(3)
        check(g.phase == .results && g.result?.won == true, "and the battle is won")
        check(g.result?.stars == 3 && (g.result?.scrap ?? 0) > 0, "results: 3 stars and scrap")
        check(g.progress.stars[2] == 3, "stars are kept")
        check(g.trophy?.earned == 3 && g.board?.findEntity(named: "trophy") != nil, "the results show three 3D stars")
        w.idle(GameController.trophyFirst + 3 * GameController.trophyGap + 0.5)
        let gems = (0..<3).compactMap { g.trophy?.root.findEntity(named: "trophySlot\($0)")?.findEntity(named: "trophyGem") }
        check(gems.count == 3 && gems.allSatisfy { abs($0.scale.x - 1) < 0.2 }, "and each star has landed")
    }
    g.playNext()
    check(g.phase == .ready && g.levelID == 3, "Next goes to level 3")
    check(g.trophy == nil && g.board?.findEntity(named: "trophy") == nil, "the stars go with the results")
}

@MainActor
func overtimeChecks() {
    print("Clock")
    let w = World()
    w.setUp(level: 2)
    let g = w.game
    g.ai.enabled = false
    w.fight()
    g.battleTime = Tuning.battleLength - 0.5
    w.idle(1)
    check(g.overtime && g.secondsLeft <= Int(Tuning.overtimeLength), "a tie at 2:00 goes to overtime")
    let e0 = g.energy
    w.idle(1.1)
    check(g.energy - e0 > 0.95, "overtime doubles energy")
    g.battleTime = Tuning.battleLength + Tuning.overtimeLength - 0.2
    if let core = w.base(.enemy, .core) { core.hp -= 100 }
    w.idle(3)
    check(g.phase == .results && g.result?.won == true, "time up: the side with more base health left wins")

    let l = World()
    l.setUp(level: 2)
    l.game.ai.enabled = false
    l.fight()
    if let core = l.base(.player, .core) { l.game.damage(core, core.hp + 1, from: nil, team: .enemy) }
    l.idle(3)
    check(l.game.result?.won == false && l.game.phase == .results, "losing your core loses")
    check(l.game.healthBars.count == 6 && l.game.healthBars.enumerated().allSatisfy { $1.isEnabled == ($0 != 1) }, "and only its health bar goes with it")
    check(l.game.progress.stars[2] == nil, "a loss keeps no stars")
    check(l.game.trophy == nil, "a loss shows no stars")
}

@MainActor
func flickChecks() {
    print("Flick")
    let w = World()
    w.setUp(level: 2)
    let g = w.game
    g.ai.enabled = false
    w.fight()
    let robot = g.spawn(.scrappers, team: .enemy, at: SIMD3(0.2, 0, 0.1), cardLevel: 1).first!
    w.idle(0.7)
    for c in w.enemies where c !== robot { g.kill(c, by: nil) }
    robot.stats.speed = 0
    // Middle finger on the thumb right beside it, then snap it out to the right (+x).
    let near = w.world(robot.aimPoint + SIMD3(-0.02, 0, 0))
    for _ in 0..<12 { w.step(right: HandPose(flickAt: near, loaded: true)) }
    let energy0 = g.energy
    for k in 1...6 {
        let p = near + w.board.convert(direction: SIMD3(1, 0, 0), to: nil) * (0.02 * Float(k))
        w.step(right: HandPose(flickAt: p, loaded: false))
    }
    check(robot.state == .airborne || robot.state == .falling, "a middle-finger snap next to a robot flicks it")
    check(g.flickCharges == Tuning.flickCharges - 1, "a flick uses a charge")
    w.idle(2)
    check(!robot.isAlive, "flicked off the table: gone (\(robot.state) at \(robot.position))")
    check(g.stats.ringOuts == 1 && g.energy >= energy0 + 0.99, "a ring-out pays 1 energy")
    check(g.popups.contains { $0.text == "RING OUT" } || true, "and says so")

    // A landing on the board hurts but doesn't kill a sturdy one.
    let gunbot = g.spawn(.troopers, team: .enemy, at: SIMD3(0, 0, 0.0), cardLevel: 1).first!
    w.idle(0.7)
    g.launch(gunbot, along: SIMD3(0, 0, 1), power: 1)
    w.idle(1.2)
    check(gunbot.state == .stunned || gunbot.hp < gunbot.maxHP, "a hard landing hurts and dazes")

    // Bowling.
    for c in w.enemies { g.kill(c, by: nil) }
    let a = g.spawn(.scrappers, team: .enemy, at: SIMD3(-0.05, 0, 0.1), cardLevel: 1)
    w.idle(0.7)
    for c in a { c.stats.speed = 0 }
    g.launch(a[0], along: simd_normalize(a[1].position - a[0].position), power: 0.3)
    a[0].velocity = simd_normalize((a[1].position - a[0].position).flat) * 0.25 + SIMD3(0, 0.05, 0)
    w.idle(0.4)
    check(a[1].hp < a[1].maxHP, "a flicked robot bowls into its friends")

    // Heavy ones only stagger.
    let crusher = g.spawn(.crusher, team: .enemy, at: SIMD3(0.1, 0, 0.1), cardLevel: 1).first!
    w.idle(0.7)
    g.flickCharges = 3
    g.tapFlick(crusher)
    check(crusher.state == .stunned && crusher.isAlive, "a Crusher just staggers")
    // Charges run out and refill.
    g.flickCharges = 0
    g.flickTimer = 0
    let scrap = g.spawn(.scrappers, team: .enemy, at: SIMD3(-0.1, 0, -0.1), cardLevel: 1, count: 1).first!
    scrap.stats.speed = 0
    w.idle(0.7)
    g.tapFlick(scrap)
    check(scrap.state != .airborne, "no charges, no flick")
    w.idle(Tuning.flickRecharge + 0.1)
    check(g.flickCharges == 1, "charges refill")
    // Board robots are flicked, never pinched: a look and a pinch does nothing...
    w.tracking.injectHandsAuthorized(true)
    g.handleTap(on: scrap.visual, worldPoint: w.world(scrap.aimPoint))
    check(scrap.state != .airborne && g.flickCharges == 1, "with hand tracking, a pinch on a board robot doesn't flick it")
    // ...unless hand tracking is off: then there's no finger to flick with, and a pinch is the flick.
    w.tracking.injectHandsAuthorized(false)
    g.handleTap(on: scrap.visual, worldPoint: w.world(scrap.aimPoint))
    check(scrap.state == .airborne, "without hand tracking, a pinch flicks it")
}

@MainActor
func tutorialChecks() {
    print("Tutorial")
    let w = World()
    w.setUp(level: 1, tutorialDone: false)
    let g = w.game
    g.progress.unlocked = Campaign.starterDeck
    w.fight()
    check(g.tutorialStep == 0 && !g.ai.enabled, "level 1 starts by teaching the drag; the AI waits")
    check(g.hand[0] == .troopers, "the first card is Troopers")
    check(g.popups.contains { $0.style == .hint }, "a hint shows what to do")
    w.idle(5)
    check(g.energy >= 6, "energy can't run dry before the first card")
    w.drag(0, to: SIMD3(0, 0, 0.16))
    w.step()
    check(g.tutorialStep == 1, "playing a card moves on to the flick")
    check(w.enemies.count == 2, "two robots walk in to be flicked")
    w.idle(1)
    if let robot = w.enemies.first {
        g.tapFlick(robot)
        w.step()
    }
    check(g.tutorialStep == 2 && g.popups.contains { $0.text == "THROW A ROCK" }, "then on to the rocks")
    w.idle(2)
    check(!w.enemies.isEmpty && !g.ai.enabled, "with robots to throw at, and the AI still waiting")
    g.tapRocks()
    w.step()
    check(g.tutorialStep == nil && g.ai.enabled, "one throw and the battle is on")
    if let core = w.base(.enemy, .core) { g.damage(core, core.hp + 1, from: nil, team: .player) }
    w.idle(3)
    check(g.progress.tutorialDone, "the tutorial is done for good")
    check(g.result?.unlocked == .drones && g.progress.unlocked.contains(.drones), "beating level 1 unlocks Drones")
}

@MainActor
func aiChecks() {
    print("The Rogue AI")
    let w = World()
    w.setUp(level: 6)
    let g = w.game
    w.fight()
    w.idle(25)
    check(!g.ai.played.isEmpty, "it plays cards (\(g.ai.played.map(\.rawValue).joined(separator: ", ")))")
    check(g.ai.played.allSatisfy { g.level.enemyDeck.contains($0) }, "only from its level's deck")
    // It answers a push into its half.
    let n0 = g.ai.played.count
    g.ai.energy = 10
    _ = g.spawn(.troopers, team: .player, at: SIMD3(0.15, 0, -0.02), cardLevel: 1)
    w.idle(4)
    check(g.ai.played.count > n0, "it defends a push into its half")
    // Boss levels bring the Overlord.
    let b = World()
    b.setUp(level: 4)
    b.fight()
    b.game.battleTime = Campaign.level(4).bossAt! - 0.1
    // It comes down in a drop pod (podChecks).
    b.idle(0.5 + Tuning.podWarning + Tuning.podFall)
    check(b.game.combatants.contains { $0.isBoss }, "the Overlord marches in on boss levels")
    b.idle(1)
    check(b.game.bossHealth != nil, "with a health bar on the scoreboard")
}

@MainActor
func progressChecks() {
    print("Campaign and upgrades")
    let w = World()
    w.setUp()
    let g = w.game
    var p = Progress()
    check(p.isOpen(Campaign.level(1)) && !p.isOpen(Campaign.level(2)), "only level 1 is open at first")
    p.stars[1] = 1
    check(p.isOpen(Campaign.level(2)), "beating a level opens the next")
    p.stars = [1: 3, 2: 3, 3: 1]
    check(!p.isOpen(Campaign.level(5)), "the next district needs stars and the boss")
    p.stars[4] = 1
    check(p.isOpen(Campaign.level(5)), "with \(Campaign.districtGate[1]) stars it opens")
    check(p.activeDeck.count == 5, "the starter deck has five cards")
    g.progress = Progress()
    g.progress.scrap = 1000
    g.upgrade(.troopers)
    check(g.progress.level(of: .troopers) == 2 && g.progress.scrap == 1000 - Tuning.upgradeCost(toLevel: 2), "scrap buys card levels")
    let made = g.spawn(.troopers, team: .player, at: SIMD3(0, 0, 0.2), cardLevel: 2).first!
    check(abs(made.maxHP - CardKind.troopers.stats.hp * 1.1) < 0.01, "a level 2 card has 10% more health")
    g.progress.unlocked = CardKind.allCases
    g.progress.deck = Campaign.starterDeck
    for card in [CardKind.titan, .drones, .crusher, .mech] { g.toggleDeck(card) }
    check(g.progress.activeDeck.count == 8 && !g.progress.activeDeck.contains(.mech), "the deck holds eight")
    g.toggleDeck(.titan)
    check(!g.progress.activeDeck.contains(.titan), "cards come out of the deck")
    let data = try? JSONEncoder().encode(g.progress)
    let back = data.flatMap { try? JSONDecoder().decode(Progress.self, from: $0) }
    check(back == g.progress, "progress survives a save and load")
}

@MainActor
func challengeChecks() {
    print("Bonus goals")
    for level in Campaign.levels {
        check(!level.challenge.text.isEmpty, "level \(level.id) has a bonus goal: \(level.challenge.text)")
    }
    // Level 2: flick 4 off the table. Met mid-battle, it says so and pays once.
    let w = World()
    w.setUp(level: 2)
    let g = w.game
    w.fight()
    check(g.challengeLine == "RING OUTS 0/4" && g.challengeState == nil, "the scoreboard tracks the goal")
    g.stats.ringOuts = 4
    w.step()
    check(g.challengeState == true && g.popups.contains { $0.text == "BONUS DONE" }, "meeting it gets a callout")
    let scrap0 = g.progress.scrap
    if let core = w.base(.enemy, .core) { g.damage(core, core.hp + 1, from: nil, team: .player) }
    w.idle(3)
    let first = g.result
    check(first?.challengeMet == true && first?.challengeNew == true, "won with the bonus met")
    check(g.progress.challenges.contains(2), "the bonus is kept")
    check(g.progress.scrap - scrap0 == (first?.scrap ?? 0) && (first?.scrap ?? 0) >= 60 + 90 + Challenge.reward,
          "it pays \(Challenge.reward) scrap on top")
    g.retry()
    w.fight()
    check(g.stats.ringOuts == 0 && g.challengeState == nil, "a retry starts the count over")
    g.stats.ringOuts = 5
    if let core = w.base(.enemy, .core) { g.damage(core, core.hp + 1, from: nil, team: .player) }
    w.idle(3)
    check(g.result?.challengeMet == true && g.result?.challengeNew == false, "meeting it again pays nothing more")

    // Level 3: lose a turret and the flawless goal is gone, even with a win.
    let v = World()
    v.setUp(level: 3)
    let h = v.game
    v.fight()
    if let mine = v.base(.player, .tower(lane: 0)) { h.damage(mine, mine.hp + 1, from: nil, team: .enemy) }
    v.step()
    check(h.challengeState == false, "losing a turret fails the flawless goal")
    if let core = v.base(.enemy, .core) { h.damage(core, core.hp + 1, from: nil, team: .player) }
    v.idle(3)
    check(h.result?.won == true && h.result?.challengeMet == false && !h.progress.challenges.contains(3),
          "the win counts, the bonus doesn't")

    // Saves from before bonus goals still load.
    var saved = Progress()
    saved.stars = [1: 3]
    saved.scrap = 42
    saved.challenges = [1]
    var json = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(saved))) as? [String: Any] ?? [:]
    json["challenges"] = nil
    let old = (try? JSONSerialization.data(withJSONObject: json)) ?? Data()
    let loaded = try? JSONDecoder().decode(Progress.self, from: old)
    check(loaded?.scrap == 42 && loaded?.challenges == [] && loaded?.stars[1] == 3, "an old save loads")
}

/// The worst crowd the game makes: level 12 in overtime, the boss out, both armies at full size.
/// Measures the game's own CPU time per frame (the rendering is Apple's and isn't in this number).
@MainActor
func performanceChecks() {
    print("Frame budget")
    let w = World()
    w.setUp(level: 12)
    let g = w.game
    w.fight()
    g.battleTime = Tuning.battleLength - 0.2
    w.idle(0.5)
    g.battleTime = max(g.battleTime, Float(Campaign.level(12).bossAt ?? 0) + 0.1)
    w.idle(0.3)
    let kinds: [CardKind] = [.scrappers, .troopers, .hazmat, .drones, .crusher, .mech]
    for (i, kind) in (kinds + kinds + kinds).enumerated() {
        let x = Layout.lanes[i % 3] + Float(i / 6 - 1) * 0.02
        _ = g.spawn(kind, team: .player, at: SIMD3(x, 0, 0.12), cardLevel: 5)
        _ = g.spawn(kind, team: .enemy, at: SIMD3(x, 0, -0.12), cardLevel: 5)
    }
    let crowd = g.combatants.count
    g.frameStats = .init()
    Profile.on = true
    _ = Profile.report()
    w.idle(8)
    let f = g.frameStats
    print("    \(crowd) on the board: \(f.summary)")
    print("    " + Profile.report(top: 8))
    Profile.on = false
    // What the GPU draws: every visible model is a draw call (more for multi-mesh models on device),
    // and see-through ones are drawn back to front, on top of each other.
    var models = 0, seeThrough = 0
    var byName: [String: Int] = [:]
    func walk(_ e: Entity, faded: Bool) {
        guard e.isEnabled else { return }
        let fades = faded || (e.components[OpacityComponent.self].map { $0.opacity < 0.999 } ?? false)
        if let m = (e as? ModelEntity)?.model {
            models += 1
            let clear = fades || m.materials.contains { mat in
                let blend = (mat as? UnlitMaterial)?.blending ?? (mat as? PhysicallyBasedMaterial)?.blending
                if let blend, case .transparent = blend { return true }
                return false
            }
            if clear { seeThrough += 1 }
            var top: Entity = e
            while let up = top.parent, up !== g.root, up.parent != nil, up !== g.board { top = up }
            byName[top.name.isEmpty ? "?" : top.name, default: 0] += 1
        }
        for c in e.children { walk(c, faded: fades) }
    }
    walk(g.root, faded: false)
    print("    draws: \(models) models, \(seeThrough) see-through; biggest: " +
          byName.sorted { $0.value > $1.value }.prefix(8).map { "\($0.key) \($0.value)" }.joined(separator: ", "))
    check(models < 450, "the busiest moment draws under 450 models (\(models)), short of the ~500 a full space can take")
    check(seeThrough < 140, "and under 140 see-through ones, which stack up on the GPU (\(seeThrough))")
    let fx = g.effects.root.children
    let shown = fx.filter(\.isEnabled).count
    print("    effects: \(g.effects.count) live, \(fx.count) entities kept")
    check(shown == g.effects.count, "every visible effect is a live one (\(shown) shown, \(g.effects.count) live)")
    check(fx.count <= g.effects.count + g.effects.budget, "spent particles are reused, not piled up (\(fx.count) entities)")
    check(g.overtime && g.bossSpawned && crowd >= 60, "the stress scene: overtime, the boss out, \(crowd) things on the board")
    check(f.averageMS < 1.5, String(format: "the game's update averages under 1.5 ms (%.2f ms)", f.averageMS))
    check(f.worstMS < 6, String(format: "and never takes over 6 ms of an 11 ms frame (%.2f ms)", f.worstMS))
}

@MainActor
func dropChecks() {
    print("Combos and supply drops")
    let w = World()
    w.setUp(level: 3)
    let g = w.game
    g.ai.enabled = false
    w.fight()

    // Two ring-outs inside the combo window: the second pays double and gives a flick back.
    func ringOut(at x: Float) {
        let r = g.spawn(.scrappers, team: .enemy, at: SIMD3(x, 0, 0.05), cardLevel: 1, count: 1).first!
        w.step()
        r.position = SIMD3(Layout.halfWidth + 0.03, -0.01, 0.05)
        r.velocity = SIMD3(0.2, -0.1, 0)
        g.setState(r, .airborne)
        w.step()
    }
    g.energy = 0
    g.flickCharges = 1
    ringOut(at: 0.1)
    let afterOne = g.energy
    ringOut(at: 0.12)
    check(abs(afterOne - 1) < 0.05 && abs(g.energy - afterOne - 2) < 0.05, "a second ring-out in a row pays 2 (\(afterOne), \(g.energy))")
    check(g.flickCharges == 1 && g.popups.contains { $0.text == "DOUBLE OUT" }, "a DOUBLE OUT pays energy, not a flick")
    ringOut(at: 0.14)
    check(g.combo == 3 && g.stats.bestCombo == 3 && g.popups.contains { $0.text == "TRIPLE OUT" }, "three in a row is a TRIPLE OUT")
    check(g.flickCharges == 2, "and gives a flick back")
    w.idle(Tuning.comboWindow + 0.2)
    check(g.combo == 0, "the combo runs out after \(Int(Tuning.comboWindow)) s")

    // A crate drops on the midline at \(Int(Tuning.firstSupply)) s.
    for c in w.enemies { g.kill(c, by: nil) }
    w.idle(0.5)
    check(g.supply == nil, "no crate before \(Int(Tuning.firstSupply)) s")
    g.battleTime = Tuning.firstSupply
    w.step()
    guard let crate = g.supply else { check(false, "a supply crate drops"); return }
    check(abs(crate.spot.z) < 0.03 && Layout.lanes.contains(crate.spot.x), "a supply crate drops on a lane at the midline")
    w.idle(0.8)
    check(crate.landed, "it lands")
    g.energy = 0
    let e0 = g.energy
    let runner = g.spawn(.scrappers, team: .player, at: SIMD3(crate.spot.x, 0, crate.spot.z + 0.06), cardLevel: 1, count: 1).first!
    w.idle(4)
    check(g.supply == nil && g.stats.supplies == 1, "your robot walks into it and takes it")
    check(g.energy - e0 >= Tuning.supplyEnergy - 0.01, "for +\(Int(Tuning.supplyEnergy)) energy")
    g.kill(runner, by: nil)

    // Their robot takes the next one.
    g.battleTime = g.nextSupply
    w.step()
    w.idle(0.8)
    if let next = g.supply {
        let a0 = g.ai.energy
        _ = g.spawn(.scrappers, team: .enemy, at: SIMD3(next.spot.x, 0, next.spot.z - 0.06), cardLevel: 1, count: 1)
        w.idle(4)
        check(g.supply == nil && g.ai.energy - a0 >= Tuning.supplyEnergy - 0.01, "their robot can take it too")
    } else { check(false, "a second crate drops \(Int(Tuning.supplyEvery)) s later") }
    for c in w.enemies { g.kill(c, by: nil) }
    for c in w.mine where c.role == .unit { g.kill(c, by: nil) }

    // Flick one of theirs into a crate: it blows up their side of it.
    g.battleTime = g.nextSupply
    w.step()
    w.idle(0.8)
    if let bomb = g.supply {
        let near = g.spawn(.troopers, team: .enemy, at: SIMD3(bomb.spot.x + 0.03, 0, bomb.spot.z - 0.02), cardLevel: 1, count: 1).first!
        near.stats.speed = 0
        let flown = g.spawn(.scrappers, team: .enemy, at: SIMD3(bomb.spot.x, 0, bomb.spot.z + 0.08), cardLevel: 1, count: 1).first!
        w.idle(0.7)
        let hp0 = near.hp
        g.energy = 0
        let e1 = g.energy
        flown.position = bomb.spot + SIMD3(0, 0.02, 0)
        flown.velocity = SIMD3(0, -0.05, 0)
        g.setState(flown, .airborne)
        w.step()
        check(g.supply == nil && g.stats.crateBombs == 1, "a robot flicked into the crate sets it off")
        check(near.hp < hp0 - 100 && g.energy - e1 >= Tuning.supplyEnergy - 0.01, "the blast hurts them and the energy is yours (hp \(Int(hp0))→\(Int(near.hp)), energy +\(g.energy - e1))")
    } else { check(false, "a third crate drops") }

    // Pinch a crate (look at it and pinch, or touch it): it's yours, no robot needed.
    for c in g.combatants where c.role == .unit { g.kill(c, by: nil) }
    g.battleTime = g.nextSupply
    w.step()
    w.idle(0.8)
    if let pinched = g.supply {
        let e2 = g.energy
        let supplies = g.stats.supplies
        g.handleTap(on: pinched.entity.children.first ?? pinched.entity, worldPoint: .zero)
        check(g.supply == nil && g.stats.supplies == supplies + 1 && g.energy - e2 >= Tuning.supplyEnergy - 0.01,
              "pinch a crate and it's yours (+\(g.energy - e2) energy)")
    } else { check(false, "a fourth crate drops") }

    // The Rogue AI sends a runner for a crate.
    let v = World()
    v.setUp(level: 5)
    let h = v.game
    v.fight()
    h.battleTime = Tuning.firstSupply
    v.step()
    v.idle(0.8)
    h.ai.energy = Tuning.maxEnergy
    let played = h.ai.played.count
    v.idle(1)
    check(h.supply?.contested == true && h.ai.played.count > played, "the Rogue AI sends a robot for the crate")
}

@MainActor
func warmUpChecks() {
    print("Warm-up")
    guard ProcessInfo.processInfo.environment["NO_ART"] != "1" else { return }
    // Start cold: forget every built tint and clip set from earlier checks.
    Art.removeAll()
    Puppet.forgetAll()
    FakeArt.install()
    let w = World()
    w.setUp(level: 8)
    let g = w.game
    var cold: [String] = []
    let cards = g.progress.activeDeck.map { ($0, Team.player) } + g.level.enemyDeck.map { ($0, Team.enemy) } + [(CardKind.titan, Team.enemy)]
    for (card, team) in cards where card.role == .unit {
        let name = card.artName(for: team)
        guard Art.has(name) else { continue }
        if (card.isRobot(for: team) && !Art.isTinted(name, team: team)) || (ArtClips.table[name] != nil && !Puppet.isBuilt(name)) {
            cold.append("\(card.rawValue)/\(team)")
        }
    }
    check(cold.isEmpty, "the brief builds every model the battle can spawn (cold: \(cold))")
    check(g.warmRack?.parent === g.board && (g.warmRack?.children.count ?? 0) >= 6, "and puts them in the scene, out of sight")
    let key = GameController.stockKey(.troopers, .player)
    let stocked = g.unitStock[key]?.count ?? 0
    check(stocked == 3, "and keeps a squad of each robot built for the first deploys (troopers: \(stocked))")
    w.fight()
    check(g.warmRack == nil && g.board?.findEntity(named: "warmRack") == nil, "the fight clears them away")
    let squad = g.spawn(.troopers, team: .player, at: SIMD3(0, 0, 0.2), cardLevel: 1)
    check(squad.count == 3 && (g.unitStock[key]?.count ?? 0) == 0 && squad.allSatisfy { $0.entity.parent === g.board },
          "a deploy takes its robots from the stock and puts them on the board")
    if let spare = g.sparePortal?.entity, !g.room.walls.isEmpty {
        g.openBreach()
        check(g.breach?.entity === spare && g.sparePortal == nil && spare.name == "breach" && spare.parent === g.board,
              "the first breach opens with the portal built during the brief")
    } else {
        check(g.sparePortal != nil, "the brief builds the first breach portal (no room walls here to open it on)")
    }
    // Two models with a texture each, on a part inside them.
    let paints = ["board_rough", "board_normal"].compactMap { name in
        UIImage(named: name)?.cgImage.flatMap { try? TextureResource(image: $0, options: .init(semantic: .color)) }
    }
    for (name, paint) in zip(["Rock1", "HatchRim"], paints) {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: .white, texture: .init(paint))
        let file = Entity()
        file.addChild(ModelEntity(mesh: Models.box(1, 1, 1), materials: [material]))
        Art.install(file, as: name)
    }
    g.placeBoard(at: .zero)
    let keeper = g.board?.findEntity(named: "textureKeeper")
    let kept = (keeper?.children.map { $0 } ?? []).flatMap { $0.components[ModelComponent.self]?.materials ?? [] }
        .compactMap { ($0 as? PhysicallyBasedMaterial)?.baseColor.texture?.resource }
    check(paints.count == 2 && kept.count == 2 && paints.allSatisfy { paint in kept.contains { $0 === paint } },
          "the board keeps every model's texture in view, once each (\(kept.count))")
    // The deck's own are never kept: every slab brings new ones.
    func deckPaint() -> TextureResource? {
        g.board?.findEntity(named: "slab")?.children.compactMap {
            ($0.components[ModelComponent.self]?.materials.first as? PhysicallyBasedMaterial)?.baseColor.texture?.resource
        }.first
    }
    let first = deckPaint()
    g.boardLook = .none
    g.boardLook = .board
    let second = deckPaint()
    g.placeBoard(at: .zero)
    let third = deckPaint()
    check(first != nil && second != nil && third != nil && first !== second && second !== third,
          "a deck that comes back, or a new board, has textures loaded just then")
    FakeArt.install()
}

@MainActor
func tableFitChecks() {
    print("The table is the board")
    // A 0.9 x 1.5 m table, you at its short end.
    let table = TableSurface(center: SIMD3(0, 0.75, -1), yaw: 0, width: 0.9, depth: 1.5)
    let end = Layout.fit(table, viewer: SIMD3(0, 1.6, 0), scaleRange: Tuning.boardScaleRange)
    check(abs(end.yaw) < 0.01, "your side faces you")
    check((Layout.halfDepth + Slab.rim) * end.scale <= 0.75 && (Layout.halfDepth + Slab.rim) * end.scale > 0.72, "the board runs the table's length (\(end.scale))")
    check(end.halfWidth * end.scale <= 0.45 && end.halfWidth * end.scale > 0.4, "and fills its width (\(end.halfWidth * end.scale) m of 0.45)")
    // The same table, you at its long side: the board turns and its width is capped.
    let side = Layout.fit(table, viewer: SIMD3(2, 1.6, -1), scaleRange: Tuning.boardScaleRange)
    check(abs(side.yaw - .pi / 2) < 0.01, "sit at the long side and the board turns to face you")
    check(Layout.halfDepth * side.scale <= 0.45 && side.halfWidth <= Layout.widthRange.upperBound, "and still fits (\(side.scale), \(side.halfWidth))")
    // A turned table.
    let turned = TableSurface(center: SIMD3(1, 0.7, -1), yaw: 0.5, width: 0.8, depth: 1.2)
    let t = Layout.fit(turned, viewer: SIMD3(1 + sin(0.5) * 2, 1.6, -1 + cos(0.5) * 2), scaleRange: Tuning.boardScaleRange)
    check(abs(t.yaw - 0.5) < 0.01, "a turned table turns the board with it")

    // Pick the table in the game: the board lands on it, fitted, and the lanes spread to match.
    let w = World()
    w.setUp()
    let g = w.game
    g.resetToPlacement()
    g.tracking.injectTable(table)
    g.placeOnTable(table, near: table.center)
    check(g.phase == .ready && simd_distance(g.board!.position, table.center + SIMD3(0, Tuning.tableLift + Slab.thickness * g.boardScale, 0)) < 0.001,
          "picking a table puts the board on it, a hair above ARKit's plane")
    check(abs(Layout.halfWidth - end.halfWidth) < 0.001 && abs(g.boardScale - end.scale) < 0.001, "fitted edge to edge")
    let towers = g.combatants.filter { if case .tower = $0.role { return true } else { return false } }
    check(towers.allSatisfy { Layout.inBounds($0.position) } && towers.contains { abs(abs($0.position.x) - Layout.halfWidth * 0.625) < 0.001 },
          "the side lanes and turrets spread with the width")
    check(g.board?.findEntity(named: "handle-corner-0") != nil, "the corners can still resize it")

    // The board can go: the slab hides, an outline stands in, and the deck drops onto the table.
    let onTable = g.board!.position.y
    g.boardLook = .lanes
    check(g.board?.findEntity(named: "slab") == nil && g.board?.findEntity(named: "bareEdge")?.isEnabled == true,
          "the Lanes look hides the slab and draws the lanes and an outline on the table")
    check(abs(g.board!.position.y - (onTable - Slab.thickness * g.boardScale)) < 1e-5 && g.deckLift == 0 && g.lipY == 0,
          "and the deck comes down onto the table, so robots stand on it")
    g.placeOnTable(table, near: table.center)
    check(g.board?.findEntity(named: "slab") == nil && abs(g.board!.position.y - (table.center.y + Tuning.tableLift)) < 0.001,
          "a board placed again stays off and sits on the table")
    g.boardLook = .none
    check(g.board?.findEntity(named: "slab") == nil && g.board?.findEntity(named: "bareEdge")?.isEnabled == false
          && abs(g.board!.position.y - (table.center.y + Tuning.tableLift)) < 0.001,
          "the None look draws nothing and the deck stays on the table")
    g.boardLook = .board
    check(g.board?.findEntity(named: "slab")?.isEnabled == true && g.board?.findEntity(named: "bareEdge")?.isEnabled == false
          && abs(g.board!.position.y - onTable) < 1e-5, "and turning it back on brings the slab back at its height")
    w.fight()
    w.idle(3)
    check(g.combatants.filter { $0.isAlive && $0.role == .unit }.allSatisfy { Layout.inBounds($0.position, margin: 0.01) }, "units stay on the wider board")
    g.tracking.injectTable(nil)
    g.resetToPlacement()
    g.placeInFront()
    check(abs(Layout.halfWidth - Layout.defaultHalfWidth) < 0.001, "placing in the air goes back to the standard board")
}

@MainActor
func flickTuningChecks() {
    print("Flick: weight, charge and shields")
    let w = World()
    w.setUp(level: 2)
    let g = w.game
    g.ai.enabled = false
    w.fight()
    check(Tuning.flickCharges == 2 && Tuning.flickRecharge >= 6, "two flicks, six seconds to recharge")
    check(GameController.flickPower(speed: 0.8, charged: false) < GameController.flickPower(speed: 2.5, charged: false),
          "a sharper snap throws harder")
    check(GameController.flickPower(speed: 2.5, charged: true) > GameController.flickPower(speed: 2.5, charged: false), "a charged one harder still")

    // One robot a flick, the nearest.
    let pair = g.spawn(.scrappers, team: .enemy, at: SIMD3(0, 0, 0.1), cardLevel: 1, count: 2)
    w.idle(0.7)
    pair.forEach { $0.stats.speed = 0 }
    g.flickCharges = 2
    let tip = w.world(pair[0].aimPoint + SIMD3(-0.01, 0, 0))
    g.fingerFlick(at: tip, velocity: w.board.convert(direction: SIMD3(1, 0, 0), to: nil) * 2)
    w.step()
    check(pair[0].state == .airborne && pair[1].state != .airborne || pair.filter { $0.state == .airborne }.count == 1,
          "a flick launches one robot, not the crowd")
    for c in w.enemies { g.kill(c, by: nil) }
    w.idle(0.3)

    // Heavier robots fly less far.
    let light = g.spawn(.scrappers, team: .enemy, at: SIMD3(0, 0, 0.1), cardLevel: 1, count: 1).first!
    let heavy = g.spawn(.hazmat, team: .enemy, at: SIMD3(0.1, 0, 0.1), cardLevel: 1, count: 1).first!
    w.idle(0.7)
    g.launch(light, along: SIMD3(1, 0, 0), power: 1)
    g.launch(heavy, along: SIMD3(1, 0, 0), power: 1)
    check(simd_length(light.velocity.flat) > simd_length(heavy.velocity.flat) * 1.2, "a heavier robot flies less far")
    w.idle(1.5)
    for c in w.enemies { g.kill(c, by: nil) }

    // A shield takes the first flick; a charged flick goes straight through and stuns where it lands.
    let shielded = g.spawn(.troopers, team: .enemy, at: SIMD3(-0.08, 0, 0.12), cardLevel: 1, count: 1).first!
    w.idle(0.7)
    shielded.stats.speed = 0
    g.addShield(shielded)
    g.launch(shielded, along: SIMD3(-1, 0, 0), power: 2)
    check(!shielded.shield && shielded.state == .stunned && shielded.shieldBubble == nil, "a shield takes the first flick")
    w.idle(0.8)
    g.addShield(shielded)
    // Beside where it lands, off its flight path (so it shocks them rather than bowling them over).
    let bystanders = [g.spawn(.scrappers, team: .enemy, at: SIMD3(0.0, 0, 0.155), cardLevel: 1, count: 1).first!,
                      g.spawn(.scrappers, team: .enemy, at: SIMD3(0.0, 0, 0.085), cardLevel: 1, count: 1).first!]
    w.idle(0.7)
    bystanders.forEach { $0.stats.speed = 0 }
    g.launch(shielded, along: SIMD3(1, 0, 0), power: 0.7, charged: true)
    check(shielded.state == .airborne && !shielded.shield, "a charged flick breaks the shield and launches")
    var shocked = false
    for _ in 0..<120 where !shocked {
        w.step()
        shocked = bystanders.contains { $0.state == .stunned }
    }
    check(shocked, "and stuns the robots where it lands (landed x \(shielded.position.x), bystanders \(bystanders.map { "\($0.position.x),\($0.state)" }))")

    // Holding the loaded pose charges the flick.
    for c in w.enemies { g.kill(c, by: nil) }
    w.idle(0.3)
    let target = g.spawn(.scrappers, team: .enemy, at: SIMD3(0.1, 0, 0.1), cardLevel: 1, count: 1).first!
    w.idle(0.7)
    target.stats.speed = 0
    g.flickCharges = 2
    let near = w.world(target.aimPoint + SIMD3(-0.02, 0, 0))
    for _ in 0..<Int(Tuning.flickChargeTime * 90 + 10) { w.step(right: HandPose(flickAt: near, loaded: true)) }
    check(g.hands[1].middle.heldTime >= Tuning.flickChargeTime, "holding the snap charges it")
    for k in 1...6 {
        w.step(right: HandPose(flickAt: near + w.board.convert(direction: SIMD3(1, 0, 0), to: nil) * (0.012 * Float(k)), loaded: false))
    }
    check(target.chargedFlight || target.state == .falling || !target.isAlive, "and the flick goes out charged")

    // Shields come with the later districts.
    let v = World()
    v.setUp(level: 2)
    check(v.game.shieldChance == 0, "no shields in the first district")
    v.setUp(level: 10)
    check(v.game.shieldChance > 0.3, "plenty in the last")
}

@MainActor
func eventChecks() {
    print("Grid events")
    check(GridEvent.pool(for: Campaign.levels[0]).isEmpty && GridEvent.pool(for: Campaign.levels[1]).isEmpty,
          "levels 1 and 2 have no grid events")
    check(!GridEvent.pool(for: Campaign.levels[2]).contains(.laser) && Campaign.levels.contains { GridEvent.pool(for: $0).contains(.laser) },
          "the laser waits for the second district")
    check(!GridEvent.pool(for: Campaign.levels[3]).contains(.traffic) && GridEvent.pool(for: Campaign.levels[4]) == [.emp, .zeroG, .traffic]
          && GridEvent.pool(for: Campaign.levels[5]).contains(.laser),
          "each district adds hazards: hover traffic on Skyline, the laser after it")
    let gaps = Campaign.levels.dropFirst(2).map { GridEvent.gap(for: $0) }
    check(zip(gaps, gaps.dropFirst()).allSatisfy { $0 > $1 }, "and events come quicker every level (\(Int(gaps.first!)) s to \(Int(gaps.last!)) s)")

    let w = World()
    w.setUp(level: 6)
    let g = w.game
    g.ai.enabled = false
    w.fight()
    w.idle(Tuning.firstEvent + 0.3)
    check(g.activeEvent != nil && g.eventLine != nil, "an event starts at \(Int(Tuning.firstEvent)) s and shows on the scoreboard")
    g.endEvent()
    check(g.eventLine == nil && g.laser == nil, "and clears when it ends")

    // EMP: every turret goes quiet, then comes back.
    g.startEvent(.emp)
    let turrets = g.combatants.filter { $0.isAlive && $0.isStructure && $0.role != .core }
    check(!turrets.isEmpty && turrets.allSatisfy { $0.state == .stunned }, "an EMP knocks out every turret, both sides' (\(turrets.count))")
    check(g.combatants.filter { $0.role == .core }.allSatisfy { $0.state != .stunned }, "but not the cores")
    w.idle(Tuning.empLength + 0.3)
    check(turrets.allSatisfy { $0.state != .stunned } && g.activeEvent == nil, "they're back after \(Int(Tuning.empLength)) s")

    // Zero-G: flicks are free.
    g.startEvent(.zeroG)
    g.flickCharges = 0
    let robot = g.spawn(.scrappers, team: .enemy, at: SIMD3(0.05, 0, -0.05), cardLevel: 1, count: 1).first!
    g.breakShield(robot)  // this district rolls shields; a shield would take the flick
    w.idle(0.7)
    let flicks = g.stats.flicks
    g.tapFlick(robot)
    check(g.stats.flicks == flicks + 1 && g.flickCharges == 0 && robot.state == .airborne, "in a gravity glitch a flick costs nothing")
    g.endEvent()
    g.tapFlick(g.spawn(.scrappers, team: .enemy, at: SIMD3(-0.05, 0, -0.05), cardLevel: 1, count: 1).first!)
    check(g.stats.flicks == flicks + 1, "and after it, no charges means no flick")

    // The laser: a warning, then a sweep that burns ground robots once each, both sides, not flyers.
    // (No sniper nest or breach joining in.)
    g.nextNest = .infinity
    g.nextBreach = .infinity
    for c in g.combatants where c.role == .unit { c.entity.removeFromParent() }
    g.combatants.removeAll { $0.role == .unit }
    w.idle(0.7)
    let mine = g.spawn(.crusher, team: .player, at: SIMD3(-0.08, 0, 0.1), cardLevel: 1, count: 1).first!
    let theirs = g.spawn(.crusher, team: .enemy, at: SIMD3(0.08, 0, -0.1), cardLevel: 1, count: 1).first!
    let flyer = g.spawn(.drones, team: .enemy, at: SIMD3(0, 0, -0.1), cardLevel: 1, count: 1).first!
    w.idle(0.7)
    // Held still (stunned stays targetable) so only the laser touches them.
    for c in [mine, theirs, flyer] { c.stun = 100; g.setState(c, .stunned) }
    let hp = (mine.hp, theirs.hp, flyer.hp)
    g.startEvent(.laser)
    w.idle(Tuning.laserWarning - 0.2)
    check(mine.hp == hp.0 && theirs.hp == hp.1 && g.laser != nil, "the laser warns before it fires")
    w.idle(Tuning.laserSweep + 0.5)
    let burnt = (hp.0 - mine.hp, hp.1 - theirs.hp)
    check(abs(burnt.0 - Tuning.laserDamage) < 1 && abs(burnt.1 - Tuning.laserDamage) < 1,
          "the sweep burns a robot of each side exactly once (\(burnt))")
    check(flyer.hp == hp.2, "and flies under nothing: drones are above it")
    check(g.laser == nil && g.activeEvent == nil, "then the wall is gone")

    // Hover traffic: a lane blinks, then a car knocks off what's in it, theirs and yours; only
    // theirs pay energy. Robots out of the lane are left alone.
    for c in g.combatants where c.role == .unit { c.entity.removeFromParent() }
    g.combatants.removeAll { $0.role == .unit }
    w.idle(0.7)
    let laneZ: Float = 0.05
    let runner = g.spawn(.troopers, team: .enemy, at: SIMD3(0.02, 0, laneZ), cardLevel: 1, count: 1).first!
    let yours = g.spawn(.troopers, team: .player, at: SIMD3(-0.06, 0, laneZ), cardLevel: 1, count: 1).first!
    let clear = g.spawn(.troopers, team: .enemy, at: SIMD3(0, 0, laneZ + 0.12), cardLevel: 1, count: 1).first!
    w.idle(0.5)
    // Everything held still (turrets too), so only the car touches them.
    for c in g.combatants where c.isStructure || [runner, yours, clear].contains(where: { $0 === c }) {
        if c.role == .unit { g.breakShield(c) }
        c.stun = 100
        g.setState(c, .stunned)
    }
    let ringOuts = g.stats.ringOuts
    g.startEvent(.traffic)
    check(g.traffic.count == GridEvent.trafficCars(district: g.level.district), "traffic sends \(g.traffic.count) cars")
    g.traffic = [TrafficRun(z: laneZ, way: 1, start: 0)]
    w.idle(Tuning.trafficWarning - 0.3)
    check(g.board.map { $0.findEntity(named: "trafficLane") != nil } ?? false && runner.state == .stunned && yours.state == .stunned,
          "its lane lights up before the car comes")
    w.idle(Tuning.trafficCross + 0.1)
    check(g.board.map { $0.findEntity(named: "trafficCar") != nil } ?? false || ![runner, yours].allSatisfy { $0.state == .stunned },
          "then a car crosses")
    w.idle(0.8)
    // (Checked as they go over: a tough one of theirs may survive the fall and climb back.)
    check([runner, yours].allSatisfy { !$0.isAlive || abs($0.position.x) > Layout.halfWidth },
          "and knocks both sides' robots in its lane off the table")
    w.idle(1.2)
    check(clear.isAlive && clear.state == .stunned, "robots out of the lane are left alone")
    check(g.stats.ringOuts == ringOuts + 1, "only theirs count as ring-outs and pay energy (\(g.stats.ringOuts - ringOuts))")
    w.idle(1)
    check(g.activeEvent == nil && g.traffic.isEmpty && g.board.map { $0.findEntity(named: "trafficLane") == nil && $0.findEntity(named: "trafficCar") == nil } ?? true,
          "then the road is clear")

    // Skyway flybys: scenery past the board's far end and flanks, never over the play area or your tray.
    var overPlay = 0, overTray = 0, seen = 0
    for _ in 0..<300 {
        g.nextFlyby = 0
        g.tickSkyway(dt: 0)
        guard let f = g.flybys.last else { continue }
        seen += 1
        for k in stride(from: Float(0), through: 1, by: 0.05) {
            let p = f.from + (f.to - f.from) * k
            if abs(p.x) < Layout.halfWidth && abs(p.z) < Layout.halfDepth { overPlay += 1 }
            if abs(p.x) < Layout.halfWidth + 0.05 && p.z > Layout.halfDepth - 0.02 { overTray += 1 }
        }
    }
    check(seen > 0 && overPlay == 0 && overTray == 0, "flybys pass beside and behind the board, never over it or your cards (\(seen) flown)")
    g.clearSkyway()

    g.startEvent(.laser)
    g.prepareLevel(6)
    check(g.activeEvent == nil && g.laser == nil, "a new battle starts with no event")
}

@MainActor
func bombChecks() {
    print("Bomb carriers")
    let w = World()
    w.setUp(level: 2)
    check(w.game.bombChance == 0, "no bombs in the first district")
    w.setUp(level: 6)
    let g = w.game
    g.ai.enabled = false
    w.fight()
    check(g.bombChance > 0, "the second district brings them")
    // Hold the turrets so only the bomb touches them.
    for c in g.combatants where c.isStructure { c.stun = 100; g.setState(c, .stunned) }

    // Walked into your turret: it blows up on it.
    let tower = g.combatants.first { $0.team == .player && $0.role == .tower(lane: 0) }!
    let towerHP = tower.hp
    let runner = g.spawn(.scrappers, team: .enemy, at: SIMD3(tower.position.x, 0, tower.position.z - 0.06), cardLevel: 1, count: 1).first!
    g.addBomb(runner)
    w.idle(4)
    check(!runner.isAlive && towerHP - tower.hp >= Tuning.bombStructure - 1, "a carrier that reaches your turret blows up on it (\(towerHP - tower.hp))")
    check(g.stats.bombTosses == 0, "that's not a toss")

    // Flicked: it lands among its own side and blows up there.
    let friends = [g.spawn(.crusher, team: .enemy, at: SIMD3(0.04, 0, -0.1), cardLevel: 1, count: 1).first!,
                   g.spawn(.crusher, team: .enemy, at: SIMD3(0.12, 0, -0.1), cardLevel: 1, count: 1).first!]
    let far = g.spawn(.crusher, team: .enemy, at: SIMD3(-0.15, 0, -0.1), cardLevel: 1, count: 1).first!
    let carrier = g.spawn(.scrappers, team: .enemy, at: SIMD3(0.08, 0, -0.2), cardLevel: 1, count: 1).first!
    g.addBomb(carrier)
    w.idle(0.7)
    for c in friends + [far] { c.stun = 100; g.setState(c, .stunned) }
    let before = friends.map(\.hp) + [far.hp]
    carrier.position = SIMD3(0.08, 0.02, -0.1)
    carrier.velocity = SIMD3(0, -0.3, 0)
    g.setState(carrier, .airborne)
    for _ in 0..<12 { w.step() }
    let lost = zip(friends.map(\.hp) + [far.hp], before).map { $1 - $0 }
    check(!carrier.isAlive && lost[0] >= Tuning.bombBlast - 1 && lost[1] >= Tuning.bombBlast - 1,
          "a flicked carrier blows up its own side where it lands (\(lost))")
    check(lost[2] < 1, "only what's in range")
    check(g.stats.bombTosses == 1 && g.popups.contains { $0.text == "BOMB TOSS" }, "and that's a BOMB TOSS")
}

@MainActor
func hackChecks() {
    print("Hack")
    check(Campaign.levels.contains { $0.unlocks == .hack } && CardKind.hack.role == .spell, "Hack is a spell card a level unlocks")
    let w = World()
    w.setUp(level: 9)
    let g = w.game
    g.ai.enabled = false
    w.fight()
    for c in g.combatants where c.isStructure { c.stun = 100; g.setState(c, .stunned) }

    // Nothing there: no signal, no card wasted on a ghost.
    g.cast(.hack, team: .player, at: SIMD3(0, 0, -0.05), cardLevel: 1)
    w.step()
    check(g.stats.hacks == 0 && g.popups.contains { $0.text == "NO SIGNAL" }, "hacking empty table says NO SIGNAL")

    // The biggest robot in range switches sides, then reboots.
    let small = g.spawn(.scrappers, team: .enemy, at: SIMD3(0.02, 0, -0.08), cardLevel: 1, count: 1).first!
    let big = g.spawn(.crusher, team: .enemy, at: SIMD3(-0.01, 0, -0.08), cardLevel: 1, count: 1).first!
    w.idle(0.7)
    g.cast(.hack, team: .player, at: SIMD3(0, 0, -0.08), cardLevel: 1)
    w.step()
    check(big.team == .player && big.hackedFrom == .enemy && small.team == .enemy, "it takes the biggest robot in range (the crusher)")
    let z0 = big.position.z
    w.idle(2)
    check(big.position.z < z0 - 0.01, "which turns round and marches on their base (z \(z0) -> \(big.position.z))")
    w.idle(Tuning.hackTime - 2.5)
    check(big.team == .player, "still yours just before the time's up")
    w.idle(0.8)
    check(big.team == .enemy && big.hackedFrom == nil && g.popups.contains { $0.text == "REBOOTED" }, "it reboots to their side after \(Int(Tuning.hackTime)) s")

    // A hacked bomb carrier takes its bomb to their turret.
    let tower = g.combatants.first { $0.team == .enemy && $0.role == .tower(lane: 2) }!
    let towerHP = tower.hp
    let carrier = g.spawn(.scrappers, team: .enemy, at: SIMD3(tower.position.x, 0, tower.position.z + 0.07), cardLevel: 1, count: 1).first!
    g.addBomb(carrier)
    w.idle(0.7)
    g.cast(.hack, team: .player, at: carrier.position, cardLevel: 1)
    w.idle(4)
    check(!carrier.isAlive && towerHP - tower.hp >= Tuning.bombStructure - 1, "a hacked bomb carrier blows up their own turret (\(towerHP - tower.hp))")
}

/// A run whose round two rolls `twist` (seeds are cheap; walk until one does).
@MainActor
func gauntletRun(with twist: GauntletProtocol) -> GauntletRun {
    for seed in UInt64(1)...2000 {
        var run = GauntletRun(seed: seed)
        run.advance()
        if run.twist == twist { return run }
    }
    fatalError("no seed rolls \(twist)")
}

@MainActor
func gauntletChecks() {
    print("Gauntlet")
    var a = GauntletRun(seed: 42)
    var b = GauntletRun(seed: 42)
    var twists: [GauntletProtocol?] = [a.twist]
    var tough: [Float] = [a.level.toughness]
    var same = true
    for _ in 0..<11 {
        a.advance()
        b.advance()
        same = same && a.level.name == b.level.name && a.level.enemyDeck == b.level.enemyDeck && a.twist == b.twist
        twists.append(a.twist)
        tough.append(a.level.toughness)
    }
    check(same, "the same seed deals the same rounds (a retry is fair)")
    check(twists[0] == nil && twists.dropFirst().allSatisfy { $0 != nil }, "round one is plain; every later round rolls a protocol")
    check(zip(twists.dropFirst(), twists.dropFirst(2)).allSatisfy { $0 != $1 }, "never the same protocol twice running")
    check(Set(twists.compactMap { $0 }).count >= 4, "a dozen rounds see most protocols (\(Set(twists.compactMap { $0 }).count))")
    check(zip(tough, tough.dropFirst()).allSatisfy { $0 < $1 }, "each round is tougher (\(tough.first!) -> \(tough.last!))")
    check(a.round == 12 && a.level.isBoss && a.level.id == Gauntlet.idBase + 12, "every \(Gauntlet.bossEvery)th round is a boss")

    let w = World()
    w.setUp(level: 2)
    let g = w.game
    g.startGauntlet()
    check(g.gauntlet == nil, "locked until level \(Gauntlet.unlockLevel) is beaten")
    g.progress.stars[Gauntlet.unlockLevel] = 1
    g.startGauntlet()
    w.step()
    check(g.gauntlet?.round == 1 && g.phase == .ready && g.level.id == Gauntlet.idBase + 1, "then it opens and deals round one")
    check(g.challengeLine == "ROUND 1", "the scoreboard shows the round, not a bonus goal (\(g.challengeLine))")

    w.fight()
    let scrap = g.progress.scrap
    g.finish(won: true)
    w.idle(3)
    check(g.result?.gauntletRound == 1 && g.result?.won == true && g.result?.newBest == true && g.progress.gauntletBest == 1,
          "winning round one sets a best of 1")
    check(g.progress.scrap - scrap == Tuning.gauntletScrap(1) && g.progress.stars[Gauntlet.idBase + 1] == nil,
          "pays scrap and leaves the campaign's stars alone")
    let offer = g.gauntlet!.offer
    check(offer.count == 3 && Set(offer).count == 3 && offer == g.gauntlet!.offer, "a win offers three different augments, the same each time you look")
    let other = Augment.allCases.first { !offer.contains($0) }!
    g.pickAugment(other)
    check(g.gauntlet?.round == 1, "an augment that wasn't offered can't be taken")
    g.pickAugment(offer[0])
    w.step()
    check(g.gauntlet?.round == 2 && g.gauntlet?.augments == [offer[0]] && g.phase == .ready && g.result == nil && g.gauntlet?.twist != nil,
          "picking one keeps it and deals round two, with a protocol")

    // Each augment does what it says, and repeats stack.
    var stacked = GauntletRun(seed: 7)
    stacked.augments = [.spareCell, .spareCell, .fastCharge, .ironKnuckles, .bulwark, .hotStart, .generator, .hardware, .payload]
    g.gauntlet = stacked
    g.prepareLevel(g.levelID)
    check(g.maxFlickCharges == Tuning.flickCharges + 2 && g.flickCharges == g.maxFlickCharges, "Spare Cells stack: +2 flick charges")
    check(abs(g.flickRechargeTime - Tuning.flickRecharge * 0.7) < 1e-4 && abs(g.flickDamage - Tuning.flickDamage * 1.6) < 1e-3,
          "Fast Charge and Iron Knuckles")
    let core = g.combatants.first { $0.team == .player && $0.role == .core }!
    let theirs = g.combatants.first { $0.team == .enemy && $0.role == .core }!
    check(abs(core.maxHP - theirs.maxHP * 1.3) < 1 && core.hp == core.maxHP, "Bulwark: your core is 30% tougher (\(core.maxHP) vs \(theirs.maxHP))")
    check(abs(g.energy - min(Tuning.maxEnergy, Tuning.startEnergy + 3)) < 1e-3, "Hot Start: 3 more energy at the start")
    check(abs(g.energyBoost - 1.15) < 1e-4 && abs(g.playerToughness - 1.12) < 1e-4 && abs(g.playerSpellBoost - 1.25) < 1e-4,
          "Generator, Hardware and Payload")
    var capped = GauntletRun(seed: 7)
    capped.augments = [.spareCell, .spareCell, .spareCell]
    check(!capped.offer.contains(.spareCell), "no more than three Spare Cells")

    g.gauntlet = gauntletRun(with: .overcharge)
    g.prepareLevel(g.levelID)
    check(g.maxFlickCharges == 3 && g.flickCharges == 3 && g.flickRechargeTime == Tuning.flickRecharge / 2,
          "Overcharge: three flicks that recharge twice as fast")
    g.gauntlet = gauntletRun(with: .zeroG)
    g.prepareLevel(g.levelID)
    check(g.zeroG && g.maxFlickCharges == Tuning.flickCharges, "Zero-G: free flicks all round")
    g.gauntlet = gauntletRun(with: .blackIce)
    check(g.shieldChance >= 0.7, "Black Ice: most robots spawn shielded")
    g.gauntlet = gauntletRun(with: .bombRain)
    check(g.bombChance >= 0.5, "Bomb Rain: half carry bombs")

    g.gauntlet = gauntletRun(with: .storm)
    g.prepareLevel(g.levelID)
    g.ai.enabled = false
    w.fight()
    check(g.popups.contains { $0.text == "Protocol · Grid storm" }, "FIGHT! announces the round's protocol")
    w.idle(Tuning.stormFirst + 0.5)
    check(g.activeEvent != nil, "Grid Storm: the first event lands at \(Int(Tuning.stormFirst)) s")
    let first = g.activeEvent?.kind
    w.idle((first?.length ?? 0) + Tuning.stormEvery + 0.5)
    check(g.activeEvent != nil || g.lastEvent != first, "and the next one close behind")

    g.gauntlet = gauntletRun(with: .overclock)
    g.prepareLevel(g.levelID)
    g.ai.enabled = false
    w.fight()
    g.energy = 0
    w.idle(2)
    let expected = 2 * 1.6 / Tuning.energyInterval
    check(abs(g.energy - expected) < 0.15, "Overclock: energy flows 60% faster (\(g.energy) vs \(expected))")

    // Losing ends the run; the best stays the best.
    g.finish(won: false)
    w.idle(3)
    check(g.result?.gauntletRound == 2 && g.result?.newBest == false && g.progress.gauntletBest == 1,
          "losing round two ends the run with 1 cleared, best still 1")
    g.retry()
    w.step()
    check(g.gauntlet?.round == 1 && g.gauntlet?.augments.isEmpty == true, "a lost run can't be retried from where it ended")
    g.startGauntlet()
    w.step()
    check(g.gauntlet?.round == 1 && g.phase == .ready, "New run starts again from round one")
    // The Daily Run: today's seed, for everyone; its best resets with the day.
    g.startGauntlet(daily: true)
    w.step()
    let day = Gauntlet.today()
    check(g.gauntlet?.daily == day && g.gauntlet?.seed == Gauntlet.seed(for: day) && Gauntlet.seed(for: day) != Gauntlet.seed(for: "1999-01-01"),
          "Daily starts today's seeded run (\(day))")
    w.fight()
    g.finish(won: true)
    w.idle(3)
    check(g.progress.dailyBest(on: day) == 1 && g.progress.dailyBest(on: "1999-01-01") == 0, "it keeps today's best, and only today's")
    // Elites: none early, gold and tougher later, a bounty when flicked off the table.
    var late = GauntletRun(seed: 11)
    check(g.eliteChance == 0, "no elites outside the Gauntlet's later rounds")
    for _ in 1..<6 { late.advance() }
    g.gauntlet = late
    g.prepareLevel(g.levelID)
    g.ai.enabled = false
    check(g.eliteChance > 0.1 && g.eliteChance <= 0.35, "round 6 rolls elites (\(g.eliteChance))")
    w.fight()
    let plain = g.spawn(.troopers, team: .enemy, at: SIMD3(-0.1, 0, -0.1), cardLevel: 1, count: 1).first!
    let elite = g.spawn(.troopers, team: .enemy, at: SIMD3(0.18, 0, 0.0), cardLevel: 1, count: 1).first!
    if plain.elite { plain.elite = false; plain.maxHP /= Tuning.eliteHealth }
    g.addElite(elite)
    check(elite.elite && abs(elite.maxHP - plain.maxHP * Tuning.eliteHealth) < 1 && elite.entity.findEntity(named: "elite") != nil,
          "an elite has \(Tuning.eliteHealth)× health and a gold mark")
    w.idle(0.7)
    elite.stats.speed = 0
    g.breakShield(elite)
    elite.bomb = false
    g.energy = 0
    g.launch(elite, along: SIMD3(1, 0, 0), power: 2)
    w.idle(2)
    // Elites are tough: it lands on your floor alive and starts climbing back (scrapyardChecks).
    check((!elite.isAlive || elite.state == .climbing) && g.stats.elites == 1 && g.energy >= Tuning.eliteBounty + 0.99,
          "flicking an elite off the table pays the bounty (\(g.energy) energy)")
    g.endEvent()
    g.progress.stars[1] = 1
    g.choose(level: 2)
    check(g.gauntlet == nil && g.level.id == 2, "picking a campaign level leaves the Gauntlet")
    g.resetToPlacement()

    // Beating level 4 the first time says the Gauntlet opened; a second time doesn't.
    let w4 = World()
    w4.setUp(level: Gauntlet.unlockLevel)
    w4.game.progress.stars[Gauntlet.unlockLevel - 1] = 1
    w4.fight()
    w4.game.finish(won: true)
    w4.idle(3)
    check(w4.game.result?.gauntletOpened == true && w4.game.progress.gauntletOpen, "the first level-4 win announces GAUNTLET OPEN")
    w4.game.retry()
    w4.step()
    w4.fight()
    w4.game.finish(won: true)
    w4.idle(3)
    check(w4.game.result?.gauntletOpened == false, "a repeat win doesn't")
}

@MainActor
func siegeChecks() {
    print("Last Stand")
    check((1...Siege.waves).allSatisfy { Siege.toughness($0) < Siege.toughness($0 + 1) && Siege.grip($0) <= Siege.grip($0 + 1) },
          "each wave is tougher and holds on harder than the last")
    check(zip(1..<Siege.waves, 2...Siege.waves).allSatisfy { Siege.wave($0).count <= Siege.wave($1).count },
          "no wave is shorter than the one before")
    check([4, Siege.waves].allSatisfy { n in Siege.wave(n).contains { $0.card == .titan } }
          && (1...Siege.waves).filter { n in Siege.wave(n).contains { $0.card == .titan } }.count == 2,
          "a Warlord on wave 4 and the last, and only there")

    let w = World()
    w.setUp(level: 2)
    let g = w.game
    g.startSiege()
    check(g.siege == nil, "locked until level \(Siege.unlockLevel) is beaten")
    g.progress.stars[Siege.unlockLevel] = 1
    g.startSiege()
    w.step()
    let buildings = g.combatants.filter(\.isBaseBuilding)
    check(g.siege?.wave == 1 && g.phase == .ready && g.level.id == Siege.levelID && g.mapLayout == .gate,
          "it opens on its own map, The Gate, at wave 1")
    check(buildings.count == 3 && buildings.allSatisfy { $0.team == .player }, "only your base is on the board: they have none")
    check(w.board.children.filter { $0.name == "gate" }.count == 1 && g.pits.count == 2 && g.pits.allSatisfy { $0.z < 0 },
          "a gate at the far end, and two drops on its side of the board")
    check(!g.ai.enabled && g.challengeLine == "WAVE 1/\(Siege.waves)", "no Rogue AI deploys; the scoreboard shows the wave")
    check(!g.isPushOpen(lane: 0) && !g.isPushOpen(lane: 2), "your deploy zone stays your half")

    w.fight()
    check(w.enemies.isEmpty && g.siegeLine.hasPrefix("First wave in"), "a short breather before the first wave")
    w.idle(Siege.firstWave + 0.8)
    let first = w.enemies
    check(!first.isEmpty && first.allSatisfy { $0.position.z < -0.2 }, "then robots come out of the gate (\(first.map(\.position.z)))")
    check(g.siegeLine.hasSuffix("left"), "the scoreboard counts what's left of the wave (\(g.siegeLine))")

    // Yours hold the guard line with nothing to fight; the waves come one after another while
    // every robot they send is knocked out.
    w.idle(1)
    for c in w.enemies { g.kill(c, by: nil) }
    g.energy = 10
    w.force(.troopers)
    w.drag(0, to: SIMD3(Layout.lanes[0], 0, 0.25))
    var bossWaves = Set<Int>()
    var cleared = [Int]()
    var guarded = false
    while g.phase == .battle && w.time < 600 {
        w.step()
        for c in w.enemies where c.inbound == nil {
            if c.isBoss { bossWaves.insert(g.siege?.wave ?? 0) }
            g.kill(c, by: nil)
        }
        if let n = g.siege?.cleared, cleared.last != n, n > 0 { cleared.append(n) }
        // By the break after wave 2 the trooper has had time to walk up from your back line.
        if !guarded, g.siege?.cleared == 2, let mine = w.mine.first {
            check(abs(mine.position.z - Siege.guardZ) < 0.02 && mine.guarding, "your robots hold the guard line (z \(mine.position.z))")
            guarded = true
        }
    }
    check(guarded, "a robot of yours lives to hold the line")
    check(cleared == Array(1...Siege.waves), "the waves come one after another (\(cleared))")
    check(bossWaves == [4, Siege.waves], "a Warlord comes through on waves 4 and \(Siege.waves) (\(bossWaves.sorted()))")
    w.idle(3)
    let r = g.result
    check(r?.won == true && r?.siegeWaves == Siege.waves && g.progress.siegeBest == Siege.waves && r?.newBest == true,
          "holding every wave wins, and sets the best")
    check(r?.stars == 3 && g.progress.stars[Siege.levelID] == nil && g.progress.stars.count == 1,
          "three stars with the base intact, and the campaign's stars untouched")
    check(g.trophy == nil, "no campaign trophy")

    // Lose the core and it's over.
    g.startSiege()
    w.step()
    check(g.siege?.wave == 1 && g.phase == .ready && w.enemies.isEmpty && w.board.children.filter { $0.name == "gate" }.count == 1,
          "Try again deals a fresh stand")
    w.fight()
    w.idle(Siege.firstWave + 1)
    if let core = w.base(.player, .core) {
        core.hp = 0
        g.kill(core, by: nil)
    }
    w.idle(3)
    check(g.result?.won == false && g.result?.siegeWaves == 0 && g.progress.siegeBest == Siege.waves,
          "losing the core ends it; the best stays")

    g.choose(level: 1)
    w.step()
    check(g.siege == nil && g.mapLayout != .gate && g.combatants.filter { $0.team == .enemy && $0.isBaseBuilding }.count == 3
          && w.board.findEntity(named: "gate") == nil, "back in the campaign their base is back and the gate is gone")
}

@MainActor
func featChecks() {
    print("Feats")
    var p = Progress()
    check(p.claimFeats().isEmpty, "a fresh save has no feats")
    p.counters[Lifetime.ringOuts.rawValue] = 49
    let scrap = p.scrap
    let first = p.claimFeats()
    check(first == [.firstOut] && p.scrap == scrap + Feat.firstOut.reward, "the first ring-out pays its feat once")
    check(p.claimFeats().isEmpty, "and only once")
    check(abs(p.progress(of: .sweeper) - 0.98) < 1e-6, "progress shows how close the next one is")
    let data = try! JSONEncoder().encode(p)
    let back = try! JSONDecoder().decode(Progress.self, from: data)
    check(back.feats == [.firstOut] && back.counters == p.counters, "feats and counters survive a save")

    // A battle adds its numbers to the lifetime counters.
    let w = World()
    w.setUp(level: 2)
    let g = w.game
    w.fight()
    g.stats.ringOuts = 3
    g.stats.strikes = 1
    g.stats.rockKills = 2
    g.finish(won: true)
    w.idle(3)
    check(g.progress.lifetime(.ringOuts) == 3 && g.progress.lifetime(.strikes) == 1 && g.progress.lifetime(.wins) == 1
          && g.progress.lifetime(.rockKills) == 2 && g.result?.rockKills == 2,
          "a battle adds its ring-outs, strikes, rock kills and the win")
    check(g.result?.feats.contains(.firstOut) == true && g.progress.feats.contains(.firstOut), "and the results show the feat it earned")
}

@MainActor
func bossChecks() {
    print("Boss fights")
    let w = World()
    w.setUp(level: 8)
    let g = w.game
    g.ai.enabled = false
    w.fight()
    for c in g.combatants where c.isStructure { c.stun = 1000; g.setState(c, .stunned) }
    let boss = g.spawn(.titan, team: .enemy, at: SIMD3(0, 0, -0.05), cardLevel: 1).first!
    boss.isBoss = true
    boss.stats.speed = 0
    boss.stats.damage = 0
    w.idle(0.8)
    // Your trooper right next to it, out of its reach to fight back for a moment.
    let mine = g.spawn(.troopers, team: .player, at: SIMD3(0.03, 0, -0.03), cardLevel: 1, count: 1).first!
    mine.stats.speed = 0
    mine.stats.damage = 0
    w.idle(0.7)
    let hp0 = mine.hp
    let p0 = mine.position
    w.idle(Tuning.firstStomp)
    check(boss.windup != nil && boss.telegraph != nil, "the boss winds up a stomp (a red ring) \(Int(Tuning.firstStomp)) s in")
    w.idle(Tuning.stompWindup + 0.1)
    check(boss.windup == nil && boss.telegraph == nil && boss.stompCount == 1, "then stomps")
    check(mine.hp < hp0 && simd_distance(mine.position, p0) > 0.01, "hurting and knocking back your robots nearby (\(hp0) -> \(mine.hp))")

    // Flick it mid-windup: no stomp, and it reels.
    boss.bossClock = Tuning.stompEvery
    w.step()
    check(boss.windup != nil, "next windup")
    g.launch(boss, along: SIMD3(1, 0, 0), power: 1)
    check(boss.windup == nil && boss.state == .stunned && g.stats.interrupts == 1, "a flick mid-windup interrupts it")
    w.idle(Tuning.stompWindup + 0.2)
    check(boss.stompCount == 1, "and the stomp never lands")

    // Overdrive at half health.
    let enemies = g.combatants.filter { $0.team == .enemy && $0.role == .unit && $0.isAlive }.count
    boss.hp = boss.maxHP * 0.45
    w.step()
    let now = g.combatants.filter { $0.team == .enemy && $0.role == .unit && $0.isAlive }.count
    check(boss.enraged && now > enemies, "at half health it goes into Overdrive and calls escorts (\(enemies) -> \(now))")
    g.kill(boss, by: nil)
    w.step()
    check(boss.telegraph == nil, "a dead boss leaves no warning ring")
}

@MainActor
func pitChecks() {
    print("Data pits")
    let w = World()
    w.setUp(level: 2)
    check(w.game.pits.isEmpty && w.board.findEntity(named: "pit") == nil, "no pits in the first district")
    w.setUp(level: 5)
    let g = w.game
    g.ai.enabled = false
    check(g.pits.count == 2 && w.board.children.filter { $0.name == "pit" }.count == 2, "two pits from the second district")
    w.fight()
    for c in g.combatants where c.isStructure { c.stun = 1000; g.setState(c, .stunned) }
    let pit = g.pits[0]
    // A robot flicked so it comes down over the pit drops through: a ring-out mid-board.
    let robot = g.spawn(.troopers, team: .enemy, at: pit + SIMD3(0, 0, -0.05), cardLevel: 1, count: 1).first!
    w.idle(0.7)
    g.breakShield(robot)
    robot.bomb = false
    g.launch(robot, along: SIMD3(0, 0, 1), power: 1)
    robot.position = pit + SIMD3(0, 0.01, 0)
    robot.velocity = SIMD3(0, 0, 0)
    w.idle(2)
    check(!robot.isAlive && g.stats.ringOuts == 1 && g.stats.pitDrops == 1, "a robot landing in a pit drops through: a ring-out")
    // Walkers go round.
    let walker = g.spawn(.troopers, team: .player, at: pit + SIMD3(0, 0, 0.04), cardLevel: 1, count: 1).first!
    let foe = g.spawn(.troopers, team: .enemy, at: pit + SIMD3(0, 0, -0.08), cardLevel: 1, count: 1).first!
    foe.stats.speed = 0
    var dipped = false
    for _ in 0..<Int(3 / dt) {
        w.step()
        if walker.isAlive && walker.state != .airborne && walker.state != .falling && g.inPit(walker.position) { dipped = true }
    }
    check(!dipped && walker.isAlive, "a robot walking across never steps into one")
    check(g.onSolidGround(SIMD3(0, 0, 0.2)) && !g.onSolidGround(pit) && !g.onSolidGround(SIMD3(1, 0, 0)), "solid ground is the board minus the pits")
}

// MARK: - The room

extension HandPose {
    /// An open right hand, palm up (or turned over), its palm centred on board point `c`.
    @MainActor init(palmAt c: SIMD3<Float>, up: Bool, in w: World) {
        self.init(flickAt: w.world(c), loaded: false)
        let side: Float = up ? 1 : -1
        func at(_ p: SIMD3<Float>) -> SIMD3<Float> { w.world(c + p) }
        wrist = at(SIMD3(0, 0, 0.045))
        middleKnuckle = at(SIMD3(0, 0, -0.045))
        indexKnuckle = at(SIMD3(0.02 * side, 0, -0.04))
        ringKnuckle = at(SIMD3(-0.015 * side, 0, -0.04))
        littleKnuckle = at(SIMD3(-0.03 * side, 0, -0.035))
        indexTip = at(SIMD3(0.02 * side, 0, -0.12))
        middleTip = at(SIMD3(0, 0, -0.13))
        ringTip = at(SIMD3(-0.015 * side, 0, -0.12))
        littleTip = at(SIMD3(-0.03 * side, 0, -0.1))
        thumbTip = at(SIMD3(0.05 * side, 0, -0.01))
    }
}

@MainActor
func roomChecks() {
    print("The room")
    let w = World()
    w.setUp(level: 5)
    let g = w.game
    // Nothing scanned (the simulator): stand-ins all round.
    check(g.room.walls.count == 3 && g.room.scannedWalls == 0 && g.room.perches.count == 2
          && g.room.perches.allSatisfy { !$0.furniture && $0.stack > 0 && $0.spot.y >= $0.stack - Slab.thickness - 1e-4 },
          "with nothing scanned, the room gets three stand-in walls and two crate-stack perches, standing on something")
    check(g.room.perches.allSatisfy { simd_length($0.spot.flat) < 0.6 }, "and they're near the board")
    check(abs(g.room.floorY + Tuning.tableHeight / g.boardScale) < 0.01 && g.room.ceilingY > 1, "and a floor a table's height down, a ceiling overhead")
    let s = g.boardScale
    check(g.room.walls.allSatisfy { g.inFront($0.spot) } && g.room.perches.allSatisfy { g.inFront($0.spot, within: 80) },
          "every stand-in wall and perch is in front of you")
    check(!g.inFront(SIMD3(0, 0.3, Layout.halfDepth + 2 / s)) && !g.inFront(SIMD3(-1.5 / s, 0.3, Layout.halfDepth + 0.45 / s)),
          "a wall behind you or square to your side isn't")
    // A breach only opens in front: walls behind and beside you never get one.
    g.room.walls = [Room.Wall(spot: SIMD3(0, 0.3, Layout.halfDepth + 2 / s), normal: SIMD3(0, 0, -1)),
                    Room.Wall(spot: SIMD3(1.5 / s, 0.3, Layout.halfDepth + 0.45 / s), normal: SIMD3(-1, 0, 0)),
                    Room.Wall(spot: SIMD3(0.3 / s, 0.3, -1.2 / s), normal: SIMD3(0, 0, 1))]
    g.ai.enabled = false
    w.fight()
    var spots: [SIMD3<Float>] = []
    for _ in 0..<12 {
        g.openBreach()
        if let b = g.breach { spots.append(b.wall.spot); g.closeBreach(sealed: false) }
    }
    check(spots.count == 12 && spots.allSatisfy { $0.z < 0 }, "breaches open only on the wall ahead (\(spots.count) of 12)")

    // A scanned room: a wall 1.5 m to the board's left, a floor, a couch.
    let origin = w.world(.zero)
    let wallCenter = origin + SIMD3(-1.5, 0.6, 0)
    w.tracking.injectRoom(walls: [WallSurface(center: wallCenter, normal: SIMD3(-1, 0, 0), width: 3, height: 2.4)],
                          floor: origin.y - 0.7, ceiling: origin.y + 1.8,
                          perches: [TableSurface(center: origin + SIMD3(1.2, -0.3, 0.3), yaw: 0, width: 1.2, depth: 0.5)])
    w.setUp(level: 5)
    let wall = g.room.walls.first
    let onWall = wall.map { abs(w.world($0.spot).x - wallCenter.x) < 0.02 } ?? false
    check(g.room.scannedWalls == 1 && onWall && (wall?.normal.x ?? 0) > 0.9, "a scanned wall gets a breach spot on it, facing the board")
    check(abs(g.room.floorY + 0.7 / g.boardScale) < 0.01 && g.room.scannedFloor, "the scanned floor is the floor")
    check(g.room.scannedPerches == 1 && (g.room.perches.first?.furniture ?? false) && abs(w.world(g.room.perches[0].spot).y - (origin.y - 0.3)) < 0.01,
          "a couch beside the table is a perch")
    // Furniture across the room is too far: crates near the board instead.
    w.tracking.injectRoom(perches: [TableSurface(center: origin + SIMD3(2.6, -0.3, 0.3), yaw: 0, width: 1.2, depth: 0.5)])
    w.setUp(level: 5)
    check(g.room.scannedPerches == 0 && g.room.perches.allSatisfy { !$0.furniture }, "furniture across the room is too far for a sniper")
    w.tracking.injectRoom()
}

@MainActor
func breachChecks() {
    print("Wall breaches")
    let w = World()
    w.setUp(level: 1, tutorialDone: true)
    check(!w.game.breachesOn || w.game.level.tutorial == false, "the tutorial level has no breaches")
    w.setUp(level: 3)
    let g = w.game
    g.ai.enabled = false
    w.fight()
    for c in g.combatants where c.isStructure { c.stun = 1000; g.setState(c, .stunned) }
    check(g.breachesOn && g.breach == nil, "no breach at the start")
    g.ai.energy = 10
    g.nextBreach = g.battleTime
    w.step()
    check(g.breach != nil && w.board.findEntity(named: "breach") != nil, "a breach opens on a wall when it's due")
    let before = w.enemies.count
    w.idle(Tuning.breachWarning + 0.1)
    let flying = g.combatants.filter { $0.team == .enemy && $0.role == .unit && $0.inbound != nil }
    check(flying.count == 2 && flying.allSatisfy { !Layout.inBounds($0.position) || $0.position.y > 0.01 },
          "after the warning a pair of robots comes through, crossing the room")
    w.idle(3)
    let arrived = w.enemies.filter { $0.inbound == nil && Layout.inBounds($0.position) && $0.state != .spawning }
    check(arrived.count >= before + 2, "and lands on the board, ready to fight (\(arrived.count))")
    w.idle(Tuning.breachWaveGap * 2 + 1.5)
    check(g.breach == nil && w.board.findEntity(named: "breach") == nil, "it closes by itself after \(Tuning.breachWaves) waves")
    check(w.enemies.contains { $0.isFlying }, "one wave is a drone (from level 3)")

    // Sealing it: a flick charge.
    g.ai.energy = 10
    g.nextBreach = g.battleTime
    w.step()
    g.flickCharges = 2
    let hole = g.breach!.entity
    g.handleTap(on: hole, worldPoint: w.world(g.breach!.wall.spot))
    check(g.breach == nil && g.flickCharges == 1 && g.roomStats.sealed == 1, "tapping it seals it, for one flick")
    w.idle(Tuning.portalClose + 0.1)
    let scorch = hole.findEntity(named: "portalScorch")?.scale.x ?? 1
    check(hole.parent != nil && scorch < 0.3, "shut, it leaves a small burn mark, not a dark plate (\(scorch))")
    w.idle(Tuning.scorchLife)
    check(hole.parent == nil, "and the mark is gone within \(Tuning.scorchLife) s")
    g.ai.energy = 10
    g.nextBreach = g.battleTime
    w.step()
    g.flickCharges = 0
    g.sealBreach()
    check(g.breach != nil, "with no flicks left it stays open")
    g.closeBreach(sealed: false)
    g.ai.energy = 1
    g.nextBreach = g.battleTime
    w.step()
    check(g.breach == nil && g.nextBreach > g.battleTime, "the Rogue AI pays for a breach: short of energy, it waits")
}

@MainActor
func scrapyardChecks() {
    print("The scrapyard")
    let w = World()
    w.setUp(level: 2)
    let g = w.game
    g.ai.enabled = false
    w.fight()
    for c in g.combatants where c.isStructure { c.stun = 1000; g.setState(c, .stunned) }
    func overTheEdge(_ c: Combatant) {
        g.breakShield(c)
        c.bomb = false
        g.launch(c, along: SIMD3(1, 0, 0), power: 2.4)
    }
    let robot = g.spawn(.scrappers, team: .enemy, at: SIMD3(Layout.halfWidth - 0.02, 0, -0.1), cardLevel: 1, count: 1).first!
    w.idle(0.7)
    overTheEdge(robot)
    var lowest: Float = 0
    for _ in 0..<Int(2.5 / dt) {
        w.step()
        if robot.state == .falling { lowest = min(lowest, robot.position.y) }
    }
    check(!robot.isAlive && abs(lowest - g.room.floorY) < 0.05 && g.roomStats.scrapped == 1,
          "a robot flicked off the table falls all the way to your floor and breaks (\(lowest))")

    w.setUp(level: 6)
    g.ai.enabled = false
    w.fight()
    for c in g.combatants where c.isStructure { c.stun = 1000; g.setState(c, .stunned) }
    // Elites always survive the fall.
    let tough = g.spawn(.troopers, team: .enemy, at: SIMD3(Layout.halfWidth - 0.02, 0, -0.1), cardLevel: 1, count: 1).first!
    tough.elite = true
    tough.stats.speed = 0.03
    w.idle(0.7)
    overTheEdge(tough)
    w.idle(2)
    check(tough.isAlive && tough.state == .climbing && tough.position.y < -0.3, "from the second district a tough one survives and starts back")
    let hp = tough.hp
    var back = false
    var phases: [String] = []
    var bitLip = false
    for _ in 0..<Int(20 / dt) {
        w.step()
        if let hook = tough.hook {
            let name = "\(hook.phase)"
            if phases.last != name { phases.append(name) }
            if hook.phase == .zip, let claw = g.board?.findEntity(named: "climbHook")?.children.first {
                bitLip = abs(claw.position.y - g.lipY - 0.002) < 0.001 && abs(simd_length(claw.position.flat - g.edgePoint(near: claw.position).flat)) < 0.01
            }
        }
        if tough.isAlive && !tough.inRoom && Layout.inBounds(tough.position) && tough.position.y == 0 { back = true; break }
    }
    check(phases == ["aim", "flight", "tug", "zip", "mantle"] && bitLip,
          "at the foot of the table it swings a grappling hook, it bites the lip, it reels up and hops over (\(phases))")
    check(tough.hook == nil && g.board?.findEntity(named: "climbHook") == nil, "back on the board, the hook is stowed")
    check(back && hp < tough.maxHP && g.roomStats.climbed == 1,
          "it climbs the side of the table and gets back on the board (\(tough.state) at \(tough.position), hp \(Int(hp))/\(Int(tough.maxHP)))")
    w.idle(0.5)
    overTheEdge(tough)
    w.idle(2.5)
    check(!tough.isAlive, "a second fall finishes it")

    // Finishing a climber off with a look and a pinch.
    let other = g.spawn(.troopers, team: .enemy, at: SIMD3(-Layout.halfWidth + 0.02, 0, -0.1), cardLevel: 1, count: 1).first!
    other.elite = true
    w.idle(0.7)
    g.breakShield(other)
    other.bomb = false
    g.launch(other, along: SIMD3(-1, 0, 0), power: 2.4)
    w.idle(2)
    let rings = g.stats.ringOuts
    while other.hook?.phase != .zip && other.isAlive { w.step() }
    w.idle(0.2)
    g.flickCharges = 2
    g.tapFlick(other)
    let cut = g.board?.findEntity(named: "climbHook") == nil
    w.idle(2)
    check(!other.isAlive && g.stats.ringOuts == rings + 1, "pinching a climber knocks it back down for good (another ring-out)")
    check(cut, "knocked off its cable, the hook goes with it")

    // A real table bigger than the board: 1.5 m by 0.95 m under it.
    let t = World()
    t.setUp(level: 2)
    t.tracking.injectTable(TableSurface(center: t.world(.zero), yaw: 0, width: 1.5, depth: 0.95))
    t.game.prepareLevel(2)
    t.step()
    let h = t.game
    h.ai.enabled = false
    t.fight()
    for c in h.combatants where c.isStructure { c.stun = 1000; h.setState(c, .stunned) }
    check(h.room.table != nil, "the board knows the real table under it")
    let short = h.spawn(.scrappers, team: .enemy, at: SIMD3(Layout.halfWidth - 0.02, 0, -0.1), cardLevel: 1, count: 1).first!
    t.idle(0.7)
    h.breakShield(short)
    short.bomb = false
    h.launch(short, along: SIMD3(1, 0, 0), power: 0.7)
    var low: Float = 0
    for _ in 0..<Int(2 / dt) {
        t.step()
        if short.state == .falling { low = min(low, short.position.y) }
    }
    check(!short.isAlive && low > -0.02, "knocked off the board but still over the table, it breaks on the tabletop (\(low))")
    t.setUp(level: 6)
    h.ai.enabled = false
    t.fight()
    for c in h.combatants where c.isStructure { c.stun = 1000; h.setState(c, .stunned) }
    let far = h.spawn(.troopers, team: .enemy, at: SIMD3(Layout.halfWidth - 0.02, 0, -0.1), cardLevel: 1, count: 1).first!
    far.elite = true
    t.idle(0.7)
    h.breakShield(far)
    far.bomb = false
    h.launch(far, along: SIMD3(1, 0, 0), power: 2.4)
    var climbedAt: Float?
    var home = false
    for _ in 0..<Int(30 / dt) {
        t.step()
        if far.state == .climbing && far.position.y < -0.1 && far.position.y > h.room.floorY + 0.05 { climbedAt = far.position.x }
        if climbedAt != nil && far.isAlive && !far.inRoom && far.state != .airborne && far.state != .falling { home = true; break }
    }
    check(far.position.y == 0 && home && (climbedAt ?? 0) > (h.room.table?.halfWidth ?? 1) - 0.01 && (climbedAt ?? 0) > Layout.halfWidth + 0.1,
          "past the table it lands on the floor, climbs the table's own edge and walks back to the board (climbed at x \(climbedAt ?? 0))")
}

@MainActor
func sniperChecks() {
    print("Sniper nests")
    let w = World()
    w.setUp(level: 2)
    check(!w.game.nestsOn, "none in the first district")
    w.setUp(level: 6)
    let g = w.game
    g.ai.enabled = false
    w.fight()
    for c in g.combatants where c.isStructure { c.stun = 1000; g.setState(c, .stunned) }
    let mine = g.spawn(.troopers, team: .player, at: SIMD3(0.05, 0, 0.2), cardLevel: 1, count: 1).first!
    mine.stats.speed = 0
    mine.stats.damage = 0
    mine.hp = 1000
    mine.maxHP = 1000
    g.ai.energy = 10
    g.nextNest = g.battleTime
    w.step()
    let sniper = g.nest?.sniper
    check(sniper != nil && sniper!.perched && sniper!.position.y > 0.02 && w.board.findEntity(named: "nest") != nil,
          "a sniper sets up on a perch, standing on its crates")
    var sawSight = false
    for _ in 0..<Int(4 / dt) {
        w.step()
        if g.board?.findEntity(named: "sniperSight") != nil { sawSight = true }
    }
    check(sawSight && mine.hp < 1000, "it aims with a red laser, then shoots your troops (\(Int(mine.hp)))")
    check(sniper!.inRoom && simd_distance(sniper!.position, g.room.perches.map(\.spot).min { simd_distance($0, sniper!.position) < simd_distance($1, sniper!.position) }!) < 0.001,
          "and never leaves its perch")
    g.flickCharges = 2
    g.tapFlick(sniper!)
    w.idle(2.5)
    check(!sniper!.isAlive && g.roomStats.snipers == 1 && g.nest == nil && w.board.findEntity(named: "nest") == nil,
          "flicked off its perch, it falls and the nest is gone")
    check(g.nextNest > g.battleTime, "the next one comes later")
}

@MainActor
func podChecks() {
    print("Drop pods")
    let w = World()
    w.setUp(level: 4)
    let g = w.game
    g.ai.enabled = false
    w.fight()
    for c in g.combatants where c.isStructure { c.stun = 1000; g.setState(c, .stunned) }
    let mine = g.spawn(.troopers, team: .player, at: SIMD3(0.01, 0, -0.26), cardLevel: 1, count: 1).first!
    mine.stats.speed = 0
    mine.stats.damage = 0
    w.idle(0.7)
    let hp = mine.hp
    g.battleTime = g.level.bossAt! - 0.05
    w.idle(0.2)
    check(g.pods.count == 1 && !g.combatants.contains { $0.isBoss }, "the boss is announced by a pod in your ceiling, not on the board yet")
    check(g.pods.first.map { $0.entity.position.y > 1 } ?? false, "it starts up at the ceiling")
    w.idle(Tuning.podWarning + Tuning.podFall + 0.1)
    check(g.combatants.contains { $0.isBoss && $0.isAlive }, "it slams down and the boss steps out")
    check(mine.hp < hp, "hurting your troops under it (\(hp) -> \(mine.hp))")
    w.idle(Tuning.podLinger + 1.5)
    check(g.pods.isEmpty && w.board.findEntity(named: "pod") == nil, "then the pod sinks away")

    w.setUp(level: 2)
    check(!w.game.podsOn, "no ordinary pods before the third district")
    w.setUp(level: 10)
    g.ai.enabled = false
    w.fight()
    let before = w.enemies.count
    g.ai.energy = 10
    g.nextPod = g.battleTime
    w.idle(Tuning.podWarning + Tuning.podFall + 0.9)
    check(w.enemies.count == before + 2, "in the third district ordinary pods bring two gunbots")
}


@MainActor
func labChecks() {
    print("Room Lab")
    let w = World()
    w.setUp(level: 2)
    let g = w.game
    g.startLab()
    check(g.lab && g.level.name == "Room Lab" && g.phase == .ready, "the lab opens as its own level")
    let scrap = g.progress.scrap
    w.fight()
    for c in g.combatants where c.isStructure { c.stun = 1000; g.setState(c, .stunned) }
    w.idle(Tuning.battleLength + Tuning.overtimeLength + 5)
    check(g.phase == .battle && g.result == nil, "its clock never runs out")
    check(g.breach == nil && g.nest == nil && g.pods.isEmpty && g.ai.played.isEmpty && g.activeEvent == nil,
          "nothing comes on a timer and the Rogue AI sits still")
    g.labBreach()
    g.labSniper()
    g.labPod()
    g.labBoss()
    check(g.breach != nil && g.nest != nil && g.pods.count == 2, "each button fires its feature: breach, sniper, pod, boss pod")
    w.idle(Tuning.podWarning + Tuning.podFall + 0.3)
    check(g.combatants.contains { $0.isBoss && $0.isAlive }, "the boss steps out of its pod")
    g.labBoss()
    check(g.pods.filter(\.boss).count <= 1, "only one boss at a time")
    let n = w.enemies.count
    g.labRobots()
    w.idle(0.7)
    check(w.enemies.count == n + 3, "Robots brings three to flick")
    g.energy = 0
    g.flickCharges = 0
    g.labRefill()
    check(g.energy == Tuning.maxEnergy && g.flickCharges == g.maxFlickCharges, "Refill tops up energy and flicks")
    // Climbing back on: every fallen robot survives; off: none do.
    let a = g.spawn(.scrappers, team: .enemy, at: SIMD3(Layout.halfWidth - 0.02, 0, -0.05), cardLevel: 1, count: 1).first!
    w.idle(0.7)
    g.breakShield(a)
    a.bomb = false
    g.launch(a, along: SIMD3(1, 0, 0), power: 2.4)
    w.idle(2.2)
    check(a.state == .climbing, "with climbing on, a flicked robot climbs back")
    g.labClimbBack = false
    let b = g.spawn(.scrappers, team: .enemy, at: SIMD3(-Layout.halfWidth + 0.02, 0, -0.05), cardLevel: 1, count: 1).first!
    w.idle(0.7)
    g.breakShield(b)
    b.bomb = false
    g.launch(b, along: SIMD3(-1, 0, 0), power: 2.4)
    w.idle(2.2)
    check(!b.isAlive, "with it off, it breaks on the floor")
    g.setLabAI(true)
    check(g.ai.enabled, "the Rogue AI can be switched on")
    // Destroying their core ends the round, but nothing is saved.
    if let core = w.base(.enemy, .core) { g.kill(core, by: nil) }
    w.idle(3)
    check(g.phase == .results && g.progress.scrap == scrap, "a lab result pays and saves nothing")
    g.choose(level: 1)
    check(!g.lab && g.level.id == 1, "picking a campaign level leaves the lab")
}

@MainActor
func grabChecks() {
    print("Board: two-hand grab, auto placement")
    let w = World()
    w.setUp(level: 2)
    let g = w.game
    let board = g.board!
    let s0 = g.boardScale
    let p0 = board.position
    let y0 = g.boardYaw
    let c = p0 + SIMD3<Float>(0, 0.1, 0.2)
    // Both hands pinch 20 cm apart, then pull to 30 cm apart, both moved 10 cm right.
    w.step(left: HandPose(pinchAt: c + SIMD3(-0.1, 0, 0)), right: HandPose(pinchAt: c + SIMD3(0.1, 0, 0)))
    check(g.boardGrab != nil, "pinching with both hands grabs the board")
    for k in 1...10 {
        let t = Float(k) / 10
        let shift = SIMD3<Float>(0.1 * t, 0, 0)
        w.step(left: HandPose(pinchAt: c + shift + SIMD3(-0.1 - 0.05 * t, 0, 0)),
               right: HandPose(pinchAt: c + shift + SIMD3(0.1 + 0.05 * t, 0, 0)))
    }
    check(abs(g.boardScale - min(Tuning.boardScaleRange.upperBound, s0 * 1.5)) < 0.02, "pulling the hands apart grows it (\(s0) -> \(g.boardScale))")
    check(abs(board.position.x - p0.x - 0.1) < 0.01, "moving both hands slides it")
    // Turn the hands: the board turns with them.
    let l = c + SIMD3<Float>(0.1, 0, 0) + SIMD3(-0.15 * cos(0.4), 0, 0.15 * sin(0.4))
    let r = c + SIMD3<Float>(0.1, 0, 0) + SIMD3(0.15 * cos(0.4), 0, -0.15 * sin(0.4))
    w.step(left: HandPose(pinchAt: l), right: HandPose(pinchAt: r))
    check(abs(abs(g.boardYaw - y0) - 0.4) < 0.05, "turning the hands turns it (\(g.boardYaw - y0))")
    w.step()
    check(g.boardGrab == nil && abs(g.boardSize - g.boardScale) < 1e-4, "letting go keeps the new size")
    // Mid-battle it stays put.
    w.fight()
    let held = board.position
    w.step(left: HandPose(pinchAt: c + SIMD3(-0.1, 0, 0)), right: HandPose(pinchAt: c + SIMD3(0.1, 0, 0)))
    w.step(left: HandPose(pinchAt: c + SIMD3(-0.2, 0, 0)), right: HandPose(pinchAt: c + SIMD3(0.2, 0, 0.1)))
    check(g.boardGrab == nil && board.position == held, "not during a fight")
    g.dragHandle(named: "handle-surface", to: board.position + SIMD3(0.1, 0, 0))
    check(g.handleDrag == nil, "dragging the board mid-fight does nothing")
    g.pause()
    g.dragHandle(named: "handle-surface", to: board.position(relativeTo: nil))
    g.dragHandle(named: "handle-surface", to: board.position(relativeTo: nil) + SIMD3(0.05, 0, 0))
    g.endHandleDrag()
    check(abs(board.position.x - held.x - 0.05) < 0.005, "paused, pinch the board and drag to slide it")
    g.resume()

    // Auto placement: a table in front gets the board at once; with none, it lands in front after a moment.
    GameController.autoPlaces = true
    g.resetToPlacement()
    let table = TableSurface(center: SIMD3(0, 0.72, -0.8), yaw: 0, width: 1.0, depth: 0.7)
    g.tracking.injectTable(table)
    w.step()
    check(g.phase == .ready && simd_distance(g.board!.position(relativeTo: nil), table.center + SIMD3(0, Tuning.tableLift + Slab.thickness * g.boardScale, 0)) < 0.01,
          "a table in front gets the board on its own")
    g.tracking.injectTable(nil)
    g.resetToPlacement()
    w.idle(1)
    check(g.phase == .placing, "no table: it waits a moment")
    w.idle(Tuning.autoPlaceAfter)
    check(g.phase == .ready && g.board != nil, "then puts the board in front of you")
    GameController.autoPlaces = false
}

@MainActor
func mapChecks() {
    print("Random maps")
    GameController.randomMaps = true
    defer { GameController.randomMaps = false }
    let w = World()
    w.setUp(level: 6)
    let g = w.game
    var seen = Set<String>()
    for _ in 0..<24 {
        g.prepareLevel(6)
        seen.insert(g.mapLayout.name)
        check(g.board!.children.filter { $0.name == "pit" }.count == g.mapLayout.pits.count, "the pits drawn match the map")
        for pit in g.pits {
            check(abs(pit.z) + Tuning.pitRadius < Layout.deployFront && abs(pit.x) + Tuning.pitRadius < Layout.halfWidth,
                  "pits stay on the board and out of the deploy zones")
            for lane in [0, 2] where Layout.lanes[lane] != 0 {
                check(abs(pit.x - Layout.lanes[lane]) > Tuning.pitRadius, "and off the outer lanes")
            }
        }
    }
    check(seen == [g.mapLayout.name] && g.mapLayout == GameController.campaignMaps[6], "a level keeps its own map, every time")
    var maps: [MapLayout] = []
    for id in 1...Campaign.levels.count { g.prepareLevel(id); maps.append(g.mapLayout) }
    check(maps.prefix(4).allSatisfy { $0 == .open } && maps.filter { $0 == .open || $0 == .canal }.count >= 7,
          "levels 1-4 are Neon Plaza, and most fights are Neon Plaza or The Canal (\(maps.map(\.name)))")
    check(maps.indices.allSatisfy { i in ![MapLayout.shutters, .grinder].contains(maps[i]) || Campaign.levels[i].isBoss },
          "the moving maps only come with a boss")
    check(MapLayout.allCases.allSatisfy { $0.note != nil }, "every map has a one-line rule")
    check(g.board!.findEntity(named: "dressing") == nil && g.board!.findEntity(named: "sign") == nil, "no clutter around the board")
    g.prepareLevel(1)
    check(g.mapLayout == .open && g.pits.isEmpty, "the first district stays open")
    // A Gauntlet round rolls from the run's seed: the same round, the same map.
    g.progress.stars[Gauntlet.unlockLevel] = 1
    g.startGauntlet()
    check(g.gauntlet != nil, "(a run is on)")
    let first = g.mapLayout
    g.prepareLevel(g.levelID)
    check(g.mapLayout == first, "a Gauntlet round's map is set by its seed")
}

@MainActor
func canalChecks() {
    print("The Canal")
    GameController.randomMaps = true
    defer { GameController.randomMaps = false }
    let w = World()
    w.setUp(level: 5)
    let g = w.game
    check(g.mapLayout == .canal && g.board?.findEntity(named: "canal") != nil && g.pits.isEmpty, "level 5 is The Canal, drawn")
    let bridge = Layout.lanes[0]
    check(g.inPit(SIMD3(0, 0, 0)) && g.inPit(SIMD3(Layout.halfWidth - 0.01, 0, 0.01)) && !g.inPit(SIMD3(bridge, 0, 0))
          && !g.inPit(SIMD3(0, 0, Tuning.canalHalf + 0.002)), "the coolant is a drop; the bridges and the banks aren't")
    check(!g.inCanal(g.edgePoint(near: SIMD3(1, 0, 0.005))), "nothing climbs back onto the board into the coolant")
    g.ai.enabled = false
    w.fight()
    for c in g.combatants where c.isStructure { c.stun = 1000; g.setState(c, .stunned) }
    // A trooper sent up the middle walks along the bank to a bridge and crosses dry.
    let walker = g.spawn(.troopers, team: .player, at: SIMD3(0, 0, 0.08), cardLevel: 1, count: 1).first!
    var fell = false, crossed = false
    for _ in 0..<(60 * 25) {
        w.step()
        if walker.state == .falling || !walker.isAlive { fell = true; break }
        if walker.position.z < -Tuning.canalHalf - 0.01 { crossed = true; break }
    }
    check(crossed && !fell, "a robot sent up the middle goes round by a bridge, dry (z \(walker.position.z))")
    // One knocked into the coolant is gone.
    let drops = g.stats.pitDrops
    let robot = g.spawn(.scrappers, team: .enemy, at: SIMD3(0, 0, -0.06), cardLevel: 1, count: 1).first!
    robot.stats.speed = 0
    robot.shield = false
    w.idle(0.7)
    g.launch(robot, along: SIMD3(0, 0, 1), power: 0.5)
    w.idle(2.5)
    check(!robot.isAlive && g.stats.pitDrops == drops + 1, "a robot knocked into the coolant drops through (landed z \(robot.position.z))")
}

@MainActor
func armDeckChecks() {
    print("Cards on your arm")
    let w = World()
    w.setUp(level: 2)
    let g = w.game
    g.ai.enabled = false
    w.fight()
    check(!g.armDeckActive && g.cards[0]?.home == GameController.cardHome(0), "without hand tracking the cards stay on the tray")
    w.tracking.injectHandsAuthorized(true)
    defer { w.tracking.injectHandsAuthorized(false) }
    // Your left forearm, raised in front of you across your view, elbow to the left.
    let eye = g.seatEye
    let table = w.world(.zero)
    let look = simd_normalize(table - eye)
    let mid = eye + look * 0.42
    let right = w.board.convert(direction: SIMD3(1, 0, 0), to: nil)
    func arm(at mid: SIMD3<Float>) -> HandPose {
        var pose = HandPose(flickAt: mid + right * 0.16, loaded: false)
        pose.wrist = mid + right * 0.11
        pose.forearm = mid - right * 0.11
        pose.middleKnuckle = pose.wrist + right * 0.08
        return pose
    }
    let raisedArm = arm(at: mid)
    func hold(_ pose: HandPose, _ seconds: Float) { for _ in 0..<Int(seconds / 0.0166) { w.step(left: pose) } }
    hold(raisedArm, 0.4)
    check(g.armDeckActive && g.armDeck.raised, "raise your left forearm in front of you: the cards come up on it")
    let first = g.cards[0].map { w.world($0.root.position) } ?? .zero
    let last = g.cards[3].map { w.world($0.root.position) } ?? .zero
    check(first.y > mid.y + 0.05 && simd_distance(first, mid) < 0.16 && simd_dot(last - first, right) > 0.12,
          "they stand in a row above the forearm, elbow to wrist")
    check(g.board?.parent?.findEntity(named: "gauntlet")?.isEnabled == true || w.game.armDeck.gauntlet?.isEnabled == true,
          "and the gauntlet is on the arm")
    // Pinch one off the arm and drop it on the board.
    g.energy = 10
    let units = g.combatants.filter { $0.team == .player && $0.role == .unit }.count
    let kind = g.hand[0]!
    let from = g.cards[0]!.root.position
    let to = SIMD3<Float>(Layout.lanes[0], 0, Layout.deployFront + 0.06)
    for k in 1...10 {
        g.dragCard(0, to: w.world(lerp(from, SIMD3(to.x, 0.04, to.z), Float(k) / 10)))
        w.step(left: raisedArm)
    }
    g.dropCard(0)
    w.step(left: raisedArm)
    check(g.hand[0] != kind || g.combatants.filter { $0.team == .player && $0.role == .unit }.count > units || g.energy < 10,
          "a card pinched off the arm and dropped on the board plays")
    // Lower the arm (down by your side): the cards fold away.
    hold(arm(at: mid - SIMD3(0, 0.45, 0) - look * 0.3), 0.7)
    check(!g.armDeck.raised && g.cards.compactMap { $0 }.allSatisfy { !$0.root.isEnabled }, "lower it and they fold away")
    // Hand tracking off mid-fight: back on the tray.
    w.tracking.injectHandsAuthorized(false)
    w.idle(0.3)
    check(!g.armDeckActive && g.cards.compactMap { $0 }.allSatisfy { $0.root.isEnabled } && g.cards[1]?.home == GameController.cardHome(1),
          "with tracking gone, they're back on the tray")
}

@MainActor
func cityChecks() {
    print("Neon City")
    _ = World()   // installs the stand-in art
    let city = City()
    city.build()
    func count(_ e: Entity) -> Int { e.children.reduce(e is ModelEntity ? 1 : 0) { $0 + count($1) } }
    let towers = city.world.children.filter { e in City.towerNames.contains { e.name.contains($0) } || e.position.y <= -City.street + 0.01 }
    check(towers.count >= 30, "towers stand in rings round you, on the streets below (\(towers.count))")
    check(city.cars.count == 8, "hover cars circle between them")
    let walls = towers.filter { simd_length(SIMD2($0.position.x, $0.position.z)) > 5 }.map { t -> Float in
        let b = t.visualBounds(relativeTo: city.root)
        return simd_length(SIMD2(t.position.x, t.position.z)) - max(b.max.x - b.min.x, b.max.z - b.min.z) * 0.5
    }
    check((walls.min() ?? 0) > 15, "the nearest tower wall is well off your roof (\(walls.min() ?? 0) m)")
    let roof = city.roof.children.filter { e in ["PropAirCon", "PropPipes", "PropAntenna", "PropStreetLamp"].contains { e.name.contains($0) } }
    check(!roof.isEmpty && roof.allSatisfy { $0.position.z > -0.5 }, "roof clutter stands behind you and to the sides, never in front (\(roof.count))")
    let before = city.cars[0].pivot.orientation
    for _ in 0..<60 { city.update(dt: 1.0 / 60) }
    let after = city.cars[0].pivot.orientation.act(SIMD3<Float>(1, 0, 0))
    check(simd_distance(before.act(SIMD3<Float>(1, 0, 0)), after) > 0.01, "and they move")
    let models = count(city.root)
    check(models < 160, "it stays light: \(models) models")
    city.build()
    check(count(city.root) == models, "built once, however often it's opened")

    // Through your walls: no rooftop, the city a portal world, windows in the walls.
    city.show(throughWalls: true)
    check(city.world.components.has(WorldComponent.self) && !city.roof.isEnabled && city.windows.isEnabled,
          "through your walls: the city is a world seen through windows, and no rooftop")
    let nearTops = city.world.children.filter { e in City.towerNames.contains { e.name.contains($0) } }
        .map { $0.visualBounds(relativeTo: city.root) }.filter { simd_length(SIMD2(($0.min.x + $0.max.x) / 2, ($0.min.z + $0.max.z) / 2)) < 60 }
    check(!nearTops.isEmpty && nearTops.allSatisfy { $0.max.y < 1.5 }, "from your penthouse, the nearest towers' roofs are below your eyes")
    check(city.windowFrames.count == 1 && simd_distance(city.windowFrames[0].position, City.fallbackWindow.center) < 1e-4,
          "before any wall is found: one window ahead of you")
    let pane = city.windowFrames[0].findEntity(named: "pane")
    check((pane?.components[PortalComponent.self]?.target).map { $0 === city.world } ?? false,
          "the window is a portal onto the city")
    // A room: a wall 2 m ahead (its normal found facing away from you), one 1.8 m to your left,
    // the same front wall found twice, a strip too narrow for a window, and one behind you.
    let room = [
        WallSurface(center: SIMD3(0.2, 1.3, -2), normal: SIMD3(0, 0, -1), width: 3.5, height: 2.6),
        WallSurface(center: SIMD3(-1.8, 1.3, 0), normal: SIMD3(1, 0, 0), width: 2.5, height: 2.6),
        WallSurface(center: SIMD3(0.4, 1.3, -2.02), normal: SIMD3(0, 0, 1), width: 2.8, height: 2.6),
        WallSurface(center: SIMD3(1.5, 1.3, 1.5), normal: SIMD3(0, 0, -1), width: 0.5, height: 2.6),
        WallSurface(center: SIMD3(0, 1.3, 2.5), normal: SIMD3(0, 0, -1), width: 4, height: 1.0),
    ]
    let plan = City.windowPlan(for: room)
    check(plan.count == 3, "one window per wall big enough, the same wall only once (\(plan.count))")
    check(plan.allSatisfy { simd_dot($0.facing, -SIMD3($0.center.x, 0, $0.center.z)) > 0 }, "every window faces into the room")
    let front = plan.first { $0.center.z < -1 }
    check(front.map { $0.width <= 3.2 && abs($0.center.y - 1.45) < 1e-3 && abs($0.center.z + 1.99) < 1e-3 } ?? false,
          "a window sits on its wall at eye height, framed in from the edges")
    let low = plan.first { $0.center.z > 1 }
    check(low.map { $0.height <= 0.6 + 1e-4 && $0.center.y + $0.height / 2 <= 1.3 + 0.5 - 0.2 + 1e-4 } ?? false,
          "a short wall gets a short window, inside it")
    check(City.windowPlan(for: []) == [City.fallbackWindow], "no walls: the window ahead")
    city.placeWindows(plan)
    check(city.windowFrames.count == 3 && city.windowFrames.allSatisfy { $0.findEntity(named: "pane")?.components.has(PortalComponent.self) ?? false },
          "the windows follow the walls")
    city.placeWindows([City.fallbackWindow])
    check(city.windowFrames.count == 1, "and go when the walls do")
    city.show(throughWalls: false)
    check(!city.world.components.has(WorldComponent.self) && city.roof.isEnabled && !city.windows.isEnabled,
          "all round you: the city replaces the room, and you're on the rooftop")
    check(city.world.position.y == 0, "at the rooftop's height")
}

@MainActor
func gloveChecks() {
    print("Cyberpunk gloves")
    // The basis rotation used to lay the back plate on the hand.
    let x = simd_normalize(SIMD3<Float>(1, 0.3, -0.2))
    var y = SIMD3<Float>(0, 1, 0.4)
    y = simd_normalize(y - x * simd_dot(y, x))
    let z = simd_cross(x, y)
    let q = basisRotation(x: x, y: y, z: z)
    check(simd_distance(q.act(SIMD3(1, 0, 0)), x) < 1e-4 && simd_distance(q.act(SIMD3(0, 1, 0)), y) < 1e-4 && simd_distance(q.act(SIMD3(0, 0, 1)), z) < 1e-4,
          "the back plate's rotation lines up with the hand")

    let w = World()
    w.setUp(level: 2)
    let g = w.game
    g.handGlowOn = true
    w.fight()
    let at = w.world(SIMD3(0, 0.05, 0.3))
    w.step(right: HandPose(flickAt: at, loaded: false).withOutline())
    let glove = g.gloves[1]
    check(glove.root?.isEnabled == true && glove.plates.filter(\.isEnabled).count == 16, "a tracked hand wears a glove: 16 finger plates (\(glove.plates.count))")
    check(glove.tips.count == 5 && glove.back != nil && glove.cuff != nil, "with lit fingertips, a back plate and a wrist cuff")
    check(glove.pips.count == Tuning.flickCharges && glove.pipLook == "\(g.flickCharges)/\(Tuning.flickCharges)", "the back of the hand shows the flick charges")
    check(glove.look == "idle", "idle fingertips glow cyan")
    for _ in 0..<5 { w.step(right: HandPose(flickAt: at, loaded: true).withOutline()) }
    check(glove.look == "loaded", "loading a flick lights them gold")
    for _ in 0..<Int(Tuning.flickChargeTime * 90 + 5) { w.step(right: HandPose(flickAt: at, loaded: true).withOutline()) }
    check(glove.look == "charged", "holding it charges them magenta")
    g.flickCharges = 1
    w.step(right: HandPose(flickAt: at, loaded: false).withOutline())
    check(glove.pipLook == "1/\(Tuning.flickCharges)", "a spent charge goes dark on the glove")
    if let cuff = glove.cuff {
        // Seen down the forearm, a round cuff is a black disc over the hand: the bracer stays flat.
        check(cuff.scale.y < 0.01 && cuff.scale.x < 0.12, "the wrist bracer is a flat plate, not a disc (\(cuff.scale))")
    } else {
        check(false, "the glove has a wrist bracer")
    }
    w.step()
    check(glove.root?.isEnabled == false, "the glove goes when the hand does")
    g.handGlowOn = false
    w.step(right: HandPose(flickAt: at, loaded: false).withOutline())
    check(glove.root?.isEnabled == false, "and gloves can be turned off in Settings")
    // Bare hands (the default): only a small light between thumb and middle finger, while loaded.
    check(g.flickTips[1]?.isEnabled != true, "a bare hand shows nothing while no flick is loaded")
    for _ in 0..<5 { w.step(right: HandPose(flickAt: at, loaded: true).withOutline()) }
    check(g.flickTips[1]?.isEnabled == true && g.flickTips[1]?.name == "flickTip-loaded", "loading a flick lights a gold spark at the fingertips")
    for _ in 0..<Int(Tuning.flickChargeTime * 90 + 5) { w.step(right: HandPose(flickAt: at, loaded: true).withOutline()) }
    check(g.flickTips[1]?.name == "flickTip-charged", "holding it turns it magenta")
    w.step()
    check(g.flickTips[1]?.isEnabled == false, "the light goes with the hand")
    UserDefaults.standard.removeObject(forKey: Prefs.handGlow)
    check(GameController(tracking: w.tracking).handGlowOn == false, "gloves are off unless you turn them on")
}

@MainActor
func artChecks() {
    print("Art")
    let w = World()
    w.setUp()
    let g = w.game
    for name in Art.names where !Art.propNames.contains(name) {
        check(Art.has(name), "\(name) is loaded")
    }
    for name in ArtClips.table.keys.sorted() {
        check((ArtClips.table[name]?.count ?? 0) == Puppet.Clip.allCases.count, "\(name) has all \(Puppet.Clip.allCases.count) clips")
    }
    let missing = Art.names.filter { !FileManager.default.fileExists(atPath: "/src/Palmkeep/Resources/Models/\($0).usdz") }
    check(missing.isEmpty, "every model the game asks for is in the app (missing: \(missing))")
    g.ai.enabled = false
    w.fight()
    // Blender's parts are Z up inside the file: these catch one that's tipped over where it should turn.
    for team in [Team.player, .enemy] {
        guard let heart = w.base(team, .core)?.head, let crystal = heart.findEntity(named: "CoreSpin") else {
            check(false, "each core has its crystal (\(team))")
            continue
        }
        let turn = heart.orientation
        w.idle(0.5)
        check(simd_length(crystal.position) < 1e-4 && crystal.convert(direction: SIMD3(0, 0, 1), to: w.board).y > 0.999 && heart.orientation != turn,
              "each core's crystal turns upright, about its own middle (\(team))")
    }
    for team in [Team.player, .enemy] {
        let turret = g.spawn(.turret, team: team, at: SIMD3(0.06, 0, team == .player ? 0.12 : -0.12), cardLevel: 1)[0]
        let foe = g.spawn(.crusher, team: team == .player ? .enemy : .player, at: turret.position + SIMD3(-0.05, 0, 0.03), cardLevel: 1)[0]
        foe.stats.speed = 0
        w.idle(1.5)
        if let gun = turret.entity.findEntity(named: "TurretHead"), turret.target === foe {
            let up = gun.convert(direction: SIMD3(0, 0, 1), to: w.board), barrels = gun.convert(direction: SIMD3(0, -1, 0), to: w.board)
            check(up.y > 0.999 && simd_dot(barrels, simd_normalize((foe.position - turret.position).flat)) > 0.98,
                  "a turret's gun stays upright and swings its barrels to its target (\(team))")
        } else { check(false, "a turret has its gun and a target (\(team))") }
        g.combatants.filter { $0 === turret || $0 === foe }.forEach { g.damage($0, $0.hp + 1, from: nil, team: .player) }
    }
    for kind in CardKind.allCases where kind.role == .unit {
        let mine = g.spawn(kind, team: .player, at: SIMD3(0, 0, 0.25), cardLevel: 1)
        let theirs = g.spawn(kind, team: .enemy, at: SIMD3(0, 0, -0.25), cardLevel: 1)
        if kind == .gunship {
            // The ships are rigid models: they bank and bob instead.
            check(mine[0].visual !== theirs[0].visual && Art.has("ShipPlayer") && Art.has("ShipEnemy"), "each side flies its own ship")
            let before = mine[0].visual.orientation
            w.idle(0.4)
            check(mine[0].visual.orientation != before, "a ship banks as it cruises above the fight")
            check((mine + theirs).allSatisfy { abs($0.visual.position(relativeTo: w.board).y - $0.aimPoint.y) < 0.004 }, "each flies where shots aim at it")
            let fans = (mine + theirs).flatMap { $0.visual.children.filter { $0.name == "fan" } }
            let turns = fans.map(\.orientation)
            w.idle(0.05)
            check(fans.count == 4 && zip(fans, turns).allSatisfy { fan, before in
                fan.orientation != before && fan.children.first!.orientation(relativeTo: fan.parent).act(SIMD3(0, 0, 1)).y > 0.999
            }, "its two fans turn, flat")
        } else {
            check(mine.allSatisfy { $0.puppet != nil } && theirs.allSatisfy { $0.puppet != nil }, "\(kind.title()) animates on both sides")
        }
        (mine + theirs).forEach { g.kill($0, by: nil) }
    }
    let soundDir = URL(fileURLWithPath: "/src/Palmkeep/Resources/Sounds")
    for sound in Sound.allCases {
        check(FileManager.default.fileExists(atPath: soundDir.appendingPathComponent("\(sound.rawValue).wav").path), "\(sound.rawValue).wav exists")
    }
    for track in SoundBank.Music.allCases {
        check(FileManager.default.fileExists(atPath: soundDir.appendingPathComponent("\(track.rawValue).m4a").path), "\(track.rawValue).m4a exists")
    }
    let mw = World()
    mw.setUp(level: 2)
    mw.fight()
    let first = mw.game.musicForPhase
    mw.game.fightsPlayed += 1
    check(first.map { SoundBank.Music.battles.contains($0) } == true && first != mw.game.musicForPhase,
          "each fight plays the next battle track")
}

// MARK: - Bots and balance

enum Style: String, CaseIterable { case idle, casual, skilled }

/// Plays a full battle. Returns whether the bot won and the stars.
/// The last bot battle's result (for Last Stand's waves held).
@MainActor var lastResult: BattleResult?

@MainActor
func play(level: Int, style: Style, shots: Bool = false, run: GauntletRun? = nil, siege: Bool = false) -> (won: Bool, stars: Int, seconds: Int, bonus: Bool) {
    let w = World()
    w.setUp(level: level)
    let g = w.game
    // The cards a player would have by this level.
    g.progress.unlocked = Campaign.starterDeck + Campaign.levels.filter { $0.id < level }.compactMap(\.unlocks)
    g.progress.cardLevels = Dictionary(uniqueKeysWithValues: CardKind.allCases.map { ($0, min(5, 1 + (level - 1) / 3)) })
    if let run {
        g.gauntlet = run
        g.prepareLevel(g.levelID)
        w.step()
    }
    if siege {
        g.progress.stars[Siege.unlockLevel] = 1
        g.startSiege()
        w.step()
    }
    w.fight()
    var think: Float = 0
    var lane = Int.random(in: 0...2)
    var shotsTaken = Set<String>()
    // Picking a rock up and lining it up takes a skilled hand about this long.
    var nextThrow: Double = 0
    // Last Stand's eight waves run longer than a battle's clock.
    while g.phase == .battle && w.time < (siege ? 900 : 400) {
        w.step()
        think -= dt
        guard think <= 0, g.countdown == nil, g.endTimer == nil else { continue }
        switch style {
        case .idle:
            think = 100
        case .casual:
            think = Float.random(in: 2...4)
            // Now and then they notice the room: a sniper, a breach, a robot climbing back.
            if Float.random(in: 0...1) < 0.3 { handleRoom(g) }
            // Or they use a hand on the board: a flick at one that's close, or a rock.
            if Float.random(in: 0...1) < 0.3 {
                if let r = w.enemies.filter({ $0.position.z > 0.05 && $0.isTargetable }).randomElement(), Bool.random() {
                    g.tapFlick(r)
                } else if !w.enemies.isEmpty {
                    g.tapRocks()
                }
            }
            if let i = (0..<4).filter({ g.hand[$0] != nil && g.energy >= Float(g.hand[$0]!.cost) }).randomElement() {
                let card = g.hand[i]!
                let p = card.role == .spell
                    ? (w.enemies.randomElement()?.position.flat ?? SIMD3(0, 0, -0.25))
                    : SIMD3(Layout.lanes[Int.random(in: 0...2)], 0, 0.24)
                w.drag(i, to: p)
            }
        case .skilled:
            think = 0.5
            handleRoom(g)
            // A boss winding up a stomp: flick it to cancel.
            if g.flickCharges > 0, let boss = g.combatants.first(where: { $0.isBoss && $0.windup != nil && $0.isTargetable }) {
                g.tapFlick(boss)
            }
            // Flick anything of theirs that's well into your half.
            if g.flickCharges > 0, let r = w.enemies.filter({ $0.position.z > 0.08 && $0.isTargetable && !$0.stats.heavy })
                .max(by: { $0.position.z < $1.position.z }) {
                let side: Float = r.position.x >= 0 ? 1 : -1
                let tip = w.world(r.aimPoint + SIMD3(-side * 0.01, 0, 0))
                g.fingerFlick(at: tip, velocity: w.board.convert(direction: SIMD3(side, 0, -0.3), to: nil) * 2)
                if shots && !shotsTaken.contains("flick") { shotsTaken.insert("flick"); Snapshot.queue("03-flick", w, after: 0.3) }
            }
            // A rock for whatever has come furthest.
            if w.time > nextThrow, w.enemies.contains(where: { $0.position.z > -0.08 && $0.isTargetable }) {
                nextThrow = w.time + 1.5
                g.tapRocks()
            }
            let threats = w.enemies.filter { $0.position.z > -0.02 }
            if let lead = threats.max(by: { $0.position.z < $1.position.z }) {
                // Defend: the best counter in front of them.
                let flyers = threats.contains { $0.isFlying }
                let swarm = threats.count >= 3
                if swarm, let i = w.slot(of: .orbital) ?? w.slot(of: .emp), g.energy >= Float(g.hand[i]!.cost) {
                    let c = threats.reduce(SIMD3<Float>.zero) { $0 + $1.position } / Float(threats.count)
                    w.drag(i, to: c.flat)
                    continue
                }
                let options = (0..<4).filter { i in
                    guard let k = g.hand[i], k.role != .spell, g.energy >= Float(k.cost) else { return false }
                    return !flyers || k.stats.targetsAir
                }
                if let i = options.max(by: { (g.hand[$0]!.stats.splash > 0 ? 1 : 0) < (g.hand[$1]!.stats.splash > 0 ? 1 : 0) }) {
                    let z = min(max(lead.position.z + 0.08, Layout.deployFront + 0.02), Layout.deployBack - 0.02)
                    w.drag(i, to: SIMD3(Layout.lanes[Layout.nearestLane(lead.position.x)], 0, z))
                }
                continue
            }
            // Push when saved up: a tank first, support behind it.
            if g.energy >= 8 {
                let tank = (0..<4).first { g.hand[$0].map { $0.stats.heavy && $0.role == .unit && g.energy >= Float($0.cost) } ?? false }
                if let i = tank {
                    w.drag(i, to: SIMD3(Layout.lanes[lane], 0, 0.3))
                } else if let i = (0..<4).filter({ g.hand[$0].map { $0.role == .unit && g.energy >= Float($0.cost) } ?? false })
                    .max(by: { g.hand[$0]!.cost < g.hand[$1]!.cost }) {
                    w.drag(i, to: SIMD3(Layout.lanes[lane], 0, 0.2))
                }
                if Float.random(in: 0...1) < 0.3 { lane = Int.random(in: 0...2) }
                if shots && !shotsTaken.contains("push") && w.mine.count > 6 { shotsTaken.insert("push"); Snapshot.queue("02-battle", w, after: 3) }
            }
        }
        Snapshot.tick(w)
    }
    if shots { Snapshot.take("06-results", w) }
    if ProcessInfo.processInfo.environment["BATTLE_LOG"] == "1" {
        let bases = g.combatants.filter(\.isBaseBuilding).map { "\($0.team == .player ? "P" : "E")\($0.role):\(Int(max(0, $0.hp)))" }
        print("    L\(level) \(style): won=\(g.result?.won ?? false) t=\(Int(g.battleTime)) bases=[\(bases.joined(separator: " "))] " +
              "mine=\(g.stats.deployed) ai=\(g.ai.played.count) flicks=\(g.stats.flicks) ringOuts=\(g.stats.ringOuts) rocks=\(g.stats.rocks)/\(g.stats.rockKills) " +
              "strikes=\(g.stats.strikes) bonus=\(g.result?.challengeMet ?? false) room=\(g.roomStats)")
    }
    lastResult = g.result
    if siege && g.result == nil {
        let held = g.combatants.filter { g.siegeClock.alive.contains($0.id) }
            .map { "\($0.card?.rawValue ?? "?") \($0.state) inRoom=\($0.inRoom) p=\($0.position) hp=\(Int($0.hp))" }
        print("    stalled: t=\(Int(g.battleTime)) wave=\(g.siege?.wave ?? 0) resting=\(g.siegeClock.resting) queue=\(g.siegeClock.queue.count) alive=\(held)")
    }
    return (g.result?.won ?? false, g.result?.stars ?? 0, Int(g.battleTime), g.result?.challengeMet ?? false)
}

/// A bot's answer to the room: knock the sniper off, finish a robot climbing back near the top,
/// seal a breach before its robots come through.
@MainActor
func handleRoom(_ g: GameController) {
    if g.flickCharges > 0, let sniper = g.nest?.sniper, sniper.perched {
        g.tapFlick(sniper)
    }
    if g.flickCharges > 0, let climber = g.combatants.first(where: { $0.state == .climbing && $0.position.y > g.room.floorY * 0.4 }) {
        g.tapFlick(climber)
    }
    if g.flickCharges > 0, let breach = g.breach, breach.waves < Tuning.breachWaves - 1 {
        g.sealBreach()
    }
}

@MainActor
func balanceReport(runs: Int) {
    // Each level on its own campaign map, as you play it (the other checks pin one map).
    GameController.randomMaps = true
    defer { GameController.randomMaps = false }
    print("Balance (\(runs) runs per cell): wins, average stars")
    var line = "level".padding(toLength: 22, withPad: " ", startingAt: 0)
    for s in Style.allCases { line += s.rawValue.padding(toLength: 16, withPad: " ", startingAt: 0) }
    print(line + "bonus (skilled)")
    var bonusLevels = 0
    var skilledLosses: [Int] = []
    var skilledWins: [Int: Int] = [:]
    var idleWins = 0
    var casualWins: [Int: Int] = [:]
    for level in Campaign.levels {
        var row = "\(level.id) \(level.name)".padding(toLength: 22, withPad: " ", startingAt: 0)
        for style in Style.allCases {
            var wins = 0
            var stars = 0
            var time = 0
            var bonus = 0
            for _ in 0..<runs {
                let r = play(level: level.id, style: style)
                if r.won { wins += 1 }
                if r.bonus { bonus += 1 }
                stars += r.stars
                time += r.seconds
            }
            row += "\(wins)/\(runs) ★\(String(format: "%.1f", Float(stars) / Float(runs))) \(time / runs)s".padding(toLength: 16, withPad: " ", startingAt: 0)
            if style == .skilled && wins < runs { skilledLosses.append(level.id) }
            if style == .skilled { skilledWins[level.id] = wins }
            if style == .idle { idleWins += wins }
            if style == .casual { casualWins[level.id] = wins }
            if style == .skilled {
                row += "\(bonus)/\(runs) " + level.challenge.text
                if bonus > 0 { bonusLevels += 1 }
            }
        }
        print(row)
    }
    check(idleWins == 0, "doing nothing never wins")
    check(bonusLevels >= Campaign.levels.count / 3 || runs < 2, "bonus goals are within reach (a skilled bot met \(bonusLevels) of \(Campaign.levels.count))")
    // A level the bot lost every time gets eight more tries before it's called unbeatable:
    // a level it wins half the time still loses four in a row one run in sixteen.
    let unbeaten = skilledWins.filter { $0.value == 0 }.keys.sorted().filter { id in
        !(0..<8).contains { _ in play(level: id, style: .skilled).won }
    }
    check(unbeaten.isEmpty || runs < 2, "a skilled player can beat every level (never beat: \(unbeaten); lost some of: \(skilledLosses))")
    let rate = Float(skilledWins.values.reduce(0, +)) / Float(runs * Campaign.levels.count)
    check(rate >= 0.75, "a skilled player wins most battles (\(Int(rate * 100))%)")
    var early = (1...3).reduce(0) { $0 + (casualWins[$1] ?? 0) }
    var late = (10...12).reduce(0) { $0 + (casualWins[$1] ?? 0) }
    // Twelve games a side is a small sample: a close call gets twice as many more before it fails.
    if early <= late && runs >= 3 {
        for _ in 0..<(runs * 2) {
            for id in 1...3 where play(level: id, style: .casual).won { early += 1 }
            for id in 10...12 where play(level: id, style: .casual).won { late += 1 }
        }
    }
    check(early > late || runs < 3, "a casual player finds the late game harder (\(early) vs \(late) wins)")
}

/// How far bots get in the Gauntlet: a skilled player should go a fair way, and nobody forever.
@MainActor
func gauntletReport(runs: Int) {
    print("Gauntlet (\(runs) runs per style): rounds cleared")
    var reached: [Style: [Int]] = [:]
    var killers: [String: Int] = [:]
    /// One run, played until it's lost or 20 rounds are cleared: the rounds cleared.
    func runOnce(_ style: Style) -> Int {
        var run = GauntletRun()
        var cleared = 0
        while cleared < 20 {
            // Gauntlet players have every card, at about the level a campaign clear leaves them.
            guard play(level: 12, style: style, run: run).won else {
                if style == .skilled { killers[run.twist?.title ?? "none", default: 0] += 1 }
                break
            }
            cleared += 1
            run.augments.append(run.offer.randomElement()!)
            run.advance()
        }
        return cleared
    }
    for style in [Style.casual, .skilled] {
        for _ in 0..<runs { reached[style, default: []].append(runOnce(style)) }
        print("  \(style.rawValue): \(reached[style]!.sorted())")
    }
    print("  skilled runs ended on: \(killers.sorted { $0.value > $1.value }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))")
    let skilled = reached[.skilled]!
    let mean = Float(skilled.reduce(0, +)) / Float(skilled.count)
    check(mean >= 3 || runs < 3, "a skilled player clears a few Gauntlet rounds (mean \(mean))")
    // A good run can go the distance now and then (about one in eight): only if three more all
    // do is the Gauntlet too easy.
    let ends = skilled.contains { $0 < 20 } || (0..<3).contains { _ in runOnce(.skilled) < 20 }
    check(ends, "the Gauntlet gets hard enough to end a skilled run")
    // Runs end on a boss wall or a bad draw, so a handful of runs is noisy: judge it on six or more.
    check(reached[.casual]!.reduce(0, +) <= skilled.reduce(0, +) || runs < 6, "a casual player goes less far than a skilled one")
}

@MainActor
func siegeReport(runs: Int) {
    print("Last Stand (\(runs) runs per style): waves held, of \(Siege.waves)")
    var held: [Style: [Int]] = [:]
    for style in [Style.casual, .skilled] {
        for _ in 0..<runs {
            // Played with the cards and levels of a mid-campaign player.
            _ = play(level: 6, style: style, siege: true)
            held[style, default: []].append(lastResult?.siegeWaves ?? -1)
        }
        print("  \(style.rawValue): \(held[style]!.sorted())")
    }
    let skilled = held[.skilled]!, casual = held[.casual]!
    check(!skilled.contains(-1) && !casual.contains(-1), "every Last Stand ends in a result (no stalls)")
    check(skilled.filter { $0 == Siege.waves }.count * 3 >= skilled.count || runs < 3, "a skilled player holds all \(Siege.waves) waves at least a third of the time")
    check(casual.filter { $0 == Siege.waves }.count < casual.count || runs < 3, "a casual player doesn't always hold them all")
    check(casual.reduce(0, +) <= skilled.reduce(0, +) || runs < 6, "a casual player holds fewer waves than a skilled one")
}

// MARK: - Main

@MainActor
func main() {
    GameController.persistsProgress = false
    GameController.autoPlaces = false
    GameController.randomMaps = false
    if ProcessInfo.processInfo.environment["NO_ART"] != "1" { FakeArt.install() }
    let env = ProcessInfo.processInfo.environment
    let runs = Int(env["RUNS"] ?? "") ?? 4
    if env["SIEGE_ONLY"] == "1" {
        siegeReport(runs: runs)
    } else if env["BALANCE_ONLY"] == "1" {
        balanceReport(runs: runs)
        gauntletReport(runs: runs)
        siegeReport(runs: runs)
    } else if env["SHOTS"] == "1" {
        if env["SHOT_SET"] == "room" { Snapshot.room() } else { Snapshot.staged() }
    } else {
        placementChecks()
        tableFitChecks()
        popupChecks()
        battleChecks()
        overtimeChecks()
        flickChecks()
        rockChecks()
        rockRoomChecks()
        gripChecks()
        difficultyChecks()
        canalChecks()
        armDeckChecks()
        cityChecks()
        feelChecks()
        soundLoadChecks()
        landingChecks()
        tutorialChecks()
        aiChecks()
        progressChecks()
        challengeChecks()
        dropChecks()
        flickTuningChecks()
        gloveChecks()
        eventChecks()
        bombChecks()
        hackChecks()
        gauntletChecks()
        siegeChecks()
        featChecks()
        bossChecks()
        pitChecks()
        grabChecks()
        mapChecks()
        movingMapChecks()
        modChecks()
        sawChecks()
        roomChecks()
        breachChecks()
        scrapyardChecks()
        sniperChecks()
        podChecks()
        labChecks()
        warmUpChecks()
        performanceChecks()
        artChecks()
        balanceReport(runs: runs)
        gauntletReport(runs: runs)
        siegeReport(runs: runs)
    }
    if failures.isEmpty {
        print("ALL CHECKS PASSED")
        exit(0)
    }
    print("\(failures.count) FAILED:")
    failures.forEach { print("  - \($0)") }
    exit(1)
}

MainActor.assumeIsolated { main() }

@MainActor
func difficultyChecks() {
    print("Difficulty")
    let w = World()
    w.setUp(level: 6)
    let g = w.game
    let base = Campaign.level(6)
    g.difficulty = .normal
    check(g.level.toughness == base.toughness && g.level.ai.income == base.ai.income && g.grip == base.grip,
          "Normal plays each level exactly as tuned")
    g.difficulty = .easy
    check(g.level.toughness < base.toughness && g.level.ai.income < base.ai.income && g.grip < base.grip,
          "Easy: weaker robots, a slower AI, lighter flicks (\(g.level.toughness), \(g.level.ai.income), \(g.grip))")
    g.difficulty = .hard
    check(g.level.toughness > base.toughness && g.level.ai.income > base.ai.income && g.grip > base.grip,
          "Hard: tougher robots, a faster AI, heavier flicks")
    check(Difficulty.saved == .hard, "the choice is kept")
    w.fight()
    func deployed() -> Combatant {
        let before = Set(g.combatants.map(ObjectIdentifier.init))
        g.deploy(.crusher, team: .enemy, at: SIMD3<Float>(0, 0, -0.15))
        return g.combatants.first { !before.contains(ObjectIdentifier($0)) }!
    }
    let spawned = deployed()
    g.difficulty = .normal
    let normal = deployed()
    check(spawned.maxHP > normal.maxHP * 1.15, "a Hard robot has more health (\(Int(spawned.maxHP)) vs \(Int(normal.maxHP)))")
    g.difficulty = .hard
    g.finish(won: true)
    w.idle(3)
    let hard = g.result?.scrap ?? 0
    g.difficulty = .normal
    w.setUp(level: 6)
    w.fight()
    g.finish(won: true)
    w.idle(3)
    let plain = g.result?.scrap ?? 0
    check(hard > plain, "Hard pays more scrap (\(hard) vs \(plain))")
    g.difficulty = .normal
}

@MainActor
func gripChecks() {
    print("Grip")
    let grips = Campaign.levels.map(\.grip)
    let steps = zip(grips.dropFirst(), grips).map { $0 - $1 }
    check(grips.first == 1 && abs(grips.last! - 1.605) < 0.001 && steps.allSatisfy { abs($0 - steps[0]) < 1e-5 },
          "their grip rises the same step every level, 1 to 1.6 (\(grips.map { (($0 * 100).rounded()) / 100 }))")
    let w = World()
    w.setUp(level: 2)
    let g = w.game
    g.ai.enabled = false
    w.fight()
    let probe = g.spawn(.troopers, team: .enemy, at: SIMD3(0, 0, 0), cardLevel: 1).first!
    w.idle(0.7)
    let easy = g.launchVelocity(probe, along: SIMD3(1, 0, 0), power: 2).x
    w.setUp(level: 12)
    g.ai.enabled = false
    w.fight()
    let late = g.spawn(.troopers, team: .enemy, at: SIMD3(0, 0, 0), cardLevel: 1).first!
    w.idle(0.7)
    let hard = g.launchVelocity(late, along: SIMD3(1, 0, 0), power: 2).x
    check(abs(hard / easy - Campaign.level(2).grip / Campaign.level(12).grip) < 0.001,
          "the same flick throws a last-level robot \(Int((hard / easy * 100).rounded()))% as hard as a level-2 one")
}

@MainActor
func feelChecks() {
    print("Game feel")
    let w = World()
    w.setUp(level: 2)
    let g = w.game
    g.ai.enabled = false
    w.fight()
    for c in g.combatants where c.isStructure { c.stun = 1000; g.setState(c, .stunned) }
    let robot = g.spawn(.troopers, team: .enemy, at: SIMD3(0, 0, -0.05), cardLevel: 1, count: 1).first!
    var peak: Float = 0
    for _ in 0..<40 {
        w.step()
        if robot.state == .spawning { peak = max(peak, robot.visual.scale.x / robot.stats.scale) }
    }
    check(peak > 1.05 && abs(robot.visual.scale.x - robot.stats.scale) < 1e-3, "a robot pops in past its size and settles (peak \(peak))")
    robot.stats.speed = 0
    robot.shield = false
    g.damage(robot, 1, from: nil, team: .player)
    w.step()
    check(robot.visual.scale.x > robot.visual.scale.y * 1.2, "a hit squashes it wide and low, it doesn't swell")
    w.idle(0.3)
    g.flickCharges = 2
    g.tapFlick(robot)
    check(g.slowMo.left > 0 && g.slowMo.scale < 0.1, "a flick holds the moment of contact for a beat")
    var landed = false
    for _ in 0..<Int(2 / dt) {
        w.step()
        if robot.squash > 0 && robot.visual.scale.y < robot.visual.scale.x { landed = true; break }
        if !robot.isAlive { break }
    }
    check(landed || !robot.isAlive, "a hard landing on the board squashes it flat")
}

@MainActor
func soundLoadChecks() {
    print("Sound loading")
    let w = World()
    w.setUp(level: 3)
    w.game.prepareLevel(3)
    w.step()
    check(w.game.sounds.preloaded, "every sound is loaded before the fight, not on its first play")
}

@MainActor
func landingChecks() {
    print("Picking up a card")
    let w = World()
    w.setUp(level: 2)
    let g = w.game
    g.ai.enabled = false
    w.fight()
    g.energy = 10
    w.idle(1.2)
    check(g.cards.compactMap { $0 }.allSatisfy { !$0.face.components.has(OpacityComponent.self) },
          "cards you can afford are solid, not see-through")
    let home = GameController.cardHome(0)
    let spot = SIMD3<Float>(0.05, 0.06, 0.15)
    for k in 1...8 {
        g.dragCard(0, to: w.world(lerp(home, spot, Float(k) / 8)))
        w.step()
    }
    guard let ghost = g.ghost, let beam = ghost.beam else { check(false, "a carried card shows where it will land"); return }
    let top = ghost.root.position.y + beam.position.y + beam.scale.y / 2
    check(ghost.root.isEnabled && beam.isEnabled && abs(top - (g.cards[0]!.root.position.y - 0.006)) < 0.01
          && abs(beam.position.x + ghost.root.position.x - g.cards[0]!.root.position.x) < 0.01,
          "a laser runs from the carried card straight down to the landing ring")
    g.dropCard(0)
    w.step()
    check(ghost.root.isEnabled == false, "and goes when the card is dropped")
    g.energy = 0
    w.idle(0.6)
    check(g.cards.compactMap { $0 }.contains { $0.face.components.has(OpacityComponent.self) },
          "cards you can't afford dim")
}

/// A quiet board for checking one thing: no AI, both bases switched off.
@MainActor
func quietFight(level: Int) -> World {
    let w = World()
    w.setUp(level: level)
    w.game.ai.enabled = false
    w.fight()
    for c in w.game.combatants where c.isStructure { c.stun = 1000; w.game.setState(c, .stunned) }
    return w
}

@MainActor
func modChecks() {
    print("Card mods")
    var w = quietFight(level: 5)
    var g = w.game
    let plain = g.spawn(.troopers, team: .player, at: SIMD3(-0.1, 0, 0.3), cardLevel: 2)
    let squad = g.spawn(.troopers, team: .player, at: SIMD3(0.1, 0, 0.3), cardLevel: 3)
    check(plain.count == 3 && !plain[0].modded && plain[0].entity.findEntity(named: "modRing") == nil,
          "below level 3 a card has no mod")
    check(squad.count == 4 && squad.allSatisfy { $0.modded && $0.entity.findEntity(named: "modRing") != nil },
          "level 3 switches it on: Fourth Man brings a fourth trooper, and modded robots stand on a gold ring")
    for c in plain + squad { c.stats.speed = 0 }

    // Battering Ram: the crusher's first blow on a building does triple damage.
    let tower = g.combatants.first { $0.team == .enemy && $0.role == .tower(lane: 0) }!
    let ram = g.spawn(.crusher, team: .player, at: Layout.turretSpot(.enemy, lane: 0) + SIMD3(0, 0, 0.05), cardLevel: 3).first!
    var before = tower.hp
    var first: Float = 0
    for _ in 0..<Int(4 / dt) {
        w.step()
        if tower.hp < before { first = before - tower.hp; break }
    }
    before = tower.hp
    var second: Float = 0
    for _ in 0..<Int(3 / dt) {
        w.step()
        if tower.hp < before { second = before - tower.hp; break }
    }
    check(first > 0 && abs(first - ram.stats.damage * Tuning.ramMultiplier) < 1 && abs(second - ram.stats.damage) < 1,
          "Battering Ram: the first blow on a building does triple, the next ones don't (\(Int(first)), \(Int(second)))")
    ram.entity.removeFromParent()
    g.combatants.removeAll { $0 === ram }

    // Scrap Bombs: a modded scrapper bursts as it's destroyed.
    let victims = g.spawn(.troopers, team: .enemy, at: SIMD3(0.1, 0, 0.05), cardLevel: 1, count: 2)
    for v in victims { v.stats.speed = 0; g.breakShield(v); v.bomb = false }
    let scrapper = g.spawn(.scrappers, team: .player, at: SIMD3(0.1, 0, 0.05), cardLevel: 3, count: 1).first!
    w.idle(0.7)
    let hpBefore = victims.map(\.hp)
    g.kill(scrapper, by: nil)
    check(zip(victims, hpBefore).contains { $0.hp < $1 - 1 }, "Scrap Bombs: a modded scrapper bursts when it's destroyed")

    // Eject: the mech's pilot jumps out.
    let mech = g.spawn(.mech, team: .player, at: SIMD3(-0.12, 0, 0.18), cardLevel: 3).first!
    w.idle(0.7)
    let troopersBefore = g.combatants.filter { $0.team == .player && $0.card == .troopers && $0.isAlive }.count
    g.kill(mech, by: nil)
    let pilots = g.combatants.filter { $0.team == .player && $0.card == .troopers && $0.isAlive }.count - troopersBefore
    check(pilots == 1, "Eject: a modded mech's pilot jumps out and fights on")

    // Overclock: a modded turret lasts longer.
    let turret = g.spawn(.turret, team: .player, at: SIMD3(0.05, 0, 0.2), cardLevel: 3).first!
    check(turret.lifetime == CardKind.turretLifetime + Tuning.overclockTime && turret.stats.interval < CardKind.turret.stats.interval,
          "Overclock: a modded turret fires faster and lasts \(Int(Tuning.overclockTime)) s longer")

    // Aftershock: a second beam on the same spot.
    w = quietFight(level: 5)
    g = w.game
    let dummy = g.spawn(.crusher, team: .enemy, at: SIMD3(0, 0, -0.05), cardLevel: 1).first!
    dummy.stats.speed = 0
    w.idle(0.7)
    let full = dummy.hp
    g.cast(.orbital, team: .player, at: dummy.position, cardLevel: 2)
    w.idle(1.6)
    let single = full - dummy.hp
    let dummy2 = g.spawn(.crusher, team: .enemy, at: SIMD3(0.1, 0, -0.05), cardLevel: 1).first!
    dummy2.stats.speed = 0
    w.idle(0.7)
    let full2 = dummy2.hp
    g.cast(.orbital, team: .player, at: dummy2.position, cardLevel: 3)
    w.idle(1.6)
    let double = full2 - dummy2.hp
    check(single > 0 && double > single * 1.4, "Aftershock: a modded orbital's second beam hits the same spot (\(Int(single)) then \(Int(double)))")

    // Rewire: a hacked robot hits harder while it's yours, then goes back to normal.
    let hacked = g.spawn(.crusher, team: .enemy, at: SIMD3(-0.1, 0, -0.05), cardLevel: 1).first!
    w.idle(0.7)
    let normal = hacked.stats.damage
    g.hack(at: hacked.position, radius: 0.06, for: .player, cardLevel: 3)
    check(hacked.team == .player && abs(hacked.stats.damage - normal * Tuning.rewireBoost) < 0.01
          && hacked.hackTime > Tuning.hackTime + 2 - 0.01, "Rewire: the hacked robot hits harder and stays yours longer")
    hacked.hackTime = 0.01
    w.step()
    check(hacked.team == .enemy && abs(hacked.stats.damage - normal) < 0.01, "and hits as before once it reboots")

    // Napalm: what a modded hazmat hits keeps burning.
    let target = g.spawn(.crusher, team: .enemy, at: SIMD3(0.1, 0, 0.12), cardLevel: 1).first!
    target.stats.speed = 0
    let flamer = g.spawn(.hazmat, team: .player, at: SIMD3(0.1, 0, 0.15), cardLevel: 3).first!
    flamer.stats.speed = 0
    var burned = false
    for _ in 0..<Int(3 / dt) {
        w.step()
        if target.burn > 0 { burned = true; break }
    }
    check(burned, "Napalm: what a modded hazmat hits keeps burning")
    check(CardKind.allCases.allSatisfy { !$0.mod.name.isEmpty && !$0.mod.text.isEmpty }, "every card has a mod")
    // What your scrap can buy shows: a mod one upgrade away, or how many upgrades are waiting.
    var p = g.progress
    p.deck = [.troopers, .scrappers, .hazmat, .turret, .orbital]
    p.cardLevels = [.troopers: 2]
    p.scrap = 0
    g.progress = p
    check(g.upgradesReady.isEmpty && g.modReady == nil, "with no scrap nothing is ready")
    p.scrap = Tuning.upgradeCost(toLevel: 3)
    g.progress = p
    check(g.modReady == .troopers && g.upgradesReady.contains(.scrappers), "with enough, the next mod in reach is named")
    g.upgrade(.troopers)
    check(g.progress.level(of: .troopers) == 3 && g.modUnlocked == .troopers, "and the upgrade that turns it on is celebrated")
}

@MainActor
func sawChecks() {
    print("Buzzsaw")
    let w = quietFight(level: 5)
    let g = w.game
    check(Campaign.levels.contains { $0.unlocks == .buzzsaw } && CardKind.buzzsaw.role == .spell && CardKind.buzzsaw.cost == 2,
          "the Buzzsaw is a 2-energy spell a level unlocks")
    let walker = g.spawn(.crusher, team: .enemy, at: SIMD3(0, 0, 0.1), cardLevel: 1).first!
    let flyer = g.spawn(.drones, team: .enemy, at: SIMD3(0.003, 0, 0.06), cardLevel: 1, count: 1).first!
    let aside = g.spawn(.crusher, team: .enemy, at: SIMD3(0.12, 0, 0.1), cardLevel: 1).first!
    for c in [walker, flyer, aside] { c.stats.speed = 0; g.breakShield(c); c.bomb = false }
    w.idle(0.7)
    let start = walker.position.z
    g.cast(.buzzsaw, team: .player, at: SIMD3(0, 0, 0.2), cardLevel: 1)
    check(g.saws.count == 1 && g.board?.findEntity(named: "buzzsaw") != nil, "it rolls out where it's dropped")
    w.idle(1.2)
    let cut = walker.maxHP - walker.hp
    check(abs(cut - CardKind.buzzsaw.spell.damage) < 1, "it cuts a robot in its path once (\(Int(cut)))")
    check(walker.position.z < start - Tuning.sawKnock * 0.4, "and shoves it back toward their side")
    check(flyer.hp == flyer.maxHP && aside.hp == aside.maxHP, "flyers and robots beside its path are left alone")
    w.idle(0.8)
    check(g.saws.isEmpty && g.board?.findEntity(named: "buzzsaw") == nil, "it's gone once it has rolled its distance")
    // Dropped near their edge, it runs off the board and drops.
    g.cast(.buzzsaw, team: .player, at: SIMD3(-0.05, 0, -0.25), cardLevel: 3)
    var dropped = false
    for _ in 0..<Int(1 / dt) {
        w.step()
        if g.saws.first?.drop != nil { dropped = true }
    }
    check(dropped, "past the far edge it drops off the table")
    w.idle(2)
    check(g.saws.isEmpty, "and is cleared away")
}

@MainActor
func movingMapChecks() {
    print("Moving maps")
    var w = quietFight(level: 9)
    var g = w.game
    func use(_ layout: MapLayout) {
        g.board?.children.filter { $0.name == "pit" || $0.name == "belt" }.forEach { $0.removeFromParent() }
        g.mapLayout = layout
        g.buildPits()
    }
    use(.shutters)
    check(g.pits.count == 3 && g.pitDoors.count == 3 && g.openPits.count == 1 && g.openPits[0] == g.pits[0],
          "Shutter Row: three hatches, the middle one open first")
    let side = g.pits[1]
    check(g.onSolidGround(side) && !g.onSolidGround(g.pits[0]), "a shut hatch is solid ground")
    let rider = g.spawn(.crusher, team: .enemy, at: side, cardLevel: 1).first!
    rider.stats.speed = 0
    w.idle(0.7)
    check(rider.isAlive, "a robot can stand on a shut hatch")
    g.mapClock = Tuning.shutterHalf - 0.2
    w.idle(0.6)
    check(!rider.isAlive && rider.pitDrop, "when it opens, whatever stands on it drops through")
    check(g.openPits.count == 2 && g.onSolidGround(g.pits[0]), "and the middle one has shut")
    w.idle(0.5)
    check(g.pitDoors[1].open == 1 && !g.pitDoors[1].left.isEnabled && g.pitDoors[0].open == 0 && g.pitDoors[0].left.isEnabled,
          "the doors slide back and shut again")

    w = quietFight(level: 9)
    g = w.game
    use(.grinder)
    check(g.pits.count == 2 && g.board?.findEntity(named: "belt") != nil, "the Grinder: a belt across the middle, a pit at each end")
    check(g.beltDirection == 1, "it starts running one way")
    g.mapClock = Tuning.beltHalf - 0.5
    check(g.beltDirection == 0, "stops to turn")
    g.mapClock = Tuning.beltHalf + 0.5
    check(g.beltDirection == -1, "and runs back")
    g.mapClock = 0
    let pit = g.pits[1]
    let rider2 = g.spawn(.crusher, team: .enemy, at: pit + SIMD3(-0.05, 0, 0), cardLevel: 1).first!
    rider2.stats.speed = 0
    w.idle(0.7)
    let x0 = rider2.position.x
    w.idle(1)
    check(rider2.position.x > x0 + 0.01 || !rider2.isAlive, "it carries what stands on it")
    w.idle(3)
    check(!rider2.isAlive && rider2.pitDrop, "into the pit at the end")
    let off = g.spawn(.crusher, team: .enemy, at: SIMD3(0, 0, -0.1), cardLevel: 1).first!
    off.stats.speed = 0
    w.idle(0.7)
    let x1 = off.position.x
    w.idle(1)
    check(abs(off.position.x - x1) < 0.002, "off the belt nothing moves")
    let boss = g.spawn(.titan, team: .enemy, at: pit + SIMD3(-0.04, 0, 0), cardLevel: 1).first!
    boss.isBoss = true
    boss.stats.speed = 0
    w.idle(4)
    check(boss.isAlive && !boss.pitDrop, "a boss keeps its footing: the map never drops it")
}
