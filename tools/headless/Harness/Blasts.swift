// Fire, smoke and light (Effects, Sprites), and what the biggest blasts do to a fight.
import Foundation
import RealityKit
import UIKit

@MainActor
func blastChecks() {
    print("Blasts")
    check(Sprites.loadedCount == 22, "every picture for fire, smoke, light and shadow is in the app (\(Sprites.loadedCount) of 22)")
    let w = quietFight(level: 1)
    let g = w.game
    let fx = g.effects

    // One blast, from its flash to the last of its smoke.
    fx.clear()
    fx.explosion(at: SIMD3(0, 0.02, 0.1), size: 0.02)
    let fire = fx.root.children.compactMap { $0 as? ModelEntity }.first { $0.isEnabled && $0.model?.mesh.kind.hasPrefix("fx-blast") == true }
    check(fire != nil && fx.flare.isEnabled, "a blast has fire in it, and lights up what's round it")
    var frames: [Int] = [], turned = true
    for _ in 0..<Int(2 / dt) {
        w.step()
        guard let fire, let kind = fire.model?.mesh.kind, kind.hasPrefix("fx-blast"), let frame = Int(kind.dropFirst("fx-blast-".count)) else { break }
        if frames.last != frame { frames.append(frame) }
        if simd_dot(fire.orientation.act(SIMD3(0, 0, 1)), simd_normalize(fx.eye - fire.position)) < 0.999 { turned = false }
    }
    check(frames.count > 50 && zip(frames, frames.dropFirst()).allSatisfy(<), "its film plays once, in order (\(frames.count) frames)")
    check(turned, "and faces you all the way")
    check(!fx.flare.isEnabled, "its light goes out")

    // A tower stands in the fire until that hides it.
    if let tower = w.base(.enemy, .tower(lane: 0)) {
        func wrecks() -> Int { w.board.children.filter { $0.name == "wreck" }.count }
        g.damage(tower, tower.hp + 1, from: nil, team: .player)
        w.step()
        let standing = tower.entity.isEnabled && wrecks() == 0
        w.idle(1.5)
        check(standing && !tower.entity.isEnabled && wrecks() == 1, "a falling tower stands until the fire hides it, then it's a wreck")
    }

    // A knock, and a still hand beside a robot: the board moves, the hand mustn't count as flicking it.
    let robot = g.spawn(.crusher, team: .enemy, at: SIMD3(0.05, 0, 0.1), cardLevel: 1).first!
    robot.stats.speed = 0
    w.idle(0.8)
    let home = w.board.position
    let hand = HandPose(flickAt: w.world(robot.position + SIMD3(0, 0.02, 0.03)), loaded: true)
    let flicks = g.stats.flicks
    var moved: Float = 0
    for k in 0..<Int(1.5 / dt) {
        if k % 12 == 0 && k < 90 { g.rattle(1) }
        w.step(right: hand)
        moved = max(moved, simd_distance(w.board.position, home))
    }
    check(moved > 0.0005 && moved < 0.005 && w.board.position == home,
          String(format: "a knock shakes the board (%.1f mm) and leaves it exactly where it was", moved * 1000))
    check(g.stats.flicks == flicks && robot.isAlive, "and a hand held still isn't read as a flick meanwhile")
    UIAccessibility.isReduceMotionEnabled = true
    g.rattle(1)
    w.step()
    check(w.board.position == home, "with Reduce Motion on, it stays put")
    UIAccessibility.isReduceMotionEnabled = false

    // A boss goes with blasts all over it, then all at once.
    if let boss = g.spawnBoss(.overlord, at: SIMD3(0, 0, -0.1)) {
        w.idle(0.7)
        g.kill(boss, by: nil)
        w.idle(0.5)
        let there = boss.entity.parent != nil
        w.idle(1.6)
        check(there && boss.entity.parent == nil, "a dying boss goes down, and is gone in its last blast")
    }
    w.idle(4)
    // The more it means, the bigger it goes up.
    func biggest(_ act: () -> Void) -> Float {
        act()
        var most: Float = 0
        for _ in 0..<Int(1.8 / dt) {
            w.step()
            for card in fx.root.children where card.isEnabled && (card as? ModelEntity)?.model?.mesh.kind.hasPrefix("fx-blast") == true { most = max(most, card.scale.x) }
        }
        w.idle(2)
        return most
    }
    let bomber = g.spawn(.crusher, team: .enemy, at: SIMD3(-0.1, 0, 0.05), cardLevel: 1).first!
    bomber.bomb = true
    w.idle(0.7)
    let bomb = biggest { g.detonate(bomber, flicked: true) }
    let tower = biggest { if let t = w.base(.enemy, .tower(lane: 2)) { g.damage(t, t.hp + 1, from: nil, team: .player) } }
    let boss = biggest { if let b = g.spawnBoss(.overlord, at: SIMD3(0, 0, -0.1)) { w.idle(0.7); g.kill(b, by: nil) } }
    check(bomb > 0.1 && tower > bomb * 1.2 && boss > tower * 1.2, String(format: "a bomb, a tower and a boss go up each bigger than the last (%.2f, %.2f, %.2f m)", bomb, tower, boss))
    // Energy you win flies to your bar, wherever that is.
    w.idle(2)
    fx.clear()
    func darts() -> [Entity] { fx.root.children.filter { $0.isEnabled && ($0 as? ModelEntity)?.model?.mesh.kind.hasPrefix("fx-streak") == true } }
    g.winEnergy(3, from: SIMD3(-0.2, 0.02, -0.1))
    let sent = darts().count
    var nearest: [ObjectIdentifier: Float] = [:], ahead = true
    var was: [ObjectIdentifier: SIMD3<Float>] = [:]
    for _ in 0..<Int(0.9 / dt) {
        w.step()
        for dart in darts() {
            let id = ObjectIdentifier(dart)
            nearest[id] = min(nearest[id] ?? 1, simd_distance(dart.position, Layout.energyBar))
            if let was = was[id], simd_dot(simd_normalize(dart.position - was), dart.orientation.act(SIMD3(0, 1, 0))) < 0.99 { ahead = false }
            was[id] = dart.position
        }
    }
    check(sent == 3 && nearest.count == 3 && nearest.values.allSatisfy { $0 < 0.03 } && ahead && darts().isEmpty,
          "energy you win flies to your bar, a dart for each point (\(sent), \(nearest.values.map { Int($0 * 1000) }.sorted()) mm off at the end)")
    w.idle(8)
    let shown = fx.root.children.filter { $0.isEnabled }.count
    check(fx.count < 20 && shown == fx.count, "and it all clears away (\(fx.count) left)")

    // Everything of theirs goes with their core, after the stars are counted. Yours can't be hurt any more.
    let last = quietFight(level: 2)
    let towers = last.game.combatants.filter { $0.team == .enemy && $0.role != .core && $0.isBaseBuilding }
    let squad = last.game.spawn(.troopers, team: .enemy, at: SIMD3(-0.1, 0, -0.1), cardLevel: 1)
        + last.game.spawn(.mech, team: .enemy, at: SIMD3(0.1, 0, 0.2), cardLevel: Tuning.maxCardLevel)
    let own = last.game.spawn(.scrappers, team: .player, at: SIMD3(0.1, 0, 0.3), cardLevel: 1)
    last.idle(0.7)
    if let core = last.base(.enemy, .core), let mine = last.base(.player, .core) {
        last.game.damage(core, core.hp + 1, from: nil, team: .player)
        last.step()
        let dead = towers.allSatisfy { !$0.isAlive && $0.entity.isEnabled }
        last.game.damage(mine, mine.hp + 1, from: nil, team: .enemy)
        last.idle(1.2)
        let slow = last.game.slowMo.left > 0 && squad.allSatisfy { !$0.isAlive && abs(clipSpeed($0) - last.game.slowMo.scale) < 1e-3 }
        last.idle(0.8)
        check(slow && squad.allSatisfy { clipSpeed($0) == 1 }, "their robots sag in slow motion, like the blast, and drop when it lets go")
        check(last.game.popups.contains { $0.text == "CORE DESTROYED" } && !last.game.popups.contains { $0.text == "VICTORY" }
              && last.game.musicForPhase == nil, "the music stops, and the banner says what fell; the results say you've won")
        let wrecks = last.board.children.filter { $0.name == "wreck" }.count
        check(towers.count == 2 && dead && last.game.phase == .battle && towers.allSatisfy { !$0.entity.isEnabled } && wrecks == 3,
              "a fallen core takes both its towers with it, before the results come up (\(wrecks) wrecks)")
        check(last.game.playerStars == 3 && last.game.enemyStars == 0 && mine.isAlive, "they're worth no more stars, and nothing of yours falls after that")
        check(squad.count == 4 && squad.allSatisfy { !$0.isAlive && $0.entity.parent === last.game.effects.root && $0.puppet?.current == .die }
              && !last.game.combatants.contains { $0.team == .enemy && $0.role == .unit && $0.isAlive } && own.allSatisfy(\.isAlive),
              "their robots drop where they stand and lie there, no pilot climbs out, and yours stand")
        last.idle(0.5)
        check(last.game.result?.stars == 3, "and it's a win with three")
    }

    // The same with your shells still in the air and a robot of theirs flicked: what comes with those mustn't crowd out the end.
    let busy = quietFight(level: 2)
    let end = busy.game
    for x: Float in [-0.12, -0.04, 0.04, 0.12] {
        for gun in end.spawn(.mech, team: .player, at: SIMD3(x, 0, -0.17), cardLevel: 1) { (gun.stats.speed, gun.stats.range) = (0, 0.4) }
    }
    let doomed = end.spawn(.scrappers, team: .enemy, at: SIMD3(0.12, 0, 0.15), cardLevel: 1)
    busy.idle(0.7)
    if let core = busy.base(.enemy, .core) {
        core.maxHP = 1e6
        core.hp = 1e6
        for _ in 0..<Int(6 / dt) where end.projectiles.filter({ $0.kind == .shell && $0.team == .player }).count < 3 { busy.step() }
        let shells = end.projectiles.filter { $0.kind == .shell }.count
        doomed[0].velocity = SIMD3(0.1, 0.9, 0)
        end.setState(doomed[0], .airborne)
        end.damage(core, core.hp + 1, from: nil, team: .player)
        var most = 0, biggest: Float = 0
        for _ in 0..<Int(2.2 / dt) {
            busy.step()
            most = max(most, end.effects.count)
            for card in end.effects.root.children where card.isEnabled && (card as? ModelEntity)?.model?.mesh.kind.hasPrefix("fx-blast") == true { biggest = max(biggest, card.scale.x) }
        }
        check(shells >= 3 && biggest > 0.35, "with \(shells) shells in the air the core's last blast still shows (\(most) pieces at once, of \(end.effects.budget))")
        check(doomed.dropFirst().allSatisfy { !$0.isAlive && $0.entity.parent === end.effects.root }, "and their robots lie where they dropped")
        busy.idle(3)
        end.effects.budget = 0
        end.effects.explosion(at: SIMD3(0, 0.02, 0.1), size: 0.02)
        let left = end.effects.root.children.filter { $0.isEnabled && ($0 as? ModelEntity)?.model?.mesh.kind.hasPrefix("fx-blast") == true }.count
        check(left == 1, "a blast has its fire even when there's no room for the rest (\(left))")
    }
}
