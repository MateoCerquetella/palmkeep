import Foundation
import RealityKit
import QuartzCore
import simd

/// Pinch-and-fling, Stone Fist and Ward, all read from raw hand joints.
extension GameController {
    func updateHands(dt: Float) {
        let poses: [HandPose?] = [tracking.leftHand, tracking.rightHand]
        let now = CACurrentMediaTime()

        for i in 0..<2 {
            guard let pose = poses[i] else {
                if hands[i].grabbed != nil { release(hand: i) }
                hands[i] = HandRuntime()
                continue
            }
            hands[i].pinch.add(pose.pinchPoint, at: now)
            hands[i].fist.add(pose.fistCenter, at: now)
            hands[i].middle.add(pose.middleTip, at: now)

            // Fist, with hysteresis so it doesn't flicker.
            if hands[i].isFist {
                if pose.curl > 0.058 || pose.indexCurl > 0.055 { hands[i].isFist = false }
            } else if pose.curl < 0.046 && pose.indexCurl < 0.042 {
                hands[i].isFist = true
            }

            // Pinch, also with hysteresis.
            let wasPinching = hands[i].isPinching
            if wasPinching {
                if pose.pinchDistance > feel.pinchOpen { hands[i].isPinching = false }
            } else if pose.pinchDistance < feel.pinchClose && !hands[i].isFist {
                hands[i].isPinching = true
            }

            guard combatEnabled else {
                if hands[i].grabbed != nil { release(hand: i) }
                continue
            }

            // Thumb, index and middle together is the board grip, not a grab.
            let gripping = hands[i].isGripping || (pose.pinchDistance < 0.03 && pose.middleThumb < 0.035)
            if !gripping && hands[i].grabbed == nil && !hands[i].isPinching {
                updateFlick(hand: i, pose: pose, dt: dt)
            }
            if hands[i].isPinching && !wasPinching && !gripping {
                tryGrab(hand: i, at: pose.pinchPoint)
                if hands[i].grabbed == nil { conjureJavelin(hand: i, at: pose.pinchPoint) }
            }
            if !hands[i].isPinching && wasPinching {
                release(hand: i)
                throwJavelin(hand: i)
            }

            if let id = hands[i].grabbed {
                if let enemy = enemies[id], enemy.state == .grabbed {
                    let target = pose.pinchPoint + enemy.grabOffset
                    let current = enemy.entity.position(relativeTo: nil)
                    let next = current + (target - current) * enemy.kind.grabFollow
                    enemy.entity.setPosition(next, relativeTo: nil)
                    if simd_distance(next, target) > 0.12 {
                        // Yanked too hard: a brute slips out of your fingers.
                        hands[i].grabbed = nil
                        say("Too heavy to yank!")
                        launch(enemy, worldVelocity: .zero)
                        continue
                    }
                    enemy.visual.orientation = simd_quatf(angle: sin(Float(clock) * 28) * 0.35,
                                                          axis: SIMD3<Float>(0, 0, 1))
                } else {
                    hands[i].grabbed = nil
                }
            }

            // A hand holding a raider can't also slam (curling it around a raider looks like a fist).
            if hands[i].isFist && hands[i].grabbed == nil { checkSlam(hand: i, pose: pose) }
        }

        updateWard(dt: dt, left: poses[0], right: poses[1])
        updateMarkers(poses: poses)
    }

    /// Affordances: a gold ring under the raider your pinch would grab,
    /// and the Stone Fist's blast radius under a ready fist.
    private func updateMarkers(poses: [HandPose?]) {
        guard let board, let reach = reachMarker, let slamZone = slamMarker else { return }
        var reachTarget: Enemy?
        var slamSpot: SIMD3<Float>?
        if combatEnabled {
            var bestDistance: Float = 0.07 * boardScale
            for i in 0..<2 {
                guard let pose = poses[i], hands[i].grabbed == nil else { continue }
                if hands[i].isFist {
                    let local = board.convert(position: pose.fistCenter, from: nil)
                    if slamCooldown <= 0, Arena.inBounds(local), local.y < 0.3 {
                        slamSpot = SIMD3<Float>(local.x, 0.001, local.z)
                    }
                    continue
                }
                for enemy in enemies.values where enemy.isAlive && enemy.state != .grabbed && enemy.state != .burrowing {
                    let d = simd_distance(enemy.worldCenter, pose.pinchPoint)
                    if d < bestDistance {
                        bestDistance = d
                        reachTarget = enemy
                    }
                }
            }
        }
        if let enemy = reachTarget {
            let p = enemy.entity.position
            reach.isEnabled = true
            reach.position = SIMD3<Float>(p.x, max(p.y, 0) + 0.0012, p.z)
            let r = 0.016 * enemy.kind.scale
            reach.scale = SIMD3<Float>(r, 1, r)
        } else {
            reach.isEnabled = false
        }
        if let spot = slamSpot {
            slamZone.isEnabled = true
            slamZone.position = spot
            slamZone.scale = SIMD3<Float>(0.11, 1, 0.11)
        } else {
            slamZone.isEnabled = false
        }
    }

