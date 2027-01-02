import Foundation
import RealityKit
import UIKit
import simd

/// One place in a side: where it is, and who's on it now.
@MainActor
final class BallPlayer {
    enum Job { case keep, chase, cover, forward }
    let team: Team
    let card: CardKind
    let post: SIMD3<Float>
    let keeps: Bool
    var robot: Combatant?
    var job: Job
    /// Seconds until it kicks again, and until another one comes on for the one you threw off.
    var rest: Float = 0
    var bench: Float = 0
    /// Keepers: how long a shot has been on its way, and the tray it stands in, on the rail in front of its goal.
    var sees: Float = 0
    var sled: Entity?
    /// It stands still until a kick's done (seconds).
    var planted: Float = 0

    init(_ team: Team, _ card: CardKind, at post: SIMD3<Float>, keeps: Bool) {
        (self.team, self.card, self.post, self.keeps) = (team, card, post, keeps)
        job = keeps ? .keep : .cover
    }
}

/// The field: its boards and goals, the ball, and who's on it.
@MainActor
final class Pitch {
    let root = Entity()
    /// A shockbot with a bigger job.
    let ball = Shockbot(place: .air, at: SIMD3<Float>(0, Tuning.ballRadius, 0))
    let shade = Models.shade(Tuning.ballRadius * 3, Tuning.ballRadius * 3)
    var velocity = SIMD3<Float>.zero
    var time: Float = 0
    var players: [BallPlayer] = []
    /// Who touched it last, whether your own finger sent it on its way, and how long ago.
    var last: Team?
    var byHand = false
    var since: Float = 9
    /// How long a charged shot stays one (seconds).
    var hot: Float = 0
    /// A finger of yours is wound up next to it.
    var keen = false
    /// How long it's been round about one spot.
    var idle: Float = 0
    var spot = SIMD3<Float>.zero
    /// Seconds to the next kick-off, after a goal.
    var restart: Float?
    /// Nobody's who's who again until then (seconds).
    var nextJobs: Float = 0
    /// When your hand last had no charge left for a save.
    var refused: Double = -10

    init() {
        root.name = "pitch"
        ball.entity.scale = SIMD3<Float>(repeating: Tuning.ballScale)
        ball.heat = .warm
        for part in [ball.entity, shade] { root.addChild(part) }
        Models.interactive(ball.entity, size: SIMD3<Float>(repeating: Tuning.shockbotRadius * 4), center: .zero, hover: false)
    }
}

/// Scrap Ball: two sides, two goals, and a ball that's a robot. You flick it in with your own finger, as often as you like. Their robots
/// can be flicked off the field too, and your hand can save a shot, but each of those costs a charge. First to five goals, or whoever has
/// more when the time's up; level, the keepers leave and the next goal wins.
extension GameController {
    /// The next match of the league.
    func startBall(foe: Int? = nil) {
        guard progress.ballOpen else { return }
        lab = false
        gauntlet = nil
        siege = nil
        ball = BallMatch(foe: min(max(foe ?? progress.ballNext, 0), progress.ballNext))
        if board != nil && phase != .battle { prepareLevel(levelID) }
    }

    /// Lays the field out and sends both sides on (from prepareLevel).
    func setUpBall() {
        guard let board, let match = ball else { return }
        ball = BallMatch(foe: match.foe)
        secondsLeft = Int(Tuning.ballTime)
        (challengeLine, challengeState) = ("", nil)
        ai.enabled = false
        walls = []
        let made = Pitch()
        made.root.addChild(Models.fieldLines())
        for part in BallField.boards {
            let side: Team = part.at.z > 0 ? .player : .enemy
            let piece = Art.instance("BallBoard", team: side) ?? Entity()
            piece.position = part.at
            piece.orientation = facing(part.out)
            // (As modelled it's a tenth of a metre long.)
            piece.scale = SIMD3<Float>(part.length / 0.1, 1, 1)
            made.root.addChild(piece)
        }
        for side in [Team.player, .enemy] {
            let goal = Art.instance("BallGoal", team: side) ?? Entity()
            goal.name = side == .player ? "yourGoal" : "theirGoal"
            goal.position = BallField.goal(of: side)
            goal.orientation = yawRotation(side == .player ? .pi : 0)
            made.root.addChild(goal)
            let crew = side == .player ? League.yours : match.team
            for (k, card) in crew.field.enumerated() {
                made.players.append(BallPlayer(side, card, at: BallField.post(k, of: crew.field.count, side), keeps: false))
            }
            let keeper = BallPlayer(side, crew.keeper, at: BallField.keeperPost(side), keeps: true)
            if let sled = Art.instance("BallSled", team: side) {
                sled.position = keeper.post
                sled.orientation = goal.orientation
                made.root.addChild(sled)
                keeper.sled = sled
            }
            made.players.append(keeper)
        }
        board.addChild(made.root)
        pitch = made
        made.players.forEach(send)
        restBall(dt: 0)
    }

