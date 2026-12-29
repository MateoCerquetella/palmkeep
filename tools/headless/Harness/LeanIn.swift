import Foundation
import RealityKit
import simd

/// visionOS fades what's too near your face: lean in, and the game is drawn further off and bigger, so it looks the same and stays.
@MainActor
func leanInChecks() {
    print("Leaning in")
    let w = World()
    w.setUp(level: 2)
    let g = w.game
    g.ai.enabled = false
    defer { w.tracking.injectHead(nil) }
    w.fight()
    for c in w.enemies { g.kill(c, by: nil) }
    let robot = g.spawn(.scrappers, team: .enemy, at: SIMD3(0.08, 0, 0.1), cardLevel: 1, count: 1).first!
    w.idle(0.7)
    robot.stats.speed = 0
    /// Your head at `p` in the room, looking at the robot.
    let there = w.world(robot.aimPoint)
    func head(at p: SIMD3<Float>) {
        let z = simd_normalize(p - there), x = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), z)), y = simd_cross(z, x)
        w.tracking.injectHead(simd_float4x4(SIMD4(x, 0), SIMD4(y, 0), SIMD4(z, 0), SIMD4(p, 1)))
    }
    let way = simd_normalize(SIMD3<Float>(0.1, 0.8, 0.6))
    w.step()
    check(g.root.transform == .identity, "with no head pose the game is where it is")
    head(at: there + way * 0.75)
    w.step()
    check(g.root.transform == .identity, "nor does anything change at arm's length")

    let eye = there + way * 0.22
    head(at: eye)
    w.step()
    let drawn = robot.entity.position(relativeTo: nil), real = robot.entity.position(relativeTo: g.root)
    let near = simd_distance(real, eye), far = simd_distance(drawn, eye)
    check(near < 0.3 && far >= Tuning.clearOfEyes - 1e-3, "your face \(Int(near * 100)) cm from a robot, it's drawn \(Int(far * 100)) cm off: too far to fade")
    check(simd_distance(simd_normalize(drawn - eye), simd_normalize(real - eye)) < 1e-3, "in the same place before your eyes")
    let grown = robot.entity.convert(position: SIMD3(0, 0.03, 0), to: nil) - drawn, was = robot.entity.convert(position: SIMD3(0, 0.03, 0), to: g.root) - real
    check(abs(simd_length(grown) / far - simd_length(was) / near) < 1e-3, "and as big in your view as it would have been")
    check(simd_distance(g.inRoom(drawn), real) < 1e-4, "what you look at and pinch is found where it is in the room")

    // Your hand is in the room, and so is the robot it's about to flick.
    let beside = there + w.board.convert(direction: SIMD3(-0.02, 0, 0), to: g.root)
    for _ in 0..<12 { w.step(right: HandPose(flickAt: beside, loaded: true)) }
    for k in 1...6 { w.step(right: HandPose(flickAt: beside + w.board.convert(direction: SIMD3(1, 0, 0), to: g.root) * (0.02 * Float(k)), loaded: false)) }
    check(robot.state == .airborne || robot.state == .falling, "you can still flick it from there")

    // All the way in and out again, a centimetre at a time: it never jumps, and nothing comes too near before your nose is on it.
    var last: Float = 1, jump: Float = 0, closest: Float = 1
    for cm in stride(from: 90, through: 16, by: -1) {
        let p = there + way * (Float(cm) / 100)
        head(at: p)
        w.step()
        let now = g.root.scale.x
        jump = max(jump, abs(now - last))
        last = now
        for c in g.combatants where c.isAlive && c.isStructure { closest = min(closest, simd_distance(c.entity.position(relativeTo: nil), p)) }
    }
    check(jump < 0.3 && last > 1.5, "it grows smoothly as you come closer (\(last) times, at most \(jump) in one step)")
    check(closest >= Tuning.clearOfEyes - 0.02, "no building ever comes nearer than \(Int(closest * 100)) cm")
    head(at: there + way * 0.9)
    w.step()
    check(g.root.transform == .identity, "sit back, and it's all where it was")
}
