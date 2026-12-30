// What a fight leaves behind: nothing. An app that grows with every fight is closed by the headset before the last mission.
import Foundation
import RealityKit

/// Something that may be gone by now.
private struct Held {
    weak var robot: Combatant?
    let what: String
}

/// How long each list in the game's state is: one that only ever gets longer is a leak nothing else would show.
@MainActor
private func lists(in thing: Any) -> [String: Int] {
    var sizes: [String: Int] = [:]
    for (name, value) in Mirror(reflecting: thing).children {
        let list = Mirror(reflecting: value)
        if let name, [.collection, .dictionary, .set].contains(list.displayStyle) { sizes[name] = list.children.count }
    }
    return sizes
}

@MainActor
func leakChecks() {
    print("Nothing left behind")
    let w = World()
    var seen: [Int: Held] = [:]
    /// Half a minute of a fight in full swing: both sides' robots, the room's visitors, flicks, shockbots, strikes and mines.
    func brawl(_ level: Int) {
        w.setUp(level: level)
        rumble()
    }
    func rumble() {
        let g = w.game
        w.fight()
        for k in 0..<30 {
            let side: Team = k.isMultiple(of: 2) ? .player : .enemy
            let cards = CardKind.allCases.filter { $0.role != .spell }
            let card = cards[k % cards.count], x = Layout.lanes[k % 3]
            if g.phase == .battle { _ = g.spawn(card, team: side, at: SIMD3(x, 0, side == .player ? 0.06 : -0.06), cardLevel: 1) }
            if k % 5 == 0, let r = w.enemies.filter(\.isTargetable).randomElement() { g.tapFlick(r) }
            if k % 9 == 4, let r = w.enemies.filter(\.isTargetable).randomElement() { g.shootBot(at: r) }
            if k % 7 == 3, g.phase == .battle {
                w.force(.orbital)
                g.energy = 10
                w.drag(0, to: SIMD3(x, 0, -0.1))
            }
            for _ in 0..<90 {
                w.step()
                for c in g.combatants where seen[c.id] == nil {
                    seen[c.id] = Held(robot: c, what: "\(c.isBoss ? "boss " : "")\(c.card?.rawValue ?? "\(c.role)")")
                }
            }
        }
    }
    /// Every way out of a fight there is.
    let ways: [(name: String, leave: @MainActor () -> Void)] = [
        ("winning it", {
            if let core = w.base(.enemy, .core) { w.game.damage(core, core.hp + 1, from: nil, team: .player) }
            w.idle(5)
            w.game.playNext()
        }),
        ("losing it", {
            if let core = w.base(.player, .core) { w.game.damage(core, core.hp + 1, from: nil, team: .enemy) }
            w.idle(5)
            w.game.retry()
        }),
        ("restarting it", { w.game.retry() }),
        ("the menu", {}),
    ]
    var laps: [(entities: Int, robots: [String], lists: [String: Int], kept: Int)] = []
    for _ in 0..<4 {
        for (i, level) in [2, 4, 7, 8, 11, 12].enumerated() {
            brawl(level)
            ways[i % ways.count].leave()
        }
        w.game.resetToPlacement()
        w.idle(6)
        laps.append((Entity.alive, seen.values.filter { $0.robot != nil }.map(\.what).sorted(), lists(in: w.game), Models.kept + Sprites.kept))
        print("    \(Entity.alive) entities, \(Models.kept) meshes and materials, \(Sprites.kept) looks, " +
              "\(laps.last!.robots.count) of \(seen.count) robots: \(laps.last!.robots.prefix(12).joined(separator: ", "))")
    }
    check(laps.last!.robots.isEmpty, "no robot outlives its fight (\(laps.last!.robots.count) of \(seen.count) did)")
    check(laps[3].entities <= laps[1].entities + 20, "four laps of six fights hold on to no more than two did (\(laps.map(\.entities)))")
    let growing = laps[3].lists.filter { name, n in n > laps[1].lists[name, default: 0] + 2 && laps[1].lists[name, default: 0] > laps[0].lists[name, default: 0] }
    check(laps[3].kept <= laps[1].kept + 12, "nor of meshes and materials (\(laps.map(\.kept)))")
    check(growing.isEmpty, "no list in the game's state keeps growing (\(growing.sorted { $0.key < $1.key }))")
    /// Two of them in mid-punch, each with its fist on its way to the other.
    func boxers() -> [Held] {
        let a = w.game.spawn(.scrappers, team: .player, at: SIMD3(0, 0, 0.02), cardLevel: 1)[0]
        let b = w.game.spawn(.scrappers, team: .enemy, at: SIMD3(0, 0, -0.02), cardLevel: 1)[0]
        (a.blow, b.blow) = ((b, 0.1), (a, 0.1))
        return [Held(robot: a, what: "ours"), Held(robot: b, what: "theirs")]
    }
    w.setUp(level: 2)
    w.fight()
    let ring = boxers()
    w.game.resetToPlacement()
    check(ring.allSatisfy { $0.robot == nil }, "not even two that were punching each other when it was cleared")
}
