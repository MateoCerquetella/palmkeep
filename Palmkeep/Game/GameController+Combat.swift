import Foundation
import RealityKit
import UIKit
import simd

extension GameController {
    // MARK: - Spawning

    /// Puts a card's units (or turret) on the board around `p`. Returns what it made.
    @discardableResult
    /// `fromRoom`: it comes in from your room (a breach, a nest), not beamed onto the board: no
    /// beam, and none of the extras (shields, bombs, elite). `art`: a model of its own, not the card's.
    func spawn(_ card: CardKind, team: Team, at p: SIMD3<Float>, cardLevel: Int, toughness: Float = 1, count: Int? = nil,
               fromRoom: Bool = false, art: String? = nil) -> [Combatant] {
        Profile.measure("spawn \(card.rawValue)") {
            makeUnits(card, team: team, at: p, cardLevel: cardLevel, toughness: toughness, count: count, fromRoom: fromRoom, art: art)
        }
    }

    /// Share of their light robots that arrive shielded: none in the first district.
    var shieldChance: Float { gauntlet?.twist == .blackIce ? 0.7 : [0, 0.3, 0.45][min(level.district, 2)] }

    private func makeUnits(_ card: CardKind, team: Team, at p: SIMD3<Float>, cardLevel: Int, toughness: Float, count: Int?,
                           fromRoom: Bool, art: String?) -> [Combatant] {
        guard let board else { return [] }
        var stats = card.stats
        let boost = Tuning.levelBoost(cardLevel) * toughness
        stats.hp *= boost
        stats.damage *= boost
        let lane = Layout.nearestLane(p.x)
        let modded = cardLevel >= CardKind.modLevel
        if card.role == .building {
            let bumps = card == .bumper
            if modded && !bumps { stats.interval /= 1.3 }
            let made: (root: Entity, head: Entity) = bumps ? Models.bumper(team) : Models.turret(team)
            let c = Combatant(team: team, role: .building, card: card, stats: stats, lane: lane, entity: made.root, visual: made.root)
            c.head = made.head
            c.cardLevel = cardLevel
            c.modded = modded
            wearRank(c)
            made.root.addChild(Models.shade(0.05, 0.05))
            c.lifetime = c.power
            c.position = landing(stats, 0, of: 1, at: p)
            if !bumps { made.head.orientation = yawRotation(team == .player ? .pi : 0) }
            let bar = HealthBar(width: 0.03, height: 0.0018, team: team)
            bar.holder.position = SIMD3<Float>(0, bumps ? 0.042 : 0.06, 0)
            made.root.addChild(bar.holder)
            c.healthBar = bar
            board.addChild(made.root)
            combatants.append(c)
            effects.beamIn(at: c.position, color: team.color, radius: 0.022, height: 0.1)
            play(.build, at: c.position)
            if bumps && team == .player && !Prefs.bool(Prefs.usedBumper, default: false) {
                remind(.flick, "BUMPER", "Flick a robot into it.", life: 6)
            }
            return [c]
        }
        var made: [Combatant] = []
        let n = count ?? Self.squad(card, modded: modded)
        for k in 0..<n {
            let model = takeUnitModel(card, team: team, art: art)
            let c = Combatant(team: team, role: .unit, card: card, stats: stats, lane: lane, entity: model.root, visual: model.visual)
            c.puppet = model.puppet
            c.cardLevel = cardLevel
            c.modded = modded
            c.position = landing(stats, k, of: n, at: p)
            c.entity.orientation = yawRotation(team == .player ? .pi : 0)
            light(c)
            // (A squad's first is its leader: a plate on every scrapper is a lot to draw.)
            if k == 0 { wearRank(c) }
            if team == .enemy {
                // Hit-testable (a sniper or climber out in your room can be pinched), but no hover
                // glow: on the board they're flicked, not pinched.
                let h = stats.flying ? c.height : 0.05 * stats.scale
                Models.interactive(model.root, size: SIMD3<Float>(stats.radius * 2.6, h, stats.radius * 2.6),
                                   center: SIMD3<Float>(0, h / 2, 0), hover: false)
            }
            let bar = HealthBar(width: min(0.036, 0.014 + stats.radius * 0.9), height: 0.0024, team: team)
            bar.holder.position = SIMD3<Float>(0, c.height + 0.007, 0)
            model.root.addChild(bar.holder)
            c.healthBar = bar
            c.visual.scale = SIMD3<Float>(repeating: 0.01)
            if team == .enemy && !stats.heavy && tutorialStep == nil && !fromRoom {
                let roll = Float.random(in: 0..<1)
                if roll < shieldChance {
                    addShield(c)
                } else if !stats.flying && roll < shieldChance + bombChance {
                    addBomb(c)
                }
                if Float.random(in: 0..<1) < eliteChance { addElite(c) }
            }
            board.addChild(model.root)
            combatants.append(c)
            made.append(c)
        }
        guard !fromRoom else { return made }
        for c in made { c.puppet?.once(.rise, speed: 1.2, blend: 0) }
        effects.beamIn(at: SIMD3<Float>(p.x, 0, p.z), color: team.color, radius: 0.012 + 0.004 * Float(n) + stats.radius,
                       height: 0.1 * max(1, stats.scale * 0.8))
        play(.deploy, at: p)
        // They report in as they get to their feet.
        effects.later(0.4) { [weak self] in
            guard let self, made.contains(where: \.isAlive) else { return }
            self.play(team == .enemy ? .foeReady : stats.heavy ? .botHeavy : .botReady, at: p)
        }
        return made
    }

    /// How many robots a card brings (its Troopers' mod adds one).
    static func squad(_ card: CardKind, modded: Bool) -> Int { card.stats.count + (modded && card == .troopers ? 1 : 0) }

