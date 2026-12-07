import Foundation
import RealityKit
import UIKit
import simd

@MainActor
final class HandGlow {
    var root: Entity?
    var bones: [[ModelEntity]] = [[], []]
    var tips: [[ModelEntity]] = [[], []]
    var looks: [String] = ["", ""]
}

extension GameController {
    // MARK: - Finger flick

    /// Hold your middle finger against your thumb next to a robot and snap it out: the robot goes
    /// flying the way your finger moved. Off the table is the end of it.
    func updateFlicks(dt: Float) {
        tickCombo(dt: dt)
        if flickCharges < Tuning.flickCharges {
            flickTimer += dt
            if flickTimer >= Tuning.flickRecharge {
                flickTimer = 0
                flickCharges += 1
            }
            let refill = Double(flickTimer / Tuning.flickRecharge)
            if abs(refill - flickRefill) > 0.05 { flickRefill = refill }
        } else if flickRefill != 0 {
            flickRefill = 0
        }
        let poses = [tracking.leftHand, tracking.rightHand]
        for i in 0..<2 {
            guard let pose = poses[i] else {
                hands[i].flickLoaded = false
                hands[i].loadedTime = 0
                hands[i].flickWindow = nil
                continue
            }
            hands[i].middle.add(pose.middleTip, at: clock)
            updateFlick(hand: i, pose: pose, dt: dt)
        }
    }

    private func updateFlick(hand i: Int, pose: HandPose, dt: Float) {
        let held = pose.middleThumb < 0.022 && pose.pinchDistance > 0.03
        if held {
            if !hands[i].flickLoaded { hands[i].loadedTime = 0 }
            hands[i].flickLoaded = true
            hands[i].loadedTime += dt
            hands[i].flickWindow = nil
            return
        }
        if hands[i].flickLoaded && pose.middleThumb > 0.03 {
            hands[i].flickLoaded = false
            hands[i].releasedCharge = min(hands[i].loadedTime / Tuning.flickChargeTime, 1)
            hands[i].loadedTime = 0
            hands[i].flickWindow = 0
        }
        guard var window = hands[i].flickWindow else { return }
        window += dt
        hands[i].flickWindow = window > 0.25 ? nil : window
        let velocity = hands[i].middle.velocity(over: 0.05)
        guard simd_length(velocity) > Tuning.flickSpeed / max(flickSensitivity, 0.3) else { return }
        hands[i].flickWindow = nil
        fingerFlick(at: pose.middleTip, velocity: velocity, charge: hands[i].releasedCharge)
    }

    /// How hard a flick throws: a lazy flick nudges, a sharp snap launches, a charged one more so.
    static func flickPower(speed: Float, charged: Bool) -> Float {
        min(max((speed - 0.5) * 1.4, 0.6), 2.4) * (charged ? 1.35 : 1)
    }

    /// Flicks the enemy robot nearest `tip` along `velocity` (both in scene space). One robot a
    /// flick: to take out more, bowl it into the others.
    @discardableResult
    func fingerFlick(at tip: SIMD3<Float>, velocity: SIMD3<Float>, charge: Float = 0) -> Int {
        guard let board, phase == .battle, countdown == nil, endTimer == nil else { return 0 }
        let p = local(tip)
        let scale = max(boardScale, 0.01)
        var dir = board.convert(direction: velocity, from: nil) / scale
        let speed = simd_length(velocity)
        dir = simd_length(dir.flat) > 1e-4 ? simd_normalize(dir.flat) : SIMD3<Float>(0, 0, -1)
        let ahead = p + dir * Tuning.flickReach * 0.5
        let reach = Tuning.flickReach * (0.85 + 0.3 * flickSensitivity)
        let victims = combatants.filter { c in
            guard c.team == .enemy, c.role == .unit, c.isTargetable else { return false }
            let center = c.aimPoint
            return min(simd_distance(center, p), simd_distance(center, ahead)) < reach + c.stats.radius
                && abs(center.y - p.y) < 0.08
        }
        guard !victims.isEmpty else { return 0 }
        guard flickCharges > 0 else {
            popup("RECHARGING", at: p + SIMD3<Float>(0, 0.02, 0), style: .callout, tone: .magenta, life: 0.8)
            play(.nope, at: p)
            return 0
        }
        flickCharges -= 1
        stats.flicks += 1
        let charged = charge >= 1
        let victim = victims.min { simd_distance($0.aimPoint, p) < simd_distance($1.aimPoint, p) }!
        launch(victim, along: dir, power: GameController.flickPower(speed: speed, charged: charged), charged: charged)
        effects.sparks(at: p, color: charged ? Palette.magenta : Palette.gold, count: charged ? 12 : 6, speed: 0.2)
        effects.shockwave(at: SIMD3<Float>(p.x, 0.002, p.z), radius: charged ? 0.05 : 0.03, color: charged ? Palette.magenta : Palette.gold, life: 0.25)
        play(.flick, at: p)
        if charged { play(.zap, at: p) }
        return 1
    }

