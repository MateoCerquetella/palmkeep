// The three bosses: what each one does, how a flick stops it, and what Overdrive adds.
import Foundation
import RealityKit

/// A boss that stays where it is and hits nobody, on its feet.
@MainActor
private func stand(_ who: Boss, at p: SIMD3<Float>, in w: World) -> Combatant {
    let boss = w.game.spawnBoss(who, at: p)!
    boss.stats.speed = 0
    boss.stats.damage = 0
    w.idle(0.8)
    return boss
}

/// One of yours that stays where it is and hits nobody.
@MainActor
private func mine(_ card: CardKind, at p: SIMD3<Float>, in w: World) -> Combatant {
    let c = w.game.spawn(card, team: .player, at: p, cardLevel: 1, count: 1).first!
    c.stats.speed = 0
    c.stats.damage = 0
    w.idle(0.7)
    return c
}

/// Back on its feet after a flick, its next trick due now.
@MainActor
private func ready(_ boss: Combatant, in w: World) {
    boss.stun = 0
    boss.rooted = 0
    w.game.setState(boss, .moving)
    boss.bossClock = 99
    w.step()
}

@MainActor
func bossChecks() {
    print("Bosses")
    beatenChecks()
    // Out of its pod, in any of the three: who it is, what it does, a taunt, and then its first trick.
    for who in Boss.allCases {
        let w = quietFight(level: 9)
        let g = w.game
        g.dropPod(at: SIMD3(0, 0, -0.2), boss: who)
        w.idle(0.5)
        check(g.popups.contains { $0.style == .headline && $0.detail == "LOOK UP" } && g.musicForPhase == nil, "\(who.name): you're told to look up, and the music stops")
        w.idle(Tuning.podWarning + Tuning.podFall - 0.4)
        let boss = g.combatants.first { $0.isBoss }
        check(boss?.boss == who && boss?.puppet?.name == who.artName && g.musicForPhase == .boss, "it steps out with its own body, and music")
        let said = g.popups.first { $0.style == .headline && $0.text == who.name && $0.detail == who.warning }
        check(said != nil, "and you're told what it does")
        // The board's own edge of the scoreboard, the clock, the boss's bar and the room under it: 252 points.
        let stands = said.flatMap { g.popupAnchors[$0.id]?.entity.position.y } ?? 0
        check(g.bossUp != nil && stands > GameController.scoreboardFoot.y + 252 / 1360 + 0.04, "over its own health bar (\(stands))")
        guard let boss else { continue }
        boss.stats.speed = 0
        let base = g.combatants.filter { $0.team == .enemy && $0.isBaseBuilding }
        w.idle(1.4)
        check(base.count == 3 && base.allSatisfy(\.isDrained) && !g.combatants.contains { $0.team == .player && $0.isDrained },
              "its base's lamps go down for it, and yours don't")
        let low = base.map { paints(of: $0.entity) }
        if who != .overlord { _ = mine(.troopers, at: boss.position + SIMD3(0.05, 0, 0.05), in: w) }
        w.idle(6)
        check(boss.tricks > 0 || boss.windup != nil, "and gets to its first trick (\(boss.tricks))")
        // It ends with nothing left over, whatever it was up to.
        ready(boss, in: w)
        w.idle(0.5)
        g.energy = 1
        g.flickCharges = 0
        g.kill(boss, by: nil)
        w.step()
        check(boss.windup == nil && boss.telegraph == nil && boss.haul == nil && boss.site == nil && !w.board.children.contains { ["bossMark", "blueprint", "cargo"].contains($0.name) && $0.isEnabled },
              "gone, it leaves nothing behind")
        w.idle(who.end + 0.9)
        check(g.energy > 9.9 && g.flickCharges == g.maxFlickCharges, "its power is yours: your energy and your flicks are full")
        // (It goes down in slow motion, and they wait for that.)
        w.idle(0.8)
        check(!base.contains(where: \.isDrained) && zip(base, low).allSatisfy { paints(of: $0.entity) != $1 }, "and its base's lamps are back up")
        check(g.bossUp == nil && g.musicForPhase.map { SoundBank.Music.battles.contains($0) } ?? false, "and nothing on the scoreboard, and the fight has its music back")
    }
    // The model says where the claw and the torches are, for as long as the clip runs.
    for (who, clip, labels) in [(Boss.foreman, "grab", ["grab"]), (.foreman, "hoist", ["hoist"]), (.foreman, "hurl", ["hurl"]), (.architect, "weld", ["weldL", "weldR"]), (.architect, "twin", ["twinL", "twinR"])] {
        let span = ArtClips.table[who.artName]?[clip].map { Float($0.end - $0.start) } ?? 0
        let counts = labels.map { (ArtClips.points[who.artName]?[$0]?.count ?? 0) / 3 }
        check(span > 0.5 && counts.allSatisfy { abs(Float($0 - 1) - span * ArtClips.rate) <= 1.5 }, "\(who.name)'s \(clip): \(counts) points for \(span) s")
    }
    // The fight's over: whatever it was doing stops.
    let w = quietFight(level: 4)
    let boss = stand(.foreman, at: SIMD3(0, 0, -0.02), in: w)
    let held = mine(.troopers, at: SIMD3(0.04, 0, 0.05), in: w)
    ready(boss, in: w)
    w.idle(Tuning.clawUp)
    let had = held.state == .gripped
    w.game.finish(won: true)
    w.idle(0.6)
    check(had && held.state != .gripped && boss.haul == nil, "at the end of a fight the Foreman puts your robot down")
}

