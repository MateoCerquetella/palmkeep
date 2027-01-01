import Foundation
import RealityKit
import simd

/// Fights out in Neon City: the board goes from your table to the rooftop and back, and the game knows where it is.
@MainActor
func rooftopChecks() {
    print("A fight in Neon City")
    let w = World()
    let g = w.game
    let city = City()
    w.city = city
    let was = g.roomLight, look = g.boardLook
    defer { (g.roomLight, g.boardLook) = (was, look) }
    g.boardLook = .board
    g.roomLight = .city
    // Your own room: a floor a little under the headset's zero, a table, a wall, a couch.
    let floor: Float = -0.04
    let table = TableSurface(center: SIMD3(0.4, 0.72, -0.9), yaw: 0.3, width: 1.6, depth: 1)
    w.tracking.injectTable(table)
    w.tracking.injectRoom(walls: [WallSurface(center: SIMD3(-1.4, 1.2, -1), normal: SIMD3(1, 0, 0), width: 3, height: 2.4)], floor: floor, ceiling: 2.4,
                          perches: [TableSurface(center: SIMD3(1.7, 0.42, -0.8), yaw: 0, width: 0.8, depth: 0.5)])
    func ready(_ level: Int = 8) {
        w.setUp(level: level)
        g.placeBoard(at: table.center, yaw: table.yaw)
        g.prepareLevel(level)
        w.step()
    }
    ready()
    w.fight()
    check(!g.inCity && city.root.parent == nil, "not before the city's there")
    ready()
    city.build()
    w.idle(2)
    check(!g.inCity && city.root.parent == nil && g.room.table != nil, "the board goes down on your own table, in your own room")
    let place = g.board!.transform
    g.startBattle()
    w.idle(Tuning.cityWait - 0.1)
    check(!g.inCity, "the fight starts and your room goes dark")
    w.idle(0.2)
    check(g.inCity && city.root.parent === g.root && city.roof.isEnabled, "then you're on the rooftop")
    let faint = city.root.components[OpacityComponent.self]?.opacity ?? 1
    check(faint < 0.3, "which comes up out of the dark (\(faint))")
    w.idle(Tuning.cityRise)
    check(!city.root.components.has(OpacityComponent.self), "all the way")
    check(g.board!.transform == place, "and the board hasn't moved")
    // The city keeps back while you fight.
    func light() -> CGFloat {
        guard let front = city.world.findEntity(named: "city-front"), let paint = front.components[ModelComponent.self]?.materials.first as? UnlitMaterial else { return -1 }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        paint.color.tint.getRed(&r, green: &g, blue: &b, alpha: &a)
        return max(r, g, b)
    }
    w.idle(2)
    let low = light()
    check(low > 0 && city.glare == City.fightGlare, "its lights go down for the fight (\(low))")
    // Each real light costs heat, and the simulator has none to spare: a fifth would take the board's own away.
    func burning(_ e: Entity) -> Int {
        // (A light in a pit's own world shines only in there.)
        guard e.isEnabled, !e.components.has(WorldComponent.self) else { return 0 }
        let real = e.components.has(DirectionalLightComponent.self) || e.components.has(PointLightComponent.self) || e.components.has(SpotLightComponent.self)
        return (real ? 1 : 0) + e.children.reduce(0) { $0 + burning($1) }
    }
    g.effects.explosion(at: SIMD3(0, 0.02, 0), size: 0.03)
    w.idle(0.05)
    let lights = burning(g.root)
    check(lights == 4, "four real lights at most: the moon, the city's glow, the board's lamp and a blast's flash (\(lights))")
    // Where it all is.
    let eye = g.viewer().eye, deck = city.root.position
    check(abs(deck.y - floor) < 1e-4 && simd_length((deck - eye).flat) < 1e-4, "your feet are on its deck, where you are")
    let ahead = city.root.orientation.act(SIMD3<Float>(0, 0, -1)), boardAhead = g.board!.orientation.act(SIMD3<Float>(0, 0, -1))
    check(simd_dot(ahead, boardAhead) > 0.9999, "and it lies ahead of you the way the board does")
    // The stand.
    func parts() -> (foot: Entity, post: Entity, head: Entity)? {
        guard let foot = city.root.findEntity(named: "cityStand"), let post = foot.findEntity(named: "StandPost"), let head = foot.findEntity(named: "StandHead") else { return nil }
        return (foot, post, head)
    }
    let slab = w.world(SIMD3(0, -Slab.thickness, 0))
    if let s = parts() {
        let foot = s.foot.position(relativeTo: g.root), head = s.head.position(relativeTo: g.root)
        check(simd_distance(foot, SIMD3(slab.x, floor, slab.z)) < 1e-3 && simd_distance(head, slab) < 1e-3, "it stands on the deck and holds the slab from below (\(foot), \(head))")
        let size = s.foot.scale.x, from = s.post.position.y, to = from + s.post.scale.y * 0.01
        check(from < 0.0128 && abs(s.head.position.y - 0.009 - to) < 1e-4, "its post goes from inside the foot to inside the head")
        check(size > 5 && size < 15, "and it's as big as the board needs (\(size))")
    } else { check(false, "the board has a stand") }
    // The room the game plays in.
    let s = g.boardScale
    check(abs(g.room.floorY - (floor - w.world(.zero).y) / s) < 0.01 && g.room.scannedFloor, "what falls off the board falls to the deck")
    check(g.room.table == nil && g.room.below == nil && abs(g.groundY(at: SIMD3(Layout.halfWidth + 0.03, 0, 0)) - g.room.floorY) < 0.01, "there's no table there to catch it")
    check(g.room.scannedWalls == 0 && g.room.walls.count == 3, "breaches open in the air, not on a wall you can't see")
    check(g.room.perches.count == 2 && g.room.perches.allSatisfy { !$0.furniture && Layout.inBounds($0.spot, margin: 0.01) }, "and snipers keep to the board's corners")
    let falls = (g.room.ceilingY - g.room.floorY) * s
    check(abs(falls - Tuning.citySky) < 0.01, "pods come out of the sky (\(falls) m up)")
    g.openBreach()
    check(g.popups.contains { $0.text == "BREACH" } && !g.popups.contains { $0.text.contains("WALL") }, "and nobody says \"wall\"")
    g.closeBreach(sealed: false)
    // Paused: turned, sized, floating.
    g.pause()
    g.boardPose.yaw += 0.4
    g.boardPose.scale *= 0.8
    g.poseBoard()
    w.idle(0.1)
    if let s = parts() {
        let turned = s.foot.orientation(relativeTo: g.root).act(SIMD3<Float>(0, 0, 1)), board = g.board!.orientation.act(SIMD3<Float>(0, 0, 1))
        check(simd_dot(turned, board) > 0.9999 && simd_distance(s.head.position(relativeTo: g.root), w.world(SIMD3(0, -Slab.thickness, 0))) < 1e-3,
              "turn the board or resize it, and the stand goes with it")
    } else { check(false, "the stand is still there") }
    g.boardFloats = true
    w.idle(2)
    check(parts() == nil, "a floating board has no stand")
    g.boardFloats = false
    w.idle(2)
    check(parts() != nil, "back down on it")
    g.resume()
    check(g.room.table == nil, "going on after a pause, you're still out there")
    // A win, the next fight, and home.
    g.damage(w.base(.enemy, .core)!, 1e6, from: nil, team: .player)
    w.idle(6)
    check(g.phase == .results && g.inCity && city.squad.allSatisfy { $0.puppet.current == .cheer }, "a win: you stay out there, and your robots cheer")
    check(city.tyrant.down && city.tyrant.dark == 1, "their tyrant's lights are out")
    check(city.glare == 1 && light() > low, "and the city has all its lights back")
    g.prepareLevel(9)
    w.idle(1)
    check(g.inCity && g.phase == .ready && !city.cheering && city.tyrant.down, "so you do for the next brief, and he for that long")
    w.fight()
    check(!city.tyrant.down, "a fight gets him up")
    check(g.inCity && city.root.parent === g.root, "and the next fight")
    g.resetToPlacement()
    check(!g.inCity && city.root.parent == nil, "putting the board away takes you home")
    w.idle(0.5)
    ready()
    check(!g.inCity && g.room.table != nil && g.room.scannedWalls == 1, "to your own room and what's in it")
    // The menu gets it back the way it was.
    g.startBattle()
    w.idle(Tuning.cityWait + 0.3)
    check(g.inCity, "out again")
    let menu = Entity()
    city.root.removeFromParent()
    menu.addChild(city.root)
    city.show(throughWalls: false)
    check(city.roof.children.filter { $0.components.has(SpotLightComponent.self) && $0.isEnabled }.count == 2, "and round the menu the roof's own lamps are on again")
    g.resetToPlacement()
    w.idle(0.2)
    check(city.root.parent === menu && city.root.transform == .identity && !city.root.components.has(OpacityComponent.self) && parts() == nil,
          "the menu that has it back keeps it, without the stand")
    // The switch on the board's panels.
    g.roomLight = .dark
    ready()
    check(g.board!.findEntity(named: "lamps")?.children.count == 2, "at home the board has a lamp behind it too")
    g.fight(inCity: true)
    w.idle(Tuning.cityWait - 0.1)
    check(g.cityCalled && !g.inCity, "the switch on a brief: your room goes dark")
    w.idle(Tuning.cityRise + 0.3)
    check(g.inCity && g.phase == .ready && !g.cityCalled, "and there you are, before the fight")
    check(g.board!.findEntity(named: "lamps")?.children.count == 1, "where the moon is that lamp")
    w.fight()
    g.pause()
    g.fight(inCity: false)
    w.step()
    check(!g.inCity && g.roomLight == .dark && g.room.table != nil, "flipped back in a pause: home at once, to a room as dark as you like it")
    check(g.board!.findEntity(named: "lamps")?.children.count == 2, "and its lamps")
    g.resume()
    g.placeNest()
    check(g.nest != nil && !Layout.inBounds(g.nest!.props.position), "a sniper sets up on your couch")
    g.pause()
    g.fight(inCity: true)
    w.idle(Tuning.cityWait + 0.2)
    check(g.inCity && g.nest == nil && !g.combatants.contains { $0.perched }, "it doesn't come along: there's no couch out there")
    g.resume()
    g.resetToPlacement()
    g.roomLight = .city
    // Without the slab drawn at home.
    for look in [BoardLook.lanes, .none] {
        g.boardLook = look
        ready()
        g.startBattle()
        w.idle(Tuning.cityWait + 0.2)
        check(g.board!.findEntity(named: "slab") != nil && g.board!.findEntity(named: "bareEdge")?.isEnabled == false
              && abs(w.world(.zero).y - (table.center.y + Slab.thickness * g.boardScale)) < 1e-3, "\(look.title): out there it's still a board")
        g.roomLight = .soft
        w.step()
        check(!g.inCity && g.board!.findEntity(named: "slab") == nil, "and not at home")
        g.roomLight = .city
        g.resetToPlacement()
    }
    g.boardLook = .board
    // Whole fights.
    for level in [3, 7, 11] {
        let far = World()
        far.city = City()
        far.city!.build()
        far.game.roomLight = .city
        far.setUp(level: level)
        let fight = play(level: level, style: .skilled, in: far)
        check(far.game.inCity && far.game.phase == .results, "level \(level) is fought to the end out there (\(fight.won ? "won" : "lost") in \(fight.seconds) s)")
    }
    w.tracking.injectTable(nil)
    w.tracking.injectRoom()
    strainChecks()
}