    /// Without hand tracking: look at a robot and pinch to flick it away from you.
    func tapFlick(_ c: Combatant) {
        guard c.team == .enemy, c.role == .unit, c.isTargetable, phase == .battle, countdown == nil, endTimer == nil else { return }
        guard flickCharges > 0 else {
            popup("RECHARGING", at: c.aimPoint + SIMD3<Float>(0, 0.03, 0), style: .callout, tone: .magenta, life: 0.8)
            play(.nope, at: c.position)
            return
        }
        flickCharges -= 1
        stats.flicks += 1
        // Away from you, toward the nearest long edge: the best odds of a ring-out.
        let side: Float = c.position.x >= 0 ? 1 : -1
        let dir = simd_normalize(SIMD3<Float>(side * 0.9, 0, -0.45))
        launch(c, along: dir, power: 1.9)
        effects.sparks(at: c.aimPoint, color: Palette.gold, count: 6, speed: 0.2)
        play(.flick, at: c.position)
    }

    /// Sends a robot flying. Heavy ones only stagger; a shield takes the hit unless the flick is
    /// charged; bigger robots fly less far.
    func launch(_ c: Combatant, along dir: SIMD3<Float>, power: Float, charged: Bool = false) {
        c.flicked = true
        if c.shield {
            breakShield(c)
            if !charged {
                c.position += dir * 0.01
                c.stun = 0.5
                setState(c, .stunned)
                popup("SHIELD DOWN", at: c.aimPoint + SIMD3<Float>(0, 0.03, 0), style: .callout, tone: .cyan, detail: "flick again", life: 1)
                return
            }
        }
        if c.stats.heavy {
            c.position += dir * 0.015
            c.stun = 0.6
            setState(c, .stunned)
            damage(c, Tuning.flickDamage, from: nil, team: .player, label: true)
            popup("STAGGER", at: c.aimPoint + SIMD3<Float>(0, 0.03, 0), style: .callout, tone: .white, life: 0.9)
            return
        }
        // Weight: a scrapper sails, a trooper flies, a hazmat trooper barely clears the table.
        let weight = (min(max((c.card?.stats.hp ?? 90) / 90, 0.6), 2.2)).squareRoot()
        let throwPower = power / weight
        c.velocity = dir * (0.32 * throwPower) + SIMD3<Float>(0, 0.42 + 0.08 * throwPower, 0)
        c.chargedFlight = charged
        c.spin = SIMD3<Float>(Float.random(in: -1...1), 0.3, Float.random(in: -1...1)) * 14
        c.position.y = max(c.position.y, 0.004)
        c.target = nil
        c.bowled = []
        c.age = 0
        setState(c, .airborne)
        c.puppet?.loop(.fly, speed: 1.6, cutIn: true)
    }