/// A campaign win over a boss is about the boss: the results panel says so, and the stars are bigger.
@MainActor
func beatenChecks() {
    for (level, who) in [(4, Boss.foreman), (8, .architect), (2, nil)] as [(Int, Boss?)] {
        let w = quietFight(level: level), g = w.game
        check(g.bossBeaten == nil, "level \(level): nobody's beaten yet")
        g.finish(won: true)
        w.idle(3)
        check(g.phase == .results && g.bossBeaten == who, "won: \(who?.name ?? "nobody") is beaten")
        check((g.trophy?.root.scale.x ?? 0) >= (who == nil ? 0.6 : 0.95), "with the stars to match")
    }
    let w = quietFight(level: 4), g = w.game
    g.finish(won: false)
    w.idle(3)
    check(g.phase == .results && g.bossBeaten == nil, "and not if you lost")
}

@MainActor
func overlordChecks() {
    print("The Overlord")
    let w = quietFight(level: 8)
    let g = w.game
    let boss = stand(.overlord, at: SIMD3(0, 0, -0.05), in: w)
    boss.bossClock = 0
    // Your trooper right next to it, out of its reach to fight back for a moment.
    let trooper = mine(.troopers, at: SIMD3(0.03, 0, -0.03), in: w)
    let hp0 = trooper.hp
    let p0 = trooper.position
    w.idle(Tuning.firstStomp - 0.5)
    check(boss.windup != nil && boss.telegraph != nil, "it winds up a stomp (a red ring) \(Int(Tuning.firstStomp)) s in")
    boss.stats.speed = 0.02
    let place = boss.position
    w.idle(Tuning.stompWindup - 0.4)
    check(boss.puppet?.current == .attack && simd_distance(boss.position, place) < 0.002, "it stands its ground and heaves its hammer up")
    let ring = boss.telegraph!, full = ring.children[0].scale.x
    check(abs(ring.scale.x - Tuning.stompRadius) < 1e-4 && full > 0.5 && full < 0.85, "the ring is as wide as it will hurt, and filling up (\(full))")
    boss.stats.speed = 0
    w.idle(0.5)
    check(boss.windup == nil && boss.telegraph == nil && boss.tricks == 1, "then stomps")
    check(trooper.hp < hp0 && simd_distance(trooper.position, p0) > 0.01, "hurting and knocking back your robots nearby (\(hp0) -> \(trooper.hp))")

    // Flick it mid-windup: no stomp, and it reels.
    ready(boss, in: w)
    check(boss.windup != nil, "next windup")
    g.launch(boss, along: SIMD3(1, 0, 0), power: 1)
    check(boss.windup == nil && boss.state == .stunned && g.stats.interrupts == 1, "a flick mid-windup interrupts it")
    w.idle(Tuning.stompWindup + 0.2)
    check(boss.tricks == 1, "and the stomp never lands")

    // Overdrive at half health: not while it reels, and then it roars before it does anything else.
    let enemies = w.enemies.count
    boss.hp = boss.maxHP * 0.45
    check(boss.state == .stunned && !boss.enraged, "it's still reeling")
    w.idle(Tuning.interruptStun)
    check(boss.puppet?.current == .taunt && boss.rooted > 0 && boss.windup == nil, "then it stands and roars")
    check(boss.enraged && w.enemies.count > enemies, "at half health it goes into Overdrive and calls escorts (\(enemies) -> \(w.enemies.count))")
    g.kill(boss, by: nil)
    w.step()
    check(boss.telegraph == nil, "a dead boss leaves no warning ring")
}

