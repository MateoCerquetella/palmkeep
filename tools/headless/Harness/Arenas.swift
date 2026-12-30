import Foundation
import RealityKit
import simd

/// The arenas: which level gets which, that everything finds its way over the bridges and round the shaft, and
/// what happens to a robot that goes down.

@MainActor
private let walkers = CardKind.allCases.filter { $0.role == .unit && !$0.stats.flying }

@MainActor
func arenaChecks() {
    print("Arenas")
    let w = World()
    w.setUp(level: 1)
    let g = w.game
    for level in Campaign.levels {
        g.prepareLevel(level.id)
        let holes = w.board.children.filter { $0.name == "depths" }.count
        check(g.mapLayout == MapLayout.districts[level.district] && holes == (g.mapLayout == .docks ? 0 : 1) && g.slabSkin == g.mapLayout.skin
              && w.board.children.filter { $0.name == "slab" }.count == 1,
              "level \(level.id): its district's arena, laid out once (\(g.mapLayout.name), \(holes) holes)")
    }
    check(MapLayout.allCases.allSatisfy { $0.note.count <= 56 }, "every arena has one rule, on one line")
    check(w.board.findEntity(named: "dressing") == nil && w.board.findEntity(named: "sign") == nil, "no clutter around the board")
    let hole = w.board.findEntity(named: "hole")?.components[PortalComponent.self]
    check(hole?.target === g.depths?.world && g.depths?.world.components.has(WorldComponent.self) == true, "a hole looks into the world under the board")
    g.boardLook = .none
    check(w.board.findEntity(named: "slab") == nil && w.board.findEntity(named: "hole") != nil, "without the board drawn the hole is still there: so is its rule")
    g.boardLook = .board
    g.prepareLevel(1)
    check(g.depths == nil && w.board.findEntity(named: "hole") == nil && !g.inPit(.zero), "back in the docks there's none")

    // Whatever the board's width: solid where things stand and are played, a hole where it's drawn.
    for half in [Layout.widthRange.lowerBound, Layout.defaultHalfWidth, Layout.widthRange.upperBound] {
        Layout.halfWidth = half
        for arena in MapLayout.allCases {
            g.mapLayout = arena
            var soft: [SIMD3<Float>] = []
            for lane in [0, 2] {
                for k in -35...35 {
                    let p = SIMD3<Float>(Layout.lanes[lane], 0, Float(k) * 0.01)
                    if g.inPit(p) { soft.append(p) }
                }
            }
            for x in stride(from: -half, through: half, by: 0.01) where g.inPit(SIMD3(x, 0, 0.05)) || g.inPit(SIMD3(x, 0, -0.05)) { soft.append(SIMD3(x, 0, 0.05)) }
            check(soft.isEmpty && g.inPit(.zero) == (arena != .docks),
                  "\(arena), half width \(half): the outer lanes and both halves are solid, the hole is in the middle (\(soft.prefix(2)))")
            check(g.openLanes.allSatisfy { !g.inPit(SIMD3(Layout.lanes[$0], 0, 0)) }, "\(arena): a crate has a floor to land on")
        }
    }
    Layout.halfWidth = Layout.defaultHalfWidth

    // The Gauntlet rolls one a round, the same for everyone with that seed.
    g.progress.stars[Gauntlet.unlockLevel] = 1
    g.startGauntlet()
    let first = g.mapLayout
    g.prepareLevel(g.levelID)
    check(g.gauntlet != nil && g.mapLayout == first, "a Gauntlet round's arena is set by its seed")
    var rolled = Set<String>()
    for seed in 0..<40 { g.rollMap(seed: UInt64(seed) &* 0x9E37_79B9); rolled.insert(g.mapLayout.rawValue) }
    check(rolled == Set(MapLayout.districts.map(\.rawValue)), "and all three come up (\(rolled.sorted()))")

    // The next board's pictures are read while the results are up, so by then it's known which they are.
    for id in Campaign.levels.map(\.id) { g.progress.stars[id] = 3 }
    func win() {
        w.fight()
        g.finish(won: true)
        w.idle(3)
    }
    for id in [1, 4, 8, 12] {
        g.choose(level: id)
        win()
        let told = g.nextArena
        g.playNext()
        check(g.mapLayout == told, "after mission \(id) the next arena is known ahead (\(told))")
    }
    g.startGauntlet()
    for round in 1...4 {
        win()
        let told = g.nextArena
        g.nextGauntletRound()
        check(g.gauntlet?.round == round + 1 && g.mapLayout == told, "and after round \(round) of a Gauntlet (\(told))")
    }
}