    /// Where the `k`th robot of `n` stands when its card lands at `p`: in a ring round it, on the board and clear of any hole
    /// or building.
    func landing(_ stats: UnitStats, _ k: Int, of n: Int, at p: SIMD3<Float>) -> SIMD3<Float> {
        let a = Float(k) / Float(n) * 2 * .pi + 0.4
        var spot = p.flat + (n == 1 ? .zero : SIMD3<Float>(cos(a), 0, sin(a)) * (0.008 + 0.004 * Float(n)))
        for wall in walls where !stats.flying {
            let away = spot.xz - wall.at, d = simd_length(away), clear = wall.radius + stats.radius
            guard d < clear else { continue }
            // Right on top of it: to the side the fight is on.
            let out = wall.at + (d > 1e-3 ? away / d : SIMD2<Float>(0, spot.z > 0 ? -1 : 1)) * clear
            spot = SIMD3<Float>(out.x, 0, out.y)
        }
        spot.x = min(max(spot.x, -Layout.halfWidth + 0.01), Layout.halfWidth - 0.01)
        spot.z = min(max(spot.z, -Layout.halfDepth + 0.01), Layout.halfDepth - 0.01)
        return stats.flying ? spot : avoidPits(spot, radius: stats.radius)
    }

    // MARK: - The fight

    func updateCombatants(dt: Float) {
        for c in combatants where c.isAlive || c.state == .falling {
            c.age += dt
            c.stateTime += dt
            c.cooldown -= dt
            if c.hackedFrom != nil && c.isAlive { tickHack(c, dt: dt) }
            if c.knock != .zero { slide(c, dt: dt) }
            switch c.state {
            case .spawning:
                if c.inbound != nil {
                    tickInbound(c, dt: dt)
                } else if c.stateTime > 0.55 {
                    setState(c, c.isStructure ? .attacking : .moving)
                }
            case .stunned:
                c.stun -= dt
                // A little burst five times a second (once per tick of a 0.2 s beat, not every frame of it). A Magnet has its own.
                if c.pull == .zero, Int(c.age * 5) != Int((c.age - dt) * 5) {
                    effects.stunSparks(at: c.aimPoint + SIMD3<Float>(0, 0.02 * c.stats.scale, 0))
                }
                // A climber stunned on the way up carries on climbing.
                if c.stun <= 0 { setState(c, c.isStructure ? .attacking : (c.climbTo != nil ? .climbing : .moving)) }
            case .airborne, .falling:
                updateAirborne(c, dt: dt)
            case .climbing:
                updateClimber(c, dt: dt)
            case .latched:
                updateLatched(c, dt: dt)
            case .gripped:
                // (The Foreman's claw moves it.)
                break
            case .moving, .attacking:
                if c.blow != nil { tickBlow(c, dt: dt) }
                // (Its own blow can be the end of it: what it hit went up with a bomb.)
                guard c.isAlive else { break }
                if c.rooted > 0 { c.rooted -= dt }
                if c.windup != nil || c.rooted > 0 {
                    // A boss at its trick stands its ground.
                } else if pitch != nil {
                    playBall(c, dt: dt)
                } else if c.card == .bumper {
                    tickBumper(c, dt: dt)
                } else if c.isStructure {
                    thinkStructure(c, dt: dt)
                } else if c.perched {
                    thinkSniper(c, dt: dt)
                } else if !(c.crawler.map { stalk(c, $0, dt: dt) } ?? false) {
                    // (Their crawlers only want your hands.)
                    thinkUnit(c, dt: dt)
                }
            case .dead:
                break
            }
            if c.bomb && c.isAlive { tickBomb(c, dt: dt) }
            if c.burn > 0 && c.isAlive { tickBurn(c, dt: dt) }
            if let life = c.lifetime, c.isAlive {
                c.lifetime = life - dt
                c.hp -= c.maxHP / c.power * dt
                if c.hp <= 0 { kill(c, by: nil) }
            }
            Profile.measure("unitVisuals") {
                c.tickVisual(dt: dt)
                // (A boss's is on the scoreboard.)
                c.healthBar?.show(c.hp / c.maxHP, visible: c.isAlive && c.state != .latched && !c.isBoss && endTimer == nil, dt: dt)
                if let glow = c.underglow { lay(glow, under: c) }
            }
        }
        separate()
        keepOnField()
        combatants.removeAll { c in
            if c.state == .dead && c.role == .unit { return true }
            return false
        }
    }

    /// What a robot stands in stays on the deck when it goes up, smaller the higher it is: you see where it will come down. There's
    /// none over a hole, off the board, or on a robot that's climbing.
    private func lay(_ glow: Entity, under c: Combatant) {
        let height = c.inRoom ? 0 : max(c.position.y, 0)
        let aloft = c.isFlying || height > 0.001
        let on = c.state != .falling && c.state != .climbing && c.state != .latched
            && !(aloft && (inPit(c.position) || !Layout.inBounds(c.position)))
        if glow.isEnabled != on { glow.isEnabled = on }
        guard on, glow.position.y != -height else { return }
        glow.position.y = -height
        glow.scale = SIMD3<Float>(repeating: 1 / (1 + 6 * height))
    }

    func setState(_ c: Combatant, _ state: Combatant.State) {
        // (Down is down: nothing gets up again.)
        guard c.state != state, c.state != .dead else { return }
        // Knocked off the cable (or the battle's over): the hook drops away with it.
        if c.state == .climbing {
            if c.hook != nil { stowHook(c) }
            if let cue = c.cue { removePopup(cue) }
            c.cue = nil
        }
        // Stunned, flicked or gone in the middle of a swing: it never lands.
        if state != .moving && state != .attacking { c.blow = nil }
        c.state = state
        c.stateTime = 0
    }