/// A headset that can't keep up, or is hot, gets less to draw.
@MainActor
private func strainChecks() {
    print("A headset under strain")
    let w = World(), g = w.game, city = City()
    let was = g.roomLight
    defer { g.roomLight = was }
    city.build()
    w.city = city
    g.roomLight = .city
    w.setUp(level: 8)
    w.fight()
    w.idle(Tuning.cityWait + Tuning.cityRise)
    func cars() -> Bool { city.traffic.contains { $0.ring.isEnabled } || city.train?.isEnabled == true }
    func run(_ seconds: Float, at hertz: Float) {
        for _ in 0..<Int(seconds * hertz) {
            g.update(dt: 1 / hertz)
            g.tickCity(city, dt: 1 / hertz)
        }
    }
    check(g.inCity && cars() && !g.sparing && g.effects.budget == Tuning.effectsAtOnce, "at 90 frames a second you get everything")
    run(2, at: 45)
    w.idle(3)
    run(3, at: 45)
    check(!g.sparing, "a slow moment changes nothing")
    run(3, at: 45)
    check(g.sparing && g.effects.budget == Tuning.effectsSparing && !cars(), "after four slow seconds in a row there's less: smaller bursts, no cars, no train")
    for i in 0..<60 { g.effects.explosion(at: SIMD3(Float(i % 5) * 0.03 - 0.06, 0.02, 0), size: 0.02) }
    let before = g.effects.count
    check(before <= Tuning.effectsSparing + Tuning.extraFire, "and a lot of blasts at once stay few pieces (\(before))")
    w.idle(3)
    check(g.sparing, "until the end of the fight, so nothing comes and goes")
    g.prepareLevel(8)
    w.step()
    w.fight()
    check(!g.sparing && cars() && g.effects.budget == Tuning.effectsAtOnce, "the next one has everything again")
    let cool = g.isHot
    g.isHot = { true }
    w.idle(1.2)
    check(g.sparing && !cars(), "a hot headset is spared within a second")
    g.prepareLevel(8)
    w.step()
    w.fight()
    check(g.sparing && !cars(), "and from the start of the next one, if it's still hot")
    g.isHot = cool
    g.fight(inCity: false)
    w.idle(1)
    check(!g.inCity && cars(), "the city round the menu keeps its cars")
}
