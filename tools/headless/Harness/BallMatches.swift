// Scrap Ball: the field, the ball, your finger and hand on it, and whole matches against every side in the league.
import Foundation
import RealityKit
import simd

/// The `foe`th match, up to the brief (or under way).
@MainActor
private func match(_ foe: Int, on: Bool = true) -> World {
    let w = World()
    w.setUp(level: 2)
    w.game.progress.stars = [1: 3, 2: 3]
    w.game.progress.ballWins = foe
    w.game.startBall()
    w.step()
    if on { w.fight() }
    return w
}

/// How a match went.
private struct Report {
    var you = 0, them = 0, yours = 0, seconds: Float = 0, shots = 0, saves = 0, off = 0, bored = 0, golden = false, won = false
    /// The share of the time the ball was in their half, and on the move.
    var forward: Float = 0, rolling: Float = 0
}

/// One match, start to finish. With a `beat`, somebody flicks the ball at their goal about that often (seconds), `aim` radians off at
/// worst, and their keeper off the field when it's in the way.
@MainActor
private func play(_ foe: Int, beat: Float?, aim: Float = 0.22, difficulty: Difficulty = .normal) -> Report {
    let w = match(foe, on: false), g = w.game
    g.difficulty = difficulty
    defer { g.difficulty = .normal }
    w.fight()
    var r = Report(), wait: Float = beat ?? 0, frames = 0, ahead = 0, rolling = 0, idle: Float = 0
    while g.phase == .battle && frames < Int(400 / dt) {
        w.step()
        frames += 1
        guard let pitch = g.pitch, pitch.restart == nil, g.endTimer == nil else { continue }
        let p = pitch.ball.position
        if p.z < 0 { ahead += 1 }
        if simd_length(pitch.velocity) > 0.05 { rolling += 1 }
        if pitch.idle < idle, idle > Tuning.ballBored { r.bored += 1 }
        idle = pitch.idle
        guard let beat else { continue }
        wait -= dt
        guard wait <= 0 else { continue }
        wait = beat * Float.random(in: 0.7...1.3)
        // Now and then it goes for the keeper first.
        if let keeper = pitch.players.first(where: { $0.keeps && $0.team == .enemy })?.robot, keeper.state == .moving, g.flickCharges == 2, Float.random(in: 0..<1) < 0.25 {
            g.fingerFlick(at: w.world(keeper.aimPoint), velocity: SIMD3(Bool.random() ? 2 : -2, 0, -1))
            continue
        }
        let way = rotateY(simd_normalize((BallField.goal(of: .enemy) - p).flat), by: Float.random(in: -aim...aim))
        g.fingerFlick(at: w.world(p), velocity: w.board.convert(direction: way, to: g.root) * Float.random(in: 1.1...2.2), charge: Float.random(in: 0..<1) < 0.25 ? 1 : 0)
    }
    let over = g.ball!
    (r.you, r.them, r.yours, r.golden, r.seconds) = (over.you, over.them, over.yours, over.golden, g.battleTime)
    (r.shots, r.saves, r.off, r.won) = (g.stats.shots, g.stats.saves, g.stats.ringOuts, g.result?.won ?? false)
    r.forward = Float(ahead) / Float(max(frames, 1))
    r.rolling = Float(rolling) / Float(max(frames, 1))
    return r
}

@MainActor
func ballReport(runs: Int) {
    print("\nSCRAP BALL (\(runs) matches each)")
    for (name, beat, aim) in [("nobody helps", nil as Float?, Float(0)), ("a beginner", 4, 0.45), ("a good player", 2.2, 0.22)] {
        for foe in League.teams.indices {
            let all = (0..<runs).map { _ in play(foe, beat: beat, aim: aim) }
            func mean(_ of: (Report) -> Float) -> String { String(format: "%.1f", all.map(of).reduce(0, +) / Float(all.count)) }
            print("  \(name) v \(League.teams[foe].name): won \(all.filter(\.won).count) of \(runs), \(mean { Float($0.you) }) to \(mean { Float($0.them) }), \(mean(\.seconds)) s, "
                + "\(mean { Float($0.shots) }) shots (\(mean { Float($0.yours) }) in), \(mean { Float($0.off) }) off, golden \(all.filter(\.golden).count), bored \(mean { Float($0.bored) }), "
                + "their half \(mean { $0.forward * 100 }) %, rolling \(mean { $0.rolling * 100 }) %")
        }
    }
}
