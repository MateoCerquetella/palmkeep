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
}
