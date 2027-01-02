#if DEBUG
import Foundation
import RealityKit
import simd
import UIKit

/// `-demo closeups`: fights the way they look when you lean in over your table, without the cards and the scoreboard. For the
/// App Store page and the README. (`-demo closeups-flick`: only that one of them.) `-demo rooftop`: a fight out in Neon City, from
/// your seat, from the side and from as close. `-demo bosses`: what each of the three does, as close, and how they look from your seat.
extension Demo {
    static func closeUps(_ game: GameController) async {
        game.ai.enabled = false
        begin(game)
        game.bareForCamera = true
        try? await Task.sleep(for: .seconds(Double(Tuning.countdown) + 2))
        let scenes: [(name: String, play: (GameController) async -> Void)] = [
            ("boss", boss), ("bridge", bridge), ("shells", shells), ("slingshot", slingshot), ("strike", strike), ("saw", saw),
            ("flinch", flinch), ("flick", flick), ("bombs", bombs), ("crawlers", crawlers), ("hole", hole), ("gate", gate),
            ("slam", slam), ("bumper", bumper), ("magnet", magnet), ("lastBlow", lastBlow), ("bump", bump),
            ("heralds", heralds), ("prize", prize), ("ball", ball), ("rush", rush),
        ]
        for scene in scenes where stage == "closeups" || stage == "closeups-" + scene.name { await scene.play(game) }
        print("PALMKEEP_SHOT done")
    }

    static func bosses(_ game: GameController) async {
        game.ai.enabled = false
        begin(game)
        game.bareForCamera = true
        try? await Task.sleep(for: .seconds(Double(Tuning.countdown) + 2))
        await foreman(game)
        await architect(game)
        await boss(game)
        // From your seat: out of its pod, then at its trick.
        game.bareForCamera = false
        game.tray?.isEnabled = true
        for (who, arena) in [(Boss.foreman, MapLayout.docks), (.architect, .heights), (.overlord, .core)] {
            frame(game, .fight)
            await stage(arena, game)
            _ = send(.troopers, .player, at: SIMD3<Float>(0.06, 0, 0.02), game) + send(.crusher, .player, at: SIMD3<Float>(-0.1, 0, 0.1), game)
            game.dropPod(at: game.bossSpot, boss: who)
            await wait(Tuning.podWarning + Tuning.podFall + 1.3, game)
            await shot("b-seat-\(who.rawValue)", game)
            guard let boss = game.combatants.first(where: { $0.isBoss && $0.isAlive }) else { continue }
            boss.hp = boss.maxHP * 0.7
            boss.bossClock = 99
            for _ in 0..<600 where boss.isAlive && boss.windup == nil {
                mend(game)
                await wait(0.05, game)
            }
            await wait(who == .foreman ? Tuning.clawUp : 0.9, game)
            await shot("b-trick-\(who.rawValue)", game)
        }
        print("PALMKEEP_SHOT done")
    }

    static func rooftop(_ game: GameController) async {
        game.fight(inCity: true)
        for _ in 0..<600 where !game.inCity { try? await Task.sleep(for: .seconds(0.1)) }
        try? await Task.sleep(for: .seconds(4))
        await shot("o-brief", game)
        begin(game)
        let pilot = Task { @MainActor in await autopilot(game) }
        try? await Task.sleep(for: .seconds(12))
        pilot.cancel()
        // At the height of it: yours break through on one bridge and hold them off on the other.
        let (left, right) = (Layout.lanes[0], Layout.lanes[2])
        _ = send(.mech, .player, at: SIMD3<Float>(left, 0, -0.03), game) + send(.troopers, .player, at: SIMD3<Float>(left + 0.05, 0, 0.09), game)
        _ = send(.troopers, .enemy, at: SIMD3<Float>(left + 0.04, 0, -0.15), game) + send(.drones, .player, at: SIMD3<Float>(left + 0.02, 0, 0.02), game)
        _ = send(.crusher, .enemy, at: SIMD3<Float>(right, 0, 0.0), game) + send(.scrappers, .enemy, at: SIMD3<Float>(right - 0.03, 0, -0.1), game)
        _ = send(.crusher, .player, at: SIMD3<Float>(right - 0.01, 0, 0.11), game)
        game.cityOut?.ride = 3.1    // the train comes by behind them
        await wait(1.6, game)
        for _ in 0..<60 where game.projectiles.count < 4 { await wait(0.04, game) }
        await shot("o-fight", game)
        guard let city = game.cityOut else { return print("PALMKEEP_SHOT done") }
        // Level, a few steps away and the roof a little higher (the camera can't look down): what the board stands on.
        let (eye, look) = game.viewer(), ahead = simd_normalize(look.flat), raised: Float = 0.35
        game.bareForCamera = true
        city.root.position.y += raised
        game.posedForCamera = (SIMD3<Float>(eye.x, city.root.position.y + 0.72, eye.z) + ahead * 2.2, yawRotation(atan2(-ahead.x, -ahead.z) + 0.6),
                               SIMD3<Float>(repeating: 1))
        game.poseBoard()
        try? await Task.sleep(for: .seconds(0.5))
        await shot("o-stand", game)
        city.root.position.y -= raised
        // Close in: their tyrant behind them, off to the right of the board otherwise, and nobody as big as life beside it.
        city.root.orientation = city.root.orientation * yawRotation(0.55)
        for one in city.squad { one.robot.isEnabled = false }
        game.ai.enabled = false
        await boss(game)
        await strike(game)
        // Nobody has played this fight. The panel at its end is to show one that somebody has.
        (game.stats.flicks, game.stats.ringOuts, game.stats.strikes, game.stats.shockKills, game.stats.bestCombo) = (19, 11, 2, 3, 4)
        await lastBlow(game)
        // From your seat again: you've won, and their tyrant goes up.
        city.root.orientation = city.root.orientation * yawRotation(-0.55)
        for one in city.squad { one.robot.isEnabled = true }
        game.bareForCamera = false
        frame(game, .panel)
        for _ in 0..<1500 where !city.tyrant.down || city.tyrant.since < 2.9 { try? await Task.sleep(for: .seconds(0.02)) }
        await shot("o-win", game)
        // (And its stars have stopped spinning.)
        for _ in 0..<1500 where city.tyrant.since < 7 || (game.trophy?.age ?? 9) < 2.6 { try? await Task.sleep(for: .seconds(0.02)) }
        await shot("o-beaten", game)
        print("PALMKEEP_SHOT done")
    }

