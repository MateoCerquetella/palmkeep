import Foundation
import RealityKit
import simd

/// What the robots do on the field: the nearest goes for the ball, gets round behind it and runs it at the other goal or shoots, the next
/// one stays between it and their own, a third waits up front, and the keeper slides to where the shot will come.
extension GameController {
    private func crew(_ team: Team) -> BallTeam { team == .player ? League.yours : ball?.team ?? League.yours }

    /// Easy and Hard change how quick theirs are and how straight they shoot.
    private func pace(of c: Combatant) -> Float { crew(c.team).pace * (c.team == .player ? 1 : difficulty.ballPace) * (c.stats.heavy ? 0.85 : 1) }
    private func miss(of c: Combatant) -> Float { crew(c.team).miss / (c.team == .player ? 1 : difficulty.ballPace) }

    /// What a robot on the field does next (from updateCombatants).
    func playBall(_ c: Combatant, dt: Float) {
        guard let pitch, let me = pitch.players.first(where: { $0.robot === c }) else { return }
        setState(c, .moving)
        me.rest = max(0, me.rest - dt)
        me.planted -= dt
        c.waiting = true
        // (Cheering or in the middle of a kick, it stays where it is.)
        guard c.act == nil, me.planted <= 0 else { return }
        guard pitch.restart == nil, endTimer == nil else {
            run(c, to: me.post, at: pace(of: c), looking: SIMD3<Float>(0, 0, 0), dt: dt)
            return
        }
        pitch.nextJobs -= dt
        if pitch.nextJobs <= 0 {
            pitch.nextJobs = 0.25
            shareJobs()
        }
        switch me.job {
        case .keep: keep(c, me, dt: dt)
        case .chase: chase(c, me, dt: dt)
        case .cover:
            // Between the ball and their own goal, on the side it's on.
            let home = BallField.goal(of: c.team), p = pitch.ball.position
            run(c, to: home + (p.flat - home) * 0.5 + SIMD3<Float>(p.x * 0.15, 0, 0), at: pace(of: c) * 0.8, looking: p, dt: dt)
        case .forward:
            // Up front, where the ball isn't.
            let p = pitch.ball.position
            run(c, to: BallField.goal(of: c.team.opponent) + SIMD3<Float>(p.x > 0 ? -0.08 : 0.08, 0, -c.team.forward * 0.15), at: pace(of: c) * 0.8, looking: p, dt: dt)
        }
    }

    /// The one who'd get there first goes for it. (The one who has it already keeps it, unless another's clearly nearer.)
    private func shareJobs() {
        guard let pitch else { return }
        let p = pitch.ball.position + pitch.velocity.flat * 0.25
        for team in [Team.player, .enemy] {
            let free = pitch.players.filter { $0.team == team && !$0.keeps && $0.robot?.state == .moving }
                .sorted { far(from: $0, to: p) < far(from: $1, to: p) }
            for (k, player) in free.enumerated() { player.job = k == 0 ? .chase : k == 1 ? .cover : .forward }
        }
    }

    private func far(from player: BallPlayer, to p: SIMD3<Float>) -> Float {
        guard let c = player.robot else { return .infinity }
        // Behind the ball already is worth a few steps.
        let behind: Float = (p.z - c.position.z) * c.team.forward > 0 ? 0 : 0.05
        return simd_distance(c.position.flat, p.flat) + behind - (player.job == .chase ? 0.03 : 0)
    }

    // MARK: - With the ball

    private func chase(_ c: Combatant, _ me: BallPlayer, dt: Float) {
        guard let pitch else { return }
        let ball = pitch.ball.position, reach = c.stats.radius + Tuning.ballRadius
        // Where it will be by the time it gets there, and the way it wants to send it from there.
        let wait = min(simd_distance(ball.flat, c.position.flat) / 0.35, 0.5)
        let meet = BallField.inside(ball.flat + pitch.velocity.flat * wait * 0.7, radius: Tuning.ballRadius)
        let way = simd_normalize(BallField.goal(of: c.team.opponent) - meet + SIMD3<Float>(0, 0, c.team.forward * 0.01))
        let off = c.position.flat - meet, ahead = simd_dot(off, way)
        var dest = meet - way * (reach - 0.002)
        if ahead > -reach * 0.35 {
            // On the wrong side of it: round, whichever side is shorter.
            let across = SIMD3<Float>(way.z, 0, -way.x), side: Float = simd_dot(off, across) < 0 ? -1 : 1
            dest = BallField.inside(meet + across * side * (reach + 0.014) - way * 0.012, radius: c.stats.radius)
        }
        run(c, to: dest, at: pace(of: c), looking: ball, dt: dt)
        let toBall = (ball - c.position).flat, gap = simd_length(toBall) - reach
        guard me.rest <= 0, gap < 0.008, ball.y < Tuning.ballRadius + 0.02, gap < -0.002 || simd_dot(simd_normalize(toBall), way) > 0.2 else { return }
        kick(c, me)
    }

