#if DEBUG
import Foundation
import RealityKit
import simd

/// Debug-only autopilot for unattended runs (CI screenshots in the visionOS simulator).
/// `-demo` enters, places the board and plays a battle on its own. `-demo showcase` stages App
/// Store screenshots: it freezes each moment and prints `PALMKEEP_SHOT <name>`, which the CI job
/// waits for before it captures the screen.
@MainActor
enum Demo {
    static var enabled: Bool { ProcessInfo.processInfo.arguments.contains("-demo") }
    static var isShowcase: Bool { enabled && stage == "showcase" }
    /// The showcase then closes the fight (this): the launcher takes a shot of Neon City and plays again.
    static var finishInCity: (() -> Void)?
    static var cityPending = false
    static var launcherShotsTaken = false
    private static var stage: String {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-demo"), i + 1 < args.count else { return "battle" }
        return args[i + 1]
    }
    private static var started = false

    static func run(_ game: GameController) async {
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
        await Art.preload()
        for name in ArtClips.table.keys.sorted() {
            if let model = Art.instance(name) { _ = Puppet(model, name: name) } else { print("Palmkeep: \(name) missing") }
        }
        print("Palmkeep demo: \(Art.loadedCount)/\(Art.names.count) models loaded")
        fillProgress(game)
        placeForCamera(game)
        if stage == "showcase" {
            await showcase(game)
            return
        }
        try? await Task.sleep(for: .seconds(6))
        game.startBattle()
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

    /// Level 8 on a board the simulator's camera can see all of.
    private static func placeForCamera(_ game: GameController) {
        game.choose(level: 8)
        game.placeInFront()
        guard let board = game.board else { return }
        // The simulator camera can't look down at a table: tip the board toward it.
        // The simulator has a head pose, so the board landed 0.55 m below eye level and close:
        // lift it and push it out so the camera, which looks level, sees all of it.
        board.position += board.convert(direction: SIMD3<Float>(0, 0, -0.65), to: board.parent) + SIMD3<Float>(0, 0.3, 0)
        board.orientation = simd_quatf(angle: 0.62, axis: SIMD3<Float>(1, 0, 0)) * board.orientation
        board.scale = SIMD3<Float>(repeating: 0.9)
    }

    /// Another fight after a visit to the menu: every model has left the scene and come back by now.
    private static func secondFight(_ game: GameController) async {
        try? await Task.sleep(for: .seconds(2))
        placeForCamera(game)
        try? await Task.sleep(for: .seconds(3))
        game.startBattle()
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

    /// Plays your cards and flicks robots, like a decent player would.
    private static func autopilot(_ game: GameController) async {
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
                guard let card = game.hand[i], game.energyShown >= Double(card.cost) else { continue }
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
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let ack = docs.appendingPathComponent("ack-\(name)")
        let start = Date()
        while !FileManager.default.fileExists(atPath: ack.path), Date().timeIntervalSince(start) < timeout {
            try? await Task.sleep(for: .seconds(0.5))
        }
        try? FileManager.default.removeItem(at: ack)
        game.photoFreeze = false
    }

    /// A rock pinched out of the bin and lined up with a robot, then on its way.
    private static func rockShots(_ game: GameController) async {
        guard let board = game.board else { return }
        let target = game.spawn(.crusher, team: .enemy, at: SIMD3<Float>(0.05, 0, 0), cardLevel: 1).first
        target?.stats.speed = 0
        game.refillRocks()
        game.handGlowOn = true
        try? await Task.sleep(for: .seconds(0.8))
        func hold(_ p: SIMD3<Float>, pinching: Bool, for seconds: Double) async {
            game.tracking.injectHands(left: nil, right: HandPose(demoPinchAt: p, closed: pinching))
            try? await Task.sleep(for: .seconds(seconds))
        }
        let bin = board.convert(position: Layout.rockCradle(1), to: nil)
        await hold(bin, pinching: false, for: 0.3)
        await hold(bin, pinching: true, for: 0.3)
        if let target {
            // Between your eyes and the robot, low enough to see both.
            let eye = game.viewer().eye
            let at = eye + (board.convert(position: target.aimPoint, to: nil) - eye) * 0.42 - SIMD3<Float>(0, 0.035, 0)
            for k in 1...8 { await hold(lerp(bin, at, Float(k) / 8), pinching: true, for: 0.06) }
            await hold(at, pinching: true, for: 0.35)
            await shot("3d-rock", game)
        }
        if let rock = game.rock(inHand: 1) {
            game.throwRock(rock, velocity: board.convert(direction: SIMD3<Float>(0, 0.3, -2), to: nil), charge: 1)
            try? await Task.sleep(for: .seconds(0.14))
            await shot("3e-rock-thrown", game)
        }
        game.handGlowOn = false
        game.tracking.injectHands(left: nil, right: nil)
    }

    private static func showcase(_ game: GameController) async {
        try? await Task.sleep(for: .seconds(3))
        await shot("1-brief", game)
        game.startBattle()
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
            try? await Task.sleep(for: .seconds(0.35))
            await shot("3-flick", game)
        }
        // The gloves: the simulator has no hands, so lend it one, loaded and charged, over your half.
        if let board = game.board {
            let at = board.convert(position: SIMD3<Float>(0.1, 0.09, 0.22), to: nil)
            game.tracking.injectHands(left: nil, right: HandPose(demoAt: at, loaded: true))
            game.hands[1].middle.loaded = true
            game.hands[1].middle.heldTime = Tuning.flickChargeTime + 0.1
            try? await Task.sleep(for: .seconds(0.3))
            await shot("3b-gloves", game)
            await rockShots(game)
            // Your cards on your arm: lend it a left forearm, raised in front of you.
            game.tracking.injectHandsAuthorized(true)
            let (eye, look) = game.viewer()
            var right = simd_cross(look, SIMD3<Float>(0, 1, 0))
            right = simd_length(right) > 1e-4 ? simd_normalize(right) : SIMD3<Float>(1, 0, 0)
            // Low in your view and a little left, like a forearm raised to read it.
            let mid = eye + look * 0.45 - right * 0.06 - SIMD3<Float>(0, 0.1, 0)
            var arm = HandPose(demoAt: mid + right * 0.16, loaded: false)
            arm.wrist = mid + right * 0.11
            arm.forearm = mid - right * 0.11
            arm.middleKnuckle = arm.wrist + right * 0.08
            for _ in 0..<12 {
                game.tracking.injectHands(left: arm, right: nil)
                try? await Task.sleep(for: .seconds(0.05))
            }
            await shot("3c-arm-deck", game)
            game.tracking.injectHands(left: nil, right: nil)
            game.tracking.injectHandsAuthorized(false)
        }
        try? await Task.sleep(for: .seconds(8))
        if !game.combatants.contains(where: { $0.team == .enemy && $0.isTargetable && $0.role == .unit }) {
            _ = game.spawn(.troopers, team: .enemy, at: SIMD3<Float>(Layout.lanes[2], 0, -0.05), cardLevel: 1, count: 3)
            try? await Task.sleep(for: .seconds(1))
        }
        if let target = game.combatants.filter({ $0.team == .enemy && $0.isTargetable && $0.role == .unit }).first {
            game.cast(.orbital, team: .player, at: target.position.flat, cardLevel: 2)
            try? await Task.sleep(for: .seconds(0.85))
            await shot("4-orbital", game)
        }
        // A supply crate landing on the midline.
        if game.supply == nil { game.nextSupply = game.battleTime }
        for _ in 0..<30 where game.supply?.landed != true { try? await Task.sleep(for: .seconds(0.1)) }
        try? await Task.sleep(for: .seconds(0.4))
        if game.supply != nil { await shot("4b-supply", game) }
        // A grid event: the laser wall halfway across the board.
        game.startEvent(.laser)
        try? await Task.sleep(for: .seconds(Double(Tuning.laserWarning + Tuning.laserSweep * 0.45)))
        await shot("4c-laser", game)
        // Hover traffic: a lit lane, and a car halfway through it scattering a squad of theirs.
        game.endEvent()
        _ = game.spawn(.troopers, team: .enemy, at: SIMD3<Float>(0.06, 0, -0.04), cardLevel: 1, count: 3)
        game.startEvent(.traffic)
        game.traffic = [TrafficRun(z: -0.04, way: 1, start: 0)]
        try? await Task.sleep(for: .seconds(Double(Tuning.trafficWarning + Tuning.trafficCross * 0.6)))
        await shot("4n-traffic", game)
        game.endEvent()
        // A wall breach on the wall behind their base, caught as it finishes opening, with its
        // robots coming up the tunnel: the portal in the real renderer.
        if game.breach == nil {
            if let back = game.room.walls.first(where: { $0.normal.z > 0.9 }) { game.room.walls = [back] }
            game.openBreach()
            try? await Task.sleep(for: .seconds(Double(Tuning.breachWarning * 0.35 + Tuning.portalOpen + 0.5)))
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
            // Up their end of the right edge, clear of Shutter Row's midline hatches (one swallowed it).
            tough.stats.speed = 0
            tough.elite = true
            tough.bomb = false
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
        try? await Task.sleep(for: .seconds(0.7))
        game.cast(.buzzsaw, team: .player, at: SIMD3<Float>(Layout.lanes[1], 0, 0.1), cardLevel: 3)
        try? await Task.sleep(for: .seconds(0.38))
        await shot("4h-buzzsaw", game)
        // The maps: The Canal, Twin Shafts' hazard rims, Shutter Row mid-swap, then the Grinder's belt.
        for (layout, name, clock) in [(MapLayout.canal, "4k-canal", Float(0)), (.twinShafts, "4l-twin-shafts", 0),
                                      (.shutters, "4i-shutters", Tuning.shutterHalf - 0.2), (.grinder, "4j-grinder", 2)] {
            game.board?.children.filter { ["pit", "belt", "canal"].contains($0.name) }.forEach { $0.removeFromParent() }
            game.mapLayout = layout
            game.buildPits()
            game.mapClock = clock
            try? await Task.sleep(for: .seconds(0.4))
            await shot(name, game)
        }
        // Take a turret for the banner.
        if let tower = game.combatants.first(where: { $0.team == .enemy && $0.isBaseBuilding && $0.role != .core && $0.isAlive }) {
            game.damage(tower, tower.hp + 1, from: nil, team: .player)
            try? await Task.sleep(for: .seconds(0.4))
            await shot("5-turret-down", game)
        }
        for _ in 0..<30 where !game.bossSpawned { try? await Task.sleep(for: .seconds(1)) }
        try? await Task.sleep(for: .seconds(5))
        await shot("6-boss", game)
        pilot.cancel()
        if let core = game.combatants.first(where: { $0.team == .enemy && $0.role == .core }) {
            game.damage(core, core.hp + 1, from: nil, team: .player)
        }
        // The results come up after the slow-motion beat; then the three stars land.
        try? await Task.sleep(for: .seconds(7))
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
        game.startBattle()
        try? await Task.sleep(for: .seconds(Double(Tuning.countdown) + 1.5))
        if let core = game.combatants.first(where: { $0.team == .enemy && $0.role == .core }) {
            game.damage(core, core.hp + 1, from: nil, team: .player)
        }
        try? await Task.sleep(for: .seconds(4.5))
        await shot("9-augments", game)
        // Last Stand: its brief, then wave 5 coming through the gate.
        game.startSiege()
        try? await Task.sleep(for: .seconds(2))
        await shot("10-last-stand", game)
        game.startBattle()
        try? await Task.sleep(for: .seconds(Double(Tuning.countdown) + 0.5))
        game.siege?.wave = 5
        game.siege?.cleared = 4
        let defender = Task { await autopilot(game) }
        try? await Task.sleep(for: .seconds(Double(Siege.firstWave) + 9))
        await shot("10b-last-stand-wave", game)
        defender.cancel()
        // Last, Neon City round the launcher (ContentView takes that shot), then a second fight.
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
    /// A hand for the simulator's screenshots: palm down, fingers away from you, fingertips around `p`.
    init(demoAt p: SIMD3<Float>, loaded: Bool) {
        wrist = p + SIMD3<Float>(0, 0.05, 0.12)
        indexKnuckle = p + SIMD3<Float>(-0.02, 0.03, 0.07)
        middleKnuckle = p + SIMD3<Float>(0, 0.03, 0.07)
        ringKnuckle = p + SIMD3<Float>(0.015, 0.03, 0.07)
        littleKnuckle = p + SIMD3<Float>(0.03, 0.03, 0.065)
        thumbTip = p + SIMD3<Float>(-0.03, 0.005, 0.02)
        indexTip = p + SIMD3<Float>(-0.03, 0.01, -0.03)
        middleTip = loaded ? thumbTip + SIMD3<Float>(0.006, 0, -0.008) : p + SIMD3<Float>(0, 0, -0.035)
        ringTip = ringKnuckle + SIMD3<Float>(0, -0.04, -0.03)
        littleTip = littleKnuckle + SIMD3<Float>(0, -0.035, -0.025)
        drawOutline()
    }

    /// The same hand with thumb and index finger round `p` (`closed`), or just open over it.
    init(demoPinchAt p: SIMD3<Float>, closed: Bool) {
        self.init(demoAt: p + SIMD3<Float>(0.03, -0.012, 0.0), loaded: false)
        let gap: Float = closed ? 0.009 : 0.03
        thumbTip = p + SIMD3<Float>(0, -gap, 0.004)
        indexTip = p + SIMD3<Float>(0, gap, -0.004)
        drawOutline()
    }

    /// The bones between the joints above.
    private mutating func drawOutline() {
        func mid(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ t: Float) -> SIMD3<Float> { a + (b - a) * t }
        let thumbBase = mid(wrist, thumbTip, 0.3)
        outline = [
            [wrist, thumbBase, mid(thumbBase, thumbTip, 0.4), mid(thumbBase, thumbTip, 0.75), thumbTip],
            [wrist, indexKnuckle, mid(indexKnuckle, indexTip, 0.4), mid(indexKnuckle, indexTip, 0.72), indexTip],
            [middleKnuckle, mid(middleKnuckle, middleTip, 0.45) + SIMD3<Float>(0, 0.012, 0), mid(middleKnuckle, middleTip, 0.75) + SIMD3<Float>(0, 0.008, 0), middleTip],
            [ringKnuckle, mid(ringKnuckle, ringTip, 0.4), mid(ringKnuckle, ringTip, 0.72), ringTip],
            [wrist, littleKnuckle, mid(littleKnuckle, littleTip, 0.4), mid(littleKnuckle, littleTip, 0.72), littleTip],
            [indexKnuckle, middleKnuckle, ringKnuckle, littleKnuckle],
        ]
    }
}

#endif
