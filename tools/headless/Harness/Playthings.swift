// The two cards that set a robot up for your finger: the Bumper and the Magnet.
import Foundation
import RealityKit
import simd

/// A quiet board, and robots that stay where they're put unless they're told to walk.
@MainActor
private func playground(level: Int) -> (World, (CardKind, Team, SIMD3<Float>, Bool) -> Combatant) {
    let w = quietFight(level: level), g = w.game
    return (w, { card, team, p, still in
        let c = g.spawn(card, team: team, at: p, cardLevel: 1, count: 1).first!
        g.breakShield(c)
        c.bomb = false
        (c.maxHP, c.hp) = (9000, 9000)
        if still { c.stats.speed = 0 }
        return c
    })
}

@MainActor
private func forgetHints() {
    for key in [Prefs.usedBumper, Prefs.usedMagnet] { UserDefaults.standard.removeObject(forKey: key) }
}

@MainActor
func bumperChecks() {
    print("Bumper")
    forgetHints()
    defer { forgetHints() }
    check(Campaign.levels.contains { $0.unlocks == .bumper } && CardKind.bumper.role == .building && CardKind.bumper.cost == 2, "a 2-energy building a level unlocks")
    var (w, robot) = playground(level: 2)
    var g = w.game
    let theirs = SIMD3<Float>(0.03, 0, -0.1)
    check(g.canDeploy(.bumper, at: theirs, team: .player) && !g.canDeploy(.turret, at: theirs, team: .player), "it goes anywhere on the board")
    check(!g.canDeploy(.bumper, at: Layout.turretSpot(.enemy, lane: 0) + SIMD3(0.03, 0, 0), team: .player), "but not up against a building")

    let pad = g.spawn(.bumper, team: .player, at: SIMD3(0, 0, 0.1), cardLevel: 1).first!
    check(g.popups.contains { $0.text == "BUMPER" }, "the first one says what it's for")
    let walker = robot(.scrappers, .enemy, SIMD3(0, 0, 0.02), false), tank = robot(.crusher, .enemy, SIMD3(0.045, 0, 0.1), true)
    let far = robot(.troopers, .enemy, SIMD3(-0.085, 0, 0.1), true)
    far.stats.damage = 0
    var flew = false, dipped: Float = 0, white = false
    w.seen = { _ in
        if walker.state == .airborne { flew = true }
        if let cap = pad.head { dipped = max(dipped, -cap.position.y) }
        if pad.kick != nil { white = true }
    }
    for _ in 0..<Int(5 / dt) where !flew { w.step() }
    let hit = walker.position.z, bare = walker.hp
    check(flew && walker.thrown, "a scrapper walks into it and is off its feet")
    check(abs(walker.maxHP - bare - CardKind.bumper.stats.damage) < 1 && tank.hp < tank.maxHP, "that hurts a little, big ones too")
    w.idle(Tuning.bumperAir + 0.1)
    check(walker.state == .stunned && hit - walker.position.z > 0.03 && walker.hp == bare, "it lands \(cm(hit - walker.position.z)) back where it came from, none the worse for that")
    check(tank.state != .airborne && abs(tank.position.x - 0.045) < 0.02, "a crusher only loses a step")
    check(far.hp == far.maxHP, "it doesn't shoot")
    check(dipped > 0.002 && white, "its cap goes down on its spring (\(String(format: "%.1f", dipped * 1000)) mm)")
    w.seen = nil
    check(g.stats.ringOuts == 0 && g.stats.strikes == 0 && g.stats.bonks == 0, "none of that is your doing")
    for c in [walker, tank, far] { g.kill(c, by: nil) }
    w.idle(1)
    check(pad.kick == nil && abs(pad.head?.position.y ?? 1) < 1e-5, "and its cap comes to rest")

    // One you flick into it.
    let prey = robot(.scrappers, .enemy, SIMD3(0, 0, 0.19), true)
    w.idle(0.7)
    g.energy = 2
    let before = g.energy
    g.launch(prey, along: SIMD3(0, 0, -1), power: 1.4)
    var fastest: Float = 0, back = false
    for _ in 0..<Int(0.5 / dt) where !back {
        fastest = max(fastest, -prey.velocity.z)
        w.step()
        back = prey.velocity.z > 0
    }
    check(back && prey.velocity.z > fastest * 1.1, "a robot you flick into it comes off harder than it went in (\(String(format: "%.2f to %.2f m/s", fastest, prey.velocity.z)))")
    check(g.stats.bonks == 1 && g.popups.contains { $0.text == "BONK!" } && g.energy > before + 0.9, "BONK, and a point of energy")
    check(Prefs.bool(Prefs.usedBumper, default: false), "so it needn't say what it's for again")
    for _ in 0..<Int(2 / dt) where prey.state != .falling && prey.isAlive { w.step() }
    check(prey.state == .falling || !prey.isAlive, "off the near edge with it")

    // Between two of them.
    g.kill(pad, by: nil)
    w.idle(1)
    let pads = [-0.055, 0.055].map { g.spawn(.bumper, team: .player, at: SIMD3(Float($0), 0, 0.02), cardLevel: 1).first! }
    let ball = robot(.scrappers, .enemy, SIMD3(0, 0, 0.02), true)
    pads.forEach { $0.cooldown = 100 }
    w.idle(0.7)
    let count = g.stats.bonks
    g.launch(ball, along: SIMD3(1, 0, 0), power: 1)
    w.idle(0.5)
    check(g.stats.bonks - count >= 2 && g.popups.contains { $0.text.hasPrefix("PINBALL") }, "back and forth between two: PINBALL (\(g.stats.bonks - count))")

    // Its mod, near the edge.
    (w, robot) = playground(level: 2)
    g = w.game
    g.spawn(.bumper, team: .player, at: SIMD3(0.16, 0, 0.1), cardLevel: 3)
    let edgy = robot(.scrappers, .enemy, SIMD3(0.2, 0, 0.1), true)
    var out = false
    for _ in 0..<Int(3 / dt) where !out {
        w.step()
        out = edgy.state == .falling
    }
    check(out && g.stats.ringOuts == 1, "Kickback throws one right off the edge")

    let old = g.spawn(.bumper, team: .player, at: SIMD3(-0.1, 0, 0.1), cardLevel: 1).first!
    w.idle(CardKind.bumper.lifetime - 1)
    check(old.isAlive, "it stands for most of its \(Int(CardKind.bumper.lifetime)) s")
    w.idle(2)
    check(!old.isAlive, "and then its power's gone")
    g.clearBattlefield()
    check(g.combatants.isEmpty, "nothing's left of it after the fight")
}

