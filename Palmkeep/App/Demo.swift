#if DEBUG
import Foundation
import RealityKit
import simd
import UIKit

/// Debug-only autopilot for unattended runs (CI screenshots in the visionOS simulator).
/// `-demo` enters, places the board and plays a battle on its own. `-demo showcase` stages App
/// Store screenshots: it freezes each moment and prints `PALMKEEP_SHOT <name>`, which the CI job
/// waits for before it captures the screen. `-demo menu` (the launcher), `-demo fight` (the panels
/// and the tray), `-demo hands`, `-demo blasts` and `-demo arenas` are short versions of it, for a quick look (preview.yml);
/// `-demo closeups` leans in over the table (DemoCloseUps.swift), `-demo rooftop` does the same out in Neon City, `-demo bosses` at
/// the three bosses, `-demo city` looks round it, `-demo ending` has won the campaign: the credits page, then the closing film, and
/// `-demo motion` runs it all slowly enough to photograph how it moves (DemoMotion.swift). `-demo soak` plays the whole campaign twice
/// and says what the app holds on to (DemoSoak.swift).
@MainActor
enum Demo {
    static var enabled: Bool { ProcessInfo.processInfo.arguments.contains("-demo") }
    static var isShowcase: Bool { enabled && stage == "showcase" }
    static var menuOnly: Bool { enabled && stage == "menu" }
    static var cityOnly: Bool { enabled && stage == "city" }
    static var endingOnly: Bool { enabled && stage == "ending" }
    /// The settings open on How to play.
    static var howToPlay = false
    /// And that on its second page.
    static var goodToKnow = false
    /// The showcase then closes the fight (this): the launcher takes a shot of Neon City and plays again.
    static var finishInCity: (() -> Void)?
    static var cityPending = false
    static var launcherShotsTaken = false
    static var stage: String {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-demo"), i + 1 < args.count else { return "battle" }
        return args[i + 1]
    }
    private static var started = false

    static func run(_ game: GameController) async {
        #if targetEnvironment(simulator)
        if cityPending && stage == "soak" { return await soak(game) }
        #endif
        if cityPending { return await secondFight(game) }
        guard enabled, !started else { return }
        started = true
        GameController.persistsProgress = false
        Profile.on = true
        print("Palmkeep demo: start (\(stage))")
        // The simulator's camera sits about 1.7 m up looking level: put the board a bit below
        // eye height and far enough out that the whole board, tray and panels are in frame.
        GameController.fallbackBoardPoint = SIMD3<Float>(0, 1.3, -1.45)
        // The demo places the board itself, after it picks the level.
        GameController.autoPlaces = false
        try? await Task.sleep(for: .seconds(3))
        #if targetEnvironment(simulator)
        if stage == "assets" { return await assets() }
        #endif
        await Art.preload()
        #if targetEnvironment(simulator)
        if stage == "loads" { return await loads(game) }
        #endif
        for name in ArtClips.table.keys.sorted() {
            if let model = Art.instance(name) { _ = Puppet(model, name: name) } else { print("Palmkeep: \(name) missing") }
        }
        print("Palmkeep demo: \(Art.loadedCount)/\(Art.names.count) models loaded")
        fillProgress(game)
        #if targetEnvironment(simulator)
        if stage == "soak" { return await soak(game) }
        #endif
        placeForCamera(game)
        if stage == "showcase" { return await showcase(game) }
        if stage == "arenas" { return await arenas(game) }
        if stage == "fight" { return await fight(game) }
        if stage == "hands" { return await handsOnly(game) }
        if stage == "blasts" { return await blasts(game) }
        if stage == "tutorial" { return await lesson(game) }
        if stage.hasPrefix("closeups") { return await closeUps(game) }
        if stage == "rooftop" { return await rooftop(game) }
        if stage == "bosses" { return await bosses(game) }
        if stage == "motion" { return await motion(game) }
        try? await Task.sleep(for: .seconds(6))
        begin(game)
        let pilot = Task { @MainActor in await autopilot(game) }
        for _ in 0..<22 {
            try? await Task.sleep(for: .seconds(5))
            let units = game.combatants.filter { $0.role == .unit && $0.isAlive }
            print("Palmkeep demo: phase \(game.phase), t \(game.secondsLeft), units \(units.count), stars \(game.playerStars)-\(game.enemyStars), energy \(Int(game.energyShown)), popups \(game.popups.count)")
            print("PALMKEEP_PERF units \(game.combatants.count), \(game.frameStats.summary)")
            print("PALMKEEP_PROFILE " + Profile.report())
            game.frameStats = .init()
        }
        pilot.cancel()
    }

