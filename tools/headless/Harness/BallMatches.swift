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

// MARK: - The checks

private extension GameController {
    /// The ball, put down at `p` (on the deck) and sent off.
    func put(_ p: SIMD3<Float>, moving v: SIMD3<Float> = .zero) {
        let pitch = pitch!
        pitch.ball.position = p + SIMD3(0, Tuning.ballRadius, 0)
        pitch.velocity = v
        (pitch.last, pitch.byHand, pitch.since, pitch.idle, pitch.hot, pitch.restart) = (nil, false, 9, 0, 0, nil)
    }

    /// Nobody on the field but the ones you name, and nobody coming on.
    func clearField(but stay: [BallPlayer] = []) {
        for player in pitch!.players where !stay.contains(where: { $0 === player }) {
            player.robot?.state = .dead
            player.robot?.entity.removeFromParent()
            player.robot = nil
            player.bench = 1e9
        }
        combatants.removeAll { $0.state == .dead }
    }

    func keeper(_ team: Team) -> BallPlayer { pitch!.players.first { $0.keeps && $0.team == team }! }
}

@MainActor
func ballChecks() {
    print("Scrap Ball")
    // Getting in.
    var w = World()
    w.setUp(level: 2)
    var g = w.game
    g.startBall()
    check(g.ball == nil, "locked until mission \(League.unlockLevel) is won")
    g.progress.stars[League.unlockLevel] = 1
    g.startBall()
    w.step()
    check(g.ball?.foe == 0 && g.phase == .ready && g.level.id == League.levelID, "then the \(League.teams[0].name) are first")
    check(!g.combatants.contains(where: \.isBaseBuilding) && g.sling == nil && g.heralds.isEmpty, "a field has no towers, no cores and no slingshot")
    check(["yourGoal", "theirGoal"].allSatisfy { w.board.findEntity(named: $0) != nil } && g.mapLayout == .docks, "but two goals, and no hole in the floor")
    let crews = Dictionary(grouping: g.pitch!.players, by: \.team)
    check(crews.values.allSatisfy { $0.filter(\.keeps).count == 1 && $0.count >= 3 } && g.pitch!.players.allSatisfy { ($0.robot!.position.z > 0) == ($0.team == .player) },
          "each side on its own half, one of them in goal")
    check(g.hand.allSatisfy { $0 == nil }, "no cards")
    g.startBall(foe: 4)
    check(g.ball?.foe == 0, "nobody skips a side")

    // The field holds the ball, however hard it's hit.
    w.fight()
    check(simd_length(g.pitch!.ball.position.flat) < 0.02, "kick-off in the middle")
    g.clearField()
    var out = 0, goals = 0
    for _ in 0..<160 {
        let from = BallField.inside(SIMD3(.random(in: -0.25...0.25), 0, .random(in: -0.35...0.35)), radius: Tuning.ballRadius)
        let way = Float.random(in: 0...(2 * .pi)), speed = Float.random(in: 0.2...2.4)
        g.put(from, moving: SIMD3(sin(way) * speed, .random(in: 0...1.1), cos(way) * speed))
        for _ in 0..<220 where g.pitch!.restart == nil {
            g.moveBall(dt: dt)
            let p = g.pitch!.ball.position, inGoal = abs(p.x) < BallField.goalHalf
            if p.x.isNaN || abs(p.x) > BallField.halfX || abs(p.z) > BallField.line + (inGoal ? BallField.goalDeep : 0) || p.y < Tuning.ballRadius - 0.001 { out += 1 }
        }
        if g.pitch!.restart != nil { goals += 1 }
        (g.ball!.you, g.ball!.them) = (0, 0)
    }
    check(out == 0 && goals > 5, "160 shots every which way: the boards hold it (\(out) frames outside), \(goals) went in")
    g.put(SIMD3(BallField.halfX - Tuning.ballRadius, 0, 0))
    for _ in 0..<Int((Tuning.ballBored + 2) / dt) { g.moveBall(dt: dt) }
    check(g.pitch!.ball.position.x < BallField.halfX - 0.06, "stuck at the boards it hops back by itself")

    // Your finger.
    w = match(0)
    g = w.game
    g.clearField()
    g.put(SIMD3(0, 0, -0.14))
    let beside = w.world(g.pitch!.ball.position + SIMD3(0, 0, 0.024)), ahead = w.board.convert(direction: SIMD3(0, 0, -1), to: nil)
    for _ in 0..<12 { w.step(right: HandPose(flickAt: beside, loaded: true)) }
    check(g.pitch!.keen, "it looks up at a finger wound up next to it")
    for k in 1...6 { w.step(right: HandPose(flickAt: beside + ahead * (0.02 * Float(k)), loaded: false)) }
    check(g.pitch!.velocity.z < -0.4 && g.stats.shots == 1, "and a snap sends it off (\(g.pitch!.velocity))")
    check(g.flickCharges == Tuning.flickCharges, "which costs no charge")
    for _ in 0..<90 where g.ball!.you == 0 { w.step() }
    check(g.ball!.you == 1 && g.ball!.yours == 1, "in: one for you, off your own finger")
    check(g.popups.contains { $0.text == "GOAL" && $0.style == .headline }, "over the scoreboard, for all to see")
    let clock = g.battleTime
    w.idle(1)
    check(g.battleTime == clock, "the clock waits for the kick-off")
    w.idle(Tuning.ballRestart)
    check(g.pitch!.restart == nil && simd_length(g.pitch!.ball.position.flat) < 0.02, "which is back in the middle")

    // Charged, it's one of your flicks, and goes through them.
    w = match(3)
    g = w.game
    let light = g.pitch!.players.first { $0.team == .enemy && $0.card == .scrappers }!, heavy = g.pitch!.players.first { $0.team == .enemy && $0.card == .crusher && !$0.keeps }!
    for (who, name) in [(light, "one of theirs in its way flies"), (heavy, "a heavy one reels")] {
        g.flickCharges = Tuning.flickCharges
        for player in g.pitch!.players where player.robot == nil { player.bench = 0 }
        w.step()
        let c = who.robot!
        for player in g.pitch!.players where player !== who { player.robot?.position = SIMD3(0.2, 0, player.team == .player ? 0.25 : -0.25) }
        c.position = SIMD3(0, 0, -0.05)
        g.put(SIMD3(0, 0, 0.05))
        g.shootBall(along: SIMD3(0, 0, -1), power: 2, charged: true)
        check(g.flickCharges == Tuning.flickCharges - 1, "a charged shot is one of your flicks")
        for _ in 0..<30 where c.state == .moving { g.moveBall(dt: dt) }
        check((who === heavy ? c.state == .stunned : c.state == .airborne) && g.pitch!.velocity.z < -0.3, "\(name), and the ball goes on (\(c.state), \(g.pitch!.velocity.z))")
    }

    // Your hand in goal.
    w = match(0)
    g = w.game
    g.clearField()
    let guarding = HandPose(flickAt: w.world(SIMD3(0, 0.014, 0.24)), loaded: false)
    for _ in 0..<10 { w.step(right: guarding) }
    g.put(SIMD3(0, 0, 0.08), moving: SIMD3(0, 0, 0.9))
    for _ in 0..<60 where g.pitch!.velocity.z > 0 { w.step(right: guarding) }
    check(g.stats.saves == 1 && g.pitch!.velocity.z < -0.3 && g.ball!.them == 0, "your hand in its way keeps a shot out (\(g.pitch!.velocity))")
    check(g.flickCharges == Tuning.flickCharges - 1 && g.popups.contains { $0.text == "SAVE" }, "for a charge")
    w.idle(0.7)
    g.flickCharges = 0
    g.put(SIMD3(0, 0, 0.08), moving: SIMD3(0, 0, 0.9))
    for _ in 0..<90 where g.ball!.them == 0 { w.step(right: guarding) }
    check(g.stats.saves == 1 && g.ball!.them == 1, "with none left it goes through")
    check(g.popups.contains { $0.text == "RECHARGING" }, "and you're told why")

    // Keepers.
    w = match(0)
    g = w.game
    let keeper = g.keeper(.enemy)
    g.fingerFlick(at: w.world(keeper.robot!.aimPoint), velocity: SIMD3(2.2, 0, 0))
    check(keeper.robot!.state == .airborne, "their keeper's a robot like any other: flick it off")
    for _ in 0..<400 where keeper.robot != nil { w.step() }
    check(keeper.robot == nil && g.popups.contains { $0.text == "NO KEEPER" }, "and their goal stands open")
    var gap: Float = 0
    while keeper.robot?.state != .moving, gap < 9 { w.step(); gap += dt }
    check(abs(gap - Tuning.ballBench) < 1, "until the next one's beamed in (\(gap) s)")
    w = match(2)
    g = w.game
    var off: Float = 0, apart: Float = 0, strangers = 0, most = 0, ran = false
    w.seen = { g in
        guard let pitch = g.pitch else { return }
        for player in pitch.players {
            guard let c = player.robot else { continue }
            if player.keeps, c.state == .moving {
                off = max(off, abs(c.position.z - player.post.z), abs(c.position.x) - BallField.goalHalf)
                apart = max(apart, abs(c.position.x - (player.sled?.position.x ?? 9)))
            } else if !player.keeps, c.state == .moving, c.stats.speed > 0.1 { ran = true }
        }
        strangers = max(strangers, g.combatants.filter { c in c.isAlive && !pitch.players.contains { $0.robot === c } }.count)
        most = max(most, g.combatants.filter(\.isAlive).count)
    }
    w.idle(40)
    w.seen = nil
    check(off < 0.001 && apart < 0.001, "keepers stay on their rail (\(off) m off it), and their sled goes with them")
    check(strangers == 0 && most <= 7 && ran, "nobody else turns up for a match (\(most) on the field)")

    // Time up, level.
    w = match(0)
    g = w.game
    g.battleTime = Tuning.ballTime - 0.05
    (g.ball!.you, g.ball!.them) = (2, 2)
    w.idle(0.3)
    check(g.ball!.golden && g.phase == .battle && g.pitch!.players.allSatisfy { !$0.keeps || $0.robot == nil }, "level when the time's up: the keepers leave")
    // (The others off the field and the ball in the middle: with no keepers, one of them would score before this does, or stand in its
    // way, or the ball would roll in by itself.)
    g.clearField(but: g.pitch!.players.filter(\.keeps))
    g.put(.zero)
    w.idle(Tuning.ballBench + 0.5)
    check(g.pitch!.players.allSatisfy { !$0.keeps || $0.robot == nil }, "for good")
    let scrap = g.progress.scrap, feats = g.progress.feats.count
    g.put(SIMD3(0, 0, -0.28), moving: SIMD3(0, 0, -1.2))
    w.idle(0.4)
    check(g.ball!.you == 3 && g.endTimer != nil, "and the next goal wins")
    w.idle(4.5)
    check(g.phase == .results && g.result?.won == true && g.result?.ball?.golden == true && g.result?.ballNew == true, "the results say how")
    check(g.progress.ballWins == 1 && g.progress.scrap == scrap + g.result!.scrap && g.result!.scrap >= League.scrap(won: true, by: 1, firstTime: true, last: false)
          && g.progress.feats.count >= feats, "a first win pays, and the next side wants a match")
    g.startBall()
    w.step()
    check(g.ball?.foe == 1 && g.phase == .ready && g.ball?.you == 0, "the \(League.teams[1].name)")
    w.fight()
    g.battleTime = Tuning.ballTime - 0.05
    (g.ball!.you, g.ball!.them) = (1, 2)
    w.idle(4)
    check(g.phase == .results && g.result?.won == false && g.progress.ballWins == 1, "lose, and you play them again")

    // Five goals end it there and then, and three of your own are a hat-trick.
    w = match(4)
    g = w.game
    g.clearField()
    (g.ball!.you, g.ball!.yours) = (4, 2)
    g.put(SIMD3(0, 0, -0.2))
    g.shootBall(along: SIMD3(0, 0, -1), power: 1.5, charged: false)
    for _ in 0..<Int(5 / dt) where g.phase != .results { w.step() }
    check(g.result?.won == true && g.result?.ball?.you == Tuning.ballGoals && g.battleTime < 20, "the fifth goal ends it")
    check(g.progress.isChampion && g.progress.lifetime(.hatTricks) == 1 && g.progress.feats.contains(.champion), "beat the last side and you're champion")
    check(g.progress.ballNext == League.teams.count - 1, "who can play them again")

    // The save.
    let back = try! JSONDecoder().decode(Progress.self, from: JSONEncoder().encode(g.progress))
    check(back.ballWins == g.progress.ballWins, "the league survives a save")
    var old = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(g.progress)) as! [String: Any]
    old["ballWins"] = nil
    let older = try? JSONDecoder().decode(Progress.self, from: JSONSerialization.data(withJSONObject: old))
    check(older?.ballWins == 0 && older?.stars == g.progress.stars, "and an older save without one loads")

    // Without hands to track: look at it and pinch.
    w = match(0)
    g = w.game
    g.put(SIMD3(0.05, 0, 0))
    g.tapBall()
    check(g.pitch!.velocity.z < -0.5 && g.stats.shots == 1, "a look and a pinch shoot it at their goal")
    // Your fist on the table.
    g.put(.zero)
    g.hopBall(from: SIMD3(0.05, 0, 0.1), hard: 1)
    w.idle(0.12)
    check(g.pitch!.ball.position.y > Tuning.ballRadius + 0.005, "your fist on the table makes it hop")

    // And back to a fight.
    w.idle(1)
    g.finish(won: false)
    w.idle(4)
    g.choose(level: 2)
    w.step()
    check(g.ball == nil && g.pitch == nil && w.board.findEntity(named: "pitch") == nil && g.combatants.filter(\.isBaseBuilding).count == 6 && g.sling != nil,
          "leave for a mission, and the towers are back")
    w.fight()
    check(g.hand.contains { $0 != nil }, "and your cards")
}
