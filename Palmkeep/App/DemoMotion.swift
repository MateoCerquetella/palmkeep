#if DEBUG
import Foundation
import RealityKit
import simd

/// `-demo motion`: the game as it moves. The simulator needs seconds for a picture, so the whole world, clips and all, runs that much
/// slower (`-pace`), and preview.yml photographs it as fast as it can: every thirtieth of a second of it, or so. What's printed says
/// which pictures are of what.
extension Demo {
    static func motion(_ game: GameController) async {
        game.ai.enabled = false
        begin(game)
        game.bareForCamera = true
        try? await Task.sleep(for: .seconds(Double(Tuning.countdown) + 2))
        await bossesMove(game)
        await handsMove(game)
        // A fight, from your seat.
        game.bareForCamera = false
        frame(game, .fight)
        await stage(.docks, game)
        game.ai.enabled = true
        let pilot = Task { @MainActor in await autopilot(game) }
        try? await Task.sleep(for: .seconds(15))
        pilot.cancel()
        await film("fight", 5, game)
        // Their core goes up, and then all that ran on it.
        game.ai.enabled = false
        game.bareForCamera = true
        await stage(.docks, game)
        let mine = send(.crusher, .player, at: SIMD3<Float>(0.06, 0, -0.2), game) + send(.troopers, .player, at: SIMD3<Float>(-0.06, 0, -0.19), game)
        let theirs = send(.scrappers, .enemy, at: SIMD3<Float>(0.09, 0, -0.1), game) + send(.troopers, .enemy, at: SIMD3<Float>(-0.03, 0, -0.07), game, count: 2)
        await settled(mine + theirs, game)
        lean(game, on: SIMD3<Float>(0, 0.05, -0.25), away: 0.56, down: 0.34, round: 0.4)
        if let core = game.combatants.first(where: { $0.team == .enemy && $0.role == .core }) {
            await film("core", 3.6, game) { t in
                if t > 0.3 && core.isAlive { game.damage(core, core.hp + 1, from: nil, team: .player) }
            }
        }
        print("PALMKEEP_SHOT done")
    }

    private static func bossesMove(_ game: GameController) async {
        // The Foreman, out of its pod, then with one of yours in its claw.
        await stage(.docks, game)
        let squad = send(.troopers, .player, at: SIMD3<Float>(-0.07, 0, 0.1), game)
        await settled(squad, game)
        lean(game, on: SIMD3<Float>(-0.05, 0.06, 0), away: 0.66, down: 0.34, round: 0.45)
        game.dropPod(at: SIMD3<Float>(-0.09, 0, 0), boss: .foreman)
        await film("pod", 3.6, game)
        guard let foreman = game.combatants.first(where: { $0.isBoss && $0.isAlive }) else { return print("Palmkeep motion: no boss came") }
        await settled([foreman], game)
        foreman.bossClock = 99
        await film("foreman", 5, game)

        await stage(.heights, game)
        if let architect = game.spawnBoss(.architect, at: SIMD3<Float>(0.05, 0, -0.13)) {
            await settled([architect], game)
            lean(game, on: SIMD3<Float>(0.05, 0.045, -0.11), away: 0.5, down: 0.32, round: 0.5)
            architect.bossClock = 99
            await film("architect", 4, game)
        }

        await stage(.core, game)
        let yours = send(.troopers, .player, at: SIMD3<Float>(0.085, 0, 0.06), game) + send(.crusher, .player, at: SIMD3<Float>(0.195, 0, 0.0), game)
        if let overlord = game.spawnBoss(.overlord, at: SIMD3<Float>(0.09, 0, -0.07)) {
            await settled(yours + [overlord], game)
            lean(game, on: SIMD3<Float>(0.08, 0.045, -0.02), away: 0.5, down: 0.36, round: 0.5)
            overlord.bossClock = 99
            await film("overlord", 3, game)
        }
    }