    /// A mission on a board the simulator's camera can see all of.
    static func placeForCamera(_ game: GameController, level: Int = 8) {
        game.posedForCamera = nil
        game.choose(level: level)
        game.placeInFront()
        // (One that's already down stays where it is: off the last picture's place, back to its own.)
        game.poseBoard()
        guard let board = game.board else { return }
        // The simulator camera can't look down at a table: tip the board toward it, and its panels back up straight.
        // The simulator has a head pose, so the board landed 0.55 m below eye level and close: lift it to eye level and push it
        // out.
        let tip = simd_quatf(angle: 0.62, axis: SIMD3<Float>(1, 0, 0))
        spot = (board.position + board.convert(direction: SIMD3<Float>(0, 0, -0.65), to: board.parent) + SIMD3<Float>(0, 0.59, 0),
                tip * board.orientation)
        game.panelTurn = tip.inverse
        frame(game, .panel)
    }
    private static var spot = (position: SIMD3<Float>.zero, orientation: simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0)))

    /// How the board fills the camera's 54 degrees: a fight from the scoreboard to the tray; a panel (a brief, a pause, the results),
    /// which stands taller than the scoreboard, over a smaller board further down; and hands over one that's low enough to reach.
    enum Framing { case fight, panel, hands }
    static func frame(_ game: GameController, _ framing: Framing) {
        let (down, scale): (Float, Float) = switch framing {
        case .fight: (0, 1.4)
        case .panel: (0.24, 1.05)
        case .hands: (0.29, 0.9)
        }
        game.posedForCamera = (spot.position - SIMD3<Float>(0, down, 0), spot.orientation, SIMD3<Float>(repeating: scale))
        game.poseBoard()
        game.layoutPanels()
    }

    static func begin(_ game: GameController) {
        frame(game, .fight)
        game.startBattle()
        // Cards to play from the start, and lit.
        game.energy = Tuning.maxEnergy
    }

    /// Waits on the fight's clock, not the wall's: CI's simulator draws so few frames that the game runs behind. (In the lesson that
    /// clock stands still and the lesson's own runs.)
    static func wait(_ seconds: Float, _ game: GameController) async {
        let until = game.battleTime + game.lessonTime + seconds
        for _ in 0..<3000 where game.battleTime + game.lessonTime < until && game.phase == .battle { try? await Task.sleep(for: .seconds(0.01)) }
    }

    /// Another fight after a visit to the menu: every model has left the scene and come back by now.
    private static func secondFight(_ game: GameController) async {
        try? await Task.sleep(for: .seconds(2))
        placeForCamera(game)
        try? await Task.sleep(for: .seconds(3))
        begin(game)
        let pilot = Task { @MainActor in await autopilot(game) }
        try? await Task.sleep(for: .seconds(16))
        await shot("11-second-fight", game)
        pilot.cancel()
        print("PALMKEEP_SHOT done")
    }

    /// Everything unlocked, the tutorial done, a campaign under way: show the whole game.
    static func fillProgress(_ game: GameController) {
        GameController.persistsProgress = false
        var p = game.progress
        p.unlocked = CardKind.allCases
        p.deck = [.troopers, .hazmat, .crusher, .drones, .orbital, .buzzsaw, .turret, .titan]
        p.tutorialDone = true
        p.stars = [1: 3, 2: 3, 3: 2, 4: 3, 5: 2, 6: 1, 7: 2]
        p.scrap = 640
        p.gauntletBest = 9
        p.counters = ["ringOuts": 64, "strikes": 7, "bombTosses": 5, "hacks": 3, "elites": 4, "supplies": 6, "wins": 11, "bestCombo": 4, "rockKills": 38]
        _ = p.claimFeats()
        p.scrap = 640
        p.cardLevels = [.troopers: 4, .hazmat: 3, .crusher: 3, .drones: 2, .orbital: 2, .buzzsaw: 3]
        game.progress = p
    }

    /// Plays your cards and flicks robots, like a decent player would: always something left, so most cards in the pictures are lit.
    static func autopilot(_ game: GameController) async {
        var lane = 0
        while !Task.isCancelled && game.phase == .battle {
            try? await Task.sleep(for: .seconds(1.2))
            guard game.countdown == nil else { continue }
            if let robot = game.combatants.first(where: { $0.team == .enemy && $0.role == .unit && $0.isTargetable && $0.position.z > 0.05 && !$0.stats.heavy }),
               game.flickCharges > 0 {
                game.tapFlick(robot)
                continue
            }
            for i in 0..<4 {
                guard let card = game.hand[i], game.energyShown >= Double(min(card.cost + 4, 10)) else { continue }
                var spot = SIMD3<Float>(Layout.lanes[lane], 0, 0.2)
                if card.role == .spell {
                    let foes = game.combatants.filter { $0.team == .enemy && $0.isTargetable }
                    guard let target = foes.min(by: { $0.position.z > $1.position.z }) else { continue }
                    spot = target.position.flat
                }
                // No room for a turret there: the next card, then.
                guard game.canDeploy(card, at: spot, team: .player) else { continue }
                game.debugDeploy(slot: i, at: spot)
                lane = (lane + 1) % 3
                break
            }
        }
    }

    /// Freezes the moment until CI says it has the screenshot: a 4K simulator capture takes up to
    /// a minute, so CI drops `Documents/ack-<name>` into the app's container when it's done.
    static func shot(_ name: String, _ game: GameController, timeout: Double = 150) async {
        game.photoFreeze = true
        print("PALMKEEP_SHOT \(name)")
        // A black card in a picture: was it never given its face, or did the simulator not draw it?
        for (id, face) in game.mounted.sorted(by: { $0.key < $1.key }) where id.hasPrefix("face-") && game.phase == .battle {
            print("Palmkeep: \(id) \(face.parent?.name == "cardFace" ? "is on its card" : "is missing"), \(face.visualBounds(relativeTo: nil).extents)")
        }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let ack = docs.appendingPathComponent("ack-\(name)")
        let start = Date()
        while !FileManager.default.fileExists(atPath: ack.path), Date().timeIntervalSince(start) < timeout {
            try? await Task.sleep(for: .seconds(0.5))
        }
        try? FileManager.default.removeItem(at: ack)
        game.photoFreeze = false
    }

    /// Lends the game a hand, or both (the simulator has none): gloves on, so the pictures have something to show. Nil takes them
    /// away again.
    static func lend(left: HandPose? = nil, right: HandPose? = nil, to game: GameController) {
        game.tracking.injectHands(left: left, right: right)
        let worn = left != nil || right != nil
        if game.handGlowOn != worn { game.handGlowOn = worn }
    }

    /// Three crawlers find a hand held low over the board; then it's raised to look at.
    private static func crawlerShot(_ game: GameController) async {
        guard let board = game.board else { return }
        game.tracking.injectHandsAuthorized(true)
        let spot = SIMD3<Float>(0.07, 0, 0.12)
        let over = board.orientation(relativeTo: game.root)
        let low = HandPose(bent: SIMD3<Float>(20, 26, 16)).at(board.convert(position: spot + SIMD3<Float>(0, 0.06, 0), to: game.root), \.middleKnuckle, turn: over)
        lend(right: low, to: game)
        let pack = game.sendCrawlers(3)
        // (Your towers would have them first.)
        for c in pack { c.hp = 9999 }
        // Up over the edge first: until they're on the deck, that's where they're going.
        for _ in 0..<200 where pack.contains(where: { $0.inbound != nil }) { try? await Task.sleep(for: .seconds(0.05)) }
        for (k, c) in pack.enumerated() { c.position = spot + SIMD3<Float>(Float(k - 1) * 0.03, 0, -0.02) }
        // The first one brings up the film of how to get it off, for ten seconds.
        for _ in 0..<200 where game.clinging(to: 1).isEmpty { try? await Task.sleep(for: .seconds(0.05)) }
        try? await Task.sleep(for: .seconds(0.8))
        await shot("3g-shake-it-off", game)
        for _ in 0..<200 where game.clinging(to: 1).count < pack.filter(\.isAlive).count { try? await Task.sleep(for: .seconds(0.05)) }
        // Up in front of you, its back to you, fingers up and to the left.
        let (eye, look) = game.viewer()
        let right = simd_normalize(simd_cross(look, SIMD3<Float>(0, 1, 0)))
        let tilt = simd_quatf(angle: -0.35, axis: look) * simd_quatf(angle: 1.05, axis: right)
        let high = HandPose(bent: SIMD3<Float>(12, 18, 12)).at(eye + look * 0.42 + right * 0.1 - SIMD3<Float>(0, 0.04, 0), \.middleKnuckle, turn: tilt)
        for k in 1...20 {
            lend(right: low.blended(high, Float(k) / 20), to: game)
            try? await Task.sleep(for: .seconds(0.04))
        }
        // They spread out over it.
        try? await Task.sleep(for: .seconds(1.6))
        print("Palmkeep: \(game.clinging(to: 1).count) crawlers on the hand")
        await shot("3f-crawlers", game)
        lend(to: game)
        for c in pack where c.isAlive { game.kill(c, by: nil) }
        game.tracking.injectHandsAuthorized(false)
    }

    /// The slingshot drawn back between finger and thumb, on a robot, then its shockbot landing.
    private static func slingShots(_ game: GameController) async {
        guard let board = game.board,
              let target = game.spawn(.crusher, team: .enemy, at: SIMD3<Float>(0.05, 0, -0.02), cardLevel: 1).first else { return }
        target.stats.speed = 0
        game.buildSling()
        try? await Task.sleep(for: .seconds(0.8))
        func hold(_ p: SIMD3<Float>, closed: Bool, for seconds: Double) async {
            lend(right: .pinching(closed: closed).at(board.convert(position: p, to: game.root), \.pinchPoint, turn: board.orientation(relativeTo: game.root)), to: game)
            try? await Task.sleep(for: .seconds(seconds))
        }
        let rest = Layout.slingRest, back = game.slingDraw(for: target.position)
        await hold(rest, closed: false, for: 0.3)
        await hold(rest, closed: true, for: 0.3)
        for k in 1...8 { await hold(lerp(rest, back, Float(k) / 8), closed: true, for: 0.06) }
        await hold(back, closed: true, for: 0.4)
        await shot("3d-slingshot", game)
        await hold(back, closed: false, for: 0.1)
        for _ in 0..<40 where game.stats.shockbots > 0 && game.sling?.bots.contains(where: { $0.place == .air }) == true {
            try? await Task.sleep(for: .seconds(0.02))
        }
        try? await Task.sleep(for: .seconds(0.06))
        await shot("3e-shockbot-lands", game)
        lend(to: game)
    }

    /// Drops one of theirs down the arena's hole and waits until it's in sight below.
    private static func fall(_ game: GameController) async {
        guard let robot = game.spawn(.troopers, team: .enemy, at: SIMD3<Float>(0.02, 0, -0.09), cardLevel: 1, count: 1).first else { return }
        robot.stats.speed = 0
        game.disarm(robot)
        game.breakShield(robot)
        try? await Task.sleep(for: .seconds(0.7))
        guard game.depths != nil else { return }
        robot.position = SIMD3<Float>(0.004, 0, -0.004)
        game.dropIntoPit(robot)
        for _ in 0..<100 where robot.position.y > -0.035 && robot.state != .dead { try? await Task.sleep(for: .seconds(0.01)) }
    }

    /// The docks' open deck, Chrome Heights' gap and The Core's shaft, a robot of theirs just flicked in.
    private static func arenaShots(_ game: GameController) async {
        for (layout, name) in [(MapLayout.docks, "4i-docks"), (.heights, "4k-heights"), (.core, "4l-core")] {
            game.mapLayout = layout
            game.buildArena()
            await fall(game)
            await shot(name, game)
        }
    }

    /// Just the arenas, with a fight going on, and a boss.
    private static func arenas(_ game: GameController) async {
        begin(game)
        let pilot = Task { @MainActor in await autopilot(game) }
        try? await Task.sleep(for: .seconds(14))
        await arenaShots(game)
        game.spawnBoss(.overlord, at: SIMD3<Float>(0, 0, -0.2))
        try? await Task.sleep(for: .seconds(5))
        await shot("6-boss", game)
        pilot.cancel()
        print("PALMKEEP_SHOT done")
    }

    /// The panels and the tray: the brief, a base that's been hit, a card on its way down, a pause, the boss, and a win that
    /// brings a new card.
    private static func fight(_ game: GameController) async {
        try? await Task.sleep(for: .seconds(3))
        await shot("1-brief", game)
        game.boardSettingsOpen = true
        try? await Task.sleep(for: .seconds(0.8))
        await shot("1c-board", game)
        game.boardSettingsOpen = false
        game.tracking.injectHandsRefused(true)
        try? await Task.sleep(for: .seconds(1))
        await shot("1b-no-hands", game)
        game.tracking.injectHandsRefused(false)
        begin(game)
        let pilot = Task { @MainActor in await autopilot(game) }
        try? await Task.sleep(for: .seconds(14))
        pilot.cancel()
        for building in game.combatants where building.isBaseBuilding { building.hp *= building.team == .player ? 0.7 : 0.45 }
        try? await Task.sleep(for: .seconds(0.2))
        await shot("2-battle", game)
        game.energy = 10
        try? await Task.sleep(for: .seconds(0.8))
        if let i = (0..<4).first(where: { game.hand[$0]?.role == .unit }), let board = game.board {
            let home = GameController.cardHome(i), over = SIMD3<Float>(Layout.lanes[2] - 0.075, 0.09, 0.09)
            for k in 1...20 {
                game.dragCard(i, to: board.convert(position: lerp(home, over, Float(k) / 20), to: game.root))
                try? await Task.sleep(for: .seconds(0.04))
            }
            try? await Task.sleep(for: .seconds(0.5))
            await shot("2b-carry", game)
            game.cancelDrag()
        }
        game.pause()
        frame(game, .panel)
        try? await Task.sleep(for: .seconds(0.8))
        await shot("2c-pause", game)
        frame(game, .fight)
        game.resume()
        game.spawnBoss(.overlord, at: SIMD3<Float>(0, 0, -0.2))
        try? await Task.sleep(for: .seconds(5))
        await shot("6-boss", game)
        game.progress.unlocked.removeAll { $0 == game.level.unlocks }
        await win(game)
        await shot("7-victory", game)
        // The same on the last mission that's open, short of stars for the next district.
        let progress = game.progress
        game.progress.stars = [1: 1, 2: 1, 3: 1]
        placeForCamera(game, level: 4)
        begin(game)
        try? await Task.sleep(for: .seconds(Double(Tuning.countdown) + 1.5))
        await win(game)
        await shot("7b-shut", game)
        game.progress = progress
        game.startGauntlet()
        game.gauntlet?.advance()
        game.gauntlet?.advance()
        game.gauntlet?.augments = [.spareCell, .hardware, .hardware]
        game.prepareLevel(game.levelID)
        try? await Task.sleep(for: .seconds(2))
        await shot("8-gauntlet", game)
        begin(game)
        try? await Task.sleep(for: .seconds(Double(Tuning.countdown) + 1.5))
        await win(game)
        await shot("9-augments", game)
        print("PALMKEEP_SHOT done")
    }

    /// The first mission's lesson, step by step: drag a card, flick a robot, pull the slingshot back.
    private static func lesson(_ game: GameController) async {
        game.progress.tutorialDone = false
        // The simulator has no hands, and without them there's no flick to teach.
        game.tracking.injectHandsAuthorized(true)
        placeForCamera(game, level: 1)
        try? await Task.sleep(for: .seconds(2))
        await shot("tut-brief", game)
        begin(game)
        await light(at: 0.85, game)
        await shot("tut-card", game)
        await light(at: 1.35, game)
        await shot("tut-card-down", game)
        game.debugDeploy(slot: 0, at: SIMD3<Float>(Layout.lanes[1], 0, 0.16))
        await wait(1.8, game)
        await shot("tut-flick", game)
        if let robot = game.combatants.first(where: { $0.team == .enemy && $0.role == .unit && $0.isTargetable }) { game.tapFlick(robot) }
        await wait(1, game)
        await light(at: 1.02, game)
        await shot("tut-sling", game)
        await light(at: 1.38, game)
        await shot("tut-sling-go", game)
        if let robot = game.combatants.first(where: { $0.team == .enemy && $0.role == .unit && $0.isTargetable }) { game.shootBot(at: robot) }
        await wait(1.2, game)
        await shot("tut-core", game)
        print("PALMKEEP_SHOT done")
    }

    /// Until the lesson's light is this far through its round.
    private static func light(at t: Float, _ game: GameController) async {
        for _ in 0..<4000 {
            let now = game.tutorialClock.truncatingRemainder(dividingBy: Lesson.seconds)
            if game.tutorialClock > 0, now >= t, now < t + 0.15 { return }
            try? await Task.sleep(for: .seconds(0.005))
        }
    }

    /// Every blast and burst, with the world stopped at just the right moment.
    private static func blasts(_ game: GameController) async {
        game.ai.enabled = false
        begin(game)
        try? await Task.sleep(for: .seconds(Double(Tuning.countdown) + 2))
        func pass(_ seconds: Float) {
            for _ in 0..<Int(seconds * 90) {
                game.effects.update(dt: 1.0 / 90)
                game.depths?.tick(dt: 1.0 / 90, eye: game.effects.eye)
            }
        }
        func still(_ name: String, _ steps: [(after: Float, act: () -> Void)], then rest: Float) async {
            // What the last picture set off comes to its end first: a tower's wreck, say.
            pass(1)
            game.effects.clear()
            game.photoFreeze = true
            game.effects.eye = game.local(game.viewer().eye)
            for step in steps + [(rest, {})] {
                pass(step.after)
                step.act()
            }
            try? await Task.sleep(for: .seconds(0.4))
            await shot(name, game)
        }
        let fx = game.effects
        // Every picture on a card of its own, and above it at a quarter of its strength: a missing one shows at once.
        let cards = Entity()
        for (k, sprite) in Sprite.allCases.enumerated() {
            for (up, strength) in [(Float(0), Float(1)), (0.085, 0.25)] {
                guard let material = Sprites.material(sprite, tint: .white, step: Sprites.step(strength)) else { continue }
                Models.add(cards, Sprites.card(sprite, frame: sprite.frames / 7), material,
                           at: SIMD3<Float>(Float(k % 5) * 0.09 - 0.18, up + (sprite == .beam ? 0.01 : 0.05), k < 5 ? -0.05 : 0.15),
                           scale: SIMD3<Float>(repeating: 0.08))
            }
        }
        game.board?.addChild(cards)
        try? await Task.sleep(for: .seconds(0.4))
        await shot("fx-cards", game)
        cards.removeFromParent()
        // One blast at five ages, the oldest on the left.
        await still("fx-blast", (0..<5).map { k in
            (after: k == 0 ? 0 : [0.3, 0.25, 0.2, 0.12][k - 1], act: { fx.explosion(at: SIMD3<Float>(Float(k) * 0.095 - 0.19, 0.02, 0.09), size: 0.022, color: Palette.red) })
        }, then: 0.06)
        await still("fx-powers", [
            (0, { fx.orbitalWarning(at: SIMD3<Float>(0.13, 0, 0.12), radius: 0.06, delay: 0.75, color: Palette.cyan) }),
            (0.5, { fx.empBurst(at: SIMD3<Float>(-0.12, 0, -0.12), radius: 0.07, color: Palette.cyan) }),
            (0.05, { fx.orbitalHit(at: SIMD3<Float>(0.12, 0, -0.12), radius: 0.06, color: Palette.red) }),
            (0.05, { fx.beamIn(at: SIMD3<Float>(-0.13, 0, 0.12), color: Palette.cyan) }),
            (0.02, {
                fx.muzzle(at: SIMD3<Float>(-0.03, 0.03, 0.1), color: Palette.cyan)
                fx.impact(at: SIMD3<Float>(0.03, 0.03, 0.1), color: Palette.red)
            }),
        ], then: 0.03)
        // The rest is in The Core, first a robot's end in its reactor.
        game.mapLayout = .core
        game.buildArena()
        await still("fx-reactor", [(0, { game.depths?.burst(at: SIMD3<Float>(0, -Tuning.reactorDepth, 0), size: 0.024) })], then: 0.16)
        if let tower = game.combatants.first(where: { $0.team == .enemy && $0.isBaseBuilding && $0.role != .core }) {
            await still("fx-tower", [(0, { game.damage(tower, tower.hp + 1, from: nil, team: .player) })], then: 0.14)
            await still("fx-wreck", [(0, { fx.smoke(at: tower.position) }), (0.5, { fx.smoke(at: tower.position) }), (0.5, { fx.smoke(at: tower.position) })], then: 0.5)
        }
        if let boss = game.spawnBoss(.overlord, at: SIMD3<Float>(0, 0, -0.12)) {
            // On its feet, not still on its way down.
            for _ in 0..<40 where boss.state == .spawning { try? await Task.sleep(for: .seconds(0.25)) }
            await still("fx-boss", [(0, { game.kill(boss, by: nil) })], then: 0.95)
        }
        if let core = game.combatants.first(where: { $0.team == .enemy && $0.role == .core }) {
            await still("fx-core", [(0, { game.damage(core, core.hp + 1, from: nil, team: .player) })], then: 0.42)
        }
        print("PALMKEEP_SHOT done")
    }

    /// Their core goes down; the results come up after the slow-motion beat, then the three stars land.
    static func win(_ game: GameController) async {
        if let core = game.combatants.first(where: { $0.team == .enemy && $0.role == .core }) {
            game.damage(core, core.hp + 1, from: nil, team: .player)
        }
        try? await Task.sleep(for: .seconds(3))
        frame(game, .panel)
        try? await Task.sleep(for: .seconds(4))
    }

    /// What your hands do. The simulator has none, so it's lent some.
    private static func handShots(_ game: GameController) async {
        await slingShots(game)
        // (Its first-time hint would show behind the cards on your arm.)
        for p in game.popups where p.style == .hint { game.removePopup(p.id) }
        frame(game, .hands)
        defer { frame(game, .fight) }
        // The gloves: a hand loaded and charged, over your half.
        if let board = game.board {
            let at = board.convert(position: SIMD3<Float>(0.03, 0.08, 0.1), to: game.root)
            lend(right: .flicking.at(at, \.thumbTip, turn: board.orientation(relativeTo: game.root)), to: game)
            game.hands[1].middle.loaded = true
            game.hands[1].middle.heldTime = Tuning.flickChargeTime + 0.1
            try? await Task.sleep(for: .seconds(0.3))
            await shot("3b-gloves", game)
            // Your cards on your arm (an option): lend it a left forearm, raised in front of you.
            game.cardsOnArm = true
            game.tracking.injectHandsAuthorized(true)
            let (eye, look) = game.viewer()
            var right = simd_cross(look, SIMD3<Float>(0, 1, 0))
            right = simd_length(right) > 1e-4 ? simd_normalize(right) : SIMD3<Float>(1, 0, 0)
            // Low in your view and a little left, like a forearm raised to read it.
            let mid = eye + look * 0.45 - right * 0.06 - SIMD3<Float>(0, 0.1, 0)
            // The hand in line with the forearm, its back up and to you.
            let up = simd_normalize(SIMD3<Float>(0, 0.5, 0) - look)
            var arm = HandPose(bent: SIMD3<Float>(8, 14, 10)).mirrored
                .at(mid + right * 0.12, \.wrist, turn: basisRotation(x: simd_cross(right, up), y: up, z: -right))
            arm.forearm = mid - right * 0.12
            lend(left: arm, to: game)
            try? await Task.sleep(for: .seconds(0.6))
            await shot("3c-arm-deck", game)
            lend(to: game)
            game.tracking.injectHandsAuthorized(false)
            game.cardsOnArm = false
            // Last: they leave smoke round the hand.
            await crawlerShot(game)
        }
    }

    /// Just the hands, over a fight that's going on.
    private static func handsOnly(_ game: GameController) async {
        begin(game)
        let pilot = Task { @MainActor in await autopilot(game) }
        for _ in 0..<600 where (game.countdown ?? 0) > 2 { try? await Task.sleep(for: .seconds(0.05)) }
        try? await Task.sleep(for: .seconds(0.4))
        await shot("2a-countdown", game)
        // Past it, and its words.
        await wait(1, game)
        await handShots(game)
        pilot.cancel()
        print("PALMKEEP_SHOT done")
    }

    private static func showcase(_ game: GameController) async {
        try? await Task.sleep(for: .seconds(3))
        await shot("1-brief", game)
        begin(game)
        let pilot = Task { @MainActor in await autopilot(game) }
        try? await Task.sleep(for: .seconds(16))
        // A ship for each side, so the battle shot shows the air war too.
        _ = game.spawn(.gunship, team: .player, at: SIMD3<Float>(Layout.lanes[2], 0, 0.12), cardLevel: 1)
        _ = game.spawn(.gunship, team: .enemy, at: SIMD3<Float>(Layout.lanes[0], 0, -0.14), cardLevel: 1)
        try? await Task.sleep(for: .seconds(6))
        await shot("2-battle", game)
        // A robot mid-flick (send one in if none is on the board right now).
        if !game.combatants.contains(where: { $0.team == .enemy && $0.role == .unit && $0.isTargetable && !$0.stats.heavy }) {
            _ = game.spawn(.scrappers, team: .enemy, at: SIMD3<Float>(Layout.lanes[0], 0, 0.02), cardLevel: 1, count: 2)
            try? await Task.sleep(for: .seconds(1))
        }
        if let robot = game.combatants.first(where: { $0.team == .enemy && $0.role == .unit && $0.isTargetable && !$0.stats.heavy }) {
            game.flickCharges = 3
            game.tapFlick(robot)
            await wait(0.3, game)
            await shot("3-flick", game)
        }
        await handShots(game)
        try? await Task.sleep(for: .seconds(8))
        if !game.combatants.contains(where: { $0.team == .enemy && $0.isTargetable && $0.role == .unit }) {
            _ = game.spawn(.troopers, team: .enemy, at: SIMD3<Float>(Layout.lanes[2], 0, -0.05), cardLevel: 1, count: 3)
            try? await Task.sleep(for: .seconds(1))
        }
        if let target = game.combatants.filter({ $0.team == .enemy && $0.isTargetable && $0.role == .unit }).max(by: { $0.position.z < $1.position.z }) {
            game.cast(.orbital, team: .player, at: target.position.flat, cardLevel: 2)
            await wait(0.83, game)
            await shot("4-orbital", game)
        }
        // A supply crate landing on the midline.
        if game.supply == nil { game.nextSupply = game.battleTime }
        for _ in 0..<30 where game.supply?.landed != true { try? await Task.sleep(for: .seconds(0.1)) }
        try? await Task.sleep(for: .seconds(0.4))
        if game.supply != nil { await shot("4b-supply", game) }
        // Hover traffic: a lit lane, and a car halfway through it scattering a squad of theirs.
        game.endEvent()
        _ = game.spawn(.troopers, team: .enemy, at: SIMD3<Float>(0.06, 0, -0.04), cardLevel: 1, count: 3)
        game.startEvent(.traffic)
        game.traffic = [TrafficRun(z: -0.04, way: 1, start: 0)]
        await wait(Tuning.trafficWarning + Tuning.trafficCross * 0.6, game)
        await shot("4n-traffic", game)
        game.endEvent()
        // A wall breach on the wall behind their base, caught as it finishes opening, with its
        // robots coming up the tunnel: the portal in the real renderer.
        if game.breach == nil {
            if let back = game.room.walls.first(where: { $0.normal.z > 0.9 }) { game.room.walls = [back] }
            game.openBreach()
            await wait(Tuning.breachWarning * 0.35 + Tuning.portalOpen + 0.5, game)
            await shot("4d-breach", game)
        }
        // A sniper on its perch (furniture ARKit found, or crates beside the board), aiming.
        if game.nest == nil {
            game.placeNest()
            try? await Task.sleep(for: .seconds(2.5))
            await shot("4e-sniper", game)
        }
        // A tough robot knocked off the table's right edge climbs back on its grappling hook:
        // caught near the top of the cable, with the hook bitten into the lip (lower down, the
        // simulator room's sofa hides it).
        if let tough = game.spawn(.troopers, team: .enemy, at: SIMD3<Float>(Layout.halfWidth - 0.02, 0, -0.12), cardLevel: 1, count: 1).first {
            // Up their end of the right edge.
            tough.stats.speed = 0
            tough.elite = true
            game.disarm(tough)
            game.breakShield(tough)
            // The simulator's stand-in table runs past the board, so a robot knocked off lands on
            // it; with the board at the table's edge (as on most real tables) it drops to the floor.
            game.room.table = nil
            try? await Task.sleep(for: .seconds(0.5))
            game.launch(tough, along: SIMD3<Float>(1, 0, 0), power: 2.4)
            // isAlive is false while it falls, so wait on its state: until it's reeling up near the
            // lip, or climbing over it, or gone.
            for _ in 0..<200 {
                if (tough.hook?.phase == .zip && tough.position.y > -0.12) || tough.hook?.phase == .mantle || tough.state == .dead { break }
                try? await Task.sleep(for: .seconds(0.05))
            }
            print("Palmkeep: climb \(tough.hook.map { "\($0.phase)" } ?? "none"), \(tough.state), alive \(tough.isAlive), at \(tough.position)")
            await shot("4m-climb", game)
        }
        // The same fight with just the lanes, then with nothing drawn: straight on the table.
        game.boardLook = .lanes
        try? await Task.sleep(for: .seconds(0.5))
        await shot("4f-lanes", game)
        game.boardLook = .none
        try? await Task.sleep(for: .seconds(0.5))
        await shot("4g-no-board", game)
        game.boardLook = .board
        // A buzzsaw rolling into their robots.
        _ = game.spawn(.troopers, team: .enemy, at: SIMD3<Float>(Layout.lanes[1], 0, -0.02), cardLevel: 1, count: 3)
        await wait(0.7, game)
        game.cast(.buzzsaw, team: .player, at: SIMD3<Float>(Layout.lanes[1], 0, 0.1), cardLevel: 3)
        await wait(0.38, game)
        await shot("4h-buzzsaw", game)
        await arenaShots(game)
        // Take a turret for the banner.
        if let tower = game.combatants.first(where: { $0.team == .enemy && $0.isBaseBuilding && $0.role != .core && $0.isAlive }) {
            game.damage(tower, tower.hp + 1, from: nil, team: .player)
            await wait(0.3, game)
            await shot("5-turret-down", game)
        }
        for _ in 0..<30 where !game.bossSpawned { try? await Task.sleep(for: .seconds(1)) }
        try? await Task.sleep(for: .seconds(5))
        await shot("6-boss", game)
        pilot.cancel()
        await win(game)
        await shot("7-victory", game)
        // The Gauntlet: round three's brief, with its protocol.
        game.startGauntlet()
        game.gauntlet?.advance()
        game.gauntlet?.advance()
        game.gauntlet?.augments = [.spareCell, .hardware, .hardware]
        game.prepareLevel(game.levelID)
        try? await Task.sleep(for: .seconds(2))
        await shot("8-gauntlet", game)
        // Win the round for the augment draft.
        begin(game)
        try? await Task.sleep(for: .seconds(Double(Tuning.countdown) + 1.5))
        await win(game)
        await shot("9-augments", game)
        // Last Stand: its brief, then wave 5 coming through the gate.
        game.startSiege()
        try? await Task.sleep(for: .seconds(2))
        await shot("10-last-stand", game)
        begin(game)
        try? await Task.sleep(for: .seconds(Double(Tuning.countdown) + 0.5))
        game.siege?.wave = 5
        game.siege?.cleared = 4
        let defender = Task { await autopilot(game) }
        try? await Task.sleep(for: .seconds(Double(Siege.firstWave) + 9))
        await shot("10b-last-stand-wave", game)
        defender.cancel()
        // Last, Neon City round the launcher (LauncherView takes that shot), then a second fight.
        if let finish = finishInCity {
            cityPending = true
            finish()
        } else {
            print("PALMKEEP_SHOT done")
        }
    }
}