    func clearPitch() {
        pitch?.root.removeFromParent()
        pitch = nil
    }

    /// Puts a robot on the field. In a match it's beamed in; before one it just stands there.
    private func send(_ player: BallPlayer) {
        guard let c = spawn(player.card, team: player.team, at: player.post, cardLevel: 1, count: 1, fromRoom: true).first else { return }
        // Nobody's destroyed here. They only get thrown about.
        (c.maxHP, c.hp) = (1e6, 1e6)
        c.healthBar?.holder.removeFromParent()
        c.healthBar = nil
        c.position = player.post
        face(c, toward: SIMD3<Float>(0, 0, 0))
        player.robot = c
        player.rest = 0.4
        player.planted = 0
        if c.puppet?.has(.ready) == true { c.rests = .ready }
        // (As modelled the tray fits a trooper.)
        player.sled?.scale = SIMD3<Float>(repeating: max(1, c.stats.radius / 0.011))
        guard phase == .battle else {
            (c.state, c.waiting) = (.moving, true)
            return
        }
        c.puppet?.once(.rise, speed: 1.2, blend: 0)
        effects.beamIn(at: c.position, color: c.team.color, radius: 0.016 + c.stats.radius, height: 0.1 * max(1, c.stats.scale * 0.8))
        play(.deploy, at: c.position)
    }

    // MARK: - The match

    /// The match while it's on (from tickBattle).
    func tickBall(dt: Float) {
        guard let match = ball, let pitch else { return }
        trackHands(dt: dt)
        watchForSlam()
        pitch.keen = false
        updateFlicks(dt: dt)
        tickBench(dt: dt)
        if let wait = pitch.restart {
            pitch.restart = wait - dt
            if wait - dt < 1 { for player in pitch.players where player.robot?.act == .cheer { player.robot?.act = nil } }
            if wait - dt <= 0 { kickOff() }
        } else if !match.golden {
            // (The clock stops between a goal and the next kick-off.)
            battleTime += dt
            let left = max(0, Int((Tuning.ballTime - battleTime).rounded(.up)))
            if left != secondsLeft {
                secondsLeft = left
                if left <= 5 && left > 0 { play(.countdown, at: .zero) }
            }
            if battleTime >= Tuning.ballTime { timeUp() }
        }
        saveByHand()
        updateCombat(dt: dt)
    }

    /// The ball drops in over the middle.
    func kickOff() {
        guard let pitch else { return }
        pitch.restart = nil
        pitch.ball.position = SIMD3<Float>(0, 0.16, 0)
        pitch.velocity = .zero
        (pitch.last, pitch.byHand, pitch.since, pitch.idle) = (nil, false, 9, 0)
        pitch.hot = 0
        pitch.ball.heat = .warm
        play(.whistle, at: .zero)
    }

    private func timeUp() {
        guard var match = ball, let pitch else { return }
        guard match.you == match.them else { return finish(won: match.you > match.them) }
        match.golden = true
        ball = match
        for player in pitch.players where player.keeps {
            guard let c = player.robot else { continue }
            effects.beamIn(at: c.position, color: c.team.color, radius: 0.016 + c.stats.radius, height: 0.12)
            c.state = .dead
            c.entity.removeFromParent()
            player.robot = nil
        }
        headline("GOLDEN GOAL", tone: .gold, detail: "No keepers. The next one wins.", life: 3)
        play(.overtime, at: .zero)
    }