    // MARK: - Grab and throw

    private func tryGrab(hand i: Int, at point: SIMD3<Float>) {
        var best: Enemy?
        var bestDistance: Float = .greatestFiniteMagnitude
        var touchedBoss = false
        for enemy in enemies.values where enemy.isAlive && enemy.state != .grabbed && enemy.state != .burrowing {
            let d = simd_distance(enemy.worldCenter, point)
            let reach = (0.03 + 0.012 * enemy.kind.scale) * feel.reach * boardScale
            guard d < reach else { continue }
            if enemy.kind.isBoss {
                touchedBoss = true
                continue
            }
            if d < bestDistance {
                best = enemy
                bestDistance = d
            }
        }
        guard let enemy = best else {
            let text = "Too mighty to lift! Crush it or Ward it."
            if touchedBoss && toast != text { refuse(text) }
            return
        }

        hands[i].grabbed = enemy.entity.id
        setKinematic(enemy.entity)
        enemy.state = .grabbed
        var offset = enemy.entity.position(relativeTo: nil) - point
        let length = simd_length(offset)
        if length > 0.03 { offset *= 0.03 / length }
        enemy.grabOffset = offset
        play(.grab, at: enemy.entity.position)
    }

    func release(hand i: Int) {
        guard let id = hands[i].grabbed else { return }
        hands[i].grabbed = nil
        guard let enemy = enemies[id], enemy.state == .grabbed else { return }

        var velocity = hands[i].pinch.velocity(over: 0.09) * 1.25 * feel.throwPower * enemy.kind.throwStrength
        let speed = simd_length(velocity)
        if speed > 6 { velocity *= 6 / speed }
        enemy.visual.orientation = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
        if speed > 0.6 { play(.whoosh, at: enemy.entity.position) }
        launch(enemy, worldVelocity: velocity)
        enemy.thrownByHand = true
    }

    /// Hands a raider to the physics engine with a world-space velocity.
    func launch(_ enemy: Enemy, worldVelocity velocity: SIMD3<Float>) {
        enemy.state = .airborne
        enemy.airTime = 0
        enemy.restTime = 0
        enemy.sinceMove = 0
        enemy.lastWorld = enemy.entity.position(relativeTo: nil)
        enemy.lastVelocity = velocity
        enemy.bowled.removeAll()
        enemy.thrownByHand = false
        let spin = SIMD3<Float>(Float.random(in: -8...8), Float.random(in: -8...8), Float.random(in: -8...8))
        setDynamic(enemy.entity, velocity: velocity, spin: spin)
    }

    /// Simulator fallback: look at a raider and pinch to pop it into the air.
    func flick(_ enemy: Enemy) {
        guard enemy.isAlive, enemy.state != .airborne else { return }
        surface(enemy, launched: true)
        let sideways = SIMD3<Float>(Float.random(in: -0.4...0.4), 0, Float.random(in: -0.4...0.4))
        damage(enemy, 10, reason: "FLICK")
        guard enemy.isAlive, !enemy.kind.isBoss else { return }
        launch(enemy, worldVelocity: sideways + SIMD3<Float>(0, 1.4, 0))
    }

    func setKinematic(_ entity: Entity) {
        if var body = entity.components[PhysicsBodyComponent.self] {
            body.mode = .kinematic
            body.isContinuousCollisionDetectionEnabled = false  // PhysX rejects CCD on kinematic bodies
            entity.components.set(body)
        }
        entity.components.set(PhysicsMotionComponent())
    }

    func setDynamic(_ entity: Entity, velocity: SIMD3<Float>, spin: SIMD3<Float>) {
        if var body = entity.components[PhysicsBodyComponent.self] {
            body.mode = .dynamic
            body.isContinuousCollisionDetectionEnabled = true  // fast throws must not tunnel through the board
            entity.components.set(body)
        }
        entity.components.set(PhysicsMotionComponent(linearVelocity: velocity, angularVelocity: spin))
    }

    // MARK: - Stone Fist

    private func checkSlam(hand i: Int, pose: HandPose) {
        guard slamCooldown <= 0, let board else { return }
        let local = board.convert(position: pose.fistCenter, from: nil)
        guard Arena.inBounds(local, margin: 0.02), local.y < 0.065, local.y > -0.05 else { return }
        let velocity = hands[i].fist.velocity(over: 0.06)
        guard velocity.y < -feel.slamSpeed else { return }
        slam(at: SIMD3<Float>(local.x, 0, local.z))
    }