extension GameController {
    /// Demo autopilot: plays a hand card as if dropped at `p`.
    func debugDeploy(slot i: Int, at p: SIMD3<Float>) {
        guard let slot = cards[i] else { return }
        slot.carried = SIMD3<Float>(p.x, 0.04, p.z)
        activeSlot = i
        dropCard(i)
    }
}
extension HandPose {
    /// A grown right hand for the simulator's pictures, all its joints where ARKit would have them: its wrist at the origin, palm
    /// down, fingers away from you (-z). `bent`: how far a finger's three joints are, from the knuckle out (degrees); `but`: other
    /// bends for some of them (0 the index finger ... 3 the little one). `thumb`: where its tip is, if not beside the hand.
    init(bent: SIMD3<Float> = SIMD3<Float>(16, 22, 14), but: [Int: SIMD3<Float>] = [:], thumb: SIMD3<Float>? = nil) {
        let mm: Float = 0.001
        let knuckles: [SIMD3<Float>] = [SIMD3<Float>(-24, 2, -92), SIMD3<Float>(-3, 4, -95), SIMD3<Float>(16, 2.5, -89), SIMD3<Float>(33, -1, -78)]
        let bones: [SIMD3<Float>] = [SIMD3<Float>(44, 26, 24), SIMD3<Float>(48, 30, 25), SIMD3<Float>(45, 28, 25), SIMD3<Float>(35, 21, 22)]
        let spread: [Float] = [7, 1, -5, -12]
        let fingers = (0..<4).map { finger in
            var joint = knuckles[finger], down: Float = 0
            var chain = [joint * mm]
            for k in 0..<3 {
                down += (but[finger] ?? bent)[k] * .pi / 180
                joint += simd_quatf(angle: spread[finger] * .pi / 180, axis: SIMD3<Float>(0, 1, 0)).act(SIMD3<Float>(0, -sin(down), -cos(down))) * bones[finger][k]
                chain.append(joint * mm)
            }
            return chain
        }
        let base = SIMD3<Float>(-20, -7, -20) * mm
        var thumbChain = [base, base + SIMD3<Float>(-26, -11, -33) * mm, base + SIMD3<Float>(-41, -16, -60) * mm, base + SIMD3<Float>(-50, -19, -85) * mm]
        if let thumb {
            let far = thumb - base, side = SIMD3<Float>(-0.8, -0.35, -0.25)
            let out = simd_normalize(side - far * (simd_dot(side, far) / simd_dot(far, far))) * mm
            thumbChain = [base, base + far * 0.42 + out * 17, base + far * 0.74 + out * 15, thumb]
        }
        wrist = .zero
        (indexKnuckle, middleKnuckle, ringKnuckle, littleKnuckle) = (fingers[0][0], fingers[1][0], fingers[2][0], fingers[3][0])
        (thumbTip, indexTip, middleTip, ringTip, littleTip) = (thumbChain[3], fingers[0][3], fingers[1][3], fingers[2][3], fingers[3][3])
        // The elbow, lower and a little out to the side.
        forearm = SIMD3<Float>(0.04, -0.07, 0.225)
        outline = [[wrist] + thumbChain, [wrist] + fingers[0], fingers[1], fingers[2], [wrist] + fingers[3], fingers.map { $0[0] }]
    }