    /// Another one for whoever's been thrown off. (A golden goal is played without keepers.)
    private func tickBench(dt: Float) {
        guard let pitch else { return }
        for player in pitch.players {
            if let c = player.robot {
                guard !c.isAlive else { continue }
                player.robot = nil
                player.bench = Tuning.ballBench
                if player.keeps, player.team == .enemy { headline("NO KEEPER", tone: .gold, detail: "For \(Int(Tuning.ballBench)) seconds", life: 1.8) }
            } else if !(player.keeps && ball?.golden == true) {
                player.bench -= dt
                if player.bench <= 0 { send(player) }
            }
        }
    }

    /// It's in: a goal for `side`.
    private func goal(for side: Team) {
        guard var match = ball, let pitch, pitch.restart == nil, endTimer == nil else { return }
        let yours = side == .player && pitch.byHand
        if side == .player { match.you += 1 } else { match.them += 1 }
        if yours { match.yours += 1 }
        ball = match
        pitch.restart = Tuning.ballRestart
        let spot = BallField.goal(of: side.opponent) + SIMD3<Float>(0, 0.03, side.forward * 0.01)
        effects.explosion(at: spot, size: 0.02, color: side.color)
        effects.sparks(at: spot, color: side == .player ? Palette.gold : Palette.red, count: 16, speed: 0.34)
        effects.shockwave(at: SIMD3<Float>(0, 0.002, spot.z), radius: 0.12, color: side.color, life: 0.5)
        rattle(1)
        play(side == .player ? .goalFor : .goalAgainst, at: spot)
        slowMo = (0.6, 0.3)
        if yours { chargeFist(from: spot) }
        for player in pitch.players where player.team == side { player.robot?.act = .cheer }
        if match.golden || max(match.you, match.them) >= Tuning.ballGoals {
            finish(won: side == .player)
        } else {
            headline("GOAL", tone: side == .player ? .gold : .red, detail: yours ? "By your own finger" : side == .enemy && stats.saves == 0 ? "Your hand can stop the ball" : nil, life: 2.2)
        }
    }

    // MARK: - The ball

    /// Between matches: it sits there and looks at you.
    func restBall(dt: Float) {
        guard let pitch else { return }
        pitch.ball.wait(watching: effects.eye, keen: 0, dt: dt)
        pitch.shade.position = SIMD3<Float>(pitch.ball.position.x, 0, pitch.ball.position.z)
    }

    /// One frame of it: it rolls, hops, and comes off whatever it meets.
    func moveBall(dt: Float) {
        guard let pitch, dt > 0 else { return }
        pitch.time += dt
        pitch.since += dt
        if pitch.hot > 0 {
            pitch.hot -= dt
            if pitch.hot <= 0 { pitch.ball.heat = .warm }
        }
        let r = Tuning.ballRadius, steps = 4, h = dt / Float(steps), from = pitch.ball.position
        var p = from, v = pitch.velocity
        for _ in 0..<steps {
            if p.y > r + 0.0002 || v.y > 0 { v.y -= Tuning.gravity * h }
            p += v * h
            if p.y < r {
                p.y = r
                if v.y < -0.2 { play(.shockHop, at: p) }
                v.y = v.y < -0.12 ? -v.y * Tuning.ballHop : 0
            }
            if p.y <= r + 0.0002 {
                let speed = simd_length(v.flat)
                if speed > 0 { v *= SIMD3<Float>(max(0, speed - Tuning.ballDrag * h) / speed, 1, max(0, speed - Tuning.ballDrag * h) / speed) }
            }
            offTheRobots(&p, &v)
            guard let wall = BallField.wall(at: p, radius: r) else { continue }
            p += wall.out * wall.depth
            let into = simd_dot(v, wall.out)
            guard into < 0 else { continue }
            // (A net gives.)
            v -= wall.out * into * (1 + (abs(p.z) > BallField.line ? 0.25 : Tuning.ballBounce))
            if into < -0.12 {
                play(.clang, at: p)
                effects.sparks(at: p - wall.out * r, color: Palette.gold, count: min(6, Int(-into * 6)), speed: 0.12, size: 0.0012, along: wall.out)
            }
        }
        pitch.ball.position = p
        pitch.velocity = v
        let speed = simd_length(v.flat)
        if speed > 0.06 || p.y > r + 0.002 {
            pitch.ball.roll(by: p - from, radius: r, dt: dt)
        } else {
            pitch.ball.wait(watching: effects.eye, keen: pitch.keen ? 1 : 0, dt: dt)
        }
        let height = max(p.y - r, 0)
        pitch.shade.position = SIMD3<Float>(p.x, 0, p.z)
        pitch.shade.scale = SIMD3<Float>(repeating: 1 / (1 + 7 * height))
        if speed > 0.5, beats(Effects.streaksPerSecond, pitch.time, dt) {
            effects.streak(at: p, velocity: v, color: pitch.hot > 0 ? Palette.magenta : pitch.last?.color ?? Palette.gold, width: pitch.hot > 0 ? 0.075 : 0.05)
        }
        guard pitch.restart == nil, endTimer == nil else { return }
        if abs(p.z) > BallField.line + 0.6 * r, abs(p.x) < BallField.goalHalf {
            goal(for: p.z < 0 ? .player : .enemy)
        } else {
            getBored(dt: dt)
        }
    }