    // MARK: - The scenes

    /// Shells of both sides in the air.
    private static func shells(_ game: GameController) async {
        await stage(.docks, game)
        let mine = send(.mech, .player, at: SIMD3<Float>(-0.03, 0, 0.09), game), theirs = send(.mech, .enemy, at: SIMD3<Float>(0.05, 0, -0.07), game)
        for c in mine + theirs { (c.stats.speed, c.stats.sight, c.stats.range) = (0, 0.3, 0.25) }
        for _ in 0..<100 where (mine + theirs).contains(where: { $0.state == .spawning }) { await wait(0.1, game) }
        // Both at the same moment.
        await wait(1, game)
        for c in mine + theirs { c.cooldown = 0 }
        func isHalfway(_ team: Team) -> Bool { game.projectiles.contains { $0.kind == .shell && $0.team == team && (0.35...0.7).contains($0.age / $0.duration) } }
        for _ in 0..<800 where !(isHalfway(.player) && isHalfway(.enemy)) { await wait(0.01, game) }
        await still("c-shells", game, on: SIMD3<Float>(0.01, 0.035, 0.01), away: 0.36, down: 0.3, round: 1.0)
    }

    /// Three of theirs on their way to you with a bomb on their back, from the front and from behind, and then shot down.
    private static func bombs(_ game: GameController) async {
        await stage(.docks, game)
        let one = send(.troopers, .enemy, at: SIMD3<Float>(-0.03, 0, 0), game, count: 1) + send(.scrappers, .enemy, at: SIMD3<Float>(0.015, 0, 0.01), game, count: 1)
            + send(.hazmat, .enemy, at: SIMD3<Float>(0.06, 0, -0.005), game, count: 1)
        for c in one { game.addBomb(c) }
        for _ in 0..<100 where one.contains(where: { $0.state == .spawning }) { await wait(0.1, game) }
        await wait(0.9, game)
        for c in one { c.bombLamp?.isEnabled = true }
        for c in one { print("Palmkeep: \(c.puppet?.name ?? "-")'s bomb is at \(c.bombPack?.position ?? .zero)") }
        await still("c-bombs", game, on: SIMD3<Float>(0.015, 0.025, 0.01), away: 0.34, down: 0.45, round: 0.25)
        await wait(0.6, game)
        for c in one { c.bombLamp?.isEnabled = true }
        await still("c-bombs-behind", game, on: SIMD3<Float>(0.015, 0.025, 0.02), away: 0.34, down: 0.35, round: .pi - 0.6)
        for c in one { game.kill(c, by: nil) }
        await wait(1.3, game)
        await still("c-bombs-duds", game, on: SIMD3<Float>(0.015, 0.012, 0.03), away: 0.34, down: 0.5, round: 0.5)
    }

    /// The Overlord, its hammer up, in the middle of your robots.
    private static func boss(_ game: GameController) async {
        await stage(.core, game)
        guard let boss = game.spawnBoss(.overlord, at: SIMD3<Float>(0.09, 0, -0.07)) else { return }
        // (The Crusher beside it: in front it hides it.)
        let squad = send(.troopers, .player, at: SIMD3<Float>(0.085, 0, 0.06), game) + send(.crusher, .player, at: SIMD3<Float>(0.195, 0, 0.0), game)
        for _ in 0..<100 where ([boss] + squad).contains(where: { $0.state == .spawning }) { await wait(0.1, game) }
        await wait(1.2, game)
        boss.bossClock = 99
        for _ in 0..<100 where boss.windup == nil { await wait(0.02, game) }
        await wait(Tuning.stompWindup * 0.7, game)
        await still("c-boss", game, on: SIMD3<Float>(0.08, 0.045, -0.02), away: 0.44, down: 0.36, round: 0.5)
    }

    /// The Foreman gets hold of a trooper, holds it up over its ring, and lets fly at your tower. In Overdrive, cargo.
    private static func foreman(_ game: GameController) async {
        await stage(.docks, game)
        guard let boss = game.spawnBoss(.foreman, at: SIMD3<Float>(-0.09, 0, 0.0)) else { return }
        let squad = send(.troopers, .player, at: SIMD3<Float>(-0.07, 0, 0.1), game)
        for c in [boss] + squad { c.stats.speed = 0 }
        for _ in 0..<100 where ([boss] + squad).contains(where: { $0.state == .spawning }) { await wait(0.1, game) }
        await wait(0.6, game)
        func reach(_ t: Float) async {
            for _ in 0..<200 where boss.haul == nil { await wait(0.02, game) }
            for _ in 0..<400 where boss.haul.map({ $0.time < t }) ?? false { await wait(0.02, game) }
        }
        boss.bossClock = 99
        await reach(Tuning.magnetOn + 0.12)
        await still("b-grab", game, on: SIMD3<Float>(-0.08, 0.05, 0.03), away: 0.46, down: 0.32, round: 0.5)
        await reach(Tuning.clawUp + 0.5)
        await still("b-hold", game, on: SIMD3<Float>(-0.1, 0.06, 0.06), away: 0.56, down: 0.36, round: 0.5)
        for _ in 0..<400 where boss.haul != nil { await wait(0.02, game) }
        await wait(0.12, game)
        await still("b-throw", game, on: SIMD3<Float>(-0.12, 0.05, 0.1), away: 0.6, down: 0.4, round: 0.7)
        boss.hp = boss.maxHP * 0.4
        for c in game.combatants where c.team == .player && c.role == .unit { game.kill(c, by: nil) }
        await wait(1.6, game)
        boss.bossClock = 99
        await reach(Tuning.clawUp + 0.3)
        await still("b-cargo", game, on: SIMD3<Float>(-0.09, 0.055, 0.03), away: 0.46, down: 0.3, round: 0.3)
    }