/// An arena's pictures read ahead of its board (async, so it's run on its own before the others).
@MainActor
func fetchChecks() async {
    for arena in MapLayout.allCases {
        await Slab.fetch(arena)
        let read = TextureResource.made
        let board = Slab.loadTextures(arena.skin)
        if arena == .docks { _ = Slab.loadTextures("edge") }
        check(board != nil && TextureResource.made == read, "\(arena): its pictures were read ahead, its board reads none")
    }
}

/// Every ground robot there is, from five places across the board, over to the other side, in the time a walk like that takes.
@MainActor
private func crossings(level: Int, detour: Float) {
    for card in walkers {
        for team in [Team.player, .enemy] {
            let w = quietFight(level: level)
            let g = w.game
            let near: Float = team == .player ? 1 : -1
            var made: [Combatant] = []
            for x: Float in [-0.21, -0.1, 0, 0.09, 0.21] {
                made += g.spawn(card, team: team, at: SIMD3(x, 0, near * 0.13), cardLevel: 1, count: 1)
            }
            made.forEach { g.breakShield($0) }
            let speed = made[0].stats.speed
            var across = Set<Int>()
            for _ in 0..<Int((0.19 + detour) / speed * 1.35 / dt + 0.6 / dt) where across.count < made.count {
                w.step()
                for c in made where c.position.z * near < -0.055 { across.insert(c.id) }
            }
            check(across.count == made.count && made.allSatisfy(\.isAlive),
                  "\(g.mapLayout): \(card.rawValue) (\(team)) gets across from anywhere (\(across.count) of \(made.count): \(made.filter { !across.contains($0.id) }.map(\.position)))")
        }
    }
}

/// Your own turret, as near the way across as it may stand, never shuts it: the big ones still get over.
@MainActor
private func turretInTheWay(level: Int, spots: [SIMD3<Float>]) {
    var stuck: [String] = []
    var tried = 0
    for card in [CardKind.crusher, .mech, .titan] {
        for want in spots {
            let w = quietFight(level: level)
            let g = w.game
            // The nearest place to it that the game lets you build on.
            var best: SIMD3<Float>?
            for i in -30...30 {
                for k in 0...40 {
                    let p = SIMD3<Float>(want.x + Float(i) * 0.004, 0, 0.04 + Float(k) * 0.004)
                    if g.canDeploy(.turret, at: p, team: .player), best.map({ simd_distance($0, want) > simd_distance(p, want) }) ?? true { best = p }
                }
            }
            guard let spot = best else { continue }
            _ = g.spawn(.turret, team: .player, at: spot, cardLevel: 1)
            for x: Float in [-0.02, 0, 0.02] {
                let c = g.spawn(card, team: .player, at: SIMD3(want.x + x, 0, min(spot.z + 0.07, 0.24)), cardLevel: 1, count: 1).first!
                tried += 1
                for _ in 0..<Int((0.3 / c.stats.speed) * 1.6 / dt) where c.position.z > -0.055 { w.step() }
                if c.position.z > -0.055 { stuck.append("\(card.rawValue) at \(c.position.xz), turret at \(spot.xz)") }
                g.kill(c, by: nil)
                w.idle(0.1)
            }
        }
    }
    check(stuck.isEmpty, "level \(level): your own turret can't shut the way for the big ones (\(tried) tries; stuck: \(stuck))")
}

