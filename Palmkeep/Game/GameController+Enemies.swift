import Foundation
import RealityKit
import simd

/// Spawning, walking, flying, landing, damage and the kill-chain economy.
extension GameController {
    // MARK: - Spawning

    @discardableResult
    func spawnEnemy(_ kind: EnemyKind, at local: SIMD3<Float>, stationary: Bool = false) -> Enemy? {
        guard let board else { return nil }
        let (entity, visual, rig, puppet) = Models.creature(kind)
        entity.position = local
        board.addChild(entity)
        if !tracking.handTrackingAvailable {
            entity.components.set(InputTargetComponent())
        }

        let enemy = Enemy(kind: kind, entity: entity, visual: visual, stationary: stationary)
        enemy.rig = rig
        enemy.puppet = puppet
        if !stationary {
            // Bosses only start growing in endless mode; the rank and file grow every wave.
            let grownWaves = kind.isBoss ? max(wave - Arena.totalWaves, 0) : max(wave - 1, 0)
            enemy.maxHP *= runDifficulty.enemyHP * (1 + Tuning.hpGrowthPerWave * Float(grownWaves))
            if phase == .wave, let twist = Waves.twist(for: wave) {
                enemy.maxHP *= twist.hpScale
                if !kind.isBoss { enemy.speedScale = twist.speedScale }
            }
            enemy.hp = enemy.maxHP
        }
        if stationary {
            enemy.state = .idle
            entity.orientation = facing(SIMD3<Float>(0, 0, 1))
        } else if kind == .digger {
            enemy.state = .burrowing
            enemy.target = ringTarget(from: local, kind: kind)
            entity.orientation = facing(enemy.target - local)
            visual.isEnabled = false
            // Underground: nothing bounces off the empty air above the mound (taps still find it).
            entity.components[CollisionComponent.self]?.mode = .trigger
            let mound = Models.dirtMound()
            entity.addChild(mound)
            enemy.mound = mound
            if !diggerWarned && phase == .wave {
                diggerWarned = true
                say("A Digger is tunnelling under the board! Slam its mound to dig it out, or Ward it.", for: 5)
            }
        } else if kind == .kite {
            enemy.state = .flying
            enemy.target = hoverTarget(from: local)
            entity.orientation = facing(enemy.target - local)
        } else {
            enemy.state = .walking
            enemy.target = ringTarget(from: local, kind: kind)
            entity.orientation = facing(enemy.target - local)
            // Skinned raiders beam in on the teleporter pad and hop off it before they march.
            if let puppet {
                puppet.once(.rise, speed: 1)
                enemy.emerging = max(puppet.length(of: .rise), 0.5)
            }
            effects.puff(at: local + SIMD3<Float>(0, 0.01, 0), color: Models.wardBlue, count: 8, size: 0.003)
        }
        visual.scale = .zero
        if kind == .brute || kind.isBoss {
            let bar = Models.healthBar(width: kind.isBoss ? 0.07 : 0.03)
            bar.holder.position = SIMD3<Float>(0, kind.isBoss ? 0.14 : 0.098, 0)
            entity.addChild(bar.holder)
            enemy.healthFill = bar.fill
        }
        enemies[entity.id] = enemy
        if kind.isBoss { updateBossHealth() }
        return enemy
    }

    func tickSpawns(dt: Float) {
        waveClock += dt
        while let next = spawnQueue.first, next.time <= waveClock {
            spawnQueue.removeFirst()
            if next.kind == .kite {
                spawnKite()
            } else {
                let jitter = SIMD3<Float>(Float.random(in: -0.008...0.008), 0, Float.random(in: -0.008...0.008))
                let at = Arena.burrows[next.burrow] + jitter
                spawnEnemy(next.kind, at: at)
                effects.puff(at: at + SIMD3<Float>(0, 0.004, 0), color: Models.dirt, count: 5, size: 0.003)
                play(.dig, at: at)
                if next.kind.isBoss {
                    banner("THE WARLORD MARCHES", color: Models.roof)
                    play(.roar, at: at)
                    play(.horn, at: Arena.keepCenter)
                    effects.puff(at: at + SIMD3<Float>(0, 0.01, 0), color: Models.dirt, count: 16, size: 0.005)
                }
            }
        }
    }