    /// The middle finger held back by the thumb, its nail on the thumb's pad.
    static var flicking: HandPose {
        HandPose(but: [0: SIMD3<Float>(8, 16, 8), 1: SIMD3<Float>(66, 66, 40)], thumb: SIMD3<Float>(-0.006, -0.077, -0.076))
    }

    /// And just let go.
    static var flicked: HandPose {
        HandPose(but: [0: SIMD3<Float>(8, 16, 8), 1: SIMD3<Float>(6, 8, 5)], thumb: SIMD3<Float>(-0.030, -0.060, -0.090))
    }

    /// A fist, the thumb across the fingers.
    static var fist: HandPose { HandPose(bent: SIMD3<Float>(74, 80, 46), thumb: SIMD3<Float>(-0.006, -0.056, -0.100)) }

    /// Thumb and index finger round something small, or just open over it.
    static func pinching(closed: Bool) -> HandPose {
        closed ? HandPose(but: [0: SIMD3<Float>(46, 50, 30)], thumb: SIMD3<Float>(-0.025, -0.052, -0.121))
            : HandPose(but: [0: SIMD3<Float>(22, 28, 16)], thumb: SIMD3<Float>(-0.048, -0.056, -0.101))
    }

    /// The other hand.
    var mirrored: HandPose { map { SIMD3<Float>(-$0.x, $0.y, $0.z) } }