    /// Crawlers find a hand, a finger flicks a robot off the board, and a shockbot goes out of the slingshot.
    private static func handsMove(_ game: GameController) async {
        guard let board = game.board else { return }
        await stage(.docks, game)
        let robots = send(.scrappers, .enemy, at: SIMD3<Float>(0.08 - Layout.halfWidth, 0, 0), game, count: 1)
            + send(.scrappers, .enemy, at: SIMD3<Float>(-0.09, 0, -0.12), game, count: 3)
        await settled(robots, game)
        lean(game, on: SIMD3<Float>(0.05 - Layout.halfWidth, 0.045, -0.02), away: 0.52, down: 0.52, round: -0.2)
        var turn = board.orientation(relativeTo: game.root) * yawRotation(1)
        let tip = board.convert(position: robots[0].aimPoint + SIMD3<Float>(0.034, 0, 0.02), to: game.root)
        let (wound, gone) = (HandPose.flicking.at(tip, \.middleTip, turn: turn), HandPose.flicked.at(tip, \.middleTip, turn: turn))
        lend(right: wound, to: game)
        game.flickCharges = 3
        var flicked = false
        await film("flick", 1.6, game) { t in
            lend(right: wound.blended(gone, min(max((t - 0.4) / 0.05, 0), 1)), to: game)
            guard t > 0.42, !flicked else { return }
            flicked = true
            _ = game.fingerFlick(at: tip, velocity: turn.act(SIMD3<Float>(0, 0, -2.2)))
        }
        lend(to: game)

        await stage(.docks, game)
        let targets = send(.crusher, .enemy, at: SIMD3<Float>(0.05, 0, 0), game) + send(.troopers, .enemy, at: SIMD3<Float>(-0.07, 0, -0.06), game)
        await settled(targets, game)
        lean(game, on: SIMD3<Float>(0.045, 0.05, 0.1), away: 0.68, down: 0.42, round: 0.3)
        game.buildSling()
        await wait(0.8, game)
        turn = board.orientation(relativeTo: game.root)
        let rest = Layout.slingRest, back = game.slingDraw(for: targets[0].position)
        await film("sling", 3.4, game) { t in
            // Over it, closed on it, back, held, and let go.
            let p = board.convert(position: lerp(rest, back, min(max((t - 0.35) / 0.6, 0), 1)), to: game.root)
            lend(right: .pinching(closed: t > 0.15 && t < 1.3).at(p, \.pinchPoint, turn: turn), to: game)
        }
        lend(to: game)

        await stage(.docks, game)
        game.tracking.injectHandsAuthorized(true)
        let spot = SIMD3<Float>(0.07, 0, 0.1)
        lean(game, on: SIMD3<Float>(0.05, 0.04, 0.04), away: 0.66, down: 0.42, round: 0.35)
        let low = HandPose(bent: SIMD3<Float>(20, 26, 16))
            .at(board.convert(position: spot + SIMD3<Float>(0, 0.06, 0), to: game.root), \.middleKnuckle, turn: board.orientation(relativeTo: game.root))
        lend(right: low, to: game)
        let pack = game.sendCrawlers(3)
        for c in pack { c.hp = 9999 }
        for _ in 0..<400 where pack.contains(where: { $0.inbound != nil }) { try? await Task.sleep(for: .seconds(0.05)) }
        for (k, c) in pack.enumerated() { c.position = SIMD3<Float>(Float(k - 1) * 0.05, 0, -0.1) }
        await film("crawlers", 3.6, game)
        lend(to: game)
        for c in pack where c.isAlive { game.kill(c, by: nil) }
        game.tracking.injectHandsAuthorized(false)
    }

    /// Landed, and staying where they are.
    private static func settled(_ robots: [Combatant], _ game: GameController) async {
        for c in robots { c.stats.speed = 0 }
        for _ in 0..<100 where robots.contains(where: { $0.state == .spawning }) { await wait(0.1, game) }
        await wait(0.6, game)
    }

    /// `seconds` of it, slowed down; `during` is told how far in it is.
    private static func film(_ name: String, _ seconds: Float, _ game: GameController, during: ((Float) -> Void)? = nil) async {
        let pace = UserDefaults.standard.double(forKey: "pace")
        Puppet.pace = pace > 0 ? Float(pace) : 1
        let start = game.clock
        func say(_ what: String) { print("PALMKEEP_MOTION \(name) \(what) \(Int(Date().timeIntervalSince1970 * 1000)) \(Puppet.pace)") }
        say("from")
        while Float(game.clock - start) < seconds {
            during?(Float(game.clock - start))
            try? await Task.sleep(for: .seconds(0.05))
        }
        say("to")
        Puppet.pace = 1
    }
}
#endif