    /// Kites come from your real walls when ARKit has found some; otherwise from behind the board.
    private func spawnKite() {
        guard let board else { return }
        let candidates = tracking.wallPoints.values
            .map { board.convert(position: $0, from: nil) }
            .filter { $0.z < 0.3 } // skip walls behind the player
        var local: SIMD3<Float>
        if let wall = candidates.randomElement() {
            local = wall
        } else {
            let angle = Float.random(in: -1.2...1.2)
            local = Arena.keepCenter + SIMD3<Float>(sin(angle) * 1.1, 0.3, -cos(angle) * 1.1)
        }
        let flat = (local - Arena.keepCenter).flat
        let distance = simd_length(flat)
        if distance > 1.4 {
            let clamped = Arena.keepCenter + flat / distance * 1.4
            local = SIMD3<Float>(clamped.x, local.y, clamped.z)
        }
        local.y = min(max(local.y, 0.2), 0.6)
        spawnEnemy(.kite, at: local)
        effects.puff(at: local, color: Models.kiteCloth, count: 9, size: 0.004)
        play(.kite, at: local)
    }

    func ringTarget(from p: SIMD3<Float>, kind: EnemyKind) -> SIMD3<Float> {
        var direction = (p - Arena.keepCenter).flat
        if simd_length(direction) < 1e-3 { direction = SIMD3<Float>(0, 0, -1) }
        direction = rotateY(simd_normalize(direction), by: Float.random(in: -0.35...0.35))
        let radius = Arena.keepRadius + (kind == .brute ? 0.012 : 0)
        return Arena.keepCenter + direction * radius
    }

    private func hoverTarget(from p: SIMD3<Float>) -> SIMD3<Float> {
        var direction = (p - Arena.keepCenter).flat
        if simd_length(direction) < 1e-3 { direction = SIMD3<Float>(0, 0, -1) }
        direction = rotateY(simd_normalize(direction), by: Float.random(in: -0.6...0.6))
        // Wide enough to clear the keep's roof and flag.
        return Arena.keepCenter + direction * 0.06 + SIMD3<Float>(0, 0.17, 0)
    }

    // MARK: - Per-frame behaviour

    func updateEnemies(dt: Float) {
        for enemy in Array(enemies.values) where enemy.isAlive {
            enemy.tickVisual(dt: dt)
            if enemy.spellbound { continue }
            switch enemy.state {
            case .idle:
                enemy.walkPhase += dt * 3
                enemy.visual.position.y = abs(sin(enemy.walkPhase)) * 0.003
            case .walking:
                walk(enemy, dt: dt)
            case .attackingKeep:
                attackKeep(enemy, dt: dt)
            case .attackingWall(let id):
                attackWall(enemy, wallID: id, dt: dt)
            case .flying:
                fly(enemy, dt: dt)
            case .hovering:
                hover(enemy, dt: dt)
            case .airborne:
                airborne(enemy, dt: dt)
            case .burrowing:
                dig(enemy, dt: dt)
            case .grabbed, .dead:
                break
            }
            if enemy.isAlive && enemy.state != .grabbed {
                checkBounds(enemy)
            }
        }
    }