@MainActor
func magnetChecks() {
    print("Magnet")
    forgetHints()
    defer { forgetHints() }
    check(Campaign.levels.contains { $0.unlocks == .magnet } && CardKind.magnet.role == .spell && CardKind.magnet.cost == 3, "a 3-energy spell a level unlocks")
    var (w, robot) = playground(level: 2)
    var g = w.game
    let spot = SIMD3<Float>(0, 0, 0.02)
    let near = [SIMD3<Float>(0.09, 0, 0.02), SIMD3(-0.08, 0, 0.06), SIMD3(0.02, 0, -0.07), SIMD3(-0.03, 0, 0.1)].map { robot(.scrappers, .enemy, $0, false) }
    let drone = robot(.drones, .enemy, SIMD3(-0.07, 0, -0.03), false), away = robot(.scrappers, .enemy, SIMD3(0.18, 0, -0.1), true)
    let mine = robot(.troopers, .player, SIMD3(0.05, 0, 0.09), true), tank = robot(.crusher, .enemy, SIMD3(0.06, 0, -0.03), true)
    mine.stats.damage = 0
    w.idle(0.6)
    let stood = (away: away.position, mine: mine.position, tank: tank.distance(to: mine))
    g.cast(.magnet, team: .player, at: spot, cardLevel: 1)
    check(g.magnets.count == 1 && g.board?.findEntity(named: "magnet") != nil && g.popups.contains { $0.text == "MAGNET" }, "it lands where it's dropped, and the first one says what to do")
    let reach = CardKind.magnet.spell.radius
    _ = stood.tank
    let wide = near.map { simd_distance($0.flat, spot.xz) }.max()!
    w.idle(Tuning.magnetWake + 1.6)
    let tight = near.map { simd_distance($0.flat, spot.xz) }.max()!
    check(tight < 0.06 && wide > 0.08, "four scrappers from up to \(cm(wide)) off are in a pile, \(cm(tight)) round it")
    check(near.allSatisfy { $0.state == .stunned && $0.puppet?.current == .held && $0.target == nil }, "struggling, and no good for anything else")
    check(simd_distance(drone.flat, spot.xz) < 0.07, "a drone comes down to it too")
    check(simd_distance(away.position, stood.away) < 0.002 && simd_distance(mine.position, stood.mine) < 0.004, "one out of reach (\(cm(reach))) stays where it was, and so do yours")
    check(tank.state != .stunned && simd_distance(tank.flat, spot.xz) < 0.06, "a crusher is dragged, slower, but goes on")
    // Your finger goes into it.
    let strikes = g.stats.strikes
    let one = near.min { $0.position.z > $1.position.z }!
    g.launch(one, along: simd_normalize((spot - one.position).flat), power: 1.2)
    w.idle(0.5)
    check(g.stats.piled >= 3 && g.stats.strikes > strikes, "a flick into the pile is a strike, and \(g.stats.piled) go up")
    check(Prefs.bool(Prefs.usedMagnet, default: false), "and it needn't say so again")
    w.idle(Tuning.magnetTime)
    check(g.magnets.isEmpty && g.board?.findEntity(named: "magnet") == nil && g.combatants.allSatisfy { $0.pull == .zero }, "then it lets go and is gone")
    w.idle(1)
    check(near.filter(\.isAlive).allSatisfy { $0.state != .stunned }, "and whoever's left goes on")

    // A boss.
    (w, robot) = playground(level: 2)
    g = w.game
    let boss = robot(.titan, .enemy, SIMD3(0.06, 0, 0), true)
    boss.boss = .overlord
    w.idle(0.6)
    let held = boss.position
    g.cast(.magnet, team: .player, at: spot, cardLevel: 1)
    w.idle(2)
    check(simd_distance(boss.position, held) < 0.002, "a boss doesn't budge")
    boss.boss = nil

    // Its mod.
    (w, robot) = playground(level: 2)
    g = w.game
    let shocked = robot(.scrappers, .enemy, SIMD3(0.12, 0, 0.02), true)
    w.idle(0.6)
    g.cast(.magnet, team: .player, at: spot, cardLevel: 3)
    w.idle(Tuning.magnetWake + Tuning.magnetTime - 0.1)
    check(shocked.hp == shocked.maxHP && simd_distance(shocked.flat, spot.xz) < 0.06, "at level 3 it reaches further")
    w.idle(0.2)
    let zap = Tuning.dischargeDamage * Tuning.levelBoost(3)
    check(abs(shocked.maxHP - shocked.hp - zap) < 1 && shocked.stun > 0.5, "and zaps them as it lets go (\(Int(shocked.maxHP - shocked.hp)))")

    // Across the gap in Chrome Heights.
    (w, robot) = playground(level: 5)
    g = w.game
    check(g.mapLayout == .heights, "Chrome Heights has a gap")
    let x = (g.bridges.min() ?? 0) + (g.bridges.max() ?? 0)
    let doomed = robot(.scrappers, .enemy, SIMD3(x / 2, 0, -Tuning.gapHalf - 0.02), true), flyer = robot(.drones, .enemy, SIMD3(x / 2 + 0.03, 0, -Tuning.gapHalf - 0.02), true)
    w.idle(0.6)
    g.cast(.magnet, team: .player, at: SIMD3(x / 2, 0, Tuning.gapHalf + 0.03), cardLevel: 1)
    var fell = false
    for _ in 0..<Int(2.5 / dt) where !fell {
        w.step()
        fell = doomed.state == .falling
    }
    check(fell && g.stats.pitDrops == 1, "one across the gap from it goes down the gap")
    w.idle(0.6)
    check(flyer.isAlive && flyer.state != .falling && flyer.position.z > -Tuning.gapHalf, "one that flies comes across")
    g.clearBattlefield()
    check(g.magnets.isEmpty, "nothing's left of it after the fight")

    // Somebody who had won those missions before the cards were there.
    var save = Progress()
    save.stars = [1: 3, 2: 3, 3: 2, 4: 1]
    save.unlocked = Campaign.starterDeck + [.drones, .emp, .crusher, .buzzsaw]
    let older = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(save)) as! [String: Any]
    let data = try! JSONSerialization.data(withJSONObject: older.filter { $0.key != "fresh" })
    let now = try! JSONDecoder().decode(Progress.self, from: data)
    check(now.fresh == [.bumper, .magnet] && Set(now.unlocked) == Set(save.unlocked + [.bumper, .magnet]), "an older save gets both for the missions it has won, marked as new, and keeps the rest")
    g.progress = now
    g.sawNewCards()
    check(g.progress.fresh.isEmpty, "until you've been to the deck")
}

private func cm(_ metres: Float) -> String { String(format: "%.1f cm", metres * 100) }