@MainActor
func foremanChecks() {
    print("The Foreman")
    let w = quietFight(level: 4)
    let g = w.game
    let tower = w.base(.player, .tower(lane: 0))!
    let boss = stand(.foreman, at: SIMD3(-0.1, 0, 0.02), in: w)

    // It takes a robot of yours, holds it up, and throws it at your tower.
    let first = mine(.troopers, at: SIMD3(-0.05, 0, 0.09), in: w)
    ready(boss, in: w)
    check(boss.haul?.prey === first && boss.windup != nil && boss.puppet?.current == .grab, "it reaches for a robot of yours that's near")
    check(boss.telegraph.map { simd_distance($0.position.xz, first.position.xz) < 0.001 } ?? false, "in a red ring")
    w.idle(Tuning.magnetOn + 0.05)
    check(first.state == .gripped && !first.isTargetable, "its magnet has it")
    w.idle(Tuning.clawUp - Tuning.magnetOn + 0.1)
    check(first.position.y > 0.03 && simd_distance(first.flat, boss.flat) < 0.08, "it goes up in its claw (\(Int(first.position.y * 1000)) mm)")
    check(boss.puppet?.current == .hoist, "and stays up there a moment")
    check(boss.telegraph.map { simd_distance($0.position.xz, tower.position.xz) < 0.001 } ?? false, "the ring is on your nearest building now")
    var before = tower.hp
    w.idle(Tuning.hoistTime + Tuning.clawOpens - 0.1 + 0.05)
    check(first.state == .airborne && boss.haul == nil && boss.tricks == 1 && boss.puppet?.current == .hurl, "then it lets fly")
    w.idle(1)
    let done = before - tower.hp
    check(abs(done - Tuning.throwDamage * g.level.toughness) < 1, "your robot hits it, and hard (\(Int(before)) -> \(Int(tower.hp)))")
    w.idle(1)
    check(!first.isAlive || first.hp < first.maxHP && first.position.y == 0 && first.state != .airborne, "and lands hurt")
    check(g.stats.ringOuts == 0 && g.stats.strikes == 0, "(none of it counts as a flick of yours)")
    g.kill(first, by: nil)

    // A flick before its claw shuts: it gets nothing.
    let second = mine(.troopers, at: SIMD3(-0.05, 0, 0.09), in: w)
    ready(boss, in: w)
    w.idle(0.6)
    before = tower.hp
    g.launch(boss, along: SIMD3(1, 0, 0), power: 1)
    check(boss.haul == nil && boss.windup == nil && boss.telegraph == nil && boss.state == .stunned && g.stats.interrupts == 1, "a flick while it reaches stops it")
    check(second.isTargetable && second.hp == second.maxHP, "and your robot never knew")

    // A flick while it has one: it drops it.
    ready(boss, in: w)
    w.idle(Tuning.clawUp + 0.3)
    check(second.state == .gripped, "next time it gets it")
    g.tapFlick(second)
    check(second.state == .gripped, "(you can't flick your robot out of it)")
    g.launch(boss, along: SIMD3(1, 0, 0), power: 1)
    check(second.state == .airborne && boss.haul == nil && g.stats.interrupts == 2, "a flick makes it drop what it has")
    w.idle(1.5)
    check(second.isAlive && second.hp == second.maxHP && second.position.y == 0 && second.isTargetable, "your robot lands on its feet, no worse for it")
    check(tower.hp == before, "and your tower's fine")

    // Held out past the edge or over a hole, it comes down on the deck all the same.
    for (arena, x) in [(MapLayout.docks, -Layout.halfWidth - 0.03), (.heights, 0), (.core, 0)] {
        ready(boss, in: w)
        w.idle(Tuning.clawUp + 0.3)
        let was = (second.state, g.mapLayout)
        (second.position.x, second.position.z, g.mapLayout) = (x, 0, arena)
        let out = was.0 == .gripped && !g.onSolidGround(second.position)
        g.interrupt(boss)
        w.idle(1.5)
        check(out && second.isAlive && second.hp == second.maxHP && second.position.y == 0 && g.onSolidGround(second.position),
              "\(arena == .docks ? "past the edge" : "over the hole in \(arena)") too (\(second.position.x), \(second.position.z))")
        (second.position, g.mapLayout) = (SIMD3(-0.05, 0, 0.09), was.1)
    }

    // An EMP does as well as a finger.
    ready(boss, in: w)
    w.idle(Tuning.clawUp)
    g.cast(.emp, team: .player, at: boss.position, cardLevel: 1)
    w.idle(0.3)
    check(boss.haul == nil && second.state != .gripped, "an EMP makes it let go as well")
    w.idle(1)

    // The one it's holding is blown up.
    ready(boss, in: w)
    w.idle(Tuning.clawUp)
    g.kill(second, by: nil)
    w.idle(0.1)
    check(boss.haul == nil && boss.windup == nil && boss.telegraph == nil, "with nothing left in its claw it gives up")

    // Nobody it can lift: it fights on, till Overdrive.
    let big = mine(.crusher, at: SIMD3(-0.05, 0, 0.09), in: w)
    let flyer = mine(.drones, at: SIMD3(-0.13, 0, 0.09), in: w)
    ready(boss, in: w)
    w.idle(0.3)
    check(boss.windup == nil && big.isTargetable && flyer.isTargetable, "it can't lift a heavy robot, or catch one that flies")
    boss.bossClock = 0
    boss.hp = boss.maxHP * 0.45
    w.step()
    check(boss.enraged && g.popups.contains { $0.detail == Boss.foreman.overdrive } && g.musicForPhase == .overdrive, "at half health it goes into Overdrive, and so does the music")
    ready(boss, in: w)
    check(boss.haul?.cargo != nil && boss.haul?.prey == nil, "and has cargo sent down instead")
    let crate = boss.haul?.cargo
    check((crate?.position.y ?? 0) > 0.2 && simd_distance(crate!.position.xz, boss.position.xz) < 0.12, "from above")
    w.idle(Tuning.clawUp + 0.1)
    check((crate?.position.y ?? 0) > 0.015 && (crate?.position.y ?? 1) < 0.15, "which goes up in its claw")
    before = tower.hp
    w.idle(Tuning.hoistTimeEnraged + Tuning.clawOpens)
    check(g.projectiles.contains { $0.entity === crate }, "and flies")
    w.idle(1.2)
    check(before - tower.hp > Tuning.throwDamage * g.level.toughness * 0.9, "into your tower (\(Int(before)) -> \(Int(tower.hp)))")
    check(crate?.isEnabled == false, "and it's gone")
    ready(boss, in: w)
    check(boss.haul?.cargo === crate, "the next one is the same crate")
    g.launch(boss, along: SIMD3(1, 0, 0), power: 1)
    check(boss.haul == nil && crate?.isEnabled == false, "a flick stops that too")

    // Its building falls while it's aiming: it takes another.
    ready(boss, in: w)
    w.idle(Tuning.clawUp)
    g.kill(tower, by: nil)
    w.idle(0.1)
    check(boss.haul?.target !== tower && boss.haul?.target.isAlive == true, "if its building falls it picks another")
}