    /// Units first look for a fight in sight, then march on the next building in their lane.
    private func thinkUnit(_ c: Combatant, dt: Float) {
        // A look round every 0.3 s (at once if its target just went down). With nothing in sight it
        // used to look every frame: every idle robot scanning every other one, each frame.
        if c.target.map({ !$0.isTargetable }) ?? false || c.stateTime.truncatingRemainder(dividingBy: 0.3) < dt {
            retarget(c)
        }
        c.waiting = false
        if let t = c.target {
            let d = c.distance(to: t)
            // Right at the edge of its reach it would walk and swing in turns, a frame of each.
            if d <= c.stats.range + (c.state == .attacking ? Tuning.holdOn : 0) {
                face(c, toward: t.position, rate: (c.stats.heavy ? 8 : 14) * dt)
                setState(c, .attacking)
                // (It turns first, then it hits.)
                if c.cooldown <= 0, faces(c, t.position) {
                    c.cooldown = c.stats.interval
                    attack(c, t)
                }
                return
            }
            setState(c, .moving)
            c.guarding = false
            march(c, toward: t.position, dt: dt)
            return
        }
        setState(c, .moving)
        let dest = objective(for: c)
        // Last Stand: your robots at their post stand and wait.
        c.guarding = siege != nil && c.team == .player && atPost(c, dest)
        if c.guarding {
            face(c, toward: c.position - SIMD3<Float>(0, 0, 1), rate: 8 * dt)
        } else {
            march(c, toward: dest, dt: dt)
        }
    }

    /// On its way, or waiting its turn.
    private func march(_ c: Combatant, toward dest: SIMD3<Float>, dt: Float) {
        if queues(c, for: dest) {
            c.waiting = true
            face(c, toward: dest, rate: 8 * dt)
        } else {
            walk(c, toward: dest, dt: dt)
        }
    }

    /// On the guard line, or up against one of yours that's nearer to it. (Nudged a little, it stays put: walking back every
    /// time would have the whole line shuffling.)
    private func atPost(_ c: Combatant, _ post: SIMD3<Float>) -> Bool {
        let off = simd_distance(c.flat, post.xz)
        if off < (c.guarding ? 0.02 : 0.004) { return true }
        return combatants.contains {
            $0 !== c && $0.team == c.team && $0.guarding && $0.isAlive && $0.isFlying == c.isFlying
                && abs($0.position.z - post.z) < off && c.distance(to: $0) < (c.guarding ? 0.012 : 0.002)
        }
    }

    private func retarget(_ c: Combatant) {
        var best: Combatant?
        var bestD = Float.infinity
        let keep = c.target.flatMap { $0.isTargetable && c.canTarget($0) ? $0 : nil }
        for other in combatants where c.canTarget(other) {
            let d = c.distance(to: other)
            // Buildings-only units always know where the buildings are.
            guard d <= c.stats.sight || (c.stats.buildingsOnly && other.isStructure) else { continue }
            // Units are preferred over buildings at the same distance: they're the threat.
            let score = d + (other.isStructure && !c.stats.buildingsOnly ? 0.02 : 0)
            if score < bestD { bestD = score; best = other }
        }
        if let keep, c.distance(to: keep) <= c.stats.range + Tuning.holdOn {
            c.target = keep
            return
        }
        c.target = best
    }

    /// Where a unit with nothing in sight walks: the enemy turret in its lane, then their core.
    func objective(for c: Combatant) -> SIMD3<Float> {
        // The nearest of their turrets standing; the core once both are down. Units down the
        // middle pick a side (by formation slot) rather than all piling one way.
        let foe = c.team.opponent
        // Last Stand: nothing to march on, so yours hold the guard line.
        if siege != nil && c.team == .player { return guardPost(for: c) }
        let standing = [0, 2].filter { lane in
            combatants.contains { $0.team == foe && $0.role == .tower(lane: lane) && $0.isAlive }
        }
        guard !standing.isEmpty else { return Layout.coreSpot(foe) }
        let preferred = c.lane == 1 ? (c.position.x < 0 || c.position.x == 0 && c.id % 2 == 0 ? 0 : 2) : c.lane
        if standing.contains(preferred) { return Layout.turretSpot(foe, lane: preferred) }
        // Their turret on this side is down: on to whichever is closer, the core or the other turret.
        let other = Layout.turretSpot(foe, lane: standing[0])
        let core = Layout.coreSpot(foe)
        return simd_distance(c.position, core) <= simd_distance(c.position, other) ? core : other
    }

    func walk(_ c: Combatant, toward dest: SIMD3<Float>, dt: Float) {
        let next = way(from: c.position, to: dest, radius: c.stats.radius, lean: c.id % 2 == 0 ? 1 : -1, flies: c.isFlying)
        var dir = (next - c.position).flat
        let length = simd_length(dir)
        guard length > 1e-4 else { return }
        dir /= length
        var p = c.position + dir * min(length, c.stats.speed * dt)
        p.x = min(max(p.x, -Layout.halfWidth + 0.008), Layout.halfWidth - 0.008)
        p.z = min(max(p.z, -Layout.halfDepth + 0.008), Layout.halfDepth - 0.008)
        if !c.stats.flying { p = avoidPits(p, radius: c.stats.radius) }
        c.position = SIMD3<Float>(p.x, 0, p.z)
        face(c, toward: next, rate: 8 * dt)
    }

    /// Turns a robot toward `p`. `rate`: the share of the way it gets this frame, and the most radians. 1: all of it.
    func face(_ c: Combatant, toward p: SIMD3<Float>, rate: Float = 1) {
        let d = (p - c.position).flat
        guard simd_length(d) > 1e-4 else { return }
        let goal = facing(d), now = c.entity.orientation
        let off = 2 * acos(min(1, abs((now.inverse * goal).real)))
        c.entity.orientation = rate >= 1 ? goal : simd_slerp(now, goal, rate / max(1, off))
    }