    func slam(at point: SIMD3<Float>) {
        guard let board else { return }
        slamCooldown = Tuning.slamCooldown
        let stepAtSlam = tutorialStep
        let wasTutorial = phase == .tutorial
        let radius: Float = 0.11

        effects.shockwave(at: point, radius: radius)
        play(.slam, at: point)
        for enemy in Array(enemies.values) where enemy.isAlive && enemy.state != .grabbed {
            let p = enemy.entity.position
            if p.y > 0.06 { continue }
            let offset = (p - point).flat
            let distance = simd_length(offset)
            guard distance < radius else { continue }
            surface(enemy, launched: true)
            let falloff = 1 - distance / radius
            damage(enemy, Tuning.slamBaseDamage + Tuning.slamCenterDamage * falloff, reason: "CRUSHED")
            guard enemy.isAlive, !enemy.kind.isBoss else { continue }
            let outward = distance > 1e-4 ? offset / distance : SIMD3<Float>(0, 0, -1)
            let localVelocity = outward * (0.5 * falloff + 0.15) + SIMD3<Float>(0, 1.1, 0)
            launch(enemy, worldVelocity: board.convert(direction: localVelocity, to: nil))
        }

        if wasTutorial && stepAtSlam == 1 { advanceTutorial() }
    }

    // MARK: - Ward

    private func updateWard(dt: Float, left: HandPose?, right: HandPose?) {
        guard let board, let ring = wardRing, let fill = wardFill else { return }

        var posed = false
        if combatEnabled, wardCooldown <= 0, let l = left, let r = right, !longbow.nocked,
           hands[0].grabbed == nil, hands[1].grabbed == nil {
            let thumbs = simd_distance(l.thumbTip, r.thumbTip)
            let indices = simd_distance(l.indexTip, r.indexTip)
            let thumbMid = (l.thumbTip + r.thumbTip) * 0.5
            let indexMid = (l.indexTip + r.indexTip) * 0.5
            let span = simd_distance(thumbMid, indexMid)
            if thumbs < 0.035 && indices < 0.035 && span > 0.04 {
                let local = board.convert(position: (thumbMid + indexMid) * 0.5, from: nil)
                if Arena.inBounds(local, margin: 0.03) && local.y < 0.5 {
                    posed = true
                    wardCenter = SIMD3<Float>(local.x, 0.002, local.z)
                    wardRadius = min(max(span * 0.9 / boardScale, 0.05), 0.13)
                }
            }
        }

        if posed {
            wardHold += dt
            wardGrace = 0.2
        } else {
            wardGrace -= dt
            if wardGrace <= 0 { wardHold = 0 }
        }

        let active = wardHold > 0
        ring.isEnabled = active
        fill.isEnabled = active
        guard active else { return }

        let progress = min(wardHold / Tuning.wardHoldTime, 1)
        ring.position = wardCenter
        ring.scale = SIMD3<Float>(wardRadius, 1, wardRadius)
        Models.chargeWardRing(ring, progress: progress)
        fill.position = wardCenter + SIMD3<Float>(0, 0.0005, 0)
        fill.scale = SIMD3<Float>(wardRadius * progress, 1, wardRadius * progress)

        if wardHold >= Tuning.wardHoldTime {
            fireWard(at: wardCenter, radius: wardRadius)
            wardHold = 0
            wardGrace = 0
            ring.isEnabled = false
            fill.isEnabled = false
        }
    }

    func fireWard(at center: SIMD3<Float>, radius: Float) {
        wardCooldown = Tuning.wardCooldown
        let stepAtWard = tutorialStep
        let wasTutorial = phase == .tutorial

        effects.wardBurst(at: SIMD3<Float>(center.x, 0, center.z), radius: radius)
        play(.ward, at: center)
        var banished = 0
        for enemy in Array(enemies.values) where enemy.isAlive && enemy.state != .grabbed {
            let p = enemy.entity.position
            if p.y < 0.25 && simd_length((p - center).flat) <= radius {
                if enemy.kind.isBoss {
                    damage(enemy, enemy.maxHP * Tuning.bossWardShare, reason: "BANISHED")
                    if enemy.isAlive { say("The Overlord resists the Ward!", for: 2) }
                } else {
                    kill(enemy, reason: "BANISHED", bonus: 4)
                    banished += 1
                }
            }
        }
        if banished >= 5 { earn(.massBanish) }

        if wasTutorial && stepAtWard == 2 { advanceTutorial() }
    }
}