@MainActor
func architectChecks() {
    print("The Architect")
    let w = quietFight(level: 8)
    let g = w.game
    let boss = stand(.architect, at: SIMD3(0.02, 0, -0.14), in: w)
    func turrets() -> [Combatant] { g.combatants.filter { $0.role == .building && $0.team == .enemy && $0.isAlive } }
    func drawings() -> [Entity] { w.board.children.filter { $0.name == "blueprint" } }

    ready(boss, in: w)
    check(boss.site?.works.count == 1 && drawings().count == 1 && boss.windup != nil && boss.puppet?.current == .weld, "it draws a turret on the deck and starts welding")
    let spot = drawings().first?.position ?? .zero
    w.idle(0.6)
    check(turrets().isEmpty && simd_dot(boss.entity.orientation.act(SIMD3(0, 0, 1)), simd_normalize((spot - boss.position).flat)) > 0.99, "facing its work")
    w.idle(Tuning.buildTime - 0.55)
    check(turrets().count == 1 && drawings().isEmpty && simd_distance(turrets()[0].position.xz, spot.xz) < 0.001, "and there it stands")
    check(boss.tricks == 1 && boss.rooted > 0 && boss.puppet?.current == .taunt, "it looks its work over")
    let plain = g.spawn(.turret, team: .enemy, at: SIMD3(-0.15, 0, -0.1), cardLevel: 1, toughness: g.level.toughness).first!
    check(turrets()[0].maxHP < plain.maxHP * 0.6, "a weaker one than their card's (\(Int(turrets()[0].maxHP)) against \(Int(plain.maxHP)))")
    g.kill(plain, by: nil)

    // Flicked in time: nothing but sparks.
    ready(boss, in: w)
    w.idle(Tuning.buildTime * 0.8)
    check(drawings().count == 1, "the next one")
    g.launch(boss, along: SIMD3(1, 0, 0), power: 1)
    check(drawings().isEmpty && boss.site == nil && boss.act == nil && boss.state == .stunned && g.stats.interrupts == 1, "a flick in time stops it")
    w.idle(Tuning.buildTime)
    check(turrets().count == 1, "and no turret goes up")

    // Two at once in Overdrive, up to three.
    boss.hp = boss.maxHP * 0.45
    ready(boss, in: w)
    ready(boss, in: w)
    check(boss.enraged && boss.site?.works.count == 2 && boss.puppet?.current == .twin, "in Overdrive it builds two at once, one with each torch")
    w.idle(Tuning.buildTime + 0.1)
    check(turrets().count == 3, "three standing")
    let spots = turrets().map(\.position)
    check((0..<3).allSatisfy { i in (0..<i).allSatisfy { simd_distance(spots[i], spots[$0]) > 0.03 } }, "none on top of another")
    ready(boss, in: w)
    w.idle(0.5)
    check(boss.site == nil && boss.windup == nil, "that's as many as it keeps")

    // Wherever it stands, it builds where a card could, and never where it would shut the way.
    for (level, arena) in [(4, "the Docks"), (8, "the Heights"), (12, "the Core")] {
        let w = quietFight(level: level)
        let g = w.game
        let boss = stand(.architect, at: SIMD3(0, 0, -0.2), in: w)
        var (built, bad) = (0, 0)
        for x in stride(from: Float(-0.2), through: 0.2, by: 0.05) {
            for z in stride(from: Float(-0.24), through: 0.24, by: 0.04) where !g.inPit(SIMD3(x, 0, z)) {
                boss.position = SIMD3(x, 0, z)
                boss.enraged = built % 2 == 1
                ready(boss, in: w)
                for work in boss.site?.works ?? [] {
                    built += 1
                    if g.inPit(work.spot) || g.shutsTheWay(work.spot) || abs(work.spot.x) > Layout.halfWidth - 0.02 { bad += 1 }
                }
                g.dropTrick(boss)
            }
        }
        check(built > 60 && bad == 0, "in \(arena) it finds room \(built) times, never over a hole or in the way (\(bad))")
    }
}