    private func faces(_ c: Combatant, _ p: SIMD3<Float>) -> Bool {
        let d = (p - c.position).flat, length = simd_length(d)
        return length < 1e-4 || simd_dot(d / length, c.entity.orientation.act(SIMD3<Float>(0, 0, 1))) > 0.8
    }

    private func thinkStructure(_ c: Combatant, dt: Float) {
        if c.target == nil || !(c.target!.isTargetable) || c.distance(to: c.target!) > c.stats.range || c.stateTime.truncatingRemainder(dividingBy: 0.35) < dt {
            var best: Combatant?
            var bestD = Float.infinity
            for other in combatants where c.canTarget(other) {
                let d = c.distance(to: other)
                if d <= c.stats.range && d < bestD { bestD = d; best = other }
            }
            c.target = best
        }
        // The core's heart turns and pulses; heads swivel to aim.
        if c.role == .core, let heart = c.head {
            let t = Float(clock) + Float(c.team.rawValue)
            heart.orientation = yawRotation(t * 0.8)
            heart.scale = SIMD3<Float>(repeating: 1 + sin(t * 3) * 0.06)
        }
        guard let t = c.target else { return }
        if let head = c.head, c.role != .core {
            let local = t.position - c.position
            let goal = facing(local)
            head.orientation = simd_slerp(head.orientation, goal, min(1, 10 * dt))
        }
        if c.cooldown <= 0 {
            c.cooldown = c.stats.interval
            attack(c, t)
        }
    }

    /// What robots walk round and nothing can be built on: the standing buildings.
    var solids: [(at: SIMD2<Float>, radius: Float)] {
        combatants.filter { $0.isStructure && $0.isAlive }.map { (at: $0.flat, radius: $0.stats.radius) }
    }

    /// Pushes friends apart so squads spread out instead of stacking.
    func separate() {
        let units = combatants.filter { $0.role == .unit && $0.isAlive && $0.state != .airborne && $0.state != .gripped && !$0.inRoom }
        // Worked on a copy of the positions and written back once per robot: an entity's position
        // goes through RealityKit on every read and write, and this loop touches every pair.
        var pos = units.map(\.position)
        walls = solids
        // The winners make room for each other's arms before they throw them up.
        let ease: Float = endTimer == nil ? 0.9 : 1.15
        // One in a fight makes room by going round its target, not away from it.
        let ways = units.indices.map { k -> SIMD2<Float> in
            guard units[k].state == .attacking, let foe = units[k].target else { return .zero }
            let way = foe.flat - SIMD2<Float>(pos[k].x, pos[k].z), length = simd_length(way)
            return length > 1e-4 ? way / length : .zero
        }
        for i in units.indices {
            let a = units[i]
            for j in units.indices where j > i {
                let b = units[j], aloft = a.isFlying != b.isFlying
                guard a.clearance < b.height, b.clearance < a.height else { continue }
                var d = SIMD2<Float>(pos[j].x - pos[i].x, pos[j].z - pos[i].z)
                // Their arms hang wider than their feet.
                let big = a.stats.heavy && b.stats.heavy, boss = a.isBoss || b.isBoss
                let friends = a.team == b.team, feet = a.stats.radius + b.stats.radius
                // (What's in the air is level with the others' arms, not with their feet.)
                let gap = aloft ? max(a.halfWidth + b.halfWidth, feet) : feet + (friends ? Tuning.elbowRoom : big ? Tuning.foeRoomHeavy : Tuning.foeRoom)
                let room = friends ? max(0, (a.halfWidth + b.halfWidth) * ease + (boss ? Tuning.bossRoom : 0) - gap) : 0
                let length = simd_length(d)
                guard length < gap + room else { continue }
                if length < 1e-5 { d = SIMD2<Float>(Float.random(in: -1...1), Float.random(in: -1...1)) }
                // (A few millimetres a frame: one that lands on another eases off it. Friends drift the rest of the way.)
                let apart = simd_normalize(d), push = apart * min(max(gap - length, 0), 0.003) * 0.5
                let drift = apart * min(gap + room - length, 0.01) * 0.04
                let outA = push + drift - ways[i] * simd_dot(drift, ways[i]), outB = push + drift - ways[j] * simd_dot(drift, ways[j])
                // Heavier units shove lighter ones, what flies gets out of the way of what walks, and nobody shoves a boss.
                let wa: Float = aloft ? (a.isFlying ? 2 : 0) : a.isBoss ? 0 : b.isBoss ? 2 : a.stats.heavy && !b.stats.heavy ? 0.2 : b.stats.heavy && !a.stats.heavy ? 1.8
                    : givesWay(a, at: pos[i], to: b, at: pos[j]).map { $0 ? 2 : 0 } ?? 1
                pos[i] -= SIMD3<Float>(outA.x, 0, outA.y) * wa
                pos[j] += SIMD3<Float>(outB.x, 0, outB.y) * (2 - wa)
            }
            // Don't walk through buildings. (Under one that's just been built, it's pushed out quickly.)
            for s in walls {
                let d = SIMD2<Float>(pos[i].x - s.at.x, pos[i].z - s.at.y)
                let gap = a.stats.radius + s.radius
                let length = simd_length(d)
                if length < gap {
                    let out = (length > 1e-5 ? d / length : SIMD2<Float>(1, 0)) * min(gap - length, 0.006)
                    pos[i] += SIMD3<Float>(out.x, 0, out.y)
                }
            }
        }
        // Nothing gets shoved off the table or down a hole; only a flick does that, and a Magnet on the other side of one.
        for (k, u) in units.enumerated() {
            var p = u.isFlying || u.pull != .zero ? pos[k] : avoidPits(pos[k], radius: u.stats.radius)
            p.x = min(max(p.x, -Layout.halfWidth + 0.008), Layout.halfWidth - 0.008)
            p.z = min(max(p.z, -Layout.halfDepth + 0.008), Layout.halfDepth - 0.008)
            if p != u.position { u.position = p }
        }
    }