    private func walk(_ enemy: Enemy, dt: Float) {
        if enemy.emerging > 0 {
            enemy.emerging -= dt
            return
        }
        let position = enemy.entity.position
        let toTarget = (enemy.target - position).flat
        let distance = simd_length(toTarget)
        if distance < 0.003 {
            enemy.state = .attackingKeep
            enemy.attackTimer = 0
            enemy.entity.orientation = facing(Arena.keepCenter - position)
            enemy.visual.orientation = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
            return
        }
        let direction = toTarget / distance
        // Pushing through brambles: slow going, and the thorns bite (bosses shrug off the slow).
        var speed = enemy.kind.walkSpeed * enemy.speedScale
        if let patch = bramble(at: position) {
            if !enemy.kind.isBoss { speed *= Tuning.brambleSlow[patch.rank - 1] }
            patch.rustle = 0.3
            if phase == .wave {
                enemy.thorns += Tuning.brambleDPS[patch.rank - 1] * dt
                if enemy.thorns >= 2 {
                    let bite = enemy.thorns
                    enemy.thorns = 0
                    damage(enemy, bite, reason: "THORNED")
                    if !enemy.isAlive { return }
                }
            }
        }
        var next = position + direction * min(distance, speed * dt)
        // Only a wall ahead blocks: a raider already past it (a Digger that tunnelled under,
        // or one thrown over) walks on instead of turning back to chew it.
        if let wall = blockingWall(near: next, radius: 0.016 * enemy.kind.scale),
           distanceToSegment(next.xz, wall.a, wall.b) < distanceToSegment(position.xz, wall.a, wall.b) {
            enemy.state = .attackingWall(wall.id)
            enemy.attackTimer = 0
            return
        }
        if enemy.kind.isBoss && phase == .wave {
            enemy.rallyTimer += dt
            if enemy.rallyTimer >= Tuning.bossRallyEvery {
                enemy.rallyTimer = 0
                rally(enemy)
                return
            }
        }
        if enemy.roar > 0 { return } // stands still while it roars
        enemy.walkPhase += dt * (enemy.kind.isBoss ? 9 : 16)
        next.y = abs(sin(enemy.walkPhase)) * 0.004 * enemy.kind.scale
        enemy.entity.position = next
        enemy.entity.orientation = facing(direction)
        enemy.visual.orientation = simd_quatf(angle: sin(enemy.walkPhase) * 0.18, axis: SIMD3<Float>(0, 0, 1))
    }

    /// Underground: straight for the keep, under palisades, throwing up clods of earth.
    private func dig(_ enemy: Enemy, dt: Float) {
        let position = enemy.entity.position
        let toTarget = (enemy.target - position).flat
        let distance = simd_length(toTarget)
        // Bursts out a little short of the keep, then walks the last step and attacks.
        if distance < 0.03 {
            surface(enemy, launched: false)
            return
        }
        let direction = toTarget / distance
        enemy.entity.position = SIMD3<Float>(position.x, 0, position.z) + direction * enemy.kind.digSpeed * enemy.speedScale * dt
        enemy.entity.orientation = facing(direction)
        enemy.walkPhase += dt * 9
        enemy.mound?.scale = SIMD3<Float>(1 + sin(enemy.walkPhase) * 0.12, 1 + abs(cos(enemy.walkPhase * 1.3)) * 0.35, 1)
        enemy.trailTimer -= dt
        if enemy.trailTimer <= 0 {
            enemy.trailTimer = 0.28
            effects.furrow(at: position, along: direction)
            effects.puff(at: position + SIMD3<Float>(0, 0.004, 0),
                         color: Models.freshEarth, count: 2, size: 0.0022)
        }
    }

    /// Brings a digger up out of its tunnel. `launched`: dug out by a slam or a flick, which
    /// then throws it; otherwise it climbs out by the keep on its own.
    func surface(_ enemy: Enemy, launched: Bool) {
        guard enemy.state == .burrowing else { return }
        enemy.mound?.removeFromParent()
        enemy.mound = nil
        enemy.entity.components[CollisionComponent.self]?.mode = .default
        enemy.visual.isEnabled = true
        enemy.spawnPop = 0.3
        enemy.state = .walking
        // Claws its way out of the ground (sped up: the stock clip is a slow, spooky rise).
        if !launched { enemy.puppet?.once(.rise, speed: 2.6) }
        let p = enemy.entity.position
        effects.puff(at: p + SIMD3<Float>(0, 0.006, 0), color: Models.freshEarth,
                     count: 10, size: 0.0035)
        play(.dig, at: p)
        if launched {
            effects.floatText("UNEARTHED", at: p + SIMD3<Float>(0, 0.05, 0), color: Models.gold, size: 0.011)
            earn(.unearthed)
        }
    }