    /// Nobody gets it out of a corner: it hops back toward the middle by itself.
    private func getBored(dt: Float) {
        guard let pitch else { return }
        let p = pitch.ball.position
        pitch.idle = simd_distance(p.flat, pitch.spot) < 0.04 ? pitch.idle + dt : 0
        if pitch.idle == 0 { pitch.spot = p.flat }
        guard pitch.idle > Tuning.ballBored else { return }
        pitch.idle = 0
        let home = SIMD3<Float>(Float.random(in: -0.06...0.06), 0, Float.random(in: -0.06...0.06)) - p.flat
        pitch.velocity = simd_normalize(home + SIMD3<Float>(0, 0, 1e-4)) * min(0.3 + simd_length(home), 0.6) + SIMD3<Float>(0, 0.5, 0)
        pitch.byHand = false
        play(.shockWake, at: p)
    }

    /// What it does to a robot it runs into, and the other way round.
    private func offTheRobots(_ p: inout SIMD3<Float>, _ v: inout SIMD3<Float>) {
        guard let pitch else { return }
        for player in pitch.players {
            guard let c = player.robot, [.moving, .attacking, .stunned].contains(c.state) else { continue }
            let off = (p - c.position).flat, far = simd_length(off), gap = c.stats.radius + Tuning.ballRadius
            guard far < gap, p.y - Tuning.ballRadius < c.height else { continue }
            // Yours duck when it's your finger that sent it.
            if c.team == .player, pitch.byHand, pitch.since < Tuning.ballDuck {
                if c.squash <= 0 { c.squash = Combatant.squashTime }
                continue
            }
            let out = far > 1e-4 ? off / far : SIMD3<Float>(0, 0, c.team.forward), into = simd_dot(v, out)
            p += out * (gap - far)
            guard into < 0 else { continue }
            let speed = simd_length(v.flat), foul = pitch.last != nil && pitch.last != c.team
            if foul, pitch.hot > 0 {
                // Charged, it goes through them.
                effects.impact(at: p, color: Palette.magenta)
                play(.punch, at: p)
                p -= out * (gap - far)
                if c.stats.heavy {
                    stagger(c, along: v.flat / max(speed, 1e-4))
                } else {
                    c.flicked = pitch.byHand
                    takeOff(c, at: v.flat * 0.4 + SIMD3<Float>(0, 0.45, 0))
                }
                v *= Tuning.ballThrough
                popup("BOWLED OVER", over: c, tone: .gold, life: 1)
                continue
            } else {
                if player.keeps, foul, pitch.byHand, speed > 0.4, v.z * c.team.forward < 0 { popup("SAVED", over: c, tone: .red, life: 1) }
                v -= out * into * (1 + Tuning.ballBlock)
                if -into > 0.15 { play(.punch, at: p) }
            }
            // (Off one of theirs and in is still your goal.)
            if c.team == .player { pitch.byHand = false }
            pitch.last = c.team
        }
    }