    /// Something shoves a robot: it slides, but stays on the deck. (Only a flick or a saw sends one over an edge.)
    func shove(_ c: Combatant, by push: SIMD3<Float>) { c.knock += push }

    /// Fast at first, and over in a fifth of a second: from one frame to the next it would only be somewhere else.
    private func slide(_ c: Combatant, dt: Float) {
        guard [.moving, .attacking, .stunned].contains(c.state), !c.inRoom else {
            c.knock = .zero
            c.sawn = false
            return
        }
        let step = simd_length(c.knock) < 0.0005 ? c.knock : c.knock * min(1, dt * 18)
        c.knock -= step
        var p = c.position + step
        p.x = min(max(p.x, -Layout.halfWidth + 0.01), Layout.halfWidth - 0.01)
        p.z = min(max(p.z, -Layout.halfDepth + 0.01), Layout.halfDepth - 0.01)
        if c.sawn && !c.isFlying && !c.isBoss && inPit(p) {
            c.position = p
            c.knock = .zero
            dropIntoPit(c)
            return
        }
        c.position = c.isFlying ? p : avoidPits(p, radius: c.stats.radius)
        if c.knock == .zero { c.sawn = false }
    }

    // MARK: - Attacks

    private func attack(_ c: Combatant, _ t: Combatant) {
        let card = c.card
        c.attacks += 1
        c.puppet?.beat(.attack, speed: c.attackPace)
        if c.role == .unit && !c.stats.ranged {
            // Melee: it swings now, and hits when the swing gets there.
            c.blow = (t, (c.puppet.flatMap { Combatant.blows[$0.name]?.time } ?? 0) / c.attackPace)
            return
        }
        if card == .hazmat {
            effects.flame(from: c.muzzle, to: t.aimPoint)
            if c.modded && !t.isStructure {
                // Napalm: it keeps burning.
                t.burn = Tuning.napalmTime
                t.burnDPS = max(t.burnDPS, c.stats.damage * Tuning.napalmShare)
            }
            damage(t, c.stats.damage, from: c)
            splash(at: t.position, radius: c.stats.splash, damage: c.stats.damage * 0.8, team: c.team, except: t, airToo: false)
            play(.flame, at: c.position)
            return
        }
        fire(c, at: t)
        if c.modded && card == .gunship && c.attacks % 3 == 0 {
            // Salvo: two more bolts at whatever else is in range.
            let others = combatants.filter { $0 !== t && c.canTarget($0) && c.distance(to: $0) <= c.stats.range }
                .sorted { c.distance(to: $0) < c.distance(to: $1) }
            for other in others.prefix(2) { fire(c, at: other) }
            if !others.isEmpty { modFlash(at: c.position, radius: 0.02) }
        }
    }

    /// A brawler's swing gets where it's going.
    private func tickBlow(_ c: Combatant, dt: Float) {
        guard let (t, left) = c.blow else { return }
        c.blow = left > dt ? (t, left - dt) : nil
        // It may have stepped back in time.
        guard left <= dt, t.isTargetable, c.distance(to: t) <= c.stats.range + 0.02 else { return }
        var hit = c.stats.damage
        if c.modded && c.card == .crusher && t.isStructure && !c.rammed.contains(t.id) {
            // Battering Ram: the first blow on each building.
            c.rammed.insert(t.id)
            hit *= Tuning.ramMultiplier
            modFlash(at: t.position, radius: 0.035)
            effects.debris(at: t.aimPoint, color: Palette.gold, count: 6)
            play(.bigExplode, at: t.position)
        }
        if c.modded && c.card == .titan && c.attacks % 3 == 0 { quake(c) }
        if c.stats.heavy, let floor = c.blowPoint {
            effects.puff(at: floor, color: Palette.smoke, count: 4, size: 0.004, speed: 0.06)
            effects.sparks(at: floor + SIMD3<Float>(0, 0.002, 0), color: Palette.orange, count: 4, speed: 0.14)
        }
        effects.impact(at: t.aimPoint, color: c.team.color)
        play(.punch, at: t.position)
        damage(t, hit, from: c)
        if c.stats.splash > 0 { splash(at: t.position, radius: c.stats.splash, damage: c.stats.damage * 0.6, team: c.team, except: t, airToo: false) }
    }

    /// A bolt or shell from `c` at `t`.
    private func fire(_ c: Combatant, at t: Combatant) {
        let color = c.team.color
        let card = c.card
        let heavy = c.role == .core || card == .mech || card == .titan
        let kind: Projectile.Kind = heavy ? .shell : .bolt
        let entity = takeShot(heavy: heavy, team: c.team)
        let from = c.muzzle
        let to = t.aimPoint
        entity.position = from
        entity.orientation = rotation(from: SIMD3<Float>(0, 0, 1), to: simd_normalize(to - from + SIMD3<Float>(0, 1e-4, 0)))
        if entity.parent !== board { board?.addChild(entity) }
        let shot = Projectile(kind: kind, team: c.team, entity: entity, from: from, to: to, target: t,
                              damage: c.stats.damage, splash: heavy ? max(c.stats.splash, 0.025) : 0,
                              targetsAir: c.stats.targetsAir, speed: heavy ? 0.55 : 1.1, source: card)
        projectiles.append(shot)
        effects.muzzle(at: from, color: color)
        play(heavy ? .cannon : .laser, at: from)
    }

    static func stockKey(_ card: CardKind, _ team: Team) -> String { "\(card.rawValue)|\(team.rawValue)" }

