// After a win your robots come back to your edge and cheer, and one of them wants its fist bumped.
import Foundation
import RealityKit
import simd

@MainActor
extension World {
    /// Their core falls, and the results come up.
    func win() {
        if let core = base(.enemy, .core) { game.damage(core, core.hp + 1, from: nil, team: .player) }
        for _ in 0..<Int(5 / dt) where game.phase == .battle { step() }
    }

    /// Your left fist, `off` metres from the one that's held out to you.
    func offer(_ off: Float, for seconds: Float = 0.2) {
        guard let friend = game.homecoming?.friend else { return }
        for _ in 0..<max(1, Int(seconds / dt)) { step(left: HandPose(fistAt: world(game.fist(of: friend)) + SIMD3(0, 0, off))) }
    }
}

@MainActor
func bumpChecks() {
    print("Fist bump")
    defer { UserDefaults.standard.removeObject(forKey: Prefs.usedBump) }
    UserDefaults.standard.removeObject(forKey: Prefs.usedBump)
    var w = quietFight(level: 5)
    var g = w.game
    w.tracking.injectHandsAuthorized(true)
    defer { w.tracking.injectHandsAuthorized(false) }
    func robot(_ card: CardKind, _ team: Team, _ p: SIMD3<Float>) -> Combatant {
        let c = g.spawn(card, team: team, at: p, cardLevel: 1, count: 1).first!
        (c.maxHP, c.hp) = (90000, 90000)
        return c
    }
    let near = robot(.troopers, .player, SIMD3(-0.12, 0, 0.2)), far = robot(.troopers, .player, SIMD3(0.1, 0, -0.1)), big = robot(.crusher, .player, SIMD3(0.04, 0, 0.12))
    let drone = robot(.drones, .player, SIMD3(-0.05, 0, 0)), foe = robot(.scrappers, .enemy, SIMD3(0.02, 0, -0.05)), traitor = robot(.troopers, .enemy, SIMD3(0.14, 0, 0.16))
    w.idle(0.8)
    traitor.team = .player
    traitor.hackedFrom = .enemy
    for c in [near, far, big, drone, foe, traitor] { c.stats.speed = 0 }
    let scrap = g.progress.scrap
    w.win()
    check(g.phase == .results && g.homecoming?.friend === near, "a win: the trooper nearest to you is the one")
    let paid = g.progress.scrap - scrap, shown = g.result?.scrap ?? 0
    check(near.state == .moving && far.state == .moving && foe.home == nil && traitor.home == nil, "yours set out for your edge; theirs and the one you'd hacked don't")
    var walked = false, out = false
    w.seen = { game in
        if [.walk, .run].contains(near.puppet?.current) { walked = true }
        if game.homecoming?.waits == true { out = true }
    }
    for _ in 0..<Int(6 / dt) where !out { w.step() }
    w.idle(0.1)
    w.seen = nil
    check(walked && out && near.offersFist && near.puppet?.current == .bump, "it walks up to your edge and holds its fist out")
    check(near.position.z > Layout.halfDepth - 0.05 && abs(near.position.x) > 0.08, "beside your core, where you can reach it (\(near.position))")
    check(g.popups.contains { $0.text == "FIST BUMP?" && $0.detail?.contains("touch") == true }, "the first time it says what it wants")
    w.idle(Tuning.homeTime)
    let squad = [far, big, drone]
    check(squad.allSatisfy { $0.home == nil && $0.puppet?.current == .cheer && $0.position.z > 0.2 }, "the others stand round it and cheer")
    let all = [near] + squad
    check(all.indices.allSatisfy { i in all.indices.allSatisfy { $0 == i || simd_distance(all[i].position, all[$0].position) > 0.03 } }, "nobody stands in anybody")
    check(all.allSatisfy { Layout.inBounds($0.position, margin: 0.01) }, "nor off the board")
    let eye = g.effects.eye, way = simd_normalize((eye - near.position).flat)
    check(simd_dot(near.entity.orientation.act(SIMD3(0, 0, 1)), way) > 0.98, "it looks at you")

    // What's a bump and what isn't.
    let before = g.progress.scrap
    w.offer(0.02, for: 1)
    check(g.homecoming?.done == false, "a hand that was lying there all along isn't one")
    w.offer(0.16)
    w.offer(0.07)
    check(g.homecoming?.done == false && near.offersFist, "nor one that comes near")
    w.offer(0.015)
    check(g.homecoming?.done == true && !near.offersFist, "your fist on its fist is")
    check(g.progress.scrap == before + Tuning.bumpScrap && g.result?.scrap == shown + Tuning.bumpScrap && paid == shown, "it pays \(Tuning.bumpScrap) scrap, and the results count it")
    check(g.popups.contains { $0.text == "FIST BUMP!" } && !g.popups.contains { $0.text == "FIST BUMP?" } && Prefs.bool(Prefs.usedBump, default: false), "and it won't have to ask again")
    w.idle(0.5)
    check(near.puppet?.current == .cheer, "it's beside itself")
    w.offer(0.2)
    w.offer(0.01)
    g.bumpFists()
    check(g.progress.scrap == before + Tuning.bumpScrap, "once a win")
    g.playNext()
    w.step()
    check(g.homecoming == nil && g.phase == .ready, "and on to the next mission")

    // Nobody left of yours: one comes out of your core. Look at it and pinch.
    w = quietFight(level: 5)
    g = w.game
    w.idle(0.5)
    for c in g.combatants where c.role == .unit { g.kill(c, by: nil) }
    w.win()
    guard let fresh = g.homecoming?.friend else { return check(false, "one comes out of your core") }
    check(fresh.card == .troopers && fresh.isAlive, "with none of yours left, one comes out of your core")
    g.handleTap(on: fresh.entity, worldPoint: w.world(fresh.position))
    check(g.homecoming?.done == false, "pinching it before its fist is out does nothing")
    w.idle(Tuning.homeTime + 0.3)
    check(!g.popups.contains { $0.text == "FIST BUMP?" } && fresh.offersFist, "it doesn't explain itself a second time")
    g.handleTap(on: fresh.entity, worldPoint: w.world(fresh.position))
    check(g.homecoming?.done == true, "looking at it and pinching does it too")

    // Cut off behind something: it's there in time all the same.
    w = quietFight(level: 5)
    g = w.game
    let stuck = robot(.troopers, .player, SIMD3(0.1, 0, 0.1))
    w.idle(0.7)
    w.win()
    if g.homecoming?.friend === stuck { stuck.stats.speed = 0 }
    w.idle(Tuning.homeTime + 0.2)
    check(stuck.offersFist && stuck.position.z > Layout.halfDepth - 0.05, "one that can't get through is there all the same")

    // A lost fight has nothing to cheer about, and the lab pays nothing.
    w = quietFight(level: 5)
    g = w.game
    if let core = w.base(.player, .core) { g.damage(core, core.hp + 1, from: nil, team: .enemy) }
    w.idle(4)
    check(g.phase == .results && g.homecoming == nil, "lose, and nobody comes")
}