    /// The Architect welds a turret together, looks it over, and in Overdrive does two.
    private static func architect(_ game: GameController) async {
        await stage(.heights, game)
        guard let boss = game.spawnBoss(.architect, at: SIMD3<Float>(0.05, 0, -0.13)) else { return }
        boss.stats.speed = 0
        for _ in 0..<100 where boss.state == .spawning { await wait(0.1, game) }
        await wait(0.6, game)
        let on = boss.position + SIMD3<Float>(0, 0.045, 0.02)
        func work(_ t: Float) async {
            boss.bossClock = 99
            for _ in 0..<200 where boss.site == nil { await wait(0.02, game) }
            for _ in 0..<400 where boss.site.map({ $0.time < t }) ?? false { await wait(0.02, game) }
        }
        await work(0.35)
        await still("b-drawing", game, on: on, away: 0.42, down: 0.32, round: 0.55)
        await work(1.25)
        await still("b-welding", game, on: on, away: 0.42, down: 0.32, round: 0.55)
        for _ in 0..<400 where boss.site != nil { await wait(0.02, game) }
        await wait(0.7, game)
        await still("b-built", game, on: on, away: 0.46, down: 0.32, round: 0.3)
        for c in game.combatants where c.role == .building {
            c.entity.removeFromParent()
            game.setState(c, .dead)
        }
        boss.hp = boss.maxHP * 0.4
        await wait(1.6, game)
        await work(1.2)
        await still("b-two", game, on: on, away: 0.46, down: 0.3, round: 0.1)
    }

    /// Two squads meet on a bridge over the city.
    private static func bridge(_ game: GameController) async {
        await stage(.heights, game)
        let x = Layout.lanes[2]
        _ = send(.crusher, .enemy, at: SIMD3<Float>(x, 0, -0.045), game) + send(.scrappers, .enemy, at: SIMD3<Float>(x - 0.05, 0, -0.085), game)
        _ = send(.mech, .player, at: SIMD3<Float>(x - 0.02, 0, 0.07), game) + send(.troopers, .player, at: SIMD3<Float>(x - 0.085, 0, 0.06), game)
        _ = send(.drones, .player, at: SIMD3<Float>(x + 0.03, 0, 0.05), game)
        await wait(1.4, game)
        for _ in 0..<60 where game.projectiles.count < 3 { await wait(0.04, game) }
        await still("c-bridge", game, on: SIMD3<Float>(x - 0.04, 0.03, -0.01), away: 0.42, down: 0.38, round: -0.55,
                    blasts: [(SIMD3<Float>(x - 0.06, 0.02, -0.085), 0.02, Palette.red, 0.07)])
    }

    /// The slingshot on your core drawn back, on a robot.
    private static func slingshot(_ game: GameController) async {
        await stage(.docks, game)
        let targets = send(.crusher, .enemy, at: SIMD3<Float>(0.05, 0, 0), game) + send(.troopers, .enemy, at: SIMD3<Float>(-0.07, 0, -0.06), game)
        for c in targets { c.stats.speed = 0 }
        let (on, away) = (SIMD3<Float>(0.045, 0.05, 0.12), Float(0.64))
        lean(game, on: on, away: away, down: 0.42, round: 0.3)
        game.buildSling()
        await wait(0.8, game)
        guard let board = game.board else { return }
        func hold(_ p: SIMD3<Float>, closed: Bool, for seconds: Float) async {
            lend(right: .pinching(closed: closed).at(board.convert(position: p, to: game.root), \.pinchPoint, turn: board.orientation(relativeTo: game.root)), to: game)
            await wait(seconds, game)
        }
        let rest = Layout.slingRest, back = game.slingDraw(for: targets[0].position)
        await hold(rest, closed: false, for: 0.3)
        await hold(rest, closed: true, for: 0.3)
        for k in 1...8 { await hold(lerp(rest, back, Float(k) / 8), closed: true, for: 0.06) }
        await hold(back, closed: true, for: 0.4)
        await still("c-slingshot", game, on: on, away: away, down: 0.42, round: 0.3)
        lend(to: game)
    }

    /// An orbital strike in the middle of a pack of theirs.
    private static func strike(_ game: GameController) async {
        await stage(.docks, game)
        let at = SIMD3<Float>(-0.02, 0, -0.06)
        let pack = send(.troopers, .enemy, at: at, game) + send(.scrappers, .enemy, at: at + SIMD3<Float>(0.06, 0, 0.03), game)
        for c in pack { c.stats.speed = 0 }
        await wait(1, game)
        game.cast(.orbital, team: .player, at: at, cardLevel: 2)
        await wait(0.8, game)
        await still("c-orbital", game, on: at + SIMD3<Float>(0, 0.05, 0), away: 0.46, down: 0.3, round: -0.4)
    }

    /// A buzzsaw going through a squad.
    private static func saw(_ game: GameController) async {
        await stage(.docks, game)
        let squad = send(.scrappers, .enemy, at: SIMD3<Float>(0.01, 0, 0.0), game) + send(.troopers, .enemy, at: SIMD3<Float>(-0.04, 0, -0.05), game)
        for c in squad { c.stats.speed = 0 }
        await wait(1, game)
        game.cast(.buzzsaw, team: .player, at: SIMD3<Float>(0, 0, 0.12), cardLevel: 3)
        await wait(0.42, game)
        await still("c-buzzsaw", game, on: SIMD3<Float>(0, 0.02, 0.02), away: 0.36, down: 0.36, round: 0.6)
    }

    /// A finger wound up beside a robot, which has seen it coming.
    private static func flinch(_ game: GameController) async {
        await stage(.docks, game)
        let spot = SIMD3<Float>(0.05, 0, 0.0)
        let robots = send(.troopers, .enemy, at: spot, game, count: 1) + send(.scrappers, .enemy, at: SIMD3<Float>(-0.06, 0, -0.05), game)
        for c in robots { c.stats.speed = 0 }
        await wait(1, game)
        let on = spot + SIMD3<Float>(0.012, 0.035, 0)
        lean(game, on: on, away: 0.36, down: 0.34, round: 0.45)
        guard let board = game.board, let robot = robots.first else { return }
        let tip = board.convert(position: robot.aimPoint + SIMD3<Float>(0.034, 0.002, 0.004), to: game.root)
        lend(right: .flicking.at(tip, \.middleTip, turn: board.orientation(relativeTo: game.root) * yawRotation(0.5)), to: game)
        await wait(0.6, game)
        await still("c-flinch", game, on: on, away: 0.36, down: 0.34, round: 0.45)
        lend(to: game)
    }