    /// A robot's model: one built during the brief if any are left, else a fresh one.
    func takeUnitModel(_ card: CardKind, team: Team, art: String? = nil) -> (root: Entity, visual: Entity, puppet: Puppet?) {
        unitStock[art ?? Self.stockKey(card, team)]?.popLast()
            ?? Profile.measure("build \(art ?? card.rawValue)") { Models.unit(card, team: team, art: art) }
    }

    /// A bolt or shell in its side's colour, from the spares if one is free.
    func takeShot(heavy: Bool, team: Team) -> Entity {
        let key = (heavy ? "shell-" : "bolt-") + "\(team.rawValue)"
        if let entity = spareShots[key]?.popLast() {
            entity.isEnabled = true
            return entity
        }
        let entity = heavy ? Models.shell(team.color) : Models.bolt(team.color)
        entity.name = key
        return entity
    }

    /// Hides a landed shot and keeps it for the next one.
    func retireShot(_ entity: Entity) {
        guard spareShots[entity.name, default: []].count < 40 else {
            entity.removeFromParent()
            return
        }
        entity.isEnabled = false
        spareShots[entity.name, default: []].append(entity)
    }

    func updateProjectiles(dt: Float) {
        var i = projectiles.count - 1
        while i >= 0 {
            let shot = projectiles[i]
            shot.age += dt
            if let t = shot.target, t.isTargetable { shot.to = t.aimPoint }
            let k = min(shot.age / shot.duration, 1)
            var p = lerp(shot.from, shot.to, k)
            if shot.kind == .shell { p.y += sin(k * .pi) * min(0.05, simd_distance(shot.from, shot.to) * 0.3) }
            let previous = shot.entity.position
            shot.entity.position = p
            if simd_distance(previous, p) > 1e-5 {
                shot.entity.orientation = rotation(from: SIMD3<Float>(0, 0, 1), to: simd_normalize(p - previous))
                if let tail = shot.tail {
                    // No longer than the way it's come.
                    tail.scale.y = min(simd_distance(shot.from, p), Models.shellTail)
                    if beats(15, shot.age, dt) { effects.sparks(at: previous, color: shot.team.color, count: 1, speed: 0.05, size: 0.0012) }
                } else if shot.kind == .shell, beats(Effects.streaksPerSecond, shot.age, dt) {
                    // What the Foreman has sent down.
                    effects.streak(at: p, velocity: (p - previous) / dt, color: shot.team.color)
                }
            }
            if k >= 1 {
                land(shot)
                retireShot(shot.entity)
                projectiles.remove(at: i)
            }
            i -= 1
        }
    }

    private func land(_ shot: Projectile) {
        let color = shot.team.color
        if shot.splash > 0 {
            effects.explosion(at: shot.to, size: shot.splash * 0.35, color: color)
            splash(at: shot.to.flat, radius: shot.splash, damage: shot.damage, team: shot.team, except: nil, airToo: shot.targetsAir)
            play(.explode, at: shot.to)
        } else if let t = shot.target, t.isTargetable {
            damage(t, shot.damage, from: nil, team: shot.team)
            effects.impact(at: shot.to, color: color)
            play(.hit, at: shot.to)
        }
    }

    /// Damages every enemy of `team` within `radius` of `p` (on the table plane).
    func splash(at p: SIMD3<Float>, radius: Float, damage amount: Float, team: Team, except: Combatant?, airToo: Bool,
                structureShare: Float = 1) {
        for other in combatants where other.team != team && other.isTargetable && other !== except {
            if other.isFlying && !airToo { continue }
            let d = simd_distance(SIMD2(p.x, p.z), other.flat) - other.stats.radius
            guard d <= radius else { continue }
            damage(other, amount * (other.isStructure ? structureShare : 1), from: nil, team: team)
        }
    }

    // MARK: - Damage and death

    /// Damage numbers are gone: the hit flash, the hit clip and the health bar say it, and every
    /// floating number was a SwiftUI attachment the renderer had to lay out.
    func damage(_ t: Combatant, _ amount: Float, from source: Combatant?, team: Team? = nil) {
        // (Once it's decided, only robots still fall: no turret lost after a win.)
        guard t.isAlive, amount > 0, endTimer == nil || !t.isBaseBuilding else { return }
        t.hp -= amount
        t.hitFlash = t.isStructure ? 0.06 : 0.12
        if !t.isStructure, t.puppet != nil, amount >= t.maxHP * 0.25, t.state != .airborne { t.puppet?.once(.hit, speed: 1.4) }
        if t.team == .player && t.role == .core && clock - lastAlarm > 6 {
            lastAlarm = clock
            play(.alarm, at: t.position)
        }
        if t.hp <= 0 { kill(t, by: source, blown: amount > t.maxHP * Tuning.blownShare) }
    }

    /// `blown`: something big enough to leave only pieces. Otherwise a robot goes down its own way. `spent`: its power's gone, and it
    /// only drops, and lies there.
    func kill(_ c: Combatant, by source: Combatant?, blown: Bool = false, spent: Bool = false) {
        Profile.measure("kill \(c.card?.rawValue ?? "a building")") { finishOff(c, blown: blown, spent: spent) }
    }