    /// This hand turned, and put with one of its points at `p`.
    func at(_ p: SIMD3<Float>, _ point: KeyPath<HandPose, SIMD3<Float>>, turn: simd_quatf) -> HandPose {
        let from = self[keyPath: point]
        return map { p + turn.act($0 - from) }
    }

    /// On its way from this pose to another.
    func blended(_ other: HandPose, _ t: Float) -> HandPose {
        var pose = self
        for joint in HandPose.joints { pose[keyPath: joint] = lerp(self[keyPath: joint], other[keyPath: joint], t) }
        if let a = forearm, let b = other.forearm { pose.forearm = lerp(a, b, t) }
        pose.outline = zip(outline, other.outline).map { zip($0, $1).map { lerp($0, $1, t) } }
        return pose
    }

    private static let joints: [WritableKeyPath<HandPose, SIMD3<Float>>] = [\.wrist, \.thumbTip, \.indexTip, \.middleTip, \.ringTip, \.littleTip,
                                                                            \.indexKnuckle, \.middleKnuckle, \.ringKnuckle, \.littleKnuckle]

    /// Every joint put through `f`.
    func map(_ f: (SIMD3<Float>) -> SIMD3<Float>) -> HandPose {
        var pose = self
        for joint in HandPose.joints { pose[keyPath: joint] = f(self[keyPath: joint]) }
        pose.forearm = forearm.map(f)
        pose.outline = outline.map { $0.map(f) }
        return pose
    }
}

#endif