    /// Flight under the game's own gravity: bowling into friends, landing hard, or falling off
    /// the table into your room.
    func updateAirborne(_ c: Combatant, dt: Float) {
        c.velocity.y -= Tuning.gravity * dt
        c.position += c.velocity * dt
        if Int(c.age * 30) % 2 == 0 { effects.trail(at: c.aimPoint, color: Palette.gold) }
        if c.state == .falling {
            if c.position.y < -0.5 { kill(c, by: nil) }
            return
        }
        // Bowling: anything of theirs it hits takes a knock too.
        for other in combatants where other !== c && other.team == c.team && other.isTargetable && !other.isFlying && !c.bowled.contains(other.id) {
            let d = simd_distance(c.flat, other.flat)
            guard d < c.stats.radius + other.stats.radius + 0.004, c.position.y < (other.isStructure ? 0.08 : 0.04) else { continue }
            c.bowled.insert(other.id)
            let hit: Float = other.isStructure ? 70 : 30
            damage(other, hit, from: nil, team: .player, label: true)
            effects.impact(at: other.aimPoint, color: Palette.gold)
            play(.punch, at: other.position)
            if other.role == .unit && !other.stats.heavy && other.isAlive {
                launch(other, along: simd_normalize(c.velocity.flat + SIMD3<Float>(0, 0, 1e-4)), power: 0.9)
            }
            if c.bowled.count == 2 {
                stats.strikes += 1
                popup("STRIKE!", at: other.aimPoint + SIMD3<Float>(0, 0.03, 0), style: .callout, tone: .gold)
            }
        }
        checkCrateHit(c)
        guard c.position.y <= 0 else { return }
        if c.chargedFlight {
            c.chargedFlight = false
            if Layout.inBounds(c.position) { chargedShock(at: c.position, from: c) }
        }
        if Layout.inBounds(c.position) {
            // A hard landing.
            c.position.y = 0
            let impact = max(0, -c.velocity.y)
            let hurt = Tuning.flickDamage * (0.6 + impact)
            c.velocity = .zero
            c.visual.orientation = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
            c.stun = 0.7
            setState(c, .stunned)
            effects.puff(at: c.position + SIMD3<Float>(0, 0.004, 0), color: Palette.smoke, count: 4, size: 0.003, speed: 0.05)
            play(.thud, at: c.position)
            damage(c, hurt, from: nil, team: .player, label: true)
        } else {
            // Over the edge.
            setState(c, .falling)
            c.healthBar?.holder.isEnabled = false
            stats.ringOuts += 1
            let edge = SIMD3<Float>(min(max(c.position.x, -Layout.halfWidth), Layout.halfWidth), 0.04,
                                    min(max(c.position.z, -Layout.halfDepth), Layout.halfDepth))
            // Ring-outs in quick succession pay more, and from the second on give a flick back.
            let step = registerRingOut()
            let reward = Float(min(step, 3))
            var detail = "+\(Int(reward)) ⚡"
            if step >= 3 && flickCharges < Tuning.flickCharges {
                flickCharges += 1
                detail += " · +1 FLICK"
            }
            popup(GameController.comboName(step), at: edge, style: .callout, tone: step >= 3 ? .magenta : .gold, detail: detail)
            if step >= 3 { play(.star, at: .zero) }
            energy = min(Tuning.maxEnergy, energy + reward)
            energyShown = Double(energy)
            effects.orbs(from: edge, to: SIMD3<Float>(0, Layout.trayY, Layout.trayZ), color: Palette.magenta, count: 4)
            play(.fall, at: c.position)
        }
    }

    // MARK: - Shields and charged flicks

    /// Gives a robot an energy shield: a bubble that takes the first flick.
    func addShield(_ c: Combatant) {
        c.shield = true
        let bubble = Entity()
        bubble.name = "shield"
        let r = c.stats.radius * 1.5 + 0.004
        Models.add(bubble, Models.sphere(1), Models.glow(Palette.cyan, opacity: 0.16), at: SIMD3<Float>(0, r * 0.8, 0),
                   scale: SIMD3<Float>(repeating: r))
        Models.add(bubble, Models.cylinder(0.0008, 1), Models.glow(Palette.cyan, opacity: 0.7), at: SIMD3<Float>(0, 0.002, 0),
                   scale: SIMD3<Float>(r, 1, r))
        c.entity.addChild(bubble)
        c.shieldBubble = bubble
    }

    func breakShield(_ c: Combatant) {
        guard c.shield else { return }
        c.shield = false
        c.shieldBubble?.removeFromParent()
        c.shieldBubble = nil
        effects.sparks(at: c.aimPoint, color: Palette.cyan, count: 10, speed: 0.14)
        effects.shockwave(at: c.position + SIMD3<Float>(0, 0.002, 0), radius: c.stats.radius * 2.5, color: Palette.cyan, life: 0.3)
        play(.zap, at: c.position)
    }

    /// A charged flick's landing: everything of theirs close by is stunned.
    func chargedShock(at p: SIMD3<Float>, from flown: Combatant) {
        effects.shockwave(at: SIMD3<Float>(p.x, 0.002, p.z), radius: Tuning.chargedStunRadius, color: Palette.magenta, life: 0.4)
        effects.sparks(at: p + SIMD3<Float>(0, 0.01, 0), color: Palette.magenta, count: 10, speed: 0.12)
        play(.zap, at: p)
        var hit = 0
        for other in combatants where other !== flown && other.team == flown.team && other.role == .unit && other.isTargetable
            && simd_distance(other.flat, SIMD2<Float>(p.x, p.z)) < Tuning.chargedStunRadius + other.stats.radius {
            other.stun = 0.9
            setState(other, .stunned)
            hit += 1
        }
        if hit > 0 {
            popup("SHOCK ×\(hit)", at: p + SIMD3<Float>(0, 0.04, 0), style: .callout, tone: .magenta)
        }
    }

    // MARK: - Hand outline