    private func finishOff(_ c: Combatant, blown: Bool, spent: Bool) {
        guard c.isAlive || c.state == .falling else { return }
        c.unbleach()
        let wasFalling = c.state == .falling
        let whole = !blown && !c.inRoom && c.state != .airborne && c.state != .gripped && c.state != .spawning
        setState(c, .dead)
        c.target = nil
        if c.isBoss { dropTrick(c) }
        c.healthBar?.holder.isEnabled = false
        switch c.role {
        case .unit:
            if wasFalling {
                c.entity.removeFromParent()
                return
            }
            let p = c.position
            // (Once it's decided, nobody has any left.)
            if c.modded && endTimer == nil { lastWords(c) }
            if !spent {
                effects.debris(at: c.aimPoint, color: c.team.color, count: c.stats.heavy ? 10 : 6, size: 0.004 * c.stats.scale)
                play(c.stats.heavy ? .bigExplode : .explode, at: p)
            }
            c.entity.removeFromParent()
            if whole, let puppet = c.puppet {
                if spent {
                    effects.stunSparks(at: c.aimPoint)
                } else {
                    effects.explosion(at: c.aimPoint, size: (c.isBoss ? 0.02 : 0.012) * c.stats.scale, color: c.team.color)
                }
                puppet.once(.die, blend: 0.05)
                play(.botDown, at: p)
                // Its bomb goes down with it, a dud.
                c.bombLamp?.isEnabled = false
                c.underglow?.removeFromParent()
                // A flyer drops the little it hovers on top of the clip's own fall.
                let height = c.isFlying ? c.visual.position.y : 0
                c.visual.position = .zero
                c.visual.scale = SIMD3<Float>(repeating: c.stats.scale)
                c.visual.orientation = Combatant.upright
                let spot = p + SIMD3<Float>(0, height, 0)
                if c.isBoss && !spent {
                    let end = c.boss?.end ?? 0.8
                    lastBlast(c, at: p, after: end)
                    effects.corpse(c.entity, puppet, at: spot, falling: height, for: end, blast: true)
                } else {
                    effects.corpse(c.entity, puppet, at: spot, falling: height, for: puppet.length(of: .die) + (spent ? 60 : 0))
                }
            } else {
                effects.explosion(at: c.aimPoint, size: 0.017 * c.stats.scale, color: c.team.color)
            }
            if c.isBoss && endTimer == nil {
                headline("BOSS DOWN", tone: .gold, detail: c.team == .enemy ? "ITS POWER IS YOURS" : nil, life: 2.4)
                slowMo = (0.8, 0.25)
                if c.team == .enemy { takePower(from: c.aimPoint, after: (c.boss?.end ?? 0.8) + 0.1) }
            }
        case .building:
            effects.explosion(at: c.aimPoint, size: 0.014, color: c.team.color)
            effects.debris(at: c.aimPoint, color: c.team.color, count: 6)
            play(.explode, at: c.position)
            c.entity.removeFromParent()
            combatants.removeAll { $0 === c }
        case .tower, .core:
            topple(c)
            structureDestroyed(c)
        }
    }

    /// A building goes up: blasts climb it, and once the fire hides it, a wreck is what's left.
    private func topple(_ c: Combatant) {
        let core = c.role == .core
        let at = c.position
        effects.explosion(at: at + SIMD3<Float>(0.01, 0.03, 0.01), size: Effects.tower * 0.6, color: c.team.color)
        effects.later(0.07) { [weak self] in
            self?.effects.explosion(at: at + SIMD3<Float>(0, core ? 0.075 : 0.065, 0), size: Effects.tower * (core ? 1.2 : 1), color: c.team.color)
        }
        effects.debris(at: at + SIMD3<Float>(0, 0.05, 0), color: c.team.color, count: 14, size: 0.007)
        effects.scorch(at: at, radius: core ? 0.07 : 0.05)
        rattle(core ? 1 : 0.8)
        play(.bigExplode, at: at)
        effects.later(0.16) { [weak self] in
            c.entity.isEnabled = false
            let wreck = Models.wreck(of: c.role)
            wreck.position = at
            self?.board?.addChild(wreck)
        }
        guard core else { return }
        play(.powerOut, at: at)
        // The core has one more in it.
        effects.later(Self.coreEnd) { [weak self] in
            guard let self else { return }
            effects.explosion(at: at + SIMD3<Float>(0, 0.07, 0), size: Effects.core, color: c.team.color)
            effects.shockwave(at: at, radius: 0.4, color: c.team.color, life: 0.7)
            effects.debris(at: at + SIMD3<Float>(0, 0.05, 0), color: c.team.color, count: 16, size: 0.008)
            rattle(1)
            play(.orbitalBoom, at: at)
        }
        // Everything of theirs ran on its power, and the dark spreads out from it. The towers go up after it, one by one. Only for show:
        // the stars are in.
        let rest = combatants.filter { $0.team == c.team && $0.isAlive }
        for other in rest {
            effects.later(0.06 + 0.3 * min(simd_distance(other.flat, c.flat), 0.7)) { [weak self] in self?.goDark(other) }
        }
        effects.later(0.12) { [weak self] in
            guard let self, let half = board?.findEntity(named: Slab.half(c.team)) else { return }
            slabOut += Slab.putOut(half)
        }
        for (i, tower) in rest.filter(\.isBaseBuilding).enumerated() {
            setState(tower, .dead)
            tower.target = nil
            effects.later(0.5 + 0.2 * Float(i)) { [weak self] in self?.topple(tower) }
        }
    }

    /// Its lights go out. A robot drops where it stands; a tower's gunner does, up there.
    private func goDark(_ c: Combatant) {
        Art.tint(c.entity, to: Palette.deck)
        if c.isBaseBuilding { c.puppet?.once(.die) } else { kill(c, by: nil, spent: true) }
    }

    /// When a core's last blast comes, in the effects' time: just as the slow motion lets go.
    static let coreEnd: Float = 0.3

