import Foundation
import RealityKit
import simd

/// Boss Rush: the three warlords in a row, and the clock.
@MainActor
func rushChecks() {
    print("Boss Rush")
    check(Siege.warlords.count == Boss.allCases.count && Set(Siege.warlords).count == Siege.warlords.count, "every warlord, once")
    check(Medal(time: 1) == .gold && Medal(time: Medal.gold.limit! + 1) == .silver && Medal(time: Medal.silver.limit! + 1) == .bronze && Medal(time: 9999) == .bronze,
          "the faster, the better the medal")
    check(clockTime(125) == "2:05" && clockTime(59) == "0:59", "times read as times")

    let w = World()
    w.setUp(level: 4)
    let g = w.game
    g.startSiege(rush: true)
    check(g.siege == nil, "locked until mission \(Siege.rushUnlock) is won")
    g.progress.stars[Siege.rushUnlock] = 1
    g.startSiege(rush: true)
    w.step()
    check(g.siege?.rush == true && g.phase == .ready && g.level.id == Siege.rushID && g.mapLayout == .gate && g.combatants.allSatisfy { $0.team == .player },
          "it opens at the gate, with only your base")
    check(g.bossesToCome == Siege.warlords, "all three of them are made ready")
    w.idle(2)
    let spots = g.heralds.map { $0.root.position }
    check(spots.count == 3 && Set(spots.map { ($0.x * 1000).rounded() }).count == 3, "and they stand on their half in light, side by side (\(spots))")
    check(!g.breachesOn && !g.nestsOn && !g.podsOn && !g.crawlersCome && g.nextEvent == .infinity, "nothing else comes out of the blue: it's a race")

    w.fight()
    check(g.siegeLine.hasPrefix("The Foreman in"), "the scoreboard says who's coming (\(g.siegeLine))")
    var order = [Boss](), most = 0, together = 0, escorts = [Int](), fell: Float?, gaps = [Float](), counted = true
    var lastClock = -1
    while g.phase == .battle && g.endTimer == nil && w.time < 400 {
        w.step()
        let bosses = w.enemies.filter(\.isBoss)
        together = max(together, bosses.count)
        most = max(most, w.enemies.count)
        if g.secondsLeft < lastClock { counted = false }
        lastClock = g.secondsLeft
        g.combatants.first { $0.team == .player && $0.role == .core }?.hp = 1e6
        guard let boss = bosses.first, let who = boss.boss else { continue }
        if order.last != who {
            order.append(who)
            escorts.append(0)
            if let fell { gaps.append(g.battleTime - fell) }
        }
        // Each stands for 25 seconds.
        if boss.stateTime >= 0, g.battleTime - (fell ?? 0) > 30 {
            escorts[escorts.count - 1] = w.enemies.count - 1
            g.kill(boss, by: nil)
            fell = g.battleTime
        }
    }
    check(order == Siege.warlords && together == 1, "they come one at a time, in their order (\(order.map(\.rawValue)))")
    check(gaps.allSatisfy { abs($0 - Siege.rushRest) < 1.5 } && gaps.count == 2, "the next one a few seconds after the last one's fall (\(gaps))")
    check(escorts.allSatisfy { $0 > 0 } && most <= Siege.escortMost + 1, "robots come along, but never a crowd (\(escorts), most \(most))")
    check(counted && abs(Float(g.secondsLeft) - g.battleTime) < 1.1, "the clock counts up")
    check(g.progress.rushBeaten == 3, "who you've beaten is yours at once")
    w.idle(4)
    let r = g.result, time = r?.rushTime ?? 0
    check(r?.won == true && r?.siegeWaves == 3 && abs(Float(time) - (fell ?? 0)) < 1.1 && g.progress.rushBest == time && r?.newBest == true,
          "the last one's fall stops the clock, and it's a record (\(time) s)")
    check(g.progress.siegeBest == 0 && g.trophy == nil && r?.feats.contains(.kingslayer) == true, "it isn't a Last Stand, and it earns its feat")
    check(g.progress.rushMedal == Medal(time: time), "with the medal it's worth")

    // A slower run, and a faster one.
    for (seconds, record) in [(Float(time) + 20, false), (60, true)] {
        g.startSiege(rush: true)
        w.step()
        w.fight()
        g.siege?.wave = 3
        g.siege?.cleared = 2
        g.siegeClock.timer = 0
        w.idle(2)
        g.battleTime = seconds
        if let boss = w.enemies.first(where: \.isBoss) { g.kill(boss, by: nil) }
        w.idle(4)
        check(g.result?.won == true && g.result?.newBest == record, "\(Int(seconds)) s is \(record ? "a record" : "no record")")
    }
    check(g.progress.rushBest <= 62 && g.progress.rushMedal == .gold && g.progress.feats.contains(.goldRush), "the fastest stays, and it's gold")

    // Lose your core.
    g.startSiege(rush: true)
    w.step()
    w.fight()
    w.idle(Siege.firstWave + 1)
    if let core = w.base(.player, .core) {
        core.hp = 0
        g.kill(core, by: nil)
    }
    w.idle(3)
    check(g.result?.won == false && g.result?.siegeWaves == 0 && g.result?.newBest == false && g.progress.rushBest <= 62, "losing your core ends it, and takes nothing away")

    // And Last Stand is still itself.
    g.progress.stars[Siege.unlockLevel] = 1
    g.startSiege()
    w.step()
    check(g.siege?.rush == false && g.level.id == Siege.levelID && g.siege?.waves == Siege.waves && !g.inRush && g.breachesOn, "Last Stand is as it was")
    let data = try? JSONEncoder().encode(g.progress), back = data.flatMap { try? JSONDecoder().decode(Progress.self, from: $0) }
    check(back?.rushBest == g.progress.rushBest && back?.rushBeaten == 3, "the record is in the save")
    g.choose(level: 1)
}

/// How long it takes somebody: `ONLY=rushReport RUNS=8`.
@MainActor
func rushReport(runs: Int) {
    print("Boss Rush (\(runs) runs per style and stage): seconds, or how many were beaten")
    for (level, stage) in [(5, "just opened"), (9, "two districts on"), (13, "campaign won")] {
        for style in [Style.casual, .skilled] {
            var times = [Int](), beaten = [Int](), stars = 0
            for _ in 0..<runs {
                _ = play(level: level, style: style, siege: true, rush: true)
                if let r = lastResult, r.won, let t = r.rushTime { times.append(t); stars += r.stars } else { beaten.append(lastResult?.siegeWaves ?? -1) }
            }
            print("  \(stage), \(style.rawValue): won \(times.count) of \(runs) in \(times.sorted()), \(Float(stars * 10 / max(times.count, 1)) / 10) stars; lost after \(beaten.sorted())")
            check(!beaten.contains(-1), "every run ends")
        }
    }
}