/// One of theirs, held still, with nothing on it that changes what a flick does.
@MainActor
private func dummy(_ card: CardKind, at p: SIMD3<Float>, in w: World) -> Combatant {
    let c = w.game.spawn(card, team: .enemy, at: p, cardLevel: 1, count: 1).first!
    c.stats.speed = 0
    w.game.breakShield(c)
    c.bomb = false
    c.elite = false
    w.idle(0.7)
    return c
}

/// Watches a robot go down: whether it was in the world below on the way, and that it's gone at the end.
@MainActor
private func goesDown(_ c: Combatant, in w: World) -> Bool {
    let g = w.game
    var below = false
    for _ in 0..<Int(3 / dt) {
        w.step()
        if c.state == .falling, c.entity.parent === g.depths?.world, c.entity.components.has(PortalCrossingComponent.self) { below = true }
        if !g.combatants.contains(where: { $0 === c }) { break }
    }
    return below && !c.isAlive && c.entity.parent == nil && !g.combatants.contains { $0 === c }
}

@MainActor
func gapChecks() {
    print("Chrome Heights")
    crossings(level: 5, detour: 0.16)
    turretInTheWay(level: 5, spots: [SIMD3(Layout.lanes[0], 0, 0.05), SIMD3(Layout.lanes[0] - 0.03, 0, 0.05), SIMD3(Layout.lanes[2], 0, 0.09), SIMD3(Layout.lanes[2] - 0.04, 0, 0.07)])
    // The hole comes and goes with the width it was built for.
    let brief = World()
    brief.setUp(level: 5)
    let corner = brief.board.findEntity(named: "handle-corner-1")!.position(relativeTo: nil)
    brief.game.dragHandle(named: "handle-corner-1", to: corner)
    brief.game.dragHandle(named: "handle-corner-1", to: corner - SIMD3(0.05, 0, 0))
    let hidden = brief.game.depths?.root.isEnabled == false
    brief.game.dragHandle(named: "handle-corner-1", to: corner)
    brief.game.endHandleDrag()
    check(hidden && brief.game.depths?.root.isEnabled == true, "a corner pulled in and back out leaves the gap where it was")
    brief.game.dragHandle(named: "handle-corner-1", to: corner)
    brief.game.dragHandle(named: "handle-corner-1", to: corner - SIMD3(0.05, 0, 0))
    brief.fight()
    check(brief.game.phase == .battle && brief.game.depths?.root.isEnabled == true && brief.game.builtHalfWidth == Layout.halfWidth,
          "and FIGHT with a corner still in your fingers builds it at its new width")
    var w = quietFight(level: 5)
    var g = w.game
    let bridge = Layout.lanes[0]
    check(g.inPit(.zero) && g.inPit(SIMD3(Layout.halfWidth - 0.01, 0, 0.01)) && !g.inPit(SIMD3(bridge, 0, 0)) && !g.inPit(SIMD3(0, 0, Tuning.gapHalf + 0.002)),
          "the gap is a drop from side to side; the bridges and the banks aren't")
    check(!g.inPit(g.edgePoint(near: SIMD3(1, 0, 0.005))), "nothing climbs back onto the board into the gap")
    // A crowd sent up the middle.
    let crowd = (0..<4).flatMap { k in g.spawn(.scrappers, team: .player, at: SIMD3(0, 0, 0.1 + 0.03 * Float(k)), cardLevel: 1) }
    var across = Set<Int>()
    for _ in 0..<Int(14 / dt) where across.count < crowd.count {
        w.step()
        for c in crowd where c.position.z < -Tuning.gapHalf - 0.02 { across.insert(c.id) }
    }
    check(across.count == crowd.count, "a crowd of \(crowd.count) sent up the middle all get over (\(across.count))")

    // Knocked in.
    w = quietFight(level: 5)
    g = w.game
    let robot = dummy(.scrappers, at: SIMD3(0.03, 0, -0.06), in: w)
    g.energy = 2
    g.launch(robot, along: SIMD3(0, 0, 1), power: 1)
    robot.position = SIMD3(0.03, 0.01, 0.004)
    robot.velocity = .zero
    check(goesDown(robot, in: w) && g.stats.pitDrops == 1 && g.stats.ringOuts == 1, "a robot knocked into the gap falls through the world below and is gone: a ring-out")
    check(g.energy > 2.9, "that pays like any other (\(g.energy))")

    // A heavy one takes two flicks at the brink, or one charged one; nowhere else, and never a boss.
    let edge = SIMD3<Float>(bridge, 0, 0)
    let crusher = dummy(.crusher, at: edge, in: w)
    g.launch(crusher, along: SIMD3(1, 0, 0), power: 1)
    check(crusher.state == .stunned && crusher.stun > 1, "a flick only staggers a crusher on a bridge")
    w.idle(0.3)
    check(crusher.isAlive && !g.inPit(crusher.position), "it stays on it")
    g.launch(crusher, along: SIMD3(1, 0, 0), power: 1)
    check(crusher.state == .airborne && goesDown(crusher, in: w) && g.stats.pitDrops == 2, "another while it reels knocks it in")
    let second = dummy(.crusher, at: edge, in: w)
    g.launch(second, along: SIMD3(1, 0, 0), power: 1, charged: true)
    check(second.state == .airborne && goesDown(second, in: w), "a charged one does it at once")
    let inland = dummy(.crusher, at: SIMD3(0, 0, -0.12), in: w)
    g.launch(inland, along: SIMD3(1, 0, 0), power: 1)
    g.launch(inland, along: SIMD3(1, 0, 0), power: 1, charged: true)
    w.idle(0.5)
    check(inland.isAlive && !inland.pitDrop, "away from the gap nothing does")
    let boss = dummy(.titan, at: edge, in: w)
    boss.boss = .overlord
    for _ in 0..<4 { g.launch(boss, along: SIMD3(1, 0, 0), power: 1, charged: true); w.idle(0.2) }
    check(boss.isAlive && boss.state != .falling && !g.inPit(boss.position), "a boss keeps its footing")

    // Shields take the first flick anywhere, but it doesn't leave a robot standing on air.
    let guarded = dummy(.scrappers, at: SIMD3(bridge + Tuning.bridgeHalf - 0.004, 0, 0), in: w)
    g.addShield(guarded)
    g.launch(guarded, along: SIMD3(1, 0, 0), power: 1)
    check(guarded.state == .stunned && !g.inPit(guarded.position), "a shielded one shoved off a bridge's side holds on")

    // Two that only want buildings meet on a bridge.
    w = quietFight(level: 5)
    g = w.game
    let ram = g.spawn(.crusher, team: .player, at: SIMD3(bridge, 0, 0.07), cardLevel: 1).first!
    let rival = g.spawn(.crusher, team: .enemy, at: SIMD3(bridge, 0, -0.07), cardLevel: 1).first!
    g.breakShield(rival)
    for _ in 0..<Int(35 / dt) where ram.isAlive && rival.isAlive { w.step() }
    check(!ram.isAlive || !rival.isAlive, "two crushers nose to nose on a bridge have it out (at \(ram.position.z) and \(rival.position.z))")

    // Cards: nothing gets built on a bridge, and a robot played over the gap stands on a bank.
    w = quietFight(level: 5)
    g = w.game
    for c in g.combatants where c.team == .enemy && c.role == .tower(lane: 0) { g.damage(c, c.hp + 1, from: nil, team: .player) }
    w.idle(0.5)
    check(g.isPushOpen(lane: 0) && g.canDeploy(.troopers, at: edge, team: .player) && !g.canDeploy(.turret, at: edge, team: .player)
          && !g.canDeploy(.turret, at: SIMD3(bridge, 0, -0.09), team: .player) && g.canDeploy(.turret, at: SIMD3(bridge, 0, -0.12), team: .player),
          "with that side open you can play robots on the bridge, but not a turret, there or at its foot")

    // A saw leaps it.
    g.launchSaw(team: .player, at: SIMD3(0.02, 0, 0.12), cardLevel: 1)
    var top: Float = 0, sunk = false
    while let saw = g.saws.first, saw.fade == nil, saw.drop == nil {
        w.step()
        top = max(top, saw.root.position.y)
        if g.inPit(saw.root.position) && saw.root.position.y <= 0 { sunk = true }
    }
    check(top > 0.01 && !sunk, "a buzzsaw leaps the gap (\(top))")
}

