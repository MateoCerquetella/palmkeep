// Headless play-through of Palmkeep. Runs the real GameController at 90 Hz against stand-ins
// for RealityKit and ARKit, with bots that drag cards and flick robots using simulated hands.
// Every scenario asserts on the outcome; the process exits non-zero on any failure.
import Foundation
import QuartzCore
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
    /// The one you can fight in, if there is one.
    var city: City?

    init() {
        game = GameController(tracking: tracking)
        neverSized()
    }

    /// Somebody who never touched the board's size (it's kept between games, and so between checks).
    func neverSized() {
        game.boardSized = false
        game.boardWidth = 0
    }

    var board: Entity { game.board! }
    /// Between the board and the room your hands are in.
    func world(_ local: SIMD3<Float>) -> SIMD3<Float> { board.convert(position: local, to: game.root) }
    func local(_ world: SIMD3<Float>) -> SIMD3<Float> { board.convert(position: world, from: game.root) }

    func step(left: HandPose? = nil, right: HandPose? = nil) {
        time += Double(dt)
        headlessMediaTime = time
        tracking.injectHands(left: left ?? resting?(time).left, right: right ?? resting?(time).right)
        game.update(dt: dt)
        if let city { game.tickCity(city, dt: dt) }
        frames += 1
        checkInvariants()
        World.watch?.look(at: game)
        seen?(game)
    }

    /// Looks at every frame of this one.
    var seen: (@MainActor (GameController) -> Void)?

    /// Where your hands are, at that time, while nothing else says so.
    var resting: (@MainActor (Double) -> (left: HandPose?, right: HandPose?))?

    /// Looks at every frame of every world while it's set.
    static var watch: FlickerWatch?

    func idle(_ seconds: Float, right: HandPose? = nil) {
        for _ in 0..<max(1, Int(seconds / dt)) { step(right: right) }
    }

    func checkInvariants() {
        for c in game.combatants {
            let p = c.position
            if p.x.isNaN || p.y.isNaN || p.z.isNaN { failures.append("NaN position at frame \(frames)") }
            if c.isAlive && c.hp <= 0 { failures.append("up again with no life left: \(c.card?.rawValue ?? "a building") \(c.team) \(c.state) (frame \(frames))") }
            // (The Foreman's claw reaches out past the edge.)
            if c.isAlive && c.role == .unit && ![.airborne, .falling, .gripped].contains(c.state) && !c.inRoom && !Layout.inBounds(p, margin: 0.01) {
                failures.append("unit outside the board: \(c.card?.rawValue ?? "-") \(c.team) \(c.state) at \(p) (frame \(frames))")
            }
            if c.isAlive && c.role == .unit && !c.isFlying && ![.airborne, .falling, .climbing, .latched, .gripped].contains(c.state) && !c.inRoom
                && c.inbound == nil && game.inPit(p) {
                failures.append("unit standing over a hole: \(c.card?.rawValue ?? "-") \(c.team) \(c.state) at \(p) in \(game.mapLayout) (frame \(frames))")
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
        neverSized()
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
    check(g.popups.first { $0.id == a }?.leaving == false, "labels stay until their time is nearly up")
    w.idle(0.7)
    check(g.popups.first { $0.id == a }?.leaving == true, "then they fade")
    w.idle(0.3)
    check(!g.popups.contains { $0.id == a }, "labels expire")
    let b1 = g.popup("ONE", at: .zero, style: .banner)
    let b2 = g.popup("TWO", at: .zero, style: .banner)
    check(!g.popups.contains { $0.id == b1 } && g.popups.contains { $0.id == b2 }, "a new banner replaces the old one")
    g.headline("NEWS", tone: .white, life: 2)
    g.headline("LATER NEWS", tone: .white, life: 2)
    check(g.popups.filter { $0.style == .headline }.map(\.text) == ["LATER NEWS"] && g.popups.contains { $0.id == b2 },
          "so does a headline, over the scoreboard, and neither takes the other's place")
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
    let news = g.popups.first { $0.style == .headline }
    // (Under the board: the warm-up's, which nobody sees.)
    let over = g.popups.filter { ($0.style == .banner || $0.style == .callout) && (g.popupAnchors[$0.id]?.entity.position.y ?? 0) > 0 }
    check(over.map(\.text) == ["3"] && news?.text == g.mapLayout.name && news?.detail == g.mapLayout.note,
          "nothing but the number over the board: the arena's name and its rule are over the scoreboard")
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
        check(g.starsShown == 1 && g.starFlights.isEmpty, "which has reached the scoreboard")
        check(g.baseLeft == BaseLeft(g.structureHealth) && g.baseLeft.them <= 0.675 && g.baseLeft.them > 0.3,
              "and their base's bar is down by that third (\(g.baseLeft.them))")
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
    w.idle(CardKind.turret.lifetime + 1)
    check(!built.isAlive, "a deployed turret powers down after \(Int(CardKind.turret.lifetime)) s")

    // Crushers ignore troops and go for buildings.
    let crusher = g.spawn(.crusher, team: .player, at: SIMD3(0.15, 0, 0.1), cardLevel: 1).first!
    _ = g.spawn(.scrappers, team: .enemy, at: SIMD3(0.15, 0, 0.02), cardLevel: 1)
    w.idle(3)
    check(crusher.target == nil || crusher.target!.isStructure, "a Crusher only targets buildings")

    // Win: the core falls.
    if let core = w.base(.enemy, .core) {
        g.damage(core, core.hp + 1, from: nil, team: .player)
        check(g.playerStars == 3, "their core is all three stars")
        check(g.starsShown == 1 && g.starFlights.map(\.place) == [1, 2], "the two you didn't have are on their way")
        check(g.popups.contains { $0.style == .headline && $0.text == "CORE DESTROYED" }, "and what happened is over the scoreboard")
        let units = g.combatants.filter { $0.role == .unit }
        check(units.allSatisfy { $0.shieldBubble == nil } && g.pods.isEmpty && g.pendingSpells.isEmpty, "nothing's left that could still go off")
        w.idle(1.9)
        check(g.phase == .battle && g.starsShown == 3 && g.starFlights.isEmpty && !(g.board?.children.contains { $0.name == "flyingStar" } ?? true),
              "both are there before the results are up (\(g.starsShown))")
        check(g.healthBars.allSatisfy { !$0.holder.isEnabled } && units.allSatisfy { $0.healthBar?.holder.isEnabled != true }, "with no health bars in the picture")
        check(isLit(.player, in: g) && !isLit(.enemy, in: g) && g.baseLeft.them == 0, "their half of the floor has gone dark with it, and yours hasn't")
        w.idle(1.1)
        check(g.phase == .results && g.result?.won == true, "and the battle is won")
        check(g.result?.stars == 3 && (g.result?.scrap ?? 0) > 0, "results: 3 stars and scrap")
        check(g.progress.stars[2] == 3, "stars are kept")
        check(g.trophy?.earned == 3 && g.board?.findEntity(named: "trophy") != nil, "the results show three 3D stars")
        w.idle(GameController.trophyFirst + 3 * GameController.trophyGap + 0.5)
        let gems = (0..<3).compactMap { g.trophy?.root.findEntity(named: "trophySlot\($0)")?.findEntity(named: "trophyGem") }
        check(gems.count == 3 && gems.allSatisfy { abs($0.scale.x - 1) < 0.2 } && g.starsLanded == 3, "and each star has landed")
    }
    g.playNext()
    check(g.phase == .ready && g.levelID == 3, "Next goes to level 3")
    check(g.trophy == nil && g.board?.findEntity(named: "trophy") == nil, "the stars go with the results")
    check(isLit(.enemy, in: g) && g.slabOut.isEmpty, "and their lights are back on")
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
    for c in l.game.combatants where c.team == .player && c.isBaseBuilding && c.role != .core { c.hp *= 0.5 }
    l.idle(0.2)
    check(l.game.healthBars.count == 6 && l.game.healthBars.enumerated().allSatisfy { $1.holder.isEnabled == ($0 == 0 || $0 == 2) },
          "only what's hurt has a health bar")
    if let core = l.base(.player, .core) { l.game.damage(core, core.hp + 1, from: nil, team: .enemy) }
    l.idle(3)
    check(l.game.result?.won == false && l.game.phase == .results, "losing your core loses")
    check(!l.game.healthBars.contains { $0.holder.isEnabled }, "and there's no bar left over a base that's gone")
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
    /// The way its head points, on the board.
    func top(_ c: Combatant) -> SIMD3<Float> { (c.entity.orientation * c.visual.orientation).act(SIMD3(0, 1, 0)) }
    for _ in 0..<30 { w.step(right: HandPose(flickAt: near, loaded: true)) }
    check(top(robot).x > 0.2, "the robot a wound-up finger would hit leans away from it (\(top(robot)))")
    check(w.enemies.filter { $0.flinch != .zero }.count == 1, "that one alone")
    check(simd_length(robot.visual.position) < 0.001, "on its feet, not about its middle (\(robot.visual.position))")
    w.idle(0.6)
    check(top(robot).y > 0.999, "and stands up straight once the finger's gone (\(top(robot)))")
    for _ in 0..<12 { w.step(right: HandPose(flickAt: near, loaded: true)) }
    let energy0 = g.energy
    for k in 1...6 {
        let p = near + w.board.convert(direction: SIMD3(1, 0, 0), to: nil) * (0.02 * Float(k))
        w.step(right: HandPose(flickAt: p, loaded: false))
    }
    check(robot.state == .airborne || robot.state == .falling, "a middle-finger snap next to a robot flicks it")
    check(g.flickCharges == Tuning.flickCharges - 1, "a flick uses a charge")
    var fall = 0
    while g.stats.ringOuts == 0, fall < 200 { w.idle(0.02); fall += 1 }
    check(g.popups.contains { $0.text == "OFF THE BOARD" }, "off the board, and it says so")
    w.idle(2)
    check(!robot.isAlive, "flicked off the table: gone (\(robot.state) at \(robot.position))")
    check(g.stats.ringOuts == 1 && g.energy >= energy0 + 0.99, "a ring-out pays 1 energy")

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
    check(g.popups.first { $0.style == .hint }?.lesson == .drag, "a hint shows what to do, with a film of it")
    check(Lesson.allCases.allSatisfy { UIImage(named: $0.sheet + ".jpg") != nil }, "every film is there")
    // A light takes the first card over to your side, as often as it takes.
    let light = g.tutorialProps[0], card = g.cards[0]!.root.position
    func follow(_ seconds: Float) -> (near: Float, far: SIMD3<Float>, steps: Float) {
        var near: Float = 1, far = card, longest: Float = 0, last: SIMD3<Float>?
        for _ in 0..<Int(seconds * 90) {
            w.step()
            guard light.isEnabled else { last = nil; continue }
            near = min(near, simd_distance(light.position, card))
            if light.position.z < far.z { far = light.position }
            if let last { longest = max(longest, simd_distance(last, light.position)) }
            last = light.position
        }
        return (near, far, longest)
    }
    let trip = follow(Lesson.seconds)
    check(trip.near < 0.05 && abs(trip.far.x) < 0.01 && abs(trip.far.z - 0.08) < 0.01 && trip.steps < 0.02,
          "a light goes from the card to your side (from \(trip.near * 1000) mm off it to \(trip.far), \(trip.steps * 1000) mm a step at most)")
    var stood = false, lit = false
    for _ in 0..<Int(Lesson.seconds * 90) {
        w.step()
        stood = stood || (g.ghost?.root.isEnabled == true && light.isEnabled)
        lit = lit || g.board?.findEntity(named: "deployZone")?.isEnabled == true
    }
    check(stood && lit, "where your robots would stand, with your side lit up")
    g.dragCard(1, to: w.world(SIMD3(0.05, 0.05, 0.2)))
    w.step()
    check(!light.isEnabled && g.ghost?.kind == g.hand[1], "it's out of the way while you carry a card yourself")
    g.cancelDrag()
    w.step()
    check(!light.isEnabled || simd_distance(light.position, card) < 0.05, "and starts over when that one goes back")
    w.idle(1)
    check(g.energy >= 6, "energy can't run dry before the first card")
    check(g.secondsLeft == Int(Tuning.battleLength) && g.battleTime == 0, "and the clock waits for you")
    w.drag(0, to: SIMD3(0, 0, 0.16))
    w.step()
    check(g.tutorialStep == 1, "playing a card moves on to the flick")
    check(light.parent == nil && g.ghost?.root.isEnabled != true && g.board?.findEntity(named: "deployZone")?.isEnabled == false, "and the light and what it showed are gone")
    check(g.popups.first { $0.style == .hint }?.lesson == (g.tracking.handTrackingAvailable ? .flick : nil), "whose film needs a hand to copy it")
    check(w.enemies.count == 2, "two robots walk in to be flicked")
    w.idle(1)
    if let robot = w.enemies.first {
        g.tapFlick(robot)
        w.step()
    }
    check(g.tutorialStep == 2 && g.popups.contains { $0.text == "SLINGSHOT" && $0.lesson == .sling }, "then on to the slingshot")
    let pull = g.tutorialProps[0]
    var back: Float = 0, off = Float.infinity
    for _ in 0..<Int(2 * Lesson.seconds * 90) {
        w.step()
        guard pull.isEnabled else { continue }
        back = max(back, pull.position.z - Layout.slingRest.z)
        for robot in w.enemies { off = min(off, simd_distance(pull.position, robot.aimPoint)) }
    }
    check(back > 0.05 && off < 0.03, "the light pulls it back (\(back * 1000) mm) and goes for one of theirs (within \(off * 1000) mm)")
    check(!w.enemies.isEmpty && !g.ai.enabled, "with robots to shoot at, and the AI still waiting")
    if let robot = w.enemies.first { g.shootBot(at: robot) }
    w.step()
    check(g.tutorialStep == nil && g.ai.enabled && g.popups.contains { $0.text == "DESTROY THEIR CORE" }, "one shot and the battle is on, with what it's about on screen")
    if let core = w.base(.enemy, .core) { g.damage(core, core.hp + 1, from: nil, team: .player) }
    w.idle(3 + Tuning.prizeStay)
    check(g.progress.tutorialDone, "the tutorial is done for good")
    check(g.result?.unlocked == .drones && g.progress.unlocked.contains(.drones), "beating level 1 unlocks Drones")
    w.setUp(level: 1)
    w.fight()
    check(g.tutorialStep == nil && g.ai.enabled, "the next time it's a fight like any other")
    w.setUp(level: 5)
    g.replayLesson()
    w.fight()
    check(g.levelID == 1 && g.tutorialStep == 0, "unless you ask for the lesson again")
}

@MainActor
func leavingChecks() {
    print("Leaving right after a win")
    for (way, leave) in [("the menu", { $0.resetToPlacement() }), ("a restart", { $0.retry() })] as [(String, @MainActor (GameController) -> Void)] {
        let w = quietFight(level: 2)
        let g = w.game
        let scrap = g.progress.scrap
        if let core = w.base(.enemy, .core) { g.damage(core, core.hp + 1, from: nil, team: .player) }
        w.step()
        let early = g.phase == .battle && g.result == nil
        leave(g)
        check(early && g.progress.stars[2] == 3 && g.progress.scrap > scrap && g.pendingResult == nil, "a win counts if you leave for \(way) before the results are up")
        let once = g.progress.scrap
        w.step()
        check(g.progress.scrap == once && g.result == nil, "and only once")
    }
    let w = quietFight(level: 2)
    let g = w.game
    let mine = g.spawn(.troopers, team: .player, at: SIMD3(0.1, 0, 0.2), cardLevel: 1), theirs = g.spawn(.troopers, team: .enemy, at: SIMD3(-0.1, 0, -0.2), cardLevel: 1)
    w.idle(0.7)
    if let core = w.base(.enemy, .core) { g.damage(core, core.hp + 1, from: nil, team: .player) }
    w.idle(4)
    check(g.phase == .results && mine.contains { $0.isAlive && $0.puppet?.current == .cheer } && !theirs.contains { $0.puppet?.current == .cheer },
          "your robots cheer behind the results; theirs don't")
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
    // Each district ends with a boss of its own.
    let b = World()
    b.setUp(level: 4)
    b.fight()
    b.game.battleTime = Campaign.level(4).boss!.at - 0.1
    // It comes down in a drop pod (podChecks).
    b.idle(0.5 + Tuning.podWarning + Tuning.podFall)
    check(b.game.combatants.contains { $0.boss == .foreman }, "the Foreman comes to its mission")
    b.idle(1)
    check(b.game.bossUp?.who == .foreman && b.game.bossUp!.health > 0.9, "with its name and its health on the scoreboard")
    check([4, 8, 12].map { Campaign.level($0).boss?.who } == [.foreman, .architect, .overlord] && Campaign.levels.filter(\.isBoss).count == 3,
          "each district ends with a boss of its own")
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
    p.stars = [1: 1, 2: 1, 3: 1, 4: 1]
    check(p.nextLevel == 4 && p.isOpen(Campaign.level(p.nextLevel)) && p.starsShort(of: 1) == Campaign.districtGate[1] - 4,
          "with too few stars for the next district the menu offers the last open mission, not a shut one (\(p.nextLevel), \(p.starsShort(of: 1)) short)")
    p.stars = Dictionary(uniqueKeysWithValues: Campaign.levels.map { ($0.id, 3) })
    check(p.nextLevel == Campaign.levels.count && p.starsShort(of: 2) == 0, "and with everything won, the last")
    check(p.campaignWon, "then the campaign is won")
    p.stars[Campaign.levels.count] = nil
    check(!p.campaignWon, "and not before the last mission is")
    // The closing film: when you leave the last fight, won, once.
    func over(_ level: Int, won: Bool = true, left early: Bool = false) -> Bool {
        w.setUp(level: level)
        w.fight()
        if let core = w.base(won ? .enemy : .player, .core) { g.kill(core, by: nil) }
        w.idle(early ? 0.5 : 4)
        return g.endsTheGame
    }
    check(!over(Campaign.levels.count - 1), "the mission before the last brings no closing film")
    check(!over(Campaign.levels.count, won: false), "nor does losing the last")
    check(over(Campaign.levels.count, left: true), "winning it does, even if you leave before the results are up")
    check(over(Campaign.levels.count) && g.phase == .results, "or from the results")
    g.sawEnding()
    check(!g.endsTheGame, "once")
    g.resetToPlacement()
    check(g.progress.campaignWon && !g.endsTheGame, "and your win is saved either way")
    w.setUp()
    var saved = Progress()
    saved.endingSeen = true
    let kept = (try? JSONEncoder().encode(saved)).flatMap { try? JSONDecoder().decode(Progress.self, from: $0) }
    check(kept?.endingSeen == true && (try? JSONDecoder().decode(Progress.self, from: Data("{}".utf8)))?.endingSeen == false, "that you've seen it is saved, and an older save still opens")
    p.stars = [1: 3, 2: 3, 3: 1]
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
    g.toggleDeck(.titan)
    let before = g.progress.activeDeck
    g.swapDeck(before[2], for: .mech)
    check(g.progress.activeDeck[2] == .mech && g.progress.activeDeck.count == 8 && !g.progress.activeDeck.contains(before[2]), "a full deck swaps a card in, in the old one's place")
    g.swapDeck(.mech, for: before[0])
    check(g.progress.activeDeck[2] == .mech && Set(g.progress.activeDeck).count == 8, "never the same card twice")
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
    check(g.challengeLine == "OFF THE BOARD 0/4" && g.challengeState == nil, "the scoreboard tracks the goal")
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
    g.battleTime = max(g.battleTime, (Campaign.level(12).boss?.at ?? 0) + 0.1)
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
    var byName: [String: Int] = [:], clearByName: [String: Int] = [:]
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
            var top: Entity = e
            while let up = top.parent, up !== g.root, up.parent != nil, up !== g.board { top = up }
            byName[top.name.isEmpty ? "?" : top.name, default: 0] += 1
            if clear {
                seeThrough += 1
                // (A nameless piece by what it's part of.)
                var part: Entity? = e
                while let at = part, at.name.isEmpty, at !== top { part = at.parent }
                clearByName[(top.name.isEmpty ? "?" : top.name) + "/" + (part.map { $0 === top ? "?" : $0.name } ?? "?") + (fades ? " fading" : ""), default: 0] += 1
            }
        }
        for c in e.children { walk(c, faded: fades) }
    }
    walk(g.root, faded: false)
    print("    draws: \(models) models, \(seeThrough) see-through; biggest: " +
          byName.sorted { $0.value > $1.value }.prefix(8).map { "\($0.key) \($0.value)" }.joined(separator: ", "))
    print("    see-through: " +
          clearByName.sorted { $0.value > $1.value }.prefix(12).map { "\($0.key) \($0.value)" }.joined(separator: ", "))
    check(models < 450, "the busiest moment draws under 450 models (\(models)), short of the ~500 a full space can take")
    // (A robot's shadow lies flat on the floor beside the next one's: it's the rest that stack up.)
    let shadows = clearByName["unit/shadow", default: 0]
    check(seeThrough - shadows < 110, "and under 110 see-through ones, which stack up on the GPU (\(seeThrough - shadows)), besides \(shadows) shadows on the floor")
    let fx = g.effects.root.children.filter { $0 !== g.effects.flare }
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
    check(g.flickCharges == 1 && g.popups.contains { $0.text == "DOUBLE" }, "a DOUBLE pays energy, not a flick")
    ringOut(at: 0.14)
    check(g.combo == 3 && g.stats.bestCombo == 3 && g.popups.contains { $0.text == "TRIPLE" }, "three in a row is a TRIPLE")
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
    let cards = g.progress.activeDeck.map { ($0, Team.player) } + g.level.enemyDeck.map { ($0, Team.enemy) }
    for (name, team) in cards.filter({ $0.0.role == .unit }).map({ ($0.0.artName(for: $0.1), $0.1) }) + [(g.level.boss!.who.artName, Team.enemy)] {
        guard Art.has(name) else { continue }
        if !Art.isTinted(name, team: team) || (ArtClips.table[name] != nil && !Puppet.isBuilt(name)) { cold.append("\(name)/\(team)") }
    }
    check(cold.isEmpty, "the brief builds every model the battle can spawn (cold: \(cold))")
    check(g.warmRack?.parent === g.board && (g.warmRack?.children.count ?? 0) >= 6, "and puts them in the scene, out of sight")
    let key = GameController.stockKey(.troopers, .player)
    w.idle(2)
    check(!g.stockPlan.isEmpty && g.stockPlan.allSatisfy { g.unitStock[$0.key]?.count == $0.value.count } && g.stockPlan[key]?.count == 4,
          "and then builds a squad of each for the first deploys (\(g.stockPlan.values.map(\.count).reduce(0, +)) robots)")
    w.fight()
    check(g.warmRack == nil && g.board?.findEntity(named: "warmRack") == nil, "the fight clears them away")
    let squad = g.spawn(.troopers, team: .player, at: SIMD3(0, 0, 0.2), cardLevel: 1)
    check(squad.count == 3 && g.unitStock[key]?.count == 1 && squad.allSatisfy { $0.entity.parent === g.board },
          "a deploy takes its robots from the stock and puts them on the board")
    w.idle(1)
    check(g.unitStock[key]?.count == 4, "and the stock is made up again as the fight goes on")
    if let spare = g.sparePortal?.entity, !g.room.walls.isEmpty {
        g.openBreach()
        check(g.breach?.entity === spare && g.sparePortal == nil && spare.name == "breach" && spare.parent === g.board,
              "the first breach opens with the portal built during the brief")
    } else {
        check(g.sparePortal != nil, "the brief builds the first breach portal (no room walls here to open it on)")
    }
    // The floor's pictures.
    func deckPaint() -> TextureResource? {
        let floor = g.board?.findEntity(named: Slab.half(.player))?.findEntity(named: "floor")
        return (floor?.components[ModelComponent.self]?.materials.first as? PhysicallyBasedMaterial)?.baseColor.texture?.resource
    }
    g.levelID = 5
    g.placeBoard(at: .zero)
    let first = deckPaint()
    g.boardLook = .none
    g.boardLook = .board
    let second = deckPaint()
    g.placeBoard(at: .zero)
    let third = deckPaint()
    check(first != nil && first === second && second === third, "a floor that comes back, or a new board, doesn't load its pictures again")
    g.levelID = 9
    g.placeBoard(at: .zero)
    check(deckPaint() != nil && deckPaint() !== first, "another arena brings its own")
    FakeArt.install()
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
    check(GridEvent.pool(for: Campaign.levels[3]) == [.emp, .zeroG] && GridEvent.pool(for: Campaign.levels[4]) == [.emp, .zeroG, .traffic],
          "hover traffic waits for the second district")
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
    check(g.eventLine == nil, "and clears when it ends")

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

    // (No sniper nest or breach joining in.)
    g.nextNest = .infinity
    g.nextBreach = .infinity
    // Hover traffic: a lane fills up, then a car knocks off what's in it, theirs and yours; only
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
    var red: [Float] = [], blinks = false
    for _ in 0..<Int((Tuning.trafficWarning - 0.3) / dt) {
        w.step()
        guard let lane = w.board.findEntity(named: "trafficLane"), let strip = lane.children.first(where: { _ in true }) else { continue }
        red.append(strip.scale.x / (Layout.halfWidth * 2))
        if !lane.isEnabled || !strip.isEnabled { blinks = true }
    }
    check(!red.isEmpty && runner.state == .stunned && yours.state == .stunned, "its lane lights up before the car comes")
    check(!blinks && zip(red, red.dropFirst()).allSatisfy { $0 <= $1 } && (red.first ?? 1) < 0.05 && (red.last ?? 0) > 0.8 && (red.last ?? 1) < 0.95,
          "red runs down it like a fuse, and it never blinks (\(red.first ?? -1) to \(red.last ?? -1))")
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

    g.startEvent(.traffic)
    g.prepareLevel(6)
    check(g.activeEvent == nil && g.traffic.isEmpty, "a new battle starts with no event")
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
    check(!w.board.descendants().contains { $0.name == "bomb" }, "nothing is left of a bomb that went off, or of who carried it")

    // On its back: fixed to its chest, through whatever clip that's in.
    w.setUp(level: 6)
    w.fight()
    g.ai.enabled = false
    let strapped = g.spawn(.scrappers, team: .enemy, at: SIMD3(0, 0, -0.25), cardLevel: 1, count: 1).first!
    g.addBomb(strapped)
    g.breakShield(strapped)
    strapped.stats.speed = 0
    w.idle(0.7)
    let back = strapped.bombPack!, body = strapped.visual.descendants().compactMap { $0 as? ModelEntity }.first { !$0.jointNames.isEmpty }!
    let stood = back.position
    check(simd_distance(stood, SIMD3(0, 0.029, -0.0116)) < 1e-4 && abs(back.orientation.real) > 0.999, "it sits on the carrier's back (\(stood))")
    // The chest a centimetre lower and bent forward by a quarter turn: what was above it is in front of it.
    body.jointTransforms[1].translation.z -= 0.01
    body.jointTransforms[2].rotation = simd_quatf(angle: .pi / 2, axis: SIMD3(1, 0, 0)) * simd_quatf(angle: .pi / 2, axis: SIMD3(1, 0, 0))
    w.step()
    check(simd_distance(back.position, SIMD3(0, 0.008 + 0.0116, 0.011)) < 1e-4, "and goes where its chest goes (\(back.position))")

    // It flashes once a second out there, and up to three times next to your turret, where you hear it as well.
    func flashes(over seconds: Float) -> (count: Int, beeps: Int) {
        let heard = headlessAudioLog.count
        var count = 0, lit = strapped.bombLamp!.isEnabled
        for _ in 0..<Int(seconds * 90) {
            w.step()
            if strapped.bombLamp!.isEnabled && !lit { count += 1 }
            lit = strapped.bombLamp!.isEnabled
        }
        return (count, headlessAudioLog.dropFirst(heard).filter { $0.contains("bombBeep") }.count)
    }
    for c in g.combatants where c !== strapped { c.stun = 100; g.setState(c, .stunned) }
    let far1 = flashes(over: 4)
    let post = g.combatants.first { $0.team == .player && $0.role == .tower(lane: 0) }!
    strapped.position = post.position - SIMD3(0, 0, post.stats.radius + strapped.stats.radius + 0.05)
    strapped.stun = 100
    g.setState(strapped, .stunned)
    let near1 = flashes(over: 4)
    check((3...5).contains(far1.count) && far1.beeps == 0, "far off it flashes once a second, and is silent (\(far1) in 4 s)")
    check((8...12).contains(near1.count) && near1.beeps == near1.count, "next to your turret faster, never over three a second, and beeps (\(near1) in 4 s)")

    // Shot down it's a dud: it goes down with the robot, dark.
    strapped.stun = 0
    g.setState(strapped, .moving)
    g.kill(strapped, by: nil)
    check(back.parent === strapped.visual && !strapped.bombLamp!.isEnabled && strapped.entity.parent != nil, "shot down, it's a dud: still on its back, dark")
    body.jointTransforms[1].translation.z = 0.004
    w.step()
    check(simd_distance(back.position, SIMD3(0, 0.012 + 0.0116, 0.011)) < 1e-4, "and falls with it (\(back.position))")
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
    check((1...3).map { Gauntlet.round($0 * Gauntlet.bossEvery, seed: 42, after: nil).0.boss?.who } == Boss.allCases, "the three of them in turn")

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
    check(g.popups.contains { $0.style == .headline && $0.text == "GRID STORM" } && g.popups.contains { $0.style == .banner && $0.text == "FIGHT!" },
          "FIGHT! announces the round's protocol, over the scoreboard")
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
    if plain.elite { plain.elite = false; plain.maxHP /= Tuning.eliteHealth; g.dress(plain) }
    g.addElite(elite)
    check(elite.elite && abs(elite.maxHP - plain.maxHP * Tuning.eliteHealth) < 1 && lamps(of: elite.visual) == Palette.gold && lamps(of: plain.visual) == Palette.red,
          "an elite has \(Tuning.eliteHealth)× health and gold lamps where the others' are red (\(elite.maxHP) and \(plain.maxHP), \(String(describing: lamps(of: elite.visual))) and \(String(describing: lamps(of: plain.visual))))")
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
          "a boss on wave 4 and the last, and only there")
    check((1...Siege.waves).allSatisfy { n in (Siege.boss(n) != nil) == Siege.wave(n).contains { $0.card == .titan } }, "and it's known who")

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
    check(w.board.children.filter { $0.name == "gate" }.count == 1 && g.inPit(.zero) && !g.inPit(SIMD3(0, 0, Siege.guardZ - 0.02)),
          "a gate at the far end, and the shaft between it and your robots' line")
    check(!g.ai.enabled && g.challengeLine == "WAVE 1/\(Siege.waves)", "no Rogue AI deploys; the scoreboard shows the wave")
    check(!g.isPushOpen(lane: 0) && !g.isPushOpen(lane: 2), "your deploy zone stays your half")

    w.fight()
    check(w.enemies.isEmpty && g.siegeLine.hasPrefix("First wave in"), "a short breather before the first wave")
    let gate = w.board.findEntity(named: "gate")!, whirl = gate.findEntity(named: "gateWhirl")
    let turned = whirl?.orientation
    w.idle(0.3)
    check(whirl != nil && whirl?.orientation != turned, "light turns in its mouth")
    UIAccessibility.isReduceMotionEnabled = true
    let still = whirl?.orientation
    w.idle(0.3)
    check(whirl?.orientation == still, "and stands still with Reduce Motion")
    UIAccessibility.isReduceMotionEnabled = false
    let sparks = Array(gate.findEntity(named: "portalHeat")!.children)
    var jump: Float = 0
    for _ in 0..<Int((Siege.firstWave + 0.8) / dt) {
        let was = sparks.map { (at: $0.position, size: $0.scale.x) }
        w.step()
        for (spark, was) in zip(sparks, was) where min(spark.scale.x, was.size) > 0.002 { jump = max(jump, simd_distance(spark.position, was.at)) }
    }
    let first = w.enemies
    check(!first.isEmpty && first.allSatisfy { $0.position.z < -0.2 }, "then robots come out of the gate (\(first.map(\.position.z)))")
    check(jump < 0.02, "its storm speeds up without throwing the sparks about (\(jump) m in a frame)")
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
        if let n = g.siege?.cleared, cleared.last != n, n > 0 {
            cleared.append(n)
            if g.progress.siegeBest != n { failures.append("wave \(n) held isn't in the save") }
        }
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
    g.stats.shockKills = 2
    g.finish(won: true)
    w.idle(3)
    check(g.progress.lifetime(.ringOuts) == 3 && g.progress.lifetime(.strikes) == 1 && g.progress.lifetime(.wins) == 1
          && g.progress.lifetime(.shockKills) == 2 && g.result?.shockKills == 2,
          "a battle adds its ring-outs, strikes, shockbot kills and the win")
    check(g.result?.feats.contains(.firstOut) == true && g.progress.feats.contains(.firstOut), "and the results show the feat it earned")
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
    let storm = hole.findEntity(named: "portalSwirlInner")!, turn = storm.orientation.vector
    UIAccessibility.isReduceMotionEnabled = true
    w.idle(0.1)
    let held = storm.orientation.vector == turn
    UIAccessibility.isReduceMotionEnabled = false
    w.idle(0.2)
    check(held && storm.orientation.vector != turn, "its storm turns, but hangs still with Reduce Motion on")
    let parts = ["portalRim", "portalMouth", "portalScorch", "portalCracks"].map { hole.findEntity(named: $0)! }
    let opened = parts.map(\.scale.x)
    g.handleTap(on: hole, worldPoint: w.world(g.breach!.wall.spot))
    check(g.breach == nil && g.flickCharges == 1 && g.roomStats.sealed == 1, "tapping it seals it, for one flick")
    w.step()
    check(zip(parts, opened).allSatisfy { $0.scale.x <= $1 }, "still opening, it shuts from as far as it got (\(opened), then \(parts.map(\.scale.x)))")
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
    check(sawSight && mine.hp < 1000, "it takes aim, then shoots your troops (\(Int(mine.hp)))")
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
    let mine = g.spawn(.troopers, team: .player, at: SIMD3(0.07, 0, -0.19), cardLevel: 1, count: 1).first!
    mine.stats.speed = 0
    mine.stats.damage = 0
    w.idle(0.7)
    let hp = mine.hp
    g.battleTime = g.level.boss!.at - 0.05
    w.idle(0.2)
    check(g.pods.count == 1 && !g.combatants.contains { $0.isBoss }, "the boss is announced by a pod in your ceiling, not on the board yet")
    check(g.pods.first.map { $0.entity.position.y > 1 } ?? false, "it starts up at the ceiling")
    let spot = g.pods.first?.spot ?? .zero
    check(g.combatants.allSatisfy { !$0.isStructure || simd_distance($0.position.flat, spot) > 0.075 }, "coming down clear of its own base")
    mine.position = spot + SIMD3(0.01, 0, 0.01)
    w.idle(Tuning.podWarning + Tuning.podFall + 0.1)
    check(g.combatants.contains { $0.isBoss && $0.isAlive } && g.pods.first?.entity.isEnabled == false, "it slams down and bursts, and there the boss stands")
    check(mine.hp < hp, "hurting your troops under it (\(hp) -> \(mine.hp))")
    w.idle(Tuning.podLinger + 1.5)
    check(g.pods.isEmpty && w.board.findEntity(named: "pod") == nil, "then what's left of it is gone")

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
    check(g.pods.filter { $0.boss != nil }.count <= 1, "only one boss at a time")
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
func cityChecks() {
    print("Neon City")
    _ = World()   // installs the stand-in art
    let city = City()
    city.build()
    func count(_ e: Entity) -> Int { e.children.reduce(e is ModelEntity ? 1 : 0) { $0 + count($1) } }
    // The picture: six sides round where your eyes are, each facing them, closed at every edge.
    let sides = city.world.children.filter { e in City.sides.contains { $0.picture == e.name } }
    check(sides.count == 6 && sides.allSatisfy { $0.position == SIMD3(0, City.eye, 0) }, "the picture hangs on six sides round your eyes (\(sides.count))")
    check(City.sides.allSatisfy { side in
        let c = side.corners
        return simd_dot(simd_cross(c[1] - c[0], c[3] - c[0]), c[0] + c[2]) < 0
    }, "each of them faces you, not away")
    // Look out every way: a side is there, and it's the one that was painted for that way.
    var holes = 0, wrong: [String] = []
    for k in 0..<4000 {
        let y = 1 - 2 * (Float(k) + 0.5) / 4000, turn = Float(k) * 2.39996
        let look = SIMD3<Float>(cos(turn) * sqrt(1 - y * y), y, sin(turn) * sqrt(1 - y * y))
        var nearest: (name: String, off: Float)?
        for side in City.sides {
            let c = side.corners, across = c[1] - c[0], along = c[3] - c[0], n = simd_cross(across, along)
            let off = simd_dot(c[0], n) / simd_dot(look, n)
            guard off > 0, off < nearest?.off ?? .infinity else { continue }
            let p = look * off - c[0], u = simd_dot(p, across) / simd_length_squared(across), v = simd_dot(p, along) / simd_length_squared(along)
            if (0...1).contains(u) && (0...1).contains(v) { nearest = (side.picture, off) }
        }
        guard let nearest else { holes += 1; continue }
        let flat = max(abs(look.x), abs(look.z))
        let painted = look.y > 0.92 * flat ? "city-up" : look.y < -0.62 * flat ? "city-down"
            : abs(look.z) > abs(look.x) ? (look.z < 0 ? "city-front" : "city-back") : (look.x > 0 ? "city-right" : "city-left")
        if nearest.name != painted { wrong.append("\(look) \(nearest.name)") }
    }
    check(holes == 0, "no gap between them, whichever way you look (\(holes))")
    check(wrong.isEmpty, "and each shows only what was painted for it (\(wrong.first ?? ""))")
    check(city.near.parent === city.world && city.near.position.y == City.eye, "the nearest towers stand where they were painted from")
    // The traffic.
    check(city.traffic.count == 4 && city.traffic.allSatisfy { $0.ring.children.count >= 1 }, "four rings of hover cars (\(city.traffic.count))")
    check(city.traffic.contains { $0.speed > 0 } && city.traffic.contains { $0.speed < 0 }, "that go both ways")
    let before = city.traffic[0].ring.orientation.act(SIMD3<Float>(0, 0, -1))
    for _ in 0..<60 { city.update(dt: 1.0 / 60) }
    let after = city.traffic[0].ring.orientation.act(SIMD3<Float>(0, 0, -1))
    check(simd_distance(before, after) > 0.05 && after.x > before.x, "and they move the way they face: the nearest to your right")
    // The train: 66.8 m of it, that comes out from behind the tower on your left (67.5 to 47 degrees off) and goes behind the one on your
    // right (50.8 to 68). It may only jump back while nobody sees it.
    let train = city.train, half: Float = 33.4
    check(train != nil && train?.parent === city.near && city.near.children.contains { $0.name == "Track" }, "a train runs on a viaduct between the nearest towers")
    func side(_ x: Float) -> Float { atan2(x, City.rail.ahead) * 180 / .pi }
    func hidden(_ x: Float) -> Bool { (side(x - half) > -67.5 && side(x + half) < -47) || (side(x - half) > 50.8 && side(x + half) < 68) }
    var at = train?.position.x ?? 0, trips = 0, leaps: [String] = [], inView = 0, frames = 0
    City.rush = try? AudioFileResource.load(named: "trainPass.wav")
    func rushes() -> Int { headlessAudioLog.filter { $0 == "trainPass.wav" }.count }
    let heard = rushes()
    for _ in 0..<Int(City.trainEvery * 90 * 3) {
        city.update(dt: 1.0 / 90)
        let x = train?.position.x ?? 0
        if abs(x - at) > 1 {
            trips += 1
            if !hidden(x) || !hidden(at) { leaps.append("\(at) to \(x)") }
        }
        at = x
        frames += 1
        if !hidden(x) { inView += 1 }
    }
    check(trips == 3 && leaps.isEmpty, "it crosses every \(City.trainEvery) seconds and is only ever put back out of sight (\(trips) trips, \(leaps.first ?? "no leaps"))")
    check(inView > frames / 5 && inView < frames / 2, "and most of the time there's none (\(inView * 100 / frames)% of it)")
    check(City.rush != nil && rushes() == heard + 3, "you hear each of them (\(rushes() - heard))")
    city.audible = false
    for _ in 0..<Int(City.trainEvery * 90) { city.update(dt: 1.0 / 90) }
    check(rushes() == heard + 3, "unless you've turned the sounds off")
    city.audible = true
    // The cars are a metre high and stray 1.3 m up and down from their ring; the train reaches 3.3 m over its beam, which is 1.3 m deep.
    // (The first ring is a small one: it never gets that far out.)
    let heights = city.traffic.map { $0.ring.position.y - City.eye }
    check(heights.allSatisfy { $0 - 1.8 > 3.3 - City.rail.under || $0 + 1.8 < -1.3 - City.rail.under || $0 == heights[0] }, "no car flies through it (\(heights))")
    // What moves in the picture itself: nothing that isn't there, and never all of it at once.
    check((City.lampSpots + City.hornSpots).allSatisfy { abs($0.x) <= 180 && $0.y > 5 && $0.y < 40 } && city.lamps.count == 4 && city.tyrant.embers.count == 3,
          "the lamps on the masts are three sets, their tyrant's horns one more (\(city.lamps.count)), and he glows")
    var most = 0, flashed: Set<Int> = [], breath: ClosedRange<Float> = 1...1
    for _ in 0..<300 {
        city.update(dt: 1.0 / 60)
        let lit = city.lamps.indices.filter { city.lamps[$0].step > 0 }
        most = max(most, lit.count)
        flashed.formUnion(lit)
        let size = city.tyrant.embers[0].glow.scale.x / city.tyrant.embers[0].across
        breath = min(breath.lowerBound, size)...max(breath.upperBound, size)
    }
    check(flashed.count == 4 && most == 1, "the sets flash in turn (\(most) at a time)")
    check(breath.lowerBound < 0.85 && breath.upperBound > 1.15, "his core breathes (\(breath))")
    // The roof.
    let roof = city.roof.children.filter { e in ["PropAirCon", "PropPipes", "PropAntenna", "PropStreetLamp"].contains { e.name.contains($0) } }
    check(roof.count == 6 && roof.allSatisfy { $0.position.z > 0.3 }, "roof clutter stands behind you and to the sides, never in front (\(roof.count))")
    let posts = roof.filter { $0.name.contains("PropStreetLamp") }, shining = city.roof.children.filter { $0.components.has(SpotLightComponent.self) }
    check(posts.count == 2 && shining.count == 2 && zip(posts, shining).allSatisfy { post, light in
        let looks = post.orientation.act(SIMD3<Float>(0, 0, 1)), falls = light.orientation.act(SIMD3<Float>(0, 0, -1))
        return simd_dot(looks, -simd_normalize(post.position)) > 0.9 && simd_dot(looks, falls) > 0.6 && falls.y < -0.5
    }, "its two lamps look at the deck, and light it")
    check(city.squad.count == 3 && city.squad.allSatisfy { simd_length(SIMD2($0.robot.position.x, $0.robot.position.z)) > 3 }, "three of your robots stand on it with you, not too near (\(city.squad.count))")
    // The menu hangs straight ahead of you, 40 degrees wide.
    check(city.squad.allSatisfy { abs(atan2($0.robot.position.x, -$0.robot.position.z)) > 0.7 }, "beside the menu, not behind it")
    var resting = 0, showy: Set<Int> = []
    for _ in 0..<2400 {
        city.update(dt: 1.0 / 60)
        for (i, mate) in city.squad.enumerated() {
            if mate.puppet.current == .idle { resting += 1 } else { showy.insert(i) }
        }
    }
    check(resting > 2400 * 3 / 2 && showy.count == 3, "they shift their weight, and each shows off now and then (at rest \(resting / 72)% of the time)")
    // Its puddles mirror the city: upside down, as deep under the deck as it's high over it.
    func models(in e: Entity?) -> [ModelEntity] { e.map { ($0 as? ModelEntity).map { [$0] } ?? [] + $0.children.flatMap { models(in: $0) } } ?? [] }
    let water = models(in: city.roof.findEntity(named: "RoofWater")), film = models(in: city.upside.findEntity(named: "RoofFilm"))
    check(!water.isEmpty && water.allSatisfy { $0.components[PortalComponent.self]?.target === city.upside && $0.model?.materials.first is PortalMaterial },
          "the puddles are holes onto the city upside down (\(water.count))")
    let under = water[0].convert(position: .zero, to: nil) - film[0].convert(position: .zero, to: nil)
    check(film.count == water.count && film.allSatisfy { !$0.components.has(PortalComponent.self) } && simd_distance(under, SIMD3(0, 0.001, 0)) < 1e-4,
          "with water in them, just under the hole (\(under * 1000) mm)")
    let damp = models(in: city.roof.findEntity(named: "RoofDamp"))
    func seeThrough(_ e: ModelEntity) -> Bool {
        if case .transparent = (e.model?.materials.first as? UnlitMaterial)?.blending { return true }
        return false
    }
    check(!damp.isEmpty && damp.allSatisfy(seeThrough), "and the steel round them is wet")
    let turned = city.upside.children.first { $0.findEntity(named: "city-up") != nil }
    check(turned === city.below && city.below.children.filter { $0.name.contains("PropStreetLamp") }.count == 2, "and in them the lamps too")
    let shown = Set(turned?.children.map(\.name) ?? [])
    check(shown.isSuperset(of: ["city-wet", "city-right", "city-back", "city-left", "city-up"]) && shown.isDisjoint(with: ["city-front", "city-down"]) && models(in: turned).allSatisfy {
        $0.model?.materials.allSatisfy { ($0 as? UnlitMaterial)?.faceCulling == MaterialParameterTypes.FaceCulling.none } ?? true
    }, "all of it that's over you, and its faces show from behind")
    func top(_ e: Entity?) -> SIMD3<Float> { e?.convert(position: SIMD3<Float>(0.3, 0.9, -1), to: nil) ?? .zero }
    let real = top(city.world.findEntity(named: "city-front")), mirrored = top(turned?.findEntity(named: "city-wet"))
    check(real.y > 100 && simd_distance(mirrored, SIMD3(real.x, -real.y, real.z)) < 0.01, "each tower right under itself (\(real) \(mirrored))")
    for _ in 0..<60 { city.update(dt: 1.0 / 60) }
    check(!city.ripples.isEmpty && city.ripples.allSatisfy { !$0.ring.isEnabled }, "no rings on the water while it's dry")
    city.raining = true
    var rings = 0, widest: Float = 0, stray: Float = 0
    for _ in 0..<600 {
        city.update(dt: 1.0 / 60)
        for ripple in city.ripples where ripple.ring.isEnabled {
            rings += 1
            widest = max(widest, ripple.ring.scale.x)
            let p = ripple.ring.position
            stray = max(stray, City.drops.map { simd_distance($0, SIMD2(p.x, p.z)) }.min() ?? 1)
        }
    }
    check(rings > 600 && widest + stray < 0.15, "rain leaves rings there, and only there (\(rings / 600) at a time, up to \(widest * 100) cm)")
    city.raining = false
    check(city.ripples.allSatisfy { !$0.ring.isEnabled }, "until it stops")
    check(FileManager.default.fileExists(atPath: "/src/Palmkeep/Resources/Sounds/cityRain.wav"), "and it rains")
    check(FileManager.default.fileExists(atPath: "/src/Palmkeep/Resources/Sounds/cityAir.wav"), "or blows, while you fight on it")
    let models = count(city.root)
    check(models <= 64, "it stays light: \(models) models")
    city.build()
    check(count(city.root) == models, "built once, however often it's opened")
    // Beaten, he goes up and his lights go out; the next fight gives him them back.
    let him = city.tyrant, out = him.root.findEntity(named: "tyrantOut")
    func pass(_ seconds: Float) { for _ in 0..<Int(seconds * 60) { city.update(dt: 1.0 / 60) } }
    check(out?.isEnabled == false, "there's a piece of picture without his lights, not up yet")
    // An ordinary win only shakes him.
    check(him.fall(boss: false) && !him.fall(boss: false), "a win is news once")
    var flickered = false
    for _ in 0..<150 {
        city.update(dt: 1.0 / 60)
        flickered = flickered || him.dark > 0
    }
    check(flickered && him.dark == 0 && !him.down && him.blasts.count > 0, "one on his shoulder: his lights stutter, and he's still there")
    check(!him.rise(), "the next fight has nothing to give him back")
    pass(12)
    check(him.fall(boss: true), "with a boss of his gone he goes up")
    pass(0.7)
    check(him.dark == 0 && him.blasts.count == 0, "he doesn't know it yet")
    pass(0.3)
    check(him.blasts.count > 0, "then something goes up on him")
    pass(1.6)
    check(him.dark == 1 && out?.isEnabled == true && him.embers.allSatisfy { $0.glow.scale.x < 0.01 }, "and with his core, his lights (\(him.dark))")
    check(city.upside.findEntity(named: "tyrantOut")?.isEnabled == true, "in the puddles too")
    pass(12)
    check(him.blasts.count > 0 && him.blasts.count < 20, "he stands there smoking (\(him.blasts.count))")
    check(him.rise() && !him.rise(), "he gets up once")
    pass(0.4)
    check(him.dark > 0, "his lights catch")
    pass(2)
    check(him.dark == 0 && out?.isEnabled == false && him.embers.allSatisfy { $0.glow.scale.x > 1 }, "and they're all back")
    _ = him.fall(boss: true)
    pass(3)
    city.show(throughWalls: false)
    check(!him.down && !him.struck && him.dark == 0 && him.blasts.count == 0, "round the menu he's always up")

    // Through your walls: no rooftop, the city a portal world, windows in the walls.
    city.show(throughWalls: true)
    check(city.world.components.has(WorldComponent.self) && !city.roof.isEnabled && city.windows.isEnabled,
          "through your walls: the city is a world seen through windows, and no rooftop")
    check(!city.near.isEnabled, "no near towers: up close to a window you'd see where they were cut off")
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
    check(city.near.isEnabled, "with the nearest towers back")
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
    let own: [String: Set<Puppet.Clip>] = ["Foreman": [.grab, .hoist, .hurl], "Architect": [.weld, .twin], "Trooper": [.bump, .run, .ready, .kick],
                                          "Hazmat": [.run, .kick], "Gunbot": [.run, .kick], "Crusher": [.run, .kick], "Scrapper": [.kick]]
    let everyones = Set(Puppet.Clip.allCases).subtracting(own.values.reduce([], { $0.union($1) }))
    for name in ArtClips.table.keys.sorted() {
        let clips = everyones.union(own[name] ?? [])
        check(Set(ArtClips.table[name]!.keys) == Set(clips.map(\.rawValue)), "\(name) has all \(clips.count) of its clips")
    }
    let missing = Art.names.filter { !FileManager.default.fileExists(atPath: "/src/Palmkeep/Resources/Models/\($0).usdz") }
    check(missing.isEmpty, "every model the game asks for is in the app (missing: \(missing))")
    // The pictures the menu, the cards, the boards and the effects are made of. Without one the app draws something plain.
    var pictures = ["Film/intro.mp4", "Film/ending.mp4"]
    pictures += CardKind.allCases.map { "Pictures/card-\($0.rawValue).jpg" }
    let theirs = Set(Campaign.levels.flatMap(\.enemyDeck) + Gauntlet.enemyPool + Siege.level.enemyDeck).map { $0.artName(for: .enemy) }
    pictures += Set(theirs).filter { !$0.isEmpty }.map { "Pictures/portrait-\($0).png" }
    for boss in Boss.allCases { pictures.append("Pictures/portrait-\(boss.artName).png") }
    for name in ["poster-gauntlet", "poster-daily", "poster-siege", "poster-lab", "key-title", "key-ending", "key-docks", "key-heights", "key-core"] { pictures.append("Pictures/\(name).jpg") }
    for deck in ["docks", "heights", "core", "edge"] {
        for map in ["albedo", "normal", "rough"] { pictures.append("Textures/deck_\(deck)_\(map).jpg") }
    }
    for name in ["glow", "beam", "streak", "flash", "arcs", "bubble", "vortex", "blast_color", "smoke_color"] { pictures.append("Textures/fx_\(name).jpg") }
    for name in ["blast_alpha", "smoke_alpha", "ring", "scorch"] { pictures.append("Textures/fx_\(name).png") }
    let gone = pictures.filter { !FileManager.default.fileExists(atPath: "/src/Palmkeep/Resources/\($0)") }
    check(gone.isEmpty, "and every picture (missing: \(gone.sorted()))")
    // And whatever else the menu asks for by its name.
    let painted = Set(((try? FileManager.default.contentsOfDirectory(atPath: "/src/Palmkeep/Resources/Pictures")) ?? []).map { ($0 as NSString).deletingPathExtension })
    var unpainted: Set<String> = [], asked = 0
    // One asked for by a name that isn't loaded would quietly be its plain stand-in.
    var unknown: Set<String> = []
    for folder in ["Game", "App", "Arena"] {
        for file in (try? FileManager.default.contentsOfDirectory(atPath: "/src/Palmkeep/\(folder)")) ?? [] {
            let code = (try? String(contentsOfFile: "/src/Palmkeep/\(folder)/\(file)", encoding: .utf8)) ?? ""
            for call in code.components(separatedBy: "Art.instance(\"").dropFirst() {
                let name = String(call.prefix { $0 != "\"" })
                if !name.contains("\\") && !Art.names.contains(name) { unknown.insert(name) }
            }
            for start in ["poster-", "portrait-", "feat-", "key-", "card-", "lesson-"] {
                for call in code.components(separatedBy: "\"" + start).dropFirst() {
                    let name = start + call.prefix { $0 != "\"" }
                    if name.contains("\\") || name == start { continue }
                    asked += 1
                    if !painted.contains(name) { unpainted.insert(name) }
                }
            }
        }
    }
    check(unpainted.isEmpty && asked > 15, "and every picture the code names, \(asked) of them (missing: \(unpainted.sorted()))")
    check(unknown.isEmpty, "and loads every one it asks for by name (not loaded: \(unknown.sorted()))")
    // Lamps, panels and armour (tools/assets/lamps.py). RealityKit adds a glowing colour and a glowing picture: a colour with the
    // armour's picture would light the whole robot.
    for (name, team) in [("Mech", Team.player), ("Gunbot", .enemy)] {
        guard let robot = Art.instance(name, team: team), let paints = coats(robot) else { check(false, "\(name) has its paints"); continue }
        let color = Art.paint(team.color)
        check(paints[0].baseColor.tint == color && paints[0].baseColor.texture?.resource.path == "shade" && paints[0].emissiveColor.texture == nil,
              "\(name)'s panels are paint, with the shade in their corners")
        check(paints[1].baseColor.tint == color && paints[1].emissiveColor.color != .black && paints[1].emissiveColor.texture?.resource.path == "heat",
              "its lamps glow in its side's colour, hotter in the middle")
        check(paints[2].emissiveColor.color == .black && paints[2].emissiveColor.texture != nil && paints[2].baseColor.texture?.resource.path == "body",
              "its armour only has the light they throw on it")
        Art.tint(robot, to: Palette.gold)
        let gold = coats(robot)!
        check(gold[0].baseColor.tint == Art.paint(Palette.gold) && gold[0].baseColor.texture?.resource.path == "shade" && gold[1].emissiveColor.texture != nil
              && gold[2].emissiveColor.texture?.resource !== paints[2].emissiveColor.texture?.resource, "in another colour, so is that light")
        Art.tint(robot, to: Palette.deck)
        check(coats(robot)!.allSatisfy { $0.emissiveColor.texture == nil }, "and when its lamps go out nothing in it shines")
    }
    let picture = (Art.instance("Mech", team: .player).flatMap(coats)?[1])?.emissiveColor.texture?.resource
    let lamps = [Palette.cyan, Palette.steel].map { Art.lamp($0, picture) as? PhysicallyBasedMaterial }
    check(picture != nil && lamps[0]?.emissiveColor.texture?.resource === picture && lamps[1] != nil && lamps[1]?.emissiveColor.texture == nil,
          "a glove's lamp has its hot middle while it's lit, and none once it's out")
    // A robot made of light.
    for (name, team) in [("Mech", Team.player), ("Gunbot", .enemy)] {
        guard let robot = Art.instance(name, team: team) else { check(false, "\(name) is there"); continue }
        let paint = lights(robot).compactMap(\.baseColor.texture?.resource).last
        Hologram.make(robot, Palette.red)
        let coats = lights(robot)
        func covers(_ m: PhysicallyBasedMaterial) -> Float { if case .transparent(let o) = m.blending { o.scale } else { 2 } }
        check(coats.count == 3 && coats.allSatisfy { covers($0) <= 1 && $0.sheen != nil }, "\(name) in light: every part of it")
        guard coats.count == 3 else { continue }
        check(coats[1].emissiveIntensity > coats[0].emissiveIntensity && coats[0].emissiveIntensity > coats[2].emissiveIntensity, "its eyes are the brightest, then its panels")
        check(covers(coats[2]) < 0.8 && covers(coats[1]) == 1 && coats[2].baseColor.texture?.resource === paint && paint != nil, "you see through its armour, and the paint on it")
        Hologram.make(robot, Palette.cyan)
        let now = lights(robot)
        check(now.map(\.emissiveIntensity) == coats.map(\.emissiveIntensity) && now[2].baseColor.texture?.resource === paint && now[2].baseColor.tint.rgba == Palette.cyan.rgba,
              "and it can change colour, each part as bright as it was")
    }
    let lamplit: Set<String> = ["Architect", "BallBoard", "BallGoal", "BallSled", "BoardRim", "BombPack", "Bumper", "Buzzsaw", "CityStand", "ClimbHook", "Core", "Crawler", "Crusher", "Drone", "EnemyCore", "EnemyTower",
        "Foreman", "GateFrame", "GunTower", "Gunbot", "Gunner", "HandleBar", "HandleCorner", "HandleTurn", "Hazmat", "Magnet", "Mech", "Overlord", "PropPod", "Scrapper", "ShipEnemy",
        "ShipPlayer", "Shockbot", "Sling", "SlingPouch", "Trooper", "Turret"]
    let dim = ["Glove", "PropAntenna"]   // (their armour isn't lit)
    let unlit = Art.names.filter { name in
        !dim.contains(name) && FileManager.default.fileExists(atPath: "/src/Palmkeep/Resources/Textures/spill_\(name).png") != lamplit.contains(name)
    }
    check(unlit.isEmpty, "every model with lamps has their light on it (\(unlit))")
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
func play(level: Int, style: Style, run: GauntletRun? = nil, siege: Bool = false, rush: Bool = false, in made: World? = nil) -> (won: Bool, stars: Int, seconds: Int, bonus: Bool) {
    let w = made ?? World()
    if made == nil { w.setUp(level: level) }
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
        g.progress.stars[rush ? Siege.rushUnlock : Siege.unlockLevel] = 1
        g.startSiege(rush: rush)
        w.step()
    }
    w.fight()
    var think: Float = 0
    var lane = Int.random(in: 0...2)
    /// Theirs that fight your robots. Crawlers it leaves alone: nothing but its hands is after them.
    func foes() -> [Combatant] { w.enemies.filter { $0.crawler == nil } }
    /// Their robots within a shockbot's blast of `c`: worth one of your three when it's a crowd or a big one.
    func crowd(_ c: Combatant) -> Int { foes().filter { simd_distance($0.flat, c.flat) < Tuning.shockRadius }.count }
    // Last Stand's eight waves run longer than a battle's clock.
    while g.phase == .battle && w.time < (siege ? 900 : 400) {
        w.step()
        if let boss = g.combatants.first(where: { $0.isBoss && $0.isAlive }) {
            bossTally.seconds += dt
            bossTally.tricks[ObjectIdentifier(boss.entity)] = boss.tricks
        }
        think -= dt
        guard think <= 0, g.countdown == nil, g.endTimer == nil, !(g.isJammed(0) && g.isJammed(1)) else { continue }
        switch style {
        case .idle:
            think = 100
        case .casual:
            think = Float.random(in: 2...4)
            // Now and then they notice the room: a sniper, a breach, a robot climbing back.
            if Float.random(in: 0...1) < 0.3 { handleRoom(g) }
            // Or they use a hand on the board: a flick at one that's close, or now and then the slingshot.
            if Float.random(in: 0...1) < 0.3 {
                if let r = foes().filter({ $0.position.z > 0.05 && $0.isTargetable }).randomElement(), Float.random(in: 0...1) < 0.7 {
                    g.tapFlick(r)
                } else if let r = foes().filter(\.isTargetable).randomElement() {
                    g.shootBot(at: r)
                }
            }
            if let i = (0..<4).filter({ g.hand[$0] != nil && g.energy >= Float(g.hand[$0]!.cost) }).randomElement() {
                let card = g.hand[i]!
                let p = card.role == .spell
                    ? (foes().randomElement()?.position.flat ?? SIMD3(0, 0, -0.25))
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
            if g.flickCharges > 0, let r = foes().filter({ $0.position.z > 0.08 && $0.isTargetable && !$0.stats.heavy })
                .max(by: { $0.position.z < $1.position.z }) {
                let side: Float = r.position.x >= 0 ? 1 : -1
                let tip = w.world(r.aimPoint + SIMD3(-side * 0.01, 0, 0))
                g.fingerFlick(at: tip, velocity: w.board.convert(direction: SIMD3(side, 0, -0.3), to: nil) * 2)
            }
            // One of the three shockbots for a crowd, or a big one closing in.
            if let r = foes().filter({ $0.position.z > -0.15 && $0.isTargetable }).max(by: { crowd($0) < crowd($1) }),
               crowd(r) >= 3 || r.stats.heavy && r.position.z > 0 {
                g.shootBot(at: r, full: true)
            }
            let threats = foes().filter { $0.position.z > -0.02 }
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
            }
        }
    }
    if ProcessInfo.processInfo.environment["BATTLE_LOG"] == "1" {
        let bases = g.combatants.filter(\.isBaseBuilding).map { "\($0.team == .player ? "P" : "E")\($0.role):\(Int(max(0, $0.hp)))" }
        print("    L\(level) \(style): won=\(g.result?.won ?? false) t=\(Int(g.battleTime)) bases=[\(bases.joined(separator: " "))] " +
              "mine=\(g.stats.deployed) ai=\(g.ai.played.count) flicks=\(g.stats.flicks) ringOuts=\(g.stats.ringOuts) shockbots=\(g.stats.shockbots)/\(g.stats.shockKills) " +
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

/// What bosses got done in the fights played so far.
@MainActor var bossTally = (seconds: Float(0), tricks: [ObjectIdentifier: Int]())

/// LEVELS=4,8 runs only this: how the bots do on those missions, and what their bosses get done.
@MainActor
func levelReport(_ ids: [Int], runs: Int) {
    print("Levels (\(runs) fights per line): won, stars, seconds; for its boss: how often it lands its trick, is stopped, and lasts, a fight")
    for id in ids {
        for style in [Style.casual, .skilled] {
            var (wins, stars, time, stopped) = (0, 0, 0, 0)
            bossTally = (0, [:])
            for _ in 0..<runs {
                let w = World()
                w.setUp(level: id)
                let r = play(level: id, style: style, in: w)
                if r.won { wins += 1 }
                (stars, time, stopped) = (stars + r.stars, time + r.seconds, stopped + w.game.stats.interrupts)
            }
            let n = Float(runs)
            print(String(format: "  %2d %@: %3.0f%% *%.2f %3.0fs   %.1f landed, %.1f stopped, %.0f s", id, style.rawValue.padding(toLength: 8, withPad: " ", startingAt: 0),
                         Float(wins) / n * 100, Float(stars) / n, Float(time) / n, Float(bossTally.tricks.values.reduce(0, +)) / n, Float(stopped) / n, bossTally.seconds / n))
        }
    }
}

@MainActor
func balanceReport(runs: Int) {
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
    if ProcessInfo.processInfo.environment["NO_ART"] != "1" { FakeArt.install() }
    let env = ProcessInfo.processInfo.environment
    let runs = Int(env["RUNS"] ?? "") ?? 4
    let levels = (env["LEVELS"] ?? "").split(separator: ",").compactMap { Int($0) }
    if !levels.isEmpty {
        levelReport(levels, runs: runs)
    } else if env["SIEGE_ONLY"] == "1" {
        siegeReport(runs: runs)
    } else if env["BALANCE_ONLY"] == "1" {
        balanceReport(runs: runs)
        gauntletReport(runs: runs)
        siegeReport(runs: runs)
    } else {
        // ONLY=placement,float runs just those.
        let only = (env["ONLY"] ?? "").split(separator: ",").map(String.init)
        let all: [(name: String, run: @MainActor () -> Void)] = [
            ("placement", placementChecks),
            ("handle", handleChecks),
            ("tableFit", tableFitChecks),
            ("leaving", leavingChecks),
            ("float", floatChecks),
            ("popup", popupChecks),
            ("labels", labelChecks),
            ("battle", battleChecks),
            ("overtime", overtimeChecks),
            ("flick", flickChecks),
            ("pinch", pinchChecks),
            ("sling", slingChecks),
            ("slingRoom", slingRoomChecks),
            ("shockbots", shockbotChecks),
            ("slam", slamChecks),
            ("bump", bumpChecks),
            ("entrances", entranceChecks),
            ("crawler", crawlerChecks),
            ("footing", crawlerFooting),
            ("crawlerFights", crawlerFights),
            ("grip", gripChecks),
            ("difficulty", difficultyChecks),
            ("armDeck", armDeckChecks),
            ("city", cityChecks),
            ("rooftop", rooftopChecks),
            ("feel", feelChecks),
            ("blast", blastChecks),
            ("soundLoad", soundLoadChecks),
            ("landing", landingChecks),
            ("tutorial", tutorialChecks),
            ("ai", aiChecks),
            ("progress", progressChecks),
            ("challenge", challengeChecks),
            ("drop", dropChecks),
            ("flickTuning", flickTuningChecks),
            ("glove", gloveChecks),
            ("leanIn", leanInChecks),
            ("event", eventChecks),
            ("bomb", bombChecks),
            ("hack", hackChecks),
            ("gauntlet", gauntletChecks),
            ("siege", siegeChecks),
            ("rush", rushChecks),
            ("ball", ballChecks),
            ("feat", featChecks),
            ("boss", bossChecks),
            ("overlord", overlordChecks),
            ("foreman", foremanChecks),
            ("architect", architectChecks),
            ("arena", arenaChecks),
            ("gap", gapChecks),
            ("shaft", shaftChecks),
            ("grab", grabChecks),
            ("calledOff", calledOffChecks),
            ("mod", modChecks),
            ("elbow", elbowChecks),
            ("saw", sawChecks),
            ("bumper", bumperChecks),
            ("magnet", magnetChecks),
            ("room", roomChecks),
            ("breach", breachChecks),
            ("scrapyard", scrapyardChecks),
            ("sniper", sniperChecks),
            ("pod", podChecks),
            ("lab", labChecks),
            ("flicker", flickerChecks),
            ("warmUp", warmUpChecks),
            ("performance", performanceChecks),
            ("leak", leakChecks),
            ("art", artChecks),
        ]
        for checks in all where only.isEmpty || only.contains(checks.name) { checks.run() }
        if only.isEmpty {
            balanceReport(runs: runs)
            gauntletReport(runs: runs)
            siegeReport(runs: runs)
        }
        if only.isEmpty || only.contains("ballReport") { ballReport(runs: runs) }
        if only.contains("rushReport") { rushReport(runs: runs) }
    }
    if failures.isEmpty {
        print("ALL CHECKS PASSED")
        exit(0)
    }
    print("\(failures.count) FAILED:")
    failures.forEach { print("  - \($0)") }
    exit(1)
}

// The pictures for the effects load the way the app loads them.
Task { @MainActor in
    await Sprites.load()
    await City.load()
    await fetchChecks()
    let only = ProcessInfo.processInfo.environment["ONLY"] ?? ""
    if only.isEmpty || only.contains("tracking") { await trackingChecks() }
    main()
}
RunLoop.main.run()

/// Everything a model is made of, in the order of its materials.
@MainActor
func lights(_ entity: Entity) -> [PhysicallyBasedMaterial] {
    (entity.components[ModelComponent.self]?.materials.compactMap { $0 as? PhysicallyBasedMaterial } ?? []) + entity.children.flatMap(lights)
}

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
    w.idle(0.5)
    let gunners = g.combatants.filter(\.isStructure).compactMap(\.puppet)
    check(gunners.count == 4 && gunners.allSatisfy { $0.current == .idle }, "with nobody in reach the towers' gunners stand easy (\(gunners.map(\.current)))")
    for c in g.combatants where c.isStructure { c.stun = 1000; g.setState(c, .stunned) }
    let robot = g.spawn(.troopers, team: .enemy, at: SIMD3(0, 0, -0.05), cardLevel: 1, count: 1).first!
    let ship = g.spawn(.gunship, team: .enemy, at: SIMD3(0.1, 0, -0.2), cardLevel: 1).first!
    var peak: Float = 0, shipPeak: Float = 0
    for _ in 0..<40 {
        w.step()
        if robot.state == .spawning { peak = max(peak, robot.visual.scale.x / robot.stats.scale) }
        if ship.state == .spawning { shipPeak = max(shipPeak, ship.visual.scale.x / ship.stats.scale) }
    }
    check(abs(peak - 1) < 1e-3 && robot.puppet != nil && abs(robot.visual.scale.x - robot.stats.scale) < 1e-3, "a robot lands at its own size and gets up (peak \(peak))")
    check(shipPeak > 1.05 && abs(ship.visual.scale.x - ship.stats.scale) < 1e-3, "a ship, with no clip for it, pops in past its size and settles (peak \(shipPeak))")
    g.kill(ship, by: nil)
    // A blow lands when the fist does, and a flick in the middle of the swing stops it. The trooper stays out of it.
    robot.stats.speed = 0
    robot.stats.damage = 0
    let target = g.spawn(.crusher, team: .player, at: SIMD3(-0.1, 0, 0.1), cardLevel: 1).first!
    let brawler = g.spawn(.titan, team: .enemy, at: SIMD3(-0.1, 0, 0.055), cardLevel: 1).first!
    target.stats.speed = 0
    brawler.stats.speed = 0
    let contact = Combatant.blows["Overlord"]!.time / brawler.attackPace
    for _ in 0..<Int(3 / dt) where brawler.attacks == 0 { w.step() }
    var swing: Float = 0
    while target.hp == target.maxHP && swing < 2 { w.step(); swing += dt }
    check(brawler.attacks == 1 && abs(swing - contact) < 0.03, "a hammer hurts when it lands, \(contact) s into the swing (\(swing))")
    for _ in 0..<Int(3 / dt) where brawler.attacks < 2 { w.step() }
    let hurt = target.hp
    g.launch(brawler, along: SIMD3(1, 0, 0), power: 1)
    check(brawler.blow == nil && brawler.state == .stunned, "a flick in mid-swing stops the blow")
    w.idle(contact + 0.1)
    check(target.hp == hurt, "and it never lands")
    g.kill(target, by: nil)
    g.kill(brawler, by: nil)
    robot.shield = false
    g.damage(robot, 1, from: nil, team: .player)
    w.step()
    check(robot.visual.scale.x > robot.visual.scale.y * 1.2, "a hit squashes it wide and low, it doesn't swell")
    w.idle(0.3)
    g.flickCharges = 2
    let wore = paints(of: robot.visual)
    g.tapFlick(robot)
    w.step()
    check(g.slowMo.left > 0 && g.slowMo.scale < 0.1 && clipSpeed(robot) < 0.1, "a flick holds the moment of contact for a beat, robots and all")
    check(!wore.isEmpty && !isWhite(wore) && isWhite(paints(of: robot.visual)), "with the robot lit up white")
    w.idle(0.1)
    check(g.slowMo.left <= 0 && clipSpeed(robot) > 1 && paints(of: robot.visual) == wore, "and lets go, in its own colours again")
    var landed = false
    for _ in 0..<Int(2 / dt) {
        w.step()
        if robot.squash > 0 && robot.visual.scale.y < robot.visual.scale.x { landed = true; break }
        if !robot.isAlive { break }
    }
    check(landed || !robot.isAlive, "a hard landing on the board squashes it flat")
    // One that flick finishes off goes down in its own colours, and so does one that's hacked that very moment.
    let big = g.spawn(.crusher, team: .enemy, at: SIMD3(0.1, 0, -0.05), cardLevel: 1).first!
    w.idle(0.7)
    let own = paints(of: big.visual)
    big.hp = 1
    g.tapFlick(big)
    check(!big.isAlive && paints(of: big.visual) == own, "one the flick finishes off goes down in its own colours")
}

/// The colours of everything an entity wears.
@MainActor
func paints(of entity: Entity) -> [UIColor] {
    let own = (entity.components[ModelComponent.self]?.materials ?? []).map { ($0 as? UnlitMaterial)?.color.tint ?? ($0 as? PhysicallyBasedMaterial)?.baseColor.tint ?? .black }
    return own + entity.children.flatMap { paints(of: $0) }
}

/// Whether that side's half of the floor has its lights on.
@MainActor
func isLit(_ team: Team, in g: GameController) -> Bool {
    let floor = g.board?.findEntity(named: Slab.half(team))?.findEntity(named: "floor")
    return ((floor?.components[ModelComponent.self]?.materials.first as? PhysicallyBasedMaterial)?.emissiveIntensity ?? 0) > 0
}

@MainActor
func isWhite(_ paints: [UIColor]) -> Bool { !paints.isEmpty && paints.allSatisfy { $0 == .white } }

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
    g.hand[0] = .troopers
    g.hand[1] = .orbital
    g.hand[2] = .turret
    for i in 0..<3 { g.rebuildCard(i) }
    w.idle(1.2)
    check(g.cards.compactMap { $0 }.count == 4 && g.cards.allSatisfy { $0!.affordable }, "with full energy every card can be played")

    /// Lifts card `i` off the tray and holds it over `spot`.
    func carry(_ i: Int, over spot: SIMD3<Float>) {
        let home = GameController.cardHome(i)
        for k in 1...8 {
            g.dragCard(i, to: w.world(lerp(home, spot, Float(k) / 8)))
            w.step()
        }
        w.idle(0.4)
    }
    let spot = SIMD3<Float>(0.05, 0.06, 0.15)
    g.dragCard(0, to: w.world(GameController.cardHome(0) + SIMD3(0, 0.03, 0)))
    w.step()
    check(g.ghost?.root.isEnabled == false, "a card just lifted off the tray shows nothing on the board yet")
    carry(0, over: spot)
    guard let light = g.ghost else { check(false, "a carried card shows where it will land"); return }
    let ahead = light.robots.map { $0.position + light.root.position }
    check(light.root.isEnabled && light.valid && ahead.count == GameController.squad(.troopers, modded: false),
          "over your side it shows as many robots of light as will land")
    check(g.cards[0]!.root.scale.x < 0.6, "and the card shrinks out of their way")
    g.dropCard(0)
    w.step()
    check(!light.root.isEnabled, "they go when the card is dropped")
    let landed = g.combatants.filter { $0.card == .troopers && $0.team == .player }.map(\.position)
    check(landed.count == ahead.count && ahead.allSatisfy { a in landed.contains { simd_distance($0.xz, a.xz) < 0.004 } },
          "and the real ones land right where they stood")

    carry(2, over: SIMD3(0.05, 0.06, -0.2))
    check(g.ghost?.kind == .turret && g.ghost?.robots.count == 1 && g.ghost?.valid == false, "a turret over their side shows red")
    g.cancelDrag()
    w.step()
    check(g.ghost?.root.isEnabled == false && g.cards[2]!.carried == nil, "letting go of it on nothing puts it back")
    carry(1, over: SIMD3(0.05, 0.06, -0.2))
    check(g.ghost?.robots.isEmpty == true && g.ghost?.valid == true, "a spell shows its reach instead, anywhere on the board")
    g.cancelDrag()

    g.energy = 0
    w.idle(0.6)
    check(g.cards.compactMap { $0 }.allSatisfy { !$0.affordable }, "with none, none can")

    let bar = HealthBar(width: 0.05, height: 0.004, team: .player)
    bar.show(1, visible: true, dt: dt)
    check(!bar.holder.isEnabled, "nothing hurt, no health bar")
    bar.show(0.5, visible: true, dt: dt)
    let (white, own) = (bar.holder.children[1], bar.holder.children[2])
    check(bar.holder.isEnabled && own.scale.x == 0.5 && white.scale.x == 1, "a hit shows in white what it took")
    for _ in 0..<90 { bar.show(0.5, visible: true, dt: dt) }
    check(abs(white.scale.x - 0.5) < 0.01, "which drains away")
}

/// A quiet board for checking one thing: no AI, both bases switched off.
/// How fast the clip that's on a robot plays.
@MainActor
func clipSpeed(_ c: Combatant) -> Float {
    func find(_ e: Entity) -> AnimationPlaybackController? { e.headlessPlaying ?? e.children.lazy.compactMap(find).first }
    return find(c.visual)?.speed ?? 0
}

/// A stand-in robot's three paints (FakeArt.paint): its panels', its lamps' and its armour's.
@MainActor
private func coats(_ entity: Entity) -> [PhysicallyBasedMaterial]? {
    if let all = entity.components[ModelComponent.self]?.materials, all.count == 3 { return all.compactMap { $0 as? PhysicallyBasedMaterial } }
    return entity.children.lazy.compactMap(coats).first
}

/// How many chevrons a robot has on its back.
@MainActor
func rank(of c: Combatant) -> Int? {
    c.entity.findEntity(named: Art.rankName)?.children.first.flatMap { Int($0.name.dropFirst(4)) }
}

/// Every card of yours that's a robot has somewhere to wear its rank: on its back, where you see it.
@MainActor
private func rankChecks() {
    let w = quietFight(level: 5)
    let g = w.game
    var wrong: [String] = []
    for card in CardKind.allCases where card.role != .spell {
        let c = g.spawn(card, team: .player, at: SIMD3(0.1, 0, 0.2), cardLevel: 5, count: 1).first!
        c.stats.speed = 0
        w.idle(0.8)
        guard let plate = c.entity.findEntity(named: Art.rankName), rank(of: c) == 3 else {
            wrong.append(card.rawValue)
            continue
        }
        // (Yours look up the board, so their backs are to you.)
        let at = plate.position(relativeTo: w.board) - c.position
        if at.z < 0.004 || at.y < 0 { wrong.append("\(card.rawValue) at \(at)") }
        g.kill(c, by: nil)
        w.idle(0.5)
    }
    check(wrong.isEmpty, "every robot of yours has a place for it on its back \(wrong)")
    let foe = g.spawn(.troopers, team: .enemy, at: SIMD3(0, 0, -0.1), cardLevel: 5)
    check(foe.allSatisfy { rank(of: $0) == nil }, "and theirs have none")
}

/// The colour a model's lamps or its painted panels have been given.
@MainActor
func lamps(of entity: Entity) -> UIColor? { paint(of: entity, 1) }
@MainActor
func panels(of entity: Entity) -> UIColor? { paint(of: entity, 0) }
@MainActor
private func paint(of entity: Entity, _ k: Int) -> UIColor? {
    if let coat = entity.components[ModelComponent.self]?.materials, coat.count > k, let pbr = coat[k] as? PhysicallyBasedMaterial {
        return [Palette.cyan, Palette.red, Palette.gold, Palette.magenta].first { Art.paint($0) == pbr.baseColor.tint }
    }
    return entity.children.lazy.compactMap { paint(of: $0, k) }.first
}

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
    check(plain.count == 3 && plain.allSatisfy { !$0.modded && rank(of: $0) == nil }, "below level 3 a card has no mod")
    check(squad.count == 4 && squad.allSatisfy(\.modded), "level 3 switches it on: Fourth Man brings a fourth trooper")
    check(squad.map { rank(of: $0) } == [1, nil, nil, nil], "and the squad's leader wears its rank")
    check((plain + squad).allSatisfy { panels(of: $0.visual) == Palette.cyan && lamps(of: $0.visual) == Palette.cyan }, "and as blue as the rest of yours")
    check((1...Tuning.maxCardLevel).map(GameController.chevrons) == [0, 0, 1, 2, 3], "and one more chevron for every level after that")
    rankChecks()
    check((plain + squad).allSatisfy { $0.underglow?.name == "shadow" }, "and stand in nothing but their shadow")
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
    victims.forEach { g.kill($0, by: nil) }
    w.idle(0.2)
    // Whoever hit it can go up with it, and stays down. (It used to get up again with nothing left, and die twice.)
    let bait = g.spawn(.scrappers, team: .player, at: SIMD3(0.1, 0, 0.05), cardLevel: 3, count: 1).first!
    let biter = g.spawn(.scrappers, team: .enemy, at: SIMD3(0.1, 0, 0.02), cardLevel: 1, count: 1).first!
    bait.stats.speed = 0
    g.breakShield(biter)
    biter.bomb = false
    (bait.hp, biter.hp, bait.cooldown) = (1, 1, 60)
    for _ in 0..<Int(6 / dt) where bait.isAlive { w.step() }
    let felled = !bait.isAlive && biter.state == .dead
    w.idle(0.1)
    check(felled && biter.state == .dead && !g.combatants.contains { $0 === biter }, "a robot its blow's bomb takes down stays down (\(bait.state), \(biter.state))")

    // Eject: the mech's pilot jumps out.
    let mech = g.spawn(.mech, team: .player, at: SIMD3(-0.12, 0, 0.18), cardLevel: 3).first!
    w.idle(0.7)
    let troopersBefore = g.combatants.filter { $0.team == .player && $0.card == .troopers && $0.isAlive }.count
    g.kill(mech, by: nil)
    let pilots = g.combatants.filter { $0.team == .player && $0.card == .troopers && $0.isAlive }.count - troopersBefore
    check(pilots == 1, "Eject: a modded mech's pilot jumps out and fights on")

    // Overclock: a modded turret lasts longer.
    let turret = g.spawn(.turret, team: .player, at: SIMD3(0.05, 0, 0.2), cardLevel: 3).first!
    check(turret.lifetime == CardKind.turret.lifetime + Tuning.overclockTime && turret.stats.interval < CardKind.turret.stats.interval,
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
    check(g.nextUpgrade == .troopers, "and that's the one card marked in your deck")
    var even = p
    even.cardLevels = [.troopers: 3, .hazmat: 4]
    g.progress = even
    check(g.modReady == nil && g.nextUpgrade == .scrappers, "with no mod in reach it's the card that's furthest behind")
    g.progress = p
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