    /// The Warlord roars and gnawlings scramble out of the ground beside it.
    private func rally(_ boss: Enemy) {
        boss.roar = 1.2
        boss.puppet?.once(.taunt, speed: 1.1)
        play(.roar, at: boss.entity.position)
        let forward = boss.entity.orientation.act(SIMD3<Float>(0, 0, 1))
        let side = SIMD3<Float>(-forward.z, 0, forward.x)
        for i in 0..<Tuning.bossRallySize {
            let s: Float = i % 2 == 0 ? 1 : -1
            var at = boss.entity.position + side * s * 0.045 + forward * 0.01 * Float(i / 2)
            at.y = 0
            guard Arena.inBounds(at, margin: 0.02) else { continue }
            spawnEnemy(.gnawling, at: at)
            effects.puff(at: at + SIMD3<Float>(0, 0.004, 0), color: Models.dirt, count: 6, size: 0.003)
        }
        effects.shockwave(at: boss.entity.position, radius: 0.06)
        say("The Warlord rallies its gnawlings!", for: 2)
    }

    func updateBossHealth() {
        // With several Warlords (late endless waves), follow the most wounded one so the bar
        // doesn't jump between them.
        if let boss = enemies.values.filter({ $0.kind.isBoss && $0.isAlive })
            .min(by: { $0.hp / $0.maxHP < $1.hp / $1.maxHP }) {
            bossHealth = Double(max(0, boss.hp / boss.maxHP))
        } else {
            bossHealth = nil
        }
    }

    private func attackKeep(_ enemy: Enemy, dt: Float) {
        guard phase == .wave else { return }
        enemy.attackTimer += dt
        if enemy.attackTimer >= enemy.kind.attackInterval {
            enemy.attackTimer = 0
            enemy.lunge = 0.2
            damageKeep(enemy.kind.damage, from: enemy.entity.position)
        }
    }

    private func attackWall(_ enemy: Enemy, wallID: UUID, dt: Float) {
        guard let wall = walls.first(where: { $0.id == wallID }) else {
            enemy.state = .walking
            return
        }
        enemy.attackTimer += dt
        guard enemy.attackTimer >= enemy.kind.attackInterval else { return }
        enemy.attackTimer = 0
        enemy.lunge = 0.2
        wall.hp -= enemy.kind.damage
        wall.shake = 0.15
        effects.puff(at: enemy.entity.position + SIMD3<Float>(0, 0.02, 0), color: Models.wood, count: 3, size: 0.002)
        if wall.hp <= 0 { destroyWall(wall) }
    }

    private func fly(_ enemy: Enemy, dt: Float) {
        let position = enemy.entity.position
        let toTarget = enemy.target - position
        let distance = simd_length(toTarget)
        if distance < 0.01 {
            enemy.state = .hovering
            enemy.attackTimer = 0
            return
        }
        let direction = toTarget / distance
        enemy.entity.position = position + direction * min(distance, enemy.kind.flySpeed * dt)
        enemy.entity.orientation = facing(direction)
        enemy.walkPhase += dt * 5
        enemy.visual.position.y = sin(enemy.walkPhase) * 0.006
    }

    private func hover(_ enemy: Enemy, dt: Float) {
        enemy.walkPhase += dt * 4
        enemy.visual.position.y = sin(enemy.walkPhase) * 0.005
        guard phase == .wave else { return }
        enemy.attackTimer += dt
        if enemy.attackTimer >= enemy.kind.attackInterval {
            enemy.attackTimer = 0
            let roofTop = Arena.keepCenter + SIMD3<Float>(0, 0.13, 0)
            effects.rock(from: enemy.entity.position, to: roofTop)
            damageKeep(enemy.kind.damage, from: roofTop)
        }
    }

    private func airborne(_ enemy: Enemy, dt: Float) {
        enemy.airTime += dt
        enemy.sinceMove += dt
        let world = enemy.entity.position(relativeTo: nil)

        // Physics may step zero or two times in a render frame, so velocity is measured
        // between frames where the body actually moved, over the real time that passed.
        if simd_distance(world, enemy.lastWorld) < 1e-5 {
            // Not moving: either physics skipped a step, or the raider has stopped.
            if enemy.sinceMove > 0.06 {
                if !registerImpact(enemy, newVelocity: .zero) { return }
                enemy.lastVelocity = .zero
                enemy.restTime += dt
            }
        } else {
            let velocity = (world - enemy.lastWorld) / max(enemy.sinceMove, 1e-4)
            enemy.sinceMove = 0
            if !registerImpact(enemy, newVelocity: velocity) { return }
            enemy.lastWorld = world
            enemy.lastVelocity = velocity
            if simd_length(velocity) < 0.05 {
                enemy.restTime += dt
            } else {
                enemy.restTime = 0
            }
        }
        if (enemy.restTime > 0.18 && enemy.airTime > 0.3) || enemy.airTime > 6 {
            land(enemy)
        }
    }