    /// One that's too heavy to throw loses its feet for a while, and its place. From a flick, or a charged shot.
    func stagger(_ c: Combatant, along way: SIMD3<Float>) {
        c.stun = Tuning.ballStagger
        setState(c, .stunned)
        // To the side it's hit toward: a keeper pushed straight back would only stand on its line.
        let side: Float = abs(way.x) > 0.1 ? (way.x < 0 ? -1 : 1) : Bool.random() ? 1 : -1
        shove(c, by: SIMD3<Float>(side, 0, way.z * 0.3) * Tuning.ballShove)
    }

    /// Off a robot's foot.
    func kickBall(by c: Combatant, along way: SIMD3<Float>, speed: Float, loft: Float = 0) {
        guard let pitch else { return }
        pitch.velocity = way * speed + SIMD3<Float>(0, loft, 0)
        (pitch.last, pitch.byHand, pitch.since) = (c.team, false, 0)
        pitch.hot = 0
        pitch.ball.heat = .warm
        if speed > 0.45 {
            effects.sparks(at: pitch.ball.position, color: c.team.color, count: 5, speed: 0.14, along: way)
            play(.ballKick, at: pitch.ball.position)
        } else {
            play(.ballTap, at: pitch.ball.position)
        }
    }

    // MARK: - Your hands

    /// How far off the ball that finger is, if it could flick it from there (or from where it's going).
    func reachToBall(from tip: Fingertip, ahead: SIMD3<Float> = .zero) -> Float? {
        guard let pitch, pitch.restart == nil, endTimer == nil else { return nil }
        let middle = pitch.ball.position, p = tip.nearest(to: middle), off = simd_distance(middle, p)
        let reach = Tuning.flickReach * (0.85 + 0.3 * flickSensitivity) + Tuning.ballRadius
        return min(off, simd_distance(middle, p + ahead)) < reach && abs(middle.y - p.y) < 0.08 ? off : nil
    }

    /// Whether a flick from there is the ball's: it's the nearer of the two, or as good as.
    func takesBall(_ tip: Fingertip, ahead: SIMD3<Float> = .zero, over c: Combatant?) -> Bool {
        guard let off = reachToBall(from: tip, ahead: ahead) else { return false }
        guard let c else { return true }
        return off < simd_distance(tip.nearest(to: c.aimPoint), c.aimPoint) + Tuning.ballGrace
    }

    /// Your finger sends it along `dir`. That costs nothing. Charged, it's one of your flicks, and it goes through whoever's in its way.
    func shootBall(along dir: SIMD3<Float>, power: Float, charged: Bool) {
        guard let pitch else { return }
        let charged = charged && (flickCharges > 0 || zeroG)
        if charged && !zeroG { flickCharges -= 1 }
        let p = pitch.ball.position, way = aimed(dir, from: p)
        pitch.velocity = way * min(power * Tuning.ballFlick, Tuning.ballTop) + SIMD3<Float>(0, min(power * Tuning.ballLoft, 0.3), 0)
        (pitch.last, pitch.byHand, pitch.since, pitch.idle) = (.player, true, 0, 0)
        pitch.hot = charged ? Tuning.ballHot : 0
        pitch.ball.heat = charged ? .hot : .warm
        stats.shots += 1
        if !Prefs.bool(Prefs.usedBall, default: false) { UserDefaults.standard.set(true, forKey: Prefs.usedBall) }
        for hint in popups where hint.lesson == .flick { removePopup(hint.id) }
        hitStop(charged ? 0.08 : 0.04)
        effects.wallop(at: p, along: way, color: charged ? Palette.magenta : Palette.gold, side: Palette.gold, strong: charged)
        play(.flick, at: p)
        if charged { play(.zap, at: p) }
    }