    /// A robot that's just been flicked, on its way off the board, and the finger that did it.
    private static func flick(_ game: GameController) async {
        await stage(.docks, game)
        let robots = send(.scrappers, .enemy, at: SIMD3<Float>(0.08 - Layout.halfWidth, 0, 0), game, count: 1)
            + send(.scrappers, .enemy, at: SIMD3<Float>(-0.09, 0, -0.12), game, count: 3)
        for c in robots { c.stats.speed = 0 }
        await wait(1, game)
        guard let board = game.board, let robot = robots.first else { return }
        let on = SIMD3<Float>(0.05 - Layout.halfWidth, 0.045, -0.02)
        // (Any lower and your own tower's gunner is in the way.)
        lean(game, on: on, away: 0.52, down: 0.52, round: -0.2)
        let turn = board.orientation(relativeTo: game.root) * yawRotation(1)
        let tip = board.convert(position: robot.aimPoint + SIMD3<Float>(0.034, 0, 0.02), to: game.root)
        lend(right: .flicked.at(tip, \.middleTip, turn: turn), to: game)
        game.flickCharges = 3
        game.fingerFlick(at: tip, velocity: turn.act(SIMD3<Float>(0, 0, -2.2)))
        for _ in 0..<100 where robot.state == .airborne && robot.position.x > -Layout.halfWidth - 0.02 { await wait(0.01, game) }
        await still("c-flick", game, on: on, away: 0.52, down: 0.52, round: -0.2)
        lend(to: game)
        // What that pays, on its way to your bar.
        let paid = game.stats.ringOuts
        for _ in 0..<200 where game.stats.ringOuts == paid { await wait(0.01, game) }
        game.bareForCamera = false
        await wait(0.3, game)
        await still("c-reward", game, on: SIMD3<Float>(-0.08, 0.02, 0.24), away: 0.62, down: 0.5, round: 0)
        game.bareForCamera = true
    }

    /// A hand that reached in: one crawler digging into the back of it, one round a finger, a third in mid-leap, and more coming.
    private static func crawlers(_ game: GameController) async {
        await stage(.heights, game)
        game.tracking.injectHandsAuthorized(true)
        defer {
            lend(to: game)
            game.tracking.injectHandsAuthorized(false)
        }
        for c in send(.scrappers, .enemy, at: SIMD3<Float>(-0.1, 0, -0.17), game, count: 3) + send(.crusher, .enemy, at: SIMD3<Float>(0.05, 0, -0.2), game) {
            c.stats.speed = 0
        }
        let palm = SIMD3<Float>(0.03, 0.075, 0.07), on = palm + SIMD3<Float>(-0.03, -0.01, 0.015)
        let views: [(name: String, away: Float, down: Float, round: Float, up: Float, across: Float)] = [
            ("c-crawlers", 0.26, 0.72, -0.15, 0.25, 1.0), ("c-crawlers-b", 0.27, 0.5, 0.1, 0.35, 0.85),
        ]
        for view in views {
            lean(game, on: on, away: view.away, down: view.down, round: view.round)
            guard let board = game.board else { return }
            // Fingers `up` from level and `across` from straight ahead (radians).
            let turn = board.orientation(relativeTo: game.root) * yawRotation(view.across) * simd_quatf(angle: view.up, axis: SIMD3<Float>(1, 0, 0))
            let hand = HandPose(bent: SIMD3<Float>(14, 20, 14)).at(board.convert(position: palm, to: game.root), \.middleKnuckle, turn: turn)
            lend(right: hand, to: game)
            // (It's just got rid of the last ones.)
            await wait(Tuning.crawlerRest, game)
            let pack = game.sendCrawlers(3), more = game.sendCrawlers(2)
            for c in pack + more { c.hp = 9999 }
            // Up over the edge first: until they're on the deck, that's where they're going.
            for _ in 0..<400 where (pack + more).contains(where: { $0.inbound != nil }) { await wait(0.02, game) }
            guard pack.count == 3, more.count == 2 else { return }
            for c in more + [pack[2]] { c.position = SIMD3<Float>(-0.16, 0, -Layout.halfDepth + 0.02) }
            for (c, x) in [(pack[0], Float(-0.02)), (pack[1], 0.02)] { c.position = SIMD3<Float>(palm.x + x, 0, palm.z) }
            for _ in 0..<900 where game.clinging(to: 1).count < 2 { await wait(0.01, game) }
            for (c, finger, past) in [(pack[0], 2, Float(-0.045)), (pack[1], 0, 0.026)] {
                guard let crawler = c.crawler else { continue }
                crawler.finger = finger
                crawler.reach = hand.knuckleReach(finger) + past
                (crawler.goal, crawler.bite, crawler.onFinger) = (crawler.reach, 9, past > 0)
            }
            pack[2].position = SIMD3<Float>(palm.x - 0.12, 0, palm.z + 0.035)
            func isFlying() -> Bool {
                guard let crawler = pack[2].crawler, case .leap = crawler.phase else { return false }
                return crawler.time > 0.55 * crawler.flight
            }
            for _ in 0..<900 where !isFlying() {
                (more[0].position, more[1].position) = (SIMD3<Float>(-0.12, 0, 0), SIMD3<Float>(-0.07, 0, -0.06))
                await wait(0.01, game)
            }
            print("Palmkeep: \(game.clinging(to: 1).count) on the hand, one flying: \(isFlying())")
            await still(view.name, game, on: on, away: view.away, down: view.down, round: view.round)
            for c in pack + more where c.isAlive { game.kill(c, by: nil) }
            lend(to: game)
            await wait(1.2, game)
        }
    }

    /// One of theirs on its way into the reactor.
    private static func hole(_ game: GameController) async {
        await stage(.core, game)
        guard let robot = send(.troopers, .enemy, at: SIMD3<Float>(0.02, 0, -0.09), game, count: 1).first else { return }
        robot.stats.speed = 0
        await wait(0.8, game)
        robot.position = SIMD3<Float>(0.004, 0, -0.012)
        game.dropIntoPit(robot)
        for _ in 0..<100 where robot.position.y > -0.02 && robot.state != .dead { await wait(0.01, game) }
        await still("c-hole", game, on: SIMD3<Float>(0, -0.01, 0), away: 0.34, down: 0.85, round: 0.35)
    }