    /// A sudden change in velocity is an impact; harder hits hurt more.
    /// Returns false if the impact killed the raider.
    private func registerImpact(_ enemy: Enemy, newVelocity: SIMD3<Float>) -> Bool {
        guard enemy.airTime > 0.06 else { return true }
        let impact = simd_length(newVelocity - enemy.lastVelocity)
        guard impact > 1.1 else { return true }
        play(.smash, at: enemy.entity.position)
        damage(enemy, (impact - 0.8) * 40, reason: "SMASH")
        return enemy.isAlive
    }

    private func land(_ enemy: Enemy) {
        if enemy.stationary && phase == .tutorial && tutorialStep == 0 {
            kill(enemy, reason: "THUD")
            return
        }
        setKinematic(enemy.entity)
        play(.thud, at: enemy.entity.position)
        var p = enemy.entity.position
        p.y = 0
        let fromKeep = (p - Arena.keepCenter).flat
        if simd_length(fromKeep) < Arena.keepRadius {
            let outward = simd_length(fromKeep) > 1e-4 ? simd_normalize(fromKeep) : SIMD3<Float>(0, 0, -1)
            p = Arena.keepCenter + outward * (Arena.keepRadius + 0.005)
        }
        enemy.entity.position = p
        enemy.entity.orientation = facing(Arena.keepCenter - p)
        enemy.visual.orientation = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
        enemy.visual.position = .zero
        // Thrown into the thorns.
        if let patch = bramble(at: p), combatEnabled {
            patch.rustle = 0.4
            effects.puff(at: p + SIMD3<Float>(0, 0.01, 0), color: Models.brambleLeaf, count: 6, size: 0.0025)
            damage(enemy, Tuning.brambleLanding * Float(patch.rank + 1) / 2, reason: "THORNS")
            guard enemy.isAlive else { return }
        }
        if enemy.stationary {
            enemy.state = .idle
        } else {
            enemy.target = ringTarget(from: p, kind: enemy.kind)
            enemy.state = .walking
        }
    }

    private func checkBounds(_ enemy: Enemy) {
        let p = enemy.entity.position
        let outside = !Arena.inBounds(p, margin: 0.015)
        if (outside && p.y < 0.005) || p.y < -0.25 || simd_length(p) > 3 {
            kill(enemy, reason: "OVERBOARD", bonus: 5)
            earn(.overboard)
        }
    }

    // MARK: - Bowling (thrown raider hits another)

    func collision(_ a: Entity, _ b: Entity) {
        guard !paused, combatEnabled,
              let first = enemies[a.id], let second = enemies[b.id] else { return }
        bowl(first, into: second)
        bowl(second, into: first)
    }

    private func bowl(_ thrown: Enemy, into hit: Enemy) {
        guard thrown.state == .airborne, hit.isAlive,
              hit.state != .airborne, hit.state != .grabbed, hit.state != .burrowing,
              !thrown.bowled.contains(hit.entity.id) else { return }
        let speed = simd_length(thrown.lastVelocity)
        guard speed > 0.35 else { return }
        thrown.bowled.insert(hit.entity.id)
        if thrown.thrownByHand && thrown.bowled.count >= 3 { earn(.strike) }

        damage(hit, 20 + speed * 12, reason: "BOWLED")
        if hit.isAlive && !hit.kind.isBoss {
            var push = thrown.lastVelocity.flat
            if simd_length(push) > 1e-4 { push = simd_normalize(push) }
            launch(hit, worldVelocity: push * speed * 0.5 + SIMD3<Float>(0, 0.8, 0))
        }
        damage(thrown, 6, reason: "BOWLED")
    }

    // MARK: - Damage and rewards