    /// A shot that would hit a post, or their keeper where it stands now, goes for the nearest gap in their goal, if that isn't far off.
    private func aimed(_ dir: SIMD3<Float>, from p: SIMD3<Float>) -> SIMD3<Float> {
        guard let pitch, dir.z < -0.15 else { return dir }
        let far = (p.z + BallField.line) / -dir.z, x = p.x + dir.x * far, room = BallField.goalHalf - Tuning.ballRadius - 0.004
        guard far > 0 else { return dir }
        var gaps = [(low: -room, high: room)]
        if let keeper = pitch.players.first(where: { $0.keeps && $0.team == .enemy })?.robot, keeper.state == .moving {
            // What it covers on its line, seen from the ball.
            let depth = max(p.z - keeper.position.z, 0.02), reach = (p.z + BallField.line) / depth
            let middle = p.x + (keeper.position.x - p.x) * reach, wide = (keeper.stats.radius + Tuning.ballRadius + 0.002) * reach
            gaps = [(-room, min(room, middle - wide)), (max(-room, middle + wide), room)].filter { $0.low < $0.high }
        }
        let aims = gaps.map { min(max(x, $0.low), $0.high) }
        guard let aim = aims.min(by: { abs($0 - x) < abs($1 - x) }), abs(aim - x) > 1e-4, abs(aim - x) < Tuning.ballForgive else { return dir }
        return simd_normalize((SIMD3<Float>(aim, 0, -BallField.line) - p).flat)
    }

    /// Without hand tracking: look at the ball and pinch. It goes for the side of their goal their keeper isn't on.
    func tapBall() {
        guard let pitch, phase == .battle, countdown == nil, endTimer == nil, pitch.restart == nil, !(pitch.byHand && pitch.since < 0.8) else { return }
        let p = pitch.ball.position, keeper = pitch.players.first { $0.keeps && $0.team == .enemy }?.robot
        let side: Float = (keeper?.position.x ?? Float.random(in: -1...1)) > 0 ? -1 : 1
        let way = simd_normalize((BallField.goal(of: .enemy) + SIMD3<Float>(side * 0.04, 0, 0) - p).flat)
        shootBall(along: rotateY(way, by: Float.random(in: -0.1...0.1)), power: 1.4, charged: false)
    }

    /// Your hand in the way of a shot at your goal keeps it out, for a charge. With none left it goes through.
    private func saveByHand() {
        guard let pitch, pitch.restart == nil, endTimer == nil, pitch.velocity.z > 0.2, !(pitch.byHand && pitch.since < 0.6) else { return }
        let p = pitch.ball.position, near = Tuning.ballRadius + Tuning.ballHand
        for i in 0..<2 {
            guard let pose = handPose(i) else { continue }
            guard let at = pose.touchPoints.map({ fingertip($0).nearest(to: p) })
                .filter({ abs($0.y - p.y) < 0.05 && simd_distance($0.xz, p.xz) < near }).min(by: { simd_distance($0, p) < simd_distance($1, p) }) else { continue }
            guard flickCharges > 0 || zeroG else {
                if clock - pitch.refused > 1.5 {
                    pitch.refused = clock
                    popup("RECHARGING", at: p + SIMD3<Float>(0, 0.03, 0), tone: .magenta, life: 0.9)
                    play(.nope, at: p)
                }
                return
            }
            if !zeroG { flickCharges -= 1 }
            stats.saves += 1
            let off = (p - at).flat, out = simd_length(off) > 1e-4 ? off / simd_length(off) : SIMD3<Float>(0, 0, -1)
            pitch.velocity = simd_normalize(SIMD3<Float>(out.x, 0, min(out.z, -0.5))) * max(simd_length(pitch.velocity.flat) * 0.8, 0.6)
            (pitch.last, pitch.byHand, pitch.since, pitch.idle) = (.player, true, 0, 0)
            hitStop(0.05)
            effects.wallop(at: p, along: out, color: Palette.cyan, side: Palette.cyan, strong: false)
            play(.bonk, at: p)
            popup("SAVE", at: p + SIMD3<Float>(0, 0.03, 0), tone: .cyan, life: 1)
            chargeFist(from: p)
            return
        }
    }

    /// Your fist on the table shakes it off the deck.
    func hopBall(from fist: SIMD3<Float>, hard: Float) {
        guard let pitch, pitch.restart == nil else { return }
        let off = (pitch.ball.position - fist).flat, far = simd_length(off)
        effects.later(Effects.slamReaches(far)) { [weak self] in
            guard let pitch = self?.pitch, pitch.restart == nil else { return }
            pitch.velocity += (far > 0.01 ? off / far : SIMD3<Float>(0, 0, -1)) * 0.25 * hard + SIMD3<Float>(0, 0.55 * hard, 0)
        }
    }
}