    /// At the goal if it's near enough, or a few steps further on.
    private func kick(_ c: Combatant, _ me: BallPlayer) {
        guard let pitch else { return }
        let ball = pitch.ball.position, goal = BallField.goal(of: c.team.opponent), range = simd_distance(ball.flat, goal)
        face(c, toward: ball)
        if range < Tuning.ballRange, abs(ball.x) < 0.17 {
            swing(c, me)
            // The corner their keeper isn't in.
            let keeper = pitch.players.first { $0.keeps && $0.team != c.team }?.robot
            let line = ball.x * 0.3, side: Float = (keeper?.position.x ?? line + Float.random(in: -1...1)) > line ? -1 : 1
            let aim = goal + SIMD3<Float>(side * (BallField.goalHalf - Tuning.ballRadius - 0.006), 0, 0)
            let wide = (Float.random(in: -1...1) + Float.random(in: -1...1)) * 0.5 * miss(of: c)
            kickBall(by: c, along: rotateY(simd_normalize((aim - ball).flat), by: wide), speed: crew(c.team).shot * Float.random(in: 0.85...1.1), loft: Float.random(in: 0...0.16))
            me.rest = 1
            return
        }
        // With it, the way that's clearest. (Its run is all you see of that.)
        let straight = simd_normalize((goal - ball).flat)
        let ways = [Float(0), 0.4, -0.4, 0.85, -0.85].map { rotateY(straight, by: $0) }
        let best = ways.max { clear($0, from: ball, for: c.team) < clear($1, from: ball, for: c.team) } ?? straight
        kickBall(by: c, along: best, speed: Tuning.ballDribble * Float.random(in: 0.9...1.15))
        me.rest = 0.45
    }

    /// Its foot through the ball. (One without a clip for that does what it does in a fight.)
    private func swing(_ c: Combatant, _ me: BallPlayer) {
        guard let puppet = c.puppet else { return }
        let clip: Puppet.Clip = puppet.has(.kick) ? .kick : .attack
        puppet.once(clip, speed: max(1, puppet.length(of: clip) / 0.42), blend: 0.05)
        me.planted = 0.3
    }

    /// How good a way on that is: forward, off the boards and not into one of the others.
    private func clear(_ way: SIMD3<Float>, from p: SIMD3<Float>, for team: Team) -> Float {
        let next = p.flat + way * 0.1
        var worth = simd_dot(way, SIMD3<Float>(0, 0, team.forward)) * 0.5
        worth -= simd_distance(next, BallField.inside(next, radius: 0.03)) * 20
        for other in combatants where other.team != team && other.isTargetable {
            let off = distanceToSegment(other.flat, p.xz, next.xz)
            worth -= max(0, 0.05 - off) * 14
        }
        return worth
    }

    // MARK: - In goal

    private func keep(_ c: Combatant, _ me: BallPlayer, dt: Float) {
        guard let pitch else { return }
        let ball = pitch.ball.position, v = pitch.velocity, home = me.post
        let coming = -v.z * c.team.forward > 0.12
        me.sees = coming ? me.sees + dt : 0
        let speed = crew(c.team).reach * (c.team == .player ? 1 : difficulty.ballPace)
        // Where a shot will cross its line, once it has seen that. Until then it's up and down in front of its goal, a little more on
        // the side the ball is on: watch it, and shoot where it isn't. (The wider it is, the further it goes.)
        let sway = 0.01 + c.stats.radius
        var x = ball.x * 0.25 + sin(pitch.time * speed * 0.8 / sway + Float(c.id)) * sway
        if coming && me.sees > Tuning.ballSeen { x = ball.x + v.x * max((home.z - ball.z) / v.z, 0) }
        x = min(max(x, -BallField.goalHalf + 0.012), BallField.goalHalf - 0.012)
        let reach = c.stats.radius + Tuning.ballRadius, near = simd_distance(ball.flat, c.position.flat) - reach
        // (Along its rail: it slides, and never leaves it.)
        let far = x - c.position.x
        c.position = SIMD3<Float>(c.position.x + max(-speed * dt, min(speed * dt, far)), 0, home.z)
        face(c, toward: ball, rate: 6 * dt)
        guard me.rest <= 0, near < 0.008, simd_length(v.flat) < 0.45 else { return }
        // Away with it, up the side.
        swing(c, me)
        let way = rotateY(SIMD3<Float>(0, 0, c.team.forward), by: (ball.x > 0 ? 1 : -1) * c.team.forward * Float.random(in: 0.15...0.7))
        kickBall(by: c, along: way, speed: Float.random(in: 0.6...0.85), loft: 0.2)
        me.rest = 0.8
    }

    // MARK: - On its feet

    /// A step toward `dest`, looking at `p`. There, it stands.
    private func run(_ c: Combatant, to dest: SIMD3<Float>, at pace: Float, looking p: SIMD3<Float>, dt: Float) {
        let way = (dest - c.position).flat, far = simd_length(way)
        if far > 0.004 {
            // (Slower over the last of it.)
            let speed = pace * min(1, far / 0.02)
            c.position = BallField.inside(c.position + way / far * min(far, speed * dt), radius: c.stats.radius)
            c.stats.speed = speed
            c.waiting = false
        }
        // It looks where it's going while that's far, and at the ball when it's near.
        face(c, toward: far > 0.05 ? dest : p, rate: 10 * dt)
    }

    /// Nobody's pushed through the boards, and no keeper off its rail.
    func keepOnField() {
        guard let pitch else { return }
        for player in pitch.players {
            if let c = player.robot, c.state == .moving || c.state == .stunned {
                var p = BallField.inside(c.position, radius: c.stats.radius)
                if player.keeps { p = SIMD3<Float>(min(max(p.x, -BallField.goalHalf), BallField.goalHalf), p.y, player.post.z) }
                if p != c.position { c.position = p }
                player.sled?.position.x = p.x
            }
        }
    }
}

extension Difficulty {
    var ballPace: Float { self == .easy ? 0.86 : self == .hard ? 1.14 : 1 }
}