    /// A boss goes with blasts all over it on its way down, then all at once.
    private func lastBlast(_ c: Combatant, at p: SIMD3<Float>, after end: Float) {
        let middle = c.aimPoint.y
        for (wait, up) in [(Float(0.07), Float(1.5)), (0.17, 0.8), (0.42, 1.1)] {
            effects.later(wait) { [weak self] in
                guard let self else { return }
                let at = p + SIMD3<Float>(Float.random(in: -0.02...0.02), middle * up, 0.02)
                effects.explosion(at: at, size: 0.017, color: c.team.color)
                play(.explode, at: at)
            }
        }
        effects.later(end) { [weak self] in
            guard let self else { return }
            effects.explosion(at: p + SIMD3<Float>(0, middle, 0), size: Effects.boss, color: c.team.color)
            effects.shockwave(at: p, radius: 0.24, color: c.team.color, life: 0.5)
            effects.debris(at: p + SIMD3<Float>(0, middle, 0), color: c.team.color, count: 14, size: 0.007)
            effects.scorch(at: p, radius: 0.06)
            rattle(1)
            play(.bigExplode, at: p)
        }
    }

    /// What a boss ran on jumps to your core with its last blast: all the energy and all the flicks you can hold.
    private func takePower(from p: SIMD3<Float>, after wait: Float) {
        effects.later(wait) { [weak self] in
            guard let self, endTimer == nil else { return }
            energy = Tuning.maxEnergy
            flickCharges = maxFlickCharges
            guard let core = combatants.first(where: { $0.team == .player && $0.role == .core && $0.isAlive }) else { return }
            effects.bolt(from: p, to: core.aimPoint, color: Palette.cyan)
            effects.shockwave(at: core.position, radius: 0.09, color: Palette.cyan, life: 0.6)
            effects.sparks(at: core.aimPoint, color: Palette.cyan, count: 14, speed: 0.2)
            play(.upgrade, at: core.position)
        }
    }

    /// Towers and cores smoke once they're half gone and burn when they're nearly done. A wreck smoulders for a while.
    func smoulder(dt: Float) {
        nextPuff -= dt
        guard nextPuff <= 0 else { return }
        nextPuff = 0.55
        for c in combatants where c.role != .unit && c.role != .building {
            let off = SIMD3<Float>(Float.random(in: -0.012...0.012), 0, Float.random(in: -0.012...0.012))
            if c.isAlive {
                let left = c.hp / c.maxHP
                guard left < 0.5 else { continue }
                let top = c.aimPoint + off
                effects.smoke(at: top)
                if left < 0.25 { effects.fire(at: top - SIMD3<Float>(0, 0.01, 0)) }
            } else if c.stateTime < 15 {
                c.stateTime += 0.55
                effects.smoke(at: c.position + off + SIMD3<Float>(0, 0.015, 0))
            }
        }
    }

    // MARK: - Spells

    func cast(_ card: CardKind, team: Team, at p: SIMD3<Float>, cardLevel: Int) {
        let spell = card.spell
        switch card {
        case .orbital:
            effects.orbitalWarning(at: p, radius: spell.radius, delay: 0.75, color: team.color)
            pendingSpells.append((card, team, p, 0.75, cardLevel, false))
            play(.orbitalCharge, at: p)
        case .emp, .hack:
            pendingSpells.append((card, team, p, 0, cardLevel, false))
        case .buzzsaw:
            launchSaw(team: team, at: p, cardLevel: cardLevel)
        case .magnet:
            placeMagnet(team: team, at: p, cardLevel: cardLevel)
        default:
            break
        }
    }

    func updateSpells(dt: Float) {
        var i = pendingSpells.count - 1
        while i >= 0 {
            pendingSpells[i].delay -= dt
            if pendingSpells[i].delay <= 0 {
                let s = pendingSpells.remove(at: i)
                resolve(s.card, team: s.team, at: s.at, cardLevel: s.level, echo: s.echo)
            }
            i -= 1
        }
    }

    private func resolve(_ card: CardKind, team: Team, at p: SIMD3<Float>, cardLevel: Int, echo: Bool) {
        var spell = card.spell
        var boost = Tuning.levelBoost(cardLevel) * (team == .enemy ? level.toughness : playerSpellBoost)
        let modded = cardLevel >= CardKind.modLevel
        switch card {
        case .orbital:
            if echo {
                boost *= Tuning.aftershockShare
            } else if modded {
                // Aftershock: a second beam on the same spot.
                effects.orbitalWarning(at: p, radius: spell.radius, delay: Tuning.aftershockDelay, color: team.color)
                pendingSpells.append((card, team, p, Tuning.aftershockDelay, cardLevel, true))
            }
            effects.orbitalHit(at: p, radius: spell.radius, color: team.color)
            rattle(0.7)
            play(.orbitalBoom, at: p)
            for other in combatants where other.team != team && other.isTargetable {
                let d = simd_distance(SIMD2(p.x, p.z), other.flat) - other.stats.radius
                guard d <= spell.radius else { continue }
                // Knocked back from the blast.
                if other.role == .unit && !other.stats.heavy {
                    var away = (other.position - p).flat
                    if simd_length(away) < 1e-4 { away = SIMD3<Float>(0, 0, 1) }
                    shove(other, by: simd_normalize(away) * 0.012)
                }
                damage(other, spell.damage * boost * (other.isStructure ? CardKind.spellStructureShare : 1),
                       from: nil, team: team)
            }
            slowMo = (0.25, 0.4)
        case .hack:
            hack(at: p, radius: spell.radius, for: team, cardLevel: cardLevel)
        case .emp:
            if modded {
                // Overload.
                spell.radius = Self.reach(of: .emp, level: cardLevel)
                spell.stun += Tuning.overloadStun
            }
            effects.empBurst(at: p, radius: spell.radius, color: team.color)
            play(.zap, at: p)
            for other in combatants where other.team != team && other.isTargetable {
                let d = simd_distance(SIMD2(p.x, p.z), other.flat) - other.stats.radius
                guard d <= spell.radius else { continue }
                other.stun = max(other.stun, spell.stun)
                setState(other, .stunned)
                other.target = nil
                damage(other, spell.damage * boost * (other.isStructure ? CardKind.spellStructureShare : 1), from: nil, team: team)
            }
        default:
            break
        }
    }
}