    /// Last Stand: a wave coming through the gate, and your line.
    private static func gate(_ game: GameController) async {
        clear(game)
        game.startSiege()
        // (It leaves a fight that's on alone.)
        game.prepareLevel(game.levelID)
        try? await Task.sleep(for: .seconds(2))
        begin(game)
        try? await Task.sleep(for: .seconds(Double(Tuning.countdown) + 0.5))
        game.siege?.wave = 5
        game.siege?.cleared = 4
        _ = send(.mech, .player, at: SIMD3<Float>(0.06, 0, -0.07), game) + send(.troopers, .player, at: SIMD3<Float>(-0.07, 0, -0.06), game)
        for c in game.combatants where c.team == .player && c.role == .unit { c.stats.speed = 0 }
        await wait(Siege.firstWave + 3.4, game)
        for _ in 0..<60 where game.projectiles.count < 2 { await wait(0.04, game) }
        await still("c-gate", game, on: SIMD3<Float>(0, 0.045, -0.2), away: 0.46, down: 0.26, round: 0.35)
    }

    /// Their core goes up, and then all that ran on it. (That's the end of the fight, so these are the last pictures.)
    private static func lastBlow(_ game: GameController) async {
        await stage(.docks, game)
        guard let core = game.combatants.first(where: { $0.team == .enemy && $0.role == .core }) else { return }
        _ = send(.crusher, .player, at: SIMD3<Float>(0.06, 0, -0.2), game) + send(.troopers, .player, at: SIMD3<Float>(-0.06, 0, -0.19), game)
        let theirs = send(.scrappers, .enemy, at: SIMD3<Float>(0.09, 0, -0.1), game) + send(.troopers, .enemy, at: SIMD3<Float>(-0.03, 0, -0.07), game, count: 2)
        for c in theirs { c.stats.speed = 0 }
        await wait(1.4, game)
        game.photoFreeze = true
        game.damage(core, core.hp + 1, from: nil, team: .player)
        pass(0.42, game)
        // (Clips keep real time, whatever `pass` says: theirs are on the way down, then all the way.)
        try? await Task.sleep(for: .seconds(0.3))
        await still("c-core", game, on: SIMD3<Float>(0, 0.05, -0.27), away: 0.5, down: 0.3, round: 0.45)
        pass(0.6, game)
        try? await Task.sleep(for: .seconds(1.2))
        await still("c-dark", game, on: SIMD3<Float>(0.03, 0.02, -0.15), away: 0.42, down: 0.42, round: 0.3)
    }

    // MARK: - Setting them up

    /// An arena with nobody on it.
    static func stage(_ arena: MapLayout, _ game: GameController) async {
        if game.siege != nil || game.ball != nil {
            (game.siege, game.ball) = (nil, nil)
            game.prepareLevel(8)
            try? await Task.sleep(for: .seconds(2))
            begin(game)
            try? await Task.sleep(for: .seconds(Double(Tuning.countdown) + 0.5))
        }
        clear(game)
        if game.mapLayout != arena {
            game.mapLayout = arena
            game.buildArena()
        }
        await wait(0.3, game)
    }

    static func clear(_ game: GameController) {
        for c in game.combatants where c.role == .unit || c.role == .building {
            if c.isBoss { game.dropTrick(c) }
            c.telegraph?.removeFromParent()
            c.entity.removeFromParent()
            game.setState(c, .dead)
        }
        game.combatants.removeAll { $0.state == .dead && !$0.isBaseBuilding }
        mend(game)
        game.effects.clear()
        // Nothing turns up by itself, and the clock doesn't run out.
        (game.nextSupply, game.nextEvent, game.nextBreach, game.nextNest, game.nextPod, game.nextCrawlers) = (9999, 9999, 9999, 9999, 9999, 9999)
        game.battleTime = min(game.battleTime, 20)
    }

    /// Whole bases: a scene doesn't end the fight, nor does the one before it.
    static func mend(_ game: GameController) {
        for c in game.combatants where c.isBaseBuilding && c.isAlive { c.hp = c.maxHP }
    }

    /// Robots that can take it, with no shield or bomb in the way.
    static func send(_ card: CardKind, _ team: Team, at p: SIMD3<Float>, _ game: GameController, count: Int? = nil) -> [Combatant] {
        let made = game.spawn(card, team: team, at: p, cardLevel: 1, toughness: 6, count: count)
        for c in made {
            game.breakShield(c)
            game.disarm(c)
        }
        return made
    }

    /// Your fist on your table beside the board, and them in the air: as the wave gets to the first of them, then all of them up.
    private static func slam(_ game: GameController) async {
        for (name, rest) in [("c-slam-lands", Float(0.1)), ("c-slam", 0.36)] {
            await stage(.docks, game)
            let theirs = send(.scrappers, .enemy, at: SIMD3<Float>(0.07, 0, 0.11), game, count: 3) + send(.troopers, .enemy, at: SIMD3<Float>(-0.09, 0, 0.04), game, count: 3)
                + send(.scrappers, .enemy, at: SIMD3<Float>(0.13, 0, -0.06), game, count: 2) + send(.crusher, .enemy, at: SIMD3<Float>(-0.15, 0, -0.07), game)
            for c in theirs { (c.stats.speed, c.cooldown) = (0, 99) }
            await wait(1.2, game)
            let on = SIMD3<Float>(0.03, 0.035, 0.13), lands = SIMD3<Float>(0.15, -game.deckLift, Layout.halfDepth + 0.055)
            lean(game, on: on, away: 0.66, down: 0.56, round: 0.16)
            guard let board = game.board else { return }
            // The edge of a fist, its thumb on top.
            let turn = board.orientation(relativeTo: game.root) * yawRotation(0.34) * simd_quatf(angle: -1.42, axis: SIMD3<Float>(0, 0, 1))
            lend(right: HandPose.fist.at(board.convert(position: lands + SIMD3<Float>(0, 0.012, 0), to: game.root), \.littleKnuckle, turn: turn), to: game)
            game.slam(at: lands)
            await wait(rest, game)
            await still(name, game, on: on, away: 0.66, down: 0.56, round: 0.16)
            lend(to: game)
            await wait(1.5, game)
        }
    }