    /// Thin glowing lines along each finger: gold, brighter while a flick is loaded.
    func updateHandGlow() {
        let poses: [HandPose?] = [tracking.leftHand, tracking.rightHand]
        if glow.root == nil || glow.root?.parent !== root {
            let holder = Entity()
            holder.name = "handGlow"
            root.addChild(holder)
            glow.root = holder
            glow.bones = [[], []]
            glow.tips = [[], []]
        }
        // Asking ARKit for the head pose is a round trip: only when there's a hand to draw.
        let anyHand = handGlowOn && poses.contains { !($0?.outline.isEmpty ?? true) }
        let eye = anyHand ? tracking.devicePose()?.translation : nil
        for i in 0..<2 {
            guard handGlowOn, let pose = poses[i], !pose.outline.isEmpty else {
                for part in glow.bones[i] + glow.tips[i] where part.isEnabled { part.isEnabled = false }
                continue
            }
            let loaded = hands[i].flickLoaded
            let look = "\(loaded)|\(flickCharges > 0)"
            let color = flickCharges > 0 ? (loaded ? Palette.gold : Palette.cyan) : Palette.smoke
            let material = Models.glow(color, opacity: loaded ? 0.95 : 0.45)
            let lift: (SIMD3<Float>) -> SIMD3<Float> = { p in
                guard let eye else { return p }
                let to = eye - p
                let d = simd_length(to)
                return d > 1e-4 ? p + to / d * 0.011 : p
            }
            var b = 0
            var t = 0
            for (c, chain) in pose.outline.enumerated() {
                let points = chain.map(lift)
                for k in 1..<points.count {
                    let bone = glowPart(&glow.bones[i], b, Models.cylinder(1, 0.0016))
                    let a = points[k - 1]
                    let e = points[k]
                    let length = simd_distance(a, e)
                    bone.isEnabled = length > 1e-4
                    if length > 1e-4 {
                        bone.position = (a + e) / 2
                        bone.orientation = rotation(from: SIMD3<Float>(0, 1, 0), to: (e - a) / length)
                        bone.scale = SIMD3<Float>(1, length, 1)
                    }
                    b += 1
                }
                if c < 5, let last = points.last {
                    let dot = glowPart(&glow.tips[i], t, Models.sphere(0.0032))
                    dot.isEnabled = true
                    dot.position = last
                    t += 1
                }
            }
            for k in b..<glow.bones[i].count { glow.bones[i][k].isEnabled = false }
            for k in t..<glow.tips[i].count { glow.tips[i][k].isEnabled = false }
            if look != glow.looks[i] {
                glow.looks[i] = look
                for part in glow.bones[i] + glow.tips[i] { part.model?.materials = [material] }
            }
        }
    }

    private func glowPart(_ parts: inout [ModelEntity], _ index: Int, _ mesh: MeshResource) -> ModelEntity {
        if index < parts.count { return parts[index] }
        let part = ModelEntity(mesh: mesh, materials: [Models.glow(Palette.cyan, opacity: 0.45)])
        glow.root?.addChild(part)
        parts.append(part)
        glow.looks = ["", ""]
        return part
    }

    // MARK: - Taps

    /// Look-and-pinch (or a direct tap) on something.
    func handleTap(on entity: Entity, worldPoint: SIMD3<Float>) {
        if phase == .placing {
            if let table = tableHighlights.first(where: { isEntity(entity, inside: $0.value) })?.key,
               let surface = tracking.tables[table] {
                placeOnTable(surface, near: worldPoint)
            }
            return
        }
        guard phase == .battle else { return }
        if let slot = cardIndex(of: entity) {
            tapCard(slot)
            return
        }
        if let unit = combatant(owning: entity), unit.team == .enemy, unit.role == .unit, activeSlot == nil {
            tapFlick(unit)
            return
        }
        if activeSlot != nil { tapBoard(at: worldPoint) }
    }

    func cardIndex(of entity: Entity) -> Int? {
        var e: Entity? = entity
        while let current = e {
            if current.name.hasPrefix("card-"), let i = Int(current.name.dropFirst(5)) { return i }
            e = current.parent
        }
        return nil
    }

    func isEntity(_ entity: Entity, inside ancestor: Entity) -> Bool {
        var e: Entity? = entity
        while let current = e {
            if current === ancestor { return true }
            e = current.parent
        }
        return false
    }

    func combatant(owning entity: Entity) -> Combatant? {
        combatants.first { isEntity(entity, inside: $0.entity) }
    }

    /// Routes a drag from the view: cards, board handles.
    func handleDrag(on entity: Entity, to world: SIMD3<Float>) {
        if let slot = cardIndex(of: entity) {
            dragCard(slot, to: world)
            return
        }
        var e: Entity? = entity
        while let current = e {
            if current.name.hasPrefix("handle-") {
                dragHandle(named: current.name, to: world)
                return
            }
            e = current.parent
        }
    }

    func handleDragEnded(on entity: Entity) {
        if let slot = cardIndex(of: entity) {
            dropCard(slot)
            return
        }
        endHandleDrag()
    }
}