@MainActor
func shaftChecks() {
    print("The Core")
    crossings(level: 9, detour: 0.08)
    turretInTheWay(level: 9, spots: [SIMD3(0, 0, 0.06), SIMD3(0.07, 0, 0.05), SIMD3(-0.1, 0, 0.04)])
    var w = quietFight(level: 9)
    var g = w.game
    let r = Tuning.shaftRadius
    check(g.inPit(.zero) && g.inPit(SIMD3(r * 0.7, 0, r * 0.7)) && !g.inPit(SIMD3(r * 0.72, 0, r * 0.72)) && !g.inPit(SIMD3(0, 0, r + 0.002)),
          "the shaft is round")
    // Two squads sent at each other: they fight or pass, but nobody's left standing at the rim.
    let ours = g.spawn(.scrappers, team: .player, at: SIMD3(0, 0, 0.1), cardLevel: 1), theirs = g.spawn(.scrappers, team: .enemy, at: SIMD3(0, 0, -0.1), cardLevel: 1)
    w.idle(12)
    let left = (ours + theirs).filter(\.isAlive)
    check(left.allSatisfy { abs($0.position.z) > 0.08 } || ours.filter(\.isAlive).isEmpty || theirs.filter(\.isAlive).isEmpty,
          "two squads sent at each other across it don't jam (\(left.map(\.position.z)))")

    w = quietFight(level: 9)
    g = w.game
    let robot = dummy(.troopers, at: SIMD3(0.02, 0, -0.1), in: w)
    g.launch(robot, along: SIMD3(0, 0, 1), power: 1)
    robot.position = SIMD3(0.03, 0.01, 0)
    robot.velocity = .zero
    var last = robot.position
    let heart = g.depths?.world.position
    let calm = g.depths?.effects.count ?? 0
    for _ in 0..<Int(3 / dt) {
        w.step()
        if robot.state == .falling { last = robot.position }
        if !g.combatants.contains(where: { $0 === robot }) { break }
    }
    check(heart != nil && !robot.isAlive && g.stats.pitDrops == 1 && abs(last.x) < 0.02, "a robot down the shaft is drawn into the reactor (last seen at \(last))")
    let burning = g.depths?.effects.count ?? 0
    w.idle(4)
    check(calm == 0 && burning > 0 && g.depths?.effects.count == 0, "it goes up in fire down there, and the fire burns out (\(calm), \(burning), \(g.depths?.effects.count ?? -1))")
    let mech = dummy(.mech, at: SIMD3(r + 0.02, 0, 0), in: w)
    g.launch(mech, along: SIMD3(-1, 0, 0), power: 1)
    g.launch(mech, along: SIMD3(-1, 0, 0), power: 1)
    check(goesDown(mech, in: w) && g.stats.pitDrops == 2, "two flicks at the rim knock a mech in")

    // Nothing the fight brings lands over it.
    var over: [String] = []
    for _ in 0..<40 {
        g.removeSupply()
        g.nextSupply = g.battleTime
        w.step()
        if let crate = g.supply, g.inPit(crate.spot) { over.append("crate") }
        g.endEvent()
        g.startEvent(.traffic)
        for run in g.traffic where abs(run.z) < r + Tuning.trafficReach - 0.001 { over.append("traffic at \(run.z)") }
    }
    g.endEvent()
    check(over.isEmpty, "no crate and no traffic over the shaft (\(over.prefix(3)))")
}