    /// What runs into the Bumper is thrown off it, and what you flick into it goes further.
    private static func bumper(_ game: GameController) async {
        await stage(.docks, game)
        let at = SIMD3<Float>(0.02, 0, 0.05), on = at + SIMD3<Float>(0, 0.022, -0.02)
        _ = game.spawn(.bumper, team: .player, at: at, cardLevel: 3)
        await wait(1, game)
        lean(game, on: on, away: 0.34, down: 0.5, round: 0.35)
        await still("c-bumper", game, on: on, away: 0.34, down: 0.5, round: 0.35)
        let theirs = send(.scrappers, .enemy, at: at + SIMD3<Float>(0.005, 0, -0.06), game, count: 4)
        for _ in 0..<600 where !theirs.contains(where: { $0.state == .airborne }) { await wait(0.01, game) }
        await wait(0.08, game)
        await still("c-bumper-throws", game, on: on, away: 0.34, down: 0.5, round: 0.35)
        for c in theirs { game.kill(c, by: nil) }
        await wait(1.5, game)
        guard let board = game.board, let prey = send(.troopers, .enemy, at: at + SIMD3<Float>(0.095, 0, 0.012), game, count: 1).first else { return }
        prey.stats.speed = 0
        await wait(1, game)
        let turn = board.orientation(relativeTo: game.root) * yawRotation(.pi / 2 - 0.1)
        let tip = board.convert(position: prey.aimPoint + SIMD3<Float>(0.03, 0, 0), to: game.root)
        lend(right: .flicked.at(tip, \.middleTip, turn: turn), to: game)
        game.flickCharges = 3
        game.fingerFlick(at: tip, velocity: turn.act(SIMD3<Float>(0, 0, -2)))
        let bonks = game.stats.bonks
        for _ in 0..<200 where game.stats.bonks == bonks { await wait(0.005, game) }
        await wait(0.03, game)
        await still("c-pinball", game, on: on + SIMD3<Float>(0.02, 0.01, 0), away: 0.44, down: 0.5, round: 0.2)
        lend(to: game)
    }

    /// The Magnet drags them into a pile, and your finger does the rest.
    private static func magnet(_ game: GameController) async {
        await stage(.docks, game)
        let at = SIMD3<Float>(-0.05, 0, 0.0), on = at + SIMD3<Float>(0, 0.02, 0)
        let theirs = send(.troopers, .enemy, at: at + SIMD3<Float>(0.075, 0, -0.03), game) + send(.scrappers, .enemy, at: at + SIMD3<Float>(-0.07, 0, -0.02), game)
            + send(.drones, .enemy, at: at + SIMD3<Float>(0.01, 0, -0.08), game)
        for c in theirs { (c.stats.speed, c.cooldown) = (0, 99) }
        await wait(1.2, game)
        lean(game, on: on, away: 0.42, down: 0.58, round: 0.25)
        game.showGhost(for: .magnet, at: at, valid: true, shown: true)
        await still("c-magnet-aim", game, on: on, away: 0.42, down: 0.58, round: 0.25)
        game.hideGhost()
        game.cast(.magnet, team: .player, at: at, cardLevel: 1)
        await wait(0.8, game)
        await still("c-magnet", game, on: on, away: 0.42, down: 0.58, round: 0.25)
        await wait(1, game)
        await still("c-magnet-pile", game, on: on, away: 0.34, down: 0.5, round: 0.25)
        guard let board = game.board, let one = theirs.filter({ $0.isAlive && !$0.isFlying }).max(by: { $0.position.x < $1.position.x }) else { return }
        let way = simd_normalize((at - one.position).flat)
        let turn = board.orientation(relativeTo: game.root) * yawRotation(atan2(-way.x, -way.z))
        let tip = board.convert(position: one.aimPoint - way * 0.034, to: game.root)
        lend(right: .flicked.at(tip, \.middleTip, turn: turn), to: game)
        game.flickCharges = 3
        game.fingerFlick(at: tip, velocity: turn.act(SIMD3<Float>(0, 0, -2.2)))
        await wait(0.2, game)
        await still("c-magnet-flick", game, on: on, away: 0.46, down: 0.5, round: 0.25)
        lend(to: game)
        await wait(2, game)
    }

    /// You've won: they come to your edge, and one of them wants its fist bumped.
    private static func bump(_ game: GameController) async {
        if game.phase != .battle || game.endTimer != nil {
            game.prepareLevel(8)
            try? await Task.sleep(for: .seconds(2))
            begin(game)
            try? await Task.sleep(for: .seconds(Double(Tuning.countdown) + 0.5))
        }
        await stage(.docks, game)
        _ = send(.troopers, .player, at: SIMD3<Float>(0.1, 0, 0.16), game, count: 3) + send(.crusher, .player, at: SIMD3<Float>(-0.1, 0, 0.1), game)
            + send(.scrappers, .player, at: SIMD3<Float>(0.16, 0, 0.05), game, count: 2) + send(.drones, .player, at: SIMD3<Float>(-0.03, 0, 0.1), game, count: 1)
        await wait(1.2, game)
        lean(game, on: SIMD3<Float>(0, 0.03, Layout.halfDepth - 0.05), away: 0.6, down: 0.6, round: 0.1)
        if let core = game.combatants.first(where: { $0.team == .enemy && $0.role == .core }) { game.damage(core, core.hp + 1, from: nil, team: .player) }
        func until(_ done: () -> Bool) async { for _ in 0..<1200 where !done() { try? await Task.sleep(for: .seconds(0.05)) } }
        await until { game.phase == .results }
        await until { game.homecoming?.waits == true && !game.combatants.contains { $0.home != nil && $0.isAlive } }
        try? await Task.sleep(for: .seconds(1))
        await still("c-home", game, on: SIMD3<Float>(0, 0.03, Layout.halfDepth - 0.05), away: 0.6, down: 0.6, round: 0.1)
        guard let friend = game.homecoming?.friend, let board = game.board else { return }
        let on = friend.position + SIMD3<Float>(0.01, 0.03, 0.012)
        lean(game, on: on, away: 0.34, down: 0.5, round: -0.3)
        // (It turns to look at you.)
        try? await Task.sleep(for: .seconds(2))
        await still("c-fist", game, on: on, away: 0.34, down: 0.5, round: -0.3)
        // Yours comes from the right, its knuckles on the robot's.
        let way = friend.entity.orientation(relativeTo: game.root) * yawRotation(0.3)
        lend(right: HandPose.fist.at(board.convert(position: game.fist(of: friend), to: game.root) + way.act(SIMD3<Float>(0, 0.02, 0.024)), \.middleKnuckle, turn: way), to: game)
        game.bumpFists()
        for _ in 0..<12 { try? await Task.sleep(for: .seconds(0.02)) }
        await still("c-bump", game, on: on, away: 0.34, down: 0.5, round: -0.3)
        lend(to: game)
    }