    func damage(_ enemy: Enemy, _ amount: Float, reason: String) {
        guard enemy.isAlive, amount > 0 else { return }
        enemy.hp -= amount
        enemy.hitFlash = 0.15
        if enemy.hp > 0, enemy.state == .walking || enemy.state.isAttacking {
            enemy.puppet?.once(.hit, speed: 1.6)
        }
        if let fill = enemy.healthFill {
            fill.scale = SIMD3<Float>(max(0.001, enemy.hp / enemy.maxHP), 1, 1)
        }
        if enemy.kind.isBoss { updateBossHealth() }
        if enemy.hp <= 0 { kill(enemy, reason: reason) }
    }

    func kill(_ enemy: Enemy, reason: String, bonus: Int = 0) {
        guard enemy.isAlive else { return }
        let local = enemy.entity.position
        effects.puff(at: local + SIMD3<Float>(0, 0.015, 0), color: enemy.kind.skin)
        // Skinned raiders collapse in a heap of bones where they fell, then sink away.
        if let puppet = enemy.puppet, enemy.state != .burrowing, local.y < 0.03, Arena.inBounds(local) {
            let body = enemy.visual
            let at = body.position(relativeTo: effects.root)
            let turn = body.orientation(relativeTo: effects.root)
            let size = body.scale
            puppet.once(.die, speed: 1.5)
            effects.corpse(body, at: at, orientation: turn, scale: size)
        }
        removeEnemy(enemy)
        if enemy.kind.isBoss {
            updateBossHealth()
            banner("WARLORD DEFEATED!")
            effects.shockwave(at: local, radius: 0.12)
            effects.puff(at: local + SIMD3<Float>(0, 0.03, 0), color: Models.gold, count: 24, size: 0.004)
            play(.victory, at: local)
            earn(.warlord)
        }

        let inTraining = phase == .tutorial
        totalKills += inTraining ? 0 : 1
        if clock - lastKillTime < Tuning.chainWindow {
            chain += 1
        } else {
            chain = 1
        }
        lastKillTime = clock
        if !inTraining { bestChain = max(bestChain, chain) }
        if chain >= 8 { earn(.chain8) }

        play(.pop, at: local)
        if chain >= 2 { play(.chain, at: local) }
        // Chains pay +2 per step, capped so long tower chains can't flood the economy.
        let chainBonus = chain >= 2 ? min(chain, 5) * 2 : 0
        let reward = inTraining ? 0 : enemy.kind.reward + bonus + chainBonus
        embers += reward
        if reward > 0 { play(.coin, at: local) }

        // A Ward or a slam can rout a crowd in one frame: one growing chain label, with the
        // embers added up (the first kill's included), instead of a stack of labels.
        var shown = reward
        if chain >= 2, let previous = chainLabel, clock - previous.time < 0.3,
           simd_distance(previous.entity.position.flat, local.flat) < 0.3 {
            effects.remove(previous.entity)
            shown += previous.reward
        }
        let label = chain >= 2 ? "\(chainName(chain)) x\(chain)" : reason
        let text = shown > 0 ? "\(label)  +\(shown)" : label
        let textPosition = SIMD3<Float>(min(max(local.x, -Arena.halfWidth), Arena.halfWidth),
                                        max(local.y, 0) + 0.05,
                                        min(max(local.z, -Arena.halfDepth), Arena.halfDepth))
        // Big, gold and punchy for chains and trick kills; plain white for the everyday ones.
        let special = chain >= 2 || bonus > 0
        let labelEntity = effects.floatText(text, at: textPosition,
                                            color: special ? Models.gold : .white,
                                            size: chain >= 2 ? 0.018 : (bonus > 0 ? 0.015 : 0.012))
        chainLabel = (labelEntity, clock, shown)

        if inTraining && tutorialStep == 0 && enemy.stationary {
            advanceTutorial()
        }
    }

    func removeEnemy(_ enemy: Enemy) {
        for i in hands.indices where hands[i].grabbed == enemy.entity.id {
            hands[i].grabbed = nil
        }
        enemy.state = .dead
        enemy.entity.removeFromParent()
        enemies[enemy.entity.id] = nil
    }

    private func chainName(_ n: Int) -> String {
        switch n {
        case 2: return "DOUBLE"
        case 3: return "TRIPLE"
        case 4...6: return "MAYHEM"
        default: return "ROUT"
        }
    }
}
