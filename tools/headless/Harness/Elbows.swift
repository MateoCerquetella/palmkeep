import Foundation
import RealityKit
import simd

/// Robots keep out of each other: friends give each other room for their arms, and two that fight stand an arm's length apart.
@MainActor
func elbowChecks() {
    print("Elbow room")
    var w = quietFight(level: 2)
    var g = w.game
    let titans = g.spawn(.titan, team: .player, at: SIMD3(-0.03, 0, 0.12), cardLevel: 1) + g.spawn(.titan, team: .player, at: SIMD3(0.03, 0, 0.12), cardLevel: 1)
    let trooper = g.spawn(.troopers, team: .player, at: SIMD3(0, 0, 0.16), cardLevel: 1, count: 1).first!
    for c in titans + [trooper] { c.stats.speed = 0 }
    w.idle(3)
    /// How much two of them overlap: 0 when their arms just clear each other.
    func overlap(_ a: Combatant, _ b: Combatant) -> Float { a.halfWidth + b.halfWidth - simd_distance(a.flat, b.flat) }
    check(titans[0].halfWidth > 2 * titans[0].stats.radius, "a Titan's arms hang out over twice as far as its feet stand (\(titans[0].halfWidth * 1000) mm)")
    check(overlap(titans[0], titans[1]) < 0.012, "two Titans on the same spot drift apart till their arms are clear (\(overlap(titans[0], titans[1]) * 1000) mm over)")
    check(titans.allSatisfy { overlap($0, trooper) < 0.012 }, "and off the Trooper between them")
    check((titans + [trooper]).allSatisfy { Layout.inBounds($0.position) }, "all still on the board")

    // In a fight they go round the one they're hitting, not away from it.
    w = quietFight(level: 2)
    g = w.game
    let big = g.spawn(.titan, team: .enemy, at: SIMD3(0, 0, -0.02), cardLevel: 1).first!
    (big.stats.speed, big.stats.damage, big.hp, big.maxHP) = (0, 0, 1e6, 1e6)
    let pack = g.spawn(.scrappers, team: .player, at: SIMD3(0, 0, 0.06), cardLevel: 1, count: 4)
    for c in pack { c.stats.damage = 1 }
    w.idle(4)
    var idle = 0, frames = 0, nearest: Float = 1, worst: Float = 0
    for _ in 0..<Int(3 / dt) {
        w.step()
        frames += pack.count
        idle += pack.filter { $0.state != .attacking }.count
        for c in pack { nearest = min(nearest, simd_distance(c.flat, big.flat) - c.stats.radius - big.stats.radius) }
        for (i, a) in pack.enumerated() { for b in pack[..<i] { worst = max(worst, overlap(a, b)) } }
    }
    check(Float(idle) / Float(frames) < 0.02, "a pack on a Titan keeps hitting it while it makes room (\(idle) of \(frames) moments idle)")
    check(nearest > Tuning.foeRoom - 0.002, "none of them stands inside it (\(nearest * 1000) mm off its feet)")
    check(worst < 0.02, "or inside each other (\(worst * 1000) mm over at worst)")

    // A boss gets a wide berth from its own.
    w = quietFight(level: 12)
    g = w.game
    let boss = g.spawnBoss(.architect, at: SIMD3(0.05, 0, -0.15))!
    boss.stats.speed = 0
    boss.bossClock = -100
    let crusher = g.spawn(.crusher, team: .enemy, at: SIMD3(0.06, 0, -0.13), cardLevel: 1).first!
    crusher.stats.speed = 0
    let place = boss.position
    w.idle(3)
    check(simd_distance(boss.position, place) < 0.001, "nobody shoves a boss")
    check(-overlap(boss, crusher) > 0.004, "its own robots clear its arms (\(-overlap(boss, crusher) * 1000) mm between them)")

    // Drones hover over most heads, out of each other, and clear of what's taller: it doesn't walk round them.
    w = quietFight(level: 2)
    g = w.game
    let giant = g.spawn(.crusher, team: .enemy, at: SIMD3(0, 0, 0.05), cardLevel: 1).first!
    (giant.stats.speed, giant.stats.damage, giant.hp, giant.maxHP) = (0, 0, 1e6, 1e6)
    let drones = g.spawn(.drones, team: .player, at: SIMD3(0, 0, 0.06), cardLevel: 1)
    w.idle(3)
    let stood = giant.position
    var closest: Float = 1, pair: Float = 0, shots = 0
    let fired = drones.map(\.attacks).reduce(0, +)
    for _ in 0..<Int(4 / dt) {
        w.step()
        for (i, a) in drones.enumerated() {
            closest = min(closest, -overlap(a, giant))
            for b in drones[..<i] { pair = max(pair, overlap(a, b)) }
        }
    }
    shots = drones.map(\.attacks).reduce(0, +) - fired
    check(drones.count >= 2 && closest > -0.003, "drones keep out of a Crusher's arms (\(closest * 1000) mm off at the nearest)")
    check(pair < 0.006, "and out of each other (\(pair * 1000) mm over at worst)")
    check(shots > 4 && simd_distance(giant.position, stood) < 0.001, "they go on shooting (\(shots) shots), and it isn't pushed about by them")
    check(drones.allSatisfy { $0.visual.position.y > 0.03 && $0.aimPoint.y > 0.06 && $0.height > 0.09 }, "a hand's breadth up, where you aim at them")
    for c in drones + [giant] { g.kill(c, by: nil) }
    // They fly round a tower, not through it.
    let tower = w.base(.player, .tower(lane: 0))!
    let flyer = g.spawn(.drones, team: .player, at: SIMD3(tower.position.x, 0, min(tower.position.z + 0.06, Layout.halfDepth - 0.02)), cardLevel: 1).first!
    var through: Float = 1
    for _ in 0..<Int(8 / dt) where flyer.position.z > tower.position.z - 0.08 {
        w.step()
        if flyer.state == .moving { through = min(through, simd_distance(flyer.flat, tower.flat) - tower.stats.radius) }
    }
    check(flyer.position.z < tower.position.z && through > 0.004, "a drone flies round a tower, not through it (\(through * 1000) mm clear)")

    // On a bridge one big one fights, and the next waits its turn behind it.
    w = quietFight(level: 6)
    g = w.game
    let lane = g.bridges[1]
    let guardian = g.spawn(.crusher, team: .player, at: SIMD3(lane, 0, Tuning.gapHalf + 0.02), cardLevel: 1).first!
    (guardian.stats.speed, guardian.stats.damage, guardian.hp, guardian.maxHP) = (0, 0, 1e6, 1e6)
    let first = g.spawn(.crusher, team: .enemy, at: SIMD3(lane, 0, -0.06), cardLevel: 1).first!
    w.idle(1.5)
    let next = g.spawn(.crusher, team: .enemy, at: SIMD3(lane, 0, -0.2), cardLevel: 1).first!
    for c in [first, next] { (c.stats.damage, c.hp, c.maxHP) = (0, 1e6, 1e6) }
    w.idle(7)
    check(g.mapLayout == .heights && first.state == .attacking && next.waiting && overlap(first, next) < 0.002,
          "on a bridge the next big one waits behind the one that's fighting (\(-overlap(first, next) * 1000) mm between their arms)")
    g.kill(first, by: nil)
    w.idle(5)
    check(!next.waiting && next.state == .attacking, "and takes its place when it falls")
}