    /// The brief: who you're up against, in light.
    private static func heralds(_ game: GameController) async {
        for (level, name) in [(5, "c-heralds"), (4, "c-herald-foreman"), (12, "c-herald-overlord")] {
            game.prepareLevel(level)
            let on = SIMD3<Float>(0, 0.035, -0.13)
            lean(game, on: on, away: 0.55, down: 0.55, round: 0.25)
            // (By their own clock: a slow simulator gets to it much later than yours says.)
            for _ in 0..<3000 where game.heralds.first?.age ?? 0 < 2 { try? await Task.sleep(for: .seconds(0.01)) }
            game.heralds.forEach { $0.taunt() }
            for _ in 0..<1000 where game.heralds.first?.age ?? 9 < 2.5 { try? await Task.sleep(for: .seconds(0.01)) }
            await still(name, game, on: on, away: 0.55, down: 0.55, round: 0.25)
        }
        // And what's under a card you're dragging, where it can go and where it can't.
        await stage(.docks, game)
        let at = SIMD3<Float>(-0.03, 0, 0.1), on = at + SIMD3<Float>(0, 0.02, 0)
        lean(game, on: on, away: 0.42, down: 0.58, round: 0.25)
        for (card, valid, name) in [(CardKind.troopers, true, "c-ghost"), (.turret, false, "c-ghost-no")] {
            game.showGhost(for: card, at: at, valid: valid, shown: true)
            await still(name, game, on: on, away: 0.42, down: 0.58, round: 0.25)
            game.hideGhost()
        }
    }

    /// A win that brings a new card.
    private static func prize(_ game: GameController) async {
        game.progress.stars[2] = nil
        game.progress.unlocked.removeAll { $0 == .bumper }
        game.prepareLevel(2)
        try? await Task.sleep(for: .seconds(2))
        begin(game)
        try? await Task.sleep(for: .seconds(Double(Tuning.countdown) + 1))
        let on = SIMD3<Float>(0, 0.09, -0.17)
        lean(game, on: on, away: 0.75, down: 0.45, round: 0.15)
        if let core = game.combatants.first(where: { $0.team == .enemy && $0.role == .core }) { game.damage(core, core.hp + 1, from: nil, team: .player) }
        for (name, age) in [("c-prize-rises", Float(0.35)), ("c-prize", 1.5)] {
            for _ in 0..<1200 where game.prize?.age ?? 0 < age { try? await Task.sleep(for: .seconds(0.01)) }
            await still(name, game, on: on, away: 0.75, down: 0.45, round: 0.15)
        }
    }

    /// Scrap Ball, from your seat and close up: a flick past their keeper, a charged one through their line, and a hand in the way.
    private static func ball(_ game: GameController) async {
        game.progress.stars[1] = 3
        game.progress.ballWins = 1
        game.ball = BallMatch(foe: 1)
        game.bareForCamera = false
        game.prepareLevel(1)
        frame(game, .panel)
        try? await Task.sleep(for: .seconds(3))
        await shot("c-ball-brief", game)
        begin(game)
        try? await Task.sleep(for: .seconds(Double(Tuning.countdown) + 1.6))
        game.ball?.you = 2
        game.ball?.them = 1
        await shot("c-ball-seat", game)
        game.bareForCamera = true

        /// The ball at `p` and your finger behind it, pointing at their goal.
        func aim(from p: SIMD3<Float>, _ pose: HandPose, at x: Float) -> (tip: SIMD3<Float>, turn: simd_quatf) {
            guard let board = game.board, let pitch = game.pitch else { return (.zero, .init(ix: 0, iy: 0, iz: 0, r: 1)) }
            pitch.ball.position = p
            pitch.velocity = .zero
            let way = simd_normalize((BallField.goal(of: .enemy) + SIMD3<Float>(x, 0, 0) - p).flat)
            let turn = board.orientation(relativeTo: game.root) * yawRotation(atan2(-way.x, -way.z))
            let tip = board.convert(position: p - way * 0.026 + SIMD3<Float>(0, 0.004, 0), to: game.root)
            lend(right: pose.at(tip, \.middleTip, turn: turn), to: game)
            return (tip, turn)
        }
        func shoot(from p: SIMD3<Float>, at x: Float, charged: Bool) {
            let way = simd_normalize((BallField.goal(of: .enemy) + SIMD3<Float>(x, 0, 0) - p).flat)
            _ = aim(from: p, .flicked, at: x)
            game.flickCharges = 3
            game.shootBall(along: way, power: charged ? 2 : 1.5, charged: charged)
        }
        let spot = SIMD3<Float>(0.05, Tuning.ballRadius, 0.02), on = SIMD3<Float>(0.02, 0.03, -0.09)
        lean(game, on: on, away: 0.62, down: 0.5, round: 0.2)
        _ = aim(from: spot, .flicking, at: -0.04)
        await wait(0.25, game)
        await still("c-ball-wind-up", game, on: on, away: 0.62, down: 0.5, round: 0.2)
        shoot(from: spot, at: -0.04, charged: false)
        await wait(0.16, game)
        await still("c-ball-shot", game, on: on, away: 0.62, down: 0.5, round: 0.2)
        // Through their line.
        for _ in 0..<400 where game.pitch?.restart != nil { await wait(0.02, game) }
        let wall = game.pitch?.players.filter { $0.team == .enemy && !$0.keeps }.compactMap(\.robot) ?? []
        for (k, c) in wall.enumerated() { c.position = SIMD3<Float>(Float(k) * 0.05 - 0.04, 0, -0.1 - Float(k % 2) * 0.04) }
        shoot(from: SIMD3<Float>(-0.03, Tuning.ballRadius, 0.06), at: 0, charged: true)
        for _ in 0..<200 where !wall.contains(where: { $0.state == .airborne }) { await wait(0.005, game) }
        await wait(0.05, game)
        await still("c-ball-through", game, on: on, away: 0.5, down: 0.42, round: 0.35)
        // Your hand at your own goal.
        for _ in 0..<400 where game.pitch?.restart != nil { await wait(0.02, game) }
        if let board = game.board, let pitch = game.pitch {
            let mine = SIMD3<Float>(0.02, 0.018, BallField.line - 0.05), near = SIMD3<Float>(0, 0.03, 0.22)
            lean(game, on: near, away: 0.5, down: 0.5, round: 0.5)
            lend(right: HandPose(bent: SIMD3<Float>(8, 12, 8)).at(board.convert(position: mine, to: game.root), \.middleKnuckle, turn: board.orientation(relativeTo: game.root) * yawRotation(1.2)), to: game)
            await wait(0.2, game)
            pitch.ball.position = SIMD3<Float>(0.03, Tuning.ballRadius, 0.12)
            pitch.velocity = SIMD3<Float>(-0.05, 0, 0.9)
            (pitch.last, pitch.byHand) = (.enemy, false)
            let saves = game.stats.saves
            for _ in 0..<200 where game.stats.saves == saves { await wait(0.005, game) }
            await wait(0.03, game)
            await still("c-ball-save", game, on: near, away: 0.5, down: 0.5, round: 0.5)
        }
        lend(to: game)
        // The last goal, and what you see after it.
        game.bareForCamera = false
        frame(game, .fight)
        game.ball?.you = Tuning.ballGoals - 1
        for _ in 0..<400 where game.pitch?.restart != nil { await wait(0.02, game) }
        for keeper in game.pitch?.players.filter({ $0.keeps && $0.team == .enemy }) ?? [] { keeper.robot?.position.x = 0.05 }
        shoot(from: SIMD3<Float>(0, Tuning.ballRadius, -0.1), at: -0.04, charged: false)
        lend(to: game)
        for _ in 0..<400 where game.ball?.you != Tuning.ballGoals { try? await Task.sleep(for: .seconds(0.01)) }
        try? await Task.sleep(for: .seconds(0.3))
        await shot("c-ball-goal", game)
        for _ in 0..<600 where game.phase != .results { try? await Task.sleep(for: .seconds(0.05)) }
        frame(game, .panel)
        try? await Task.sleep(for: .seconds(4))
        await shot("c-ball-won", game)
    }

    /// Boss Rush: the panel before it, the first warlord through the gate, the last one among your robots, and the time at the end.
    private static func rush(_ game: GameController) async {
        for level in 1...Siege.rushUnlock { game.progress.stars[level] = 3 }
        (game.progress.rushBeaten, game.progress.rushBest) = (3, 187)
        game.ball = nil
        game.siege = SiegeRun(rush: true)
        game.bareForCamera = false
        game.prepareLevel(Siege.rushID)
        frame(game, .panel)
        try? await Task.sleep(for: .seconds(4))
        await shot("c-rush-brief", game)
        begin(game)
        frame(game, .fight)
        game.tray?.isEnabled = true
        try? await Task.sleep(for: .seconds(Double(Tuning.countdown) + 0.5))

        for n in 1...3 {
            for _ in 0..<3000 where !(game.siege?.wave == n && game.combatants.contains { $0.isBoss && $0.isAlive }) {
                mend(game)
                await wait(0.05, game)
            }
            guard let boss = game.combatants.first(where: { $0.isBoss && $0.isAlive }) else { return }
            _ = send(.crusher, .player, at: SIMD3<Float>(-0.07, 0, 0.0), game) + send(.troopers, .player, at: SIMD3<Float>(0.08, 0, 0.02), game)
            await wait(n == 3 ? 2.4 : 1, game)
            if n != 2 { await shot("c-rush-\(boss.boss?.rawValue ?? "")", game) }
            if n < 3 {
                // (Down at once: this is for the pictures.)
                game.battleTime += 52
                game.damage(boss, boss.hp + 1, from: nil, team: .player)
            }
        }
        guard let last = game.combatants.first(where: { $0.isBoss && $0.isAlive }) else { return }
        game.bareForCamera = true
        await still("c-rush-close", game, on: last.position + SIMD3<Float>(0, 0.035, 0.03), away: 0.5, down: 0.36, round: 0.3)
        game.photoFreeze = false
        game.bareForCamera = false
        game.battleTime = 141
        game.damage(last, last.hp + 1, from: nil, team: .player)
        for _ in 0..<600 where game.phase != .results { try? await Task.sleep(for: .seconds(0.05)) }
        frame(game, .panel)
        try? await Task.sleep(for: .seconds(4))
        await shot("c-rush-won", game)
    }

    /// Leans in: `p` (on the board) in the middle of the picture, `away` metres off, from `down` radians above it and `round` to its left.
    static func lean(_ game: GameController, on p: SIMD3<Float>, away: Float, down: Float, round: Float) {
        let (eye, look) = game.viewer()
        let ahead = simd_normalize(look.flat), up = SIMD3<Float>(0, 1, 0)
        let turn = simd_quatf(angle: down, axis: simd_cross(ahead, up)) * yawRotation(atan2(-ahead.x, -ahead.z) + round)
        let scale: Float = 1.4
        game.posedForCamera = (eye + ahead * away - turn.act(p * scale), turn, SIMD3<Float>(repeating: scale))
        game.poseBoard()
        game.layoutPanels()
    }

    /// The picture: the world stops, clips and all, with any blasts at the age they look best.
    private static func still(_ name: String, _ game: GameController, on p: SIMD3<Float>, away: Float, down: Float, round: Float,
                              blasts: [(at: SIMD3<Float>, size: Float, color: UIColor, age: Float)] = []) async {
        game.photoFreeze = true
        lean(game, on: p, away: away, down: down, round: round)
        game.effects.eye = game.local(game.viewer().eye)
        for blast in blasts {
            game.effects.explosion(at: blast.at, size: blast.size, color: blast.color)
            pass(blast.age, game)
        }
        for c in game.combatants { c.puppet?.setPaused(true) }
        try? await Task.sleep(for: .seconds(0.6))
        await shot(name, game)
        for c in game.combatants { c.puppet?.setPaused(false) }
    }

    private static func pass(_ seconds: Float, _ game: GameController) {
        for _ in 0..<Int(seconds * 90) {
            game.effects.update(dt: 1.0 / 90)
            game.depths?.tick(dt: 1.0 / 90, eye: game.effects.eye)
        }
    }
}
#endif
