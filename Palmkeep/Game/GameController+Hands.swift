import Foundation
import RealityKit
import UIKit
import simd

/// What a pinch of the system's (ArenaView's gestures) can have hold of: a card or a handle, the slingshot, or the board with both hands.
enum SystemPinch { case drag, sling, zoom }

@MainActor
extension GameController {
    // MARK: - Finger flick

    /// Hold your middle finger against your thumb next to a robot and snap it out: the robot goes
    /// flying the way your finger moved. Off the table is the end of it.
    func updateFlicks(dt: Float) {
        tickCombo(dt: dt)
        if flickCharges < maxFlickCharges {
            flickTimer += dt
            if flickTimer >= flickRechargeTime {
                flickTimer = 0
                flickCharges += 1
            }
            // In eighths: each change redraws the scoreboard's texture.
            let refill = (Double(flickTimer / flickRechargeTime) * 8).rounded(.down) / 8
            if refill != flickRefill { flickRefill = refill }
        } else if flickRefill != 0 {
            flickRefill = 0
        }
        for c in combatants where c.flinch != .zero { c.flinch = .zero }
        let poses = [tracking.leftHand, tracking.rightHand]
        for i in 0..<2 {
            // A hand on the slingshot is busy, and one with a crawler on it is no use.
            guard let pose = poses[i], !isSlinging(i), !isJammed(i) else {
                if let pose = poses[i], isJammed(i), pose.middleThumb < 0.022, pose.pinchDistance > 0.03 { jamHint(i) }
                hands[i].middle.cancel()
                continue
            }
            // The middle finger on the thumb, the index clear of it (that's a pinch), then let go.
            if let snap = hands[i].middle.track(pose.middleTip, held: pose.middleThumb < 0.022 && pose.pinchDistance > 0.03,
                                                free: pose.middleThumb > 0.03, at: clock, dt: dt, threshold: snapThreshold),
               !flickOff(hand: 1 - i, from: pose.thumbTip, to: pose.middleTip, velocity: snap.velocity) {
                fingerFlick(at: pose.middleTip, velocity: snap.velocity, charge: snap.charge)
            }
            if hands[i].middle.loaded { scare(from: fingertip(pose.middleTip)) }
        }
    }

    /// The robot that finger would flick sees it coming and leans away: you can tell which one you'd hit. (A boss fears
    /// nobody, and a crawler wants your hand.)
    private func scare(from tip: Fingertip) {
        guard phase == .battle, countdown == nil, endTimer == nil else { return }
        let victim = flickVictim(at: tip)
        if takesBall(tip, over: victim) {
            pitch?.keen = true
            return
        }
        guard flickCharges > 0 || zeroG, let c = victim, !c.isBoss, c.crawler == nil else { return }
        let away = (c.aimPoint - tip.nearest(to: c.aimPoint)).flat
        let way = simd_length(away) > 0.002 ? simd_normalize(away) : c.entity.orientation.act(SIMD3<Float>(0, 0, -1))
        c.flinch = way * (c.stats.heavy ? 0.12 : 0.3)
    }

    /// How fast a fingertip has to go to count as a snap (Settings > Flick sensitivity).
    var snapThreshold: Float { Tuning.flickSpeed / max(flickSensitivity, 0.3) }

    /// How hard a flick throws: a lazy flick nudges, a sharp snap launches, a charged one more so.
    static func flickPower(speed: Float, charged: Bool) -> Float {
        min(max((speed - 0.5) * 1.4, 0.6), 2.4) * (charged ? 1.35 : 1)
    }

    /// Flicks the enemy robot nearest `tip` along `velocity` (both your real finger's). One robot a
    /// flick: to take out more, bowl it into the others.
    @discardableResult
    func fingerFlick(at tip: SIMD3<Float>, velocity: SIMD3<Float>, charge: Float = 0) -> Int {
        guard let board, phase == .battle, countdown == nil, endTimer == nil else { return 0 }
        let finger = fingertip(tip)
        var dir = board.convert(direction: velocity, from: root)
        let speed = simd_length(velocity)
        dir = simd_length(dir.flat) > 1e-4 ? simd_normalize(dir.flat) : SIMD3<Float>(0, 0, -1)
        let ahead = dir * Tuning.flickReach * 0.5, found = flickVictim(at: finger, ahead: ahead)
        if takesBall(finger, ahead: ahead, over: found) {
            shootBall(along: dir, power: GameController.flickPower(speed: speed, charged: charge >= 1), charged: charge >= 1)
            return 1
        }
        guard let victim = found else { return 0 }
        let p = finger.nearest(to: victim.aimPoint)
        guard flickCharges > 0 || zeroG else {
            popup("RECHARGING", at: p + SIMD3<Float>(0, 0.02, 0), style: .callout, tone: .magenta, life: 0.8)
            play(.nope, at: p)
            return 0
        }
        if !zeroG { flickCharges -= 1 }
        stats.flicks += 1
        let charged = charge >= 1
        let power = GameController.flickPower(speed: speed, charged: charged) * (zeroG ? Tuning.zeroGPower : 1)
        connect(victim, along: dir, charged: charged)
        launch(victim, along: dir, power: power, charged: charged)
        return 1
    }

    /// The one a flick from there hits: the nearest in reach of the finger, or of where it's going.
    private func flickVictim(at tip: Fingertip, ahead: SIMD3<Float> = .zero) -> Combatant? {
        let reach = Tuning.flickReach * (0.85 + 0.3 * flickSensitivity)
        return combatants.compactMap { c -> (robot: Combatant, off: Float)? in
            guard c.team == .enemy, c.role == .unit, c.isTargetable else { return nil }
            let center = c.aimPoint, p = tip.nearest(to: center), off = simd_distance(center, p)
            return min(off, simd_distance(center, p + ahead)) < reach + c.stats.radius && abs(center.y - p.y) < 0.08 ? (c, off) : nil
        }.min { $0.off < $1.off }?.robot
    }

    /// Without hand tracking: look at a robot and pinch to flick it away from you.
    func tapFlick(_ c: Combatant) {
        guard c.team == .enemy, c.role == .unit, c.isTargetable, phase == .battle, countdown == nil, endTimer == nil else { return }
        guard flickCharges > 0 || zeroG else {
            popup("RECHARGING", over: c, tone: .magenta, life: 0.8)
            play(.nope, at: c.position)
            return
        }
        if !zeroG { flickCharges -= 1 }
        stats.flicks += 1
        // Away from you, toward the nearest long edge: the best odds of a ring-out.
        let side: Float = c.position.x >= 0 ? 1 : -1
        let dir = simd_normalize(SIMD3<Float>(side * 0.9, 0, -0.45))
        connect(c, along: dir, charged: false)
        launch(c, along: dir, power: 1.9 * (zeroG ? Tuning.zeroGPower : 1))
    }

    /// Your finger hits a robot: for a beat everything holds, with the robot lit up white, and it leaves bits behind.
    private func connect(_ c: Combatant, along dir: SIMD3<Float>, charged: Bool) {
        c.bleach()
        hitStop(charged ? 0.1 : 0.06)
        effects.wallop(at: c.aimPoint, along: dir, color: charged ? Palette.magenta : Palette.gold, side: c.team.color, strong: charged)
        play(.flick, at: c.aimPoint)
        if charged { play(.zap, at: c.aimPoint) }
        chargeFist(from: c.aimPoint)
    }

    /// The moment of contact holds for a beat (time almost stops), so a flick lands with weight.
    func hitStop(_ seconds: Float) {
        guard slowMo.left <= 0 else { return }
        slowMo = (seconds, 0.05)
    }

    /// Sends a robot flying. Heavy ones only stagger; a shield takes the hit unless the flick is
    /// charged; bigger robots fly less far.
    func launch(_ c: Combatant, along dir: SIMD3<Float>, power: Float, charged: Bool = false) {
        c.flicked = true
        let wasInRoom = c.inRoom
        if c.perched { knockOffPerch(c) }
        c.climbTo = nil
        c.hop = nil
        if c.shield {
            breakShield(c)
            if !charged {
                if wasInRoom { c.position += dir * 0.01 } else { shove(c, by: dir * 0.01) }
                c.stun = 0.5
                setState(c, .stunned)
                popup("SHIELD DOWN", over: c, tone: .cyan, detail: "flick again", life: 1)
                return
            }
        }
        var velocity = launchVelocity(c, along: dir, power: power)
        if c.stats.heavy {
            if interrupt(c) {
                damage(c, flickDamage, from: nil, team: c.team.opponent)
                return
            }
            let reeling = charged || c.state == .stunned
            let push = dir * 0.015
            // At the brink of a hole a second flick knocks it in while it's still reeling, or one charged one.
            let over = c.position + push + dir * (c.stats.radius + 0.006)
            let brink = !c.isBoss && !c.isFlying && inPit(over)
            guard brink && reeling else {
                if pitch != nil {
                    stagger(c, along: dir)
                    popup("STAGGER", over: c, tone: .gold, detail: "shoot now", life: 1)
                    return
                }
                if wasInRoom { c.position += push } else { shove(c, by: push) }
                c.stun = brink ? Tuning.brinkStun : 0.6
                setState(c, .stunned)
                damage(c, flickDamage, from: nil, team: c.team.opponent)
                popup("STAGGER", over: c, tone: brink ? .gold : .white,
                      detail: brink ? "flick again" : nil, life: brink ? Tuning.brinkStun : 0.9)
                return
            }
            // A hop that ends over the hole.
            let time: Float = 0.24
            velocity = (over - c.position).flat / time + SIMD3<Float>(0, Tuning.gravity * time / 2, 0)
        }
        if c.pull != .zero {
            // Out of a Magnet's pile.
            stats.piled += 1
            UserDefaults.standard.set(true, forKey: Prefs.usedMagnet)
        }
        takeOff(c, at: velocity)
        c.chargedFlight = charged && !c.stats.heavy
    }

    /// Off its feet and into the air, tumbling.
    func takeOff(_ c: Combatant, at velocity: SIMD3<Float>) {
        c.velocity = velocity
        c.chargedFlight = false
        c.thrown = false
        c.bonks = 0
        c.pull = .zero
        c.spin = SIMD3<Float>(Float.random(in: -1...1), 0.3, Float.random(in: -1...1)) * 14
        if !c.inRoom { c.position.y = max(c.position.y, 0.004) }
        c.target = nil
        c.bowled = []
        c.age = 0
        setState(c, .airborne)
        c.puppet?.loop(.fly, speed: 1.6, cutIn: true)
        play(Sound.yelp, at: c.position)
    }

    /// Weight: a scrapper sails, a trooper flies, a hazmat trooper barely clears the table; and
    /// theirs grip harder level by level.
    func launchVelocity(_ c: Combatant, along dir: SIMD3<Float>, power: Float) -> SIMD3<Float> {
        let weight = (min(max((c.card?.stats.hp ?? 90) / 90, 0.6), 2.2)).squareRoot()
        let throwPower = power / (weight * (c.team == .enemy ? grip : 1))
        return dir * (0.32 * throwPower) + SIMD3<Float>(0, 0.42 + 0.08 * throwPower, 0)
    }

    /// Their robots' grip this battle (Level.grip; the Gauntlet's rises round by round).
    var grip: Float {
        if lab { return 1 }
        if let run = gauntlet { return min(1.7, 1 + 0.05 * Float(run.round - 1)) * difficulty.grip }
        if let run = siege { return (run.rush ? 1.1 : Siege.grip(run.wave)) * difficulty.grip }
        if let match = ball { return (1 + 0.04 * Float(match.foe)) * difficulty.grip }
        return level.grip * difficulty.grip
    }

    /// Flight under the game's own gravity: bowling into friends, landing hard, or falling off
    /// the table into your room.
    func updateAirborne(_ c: Combatant, dt: Float) {
        c.velocity.y -= Tuning.gravity * dt
        c.position += c.velocity * dt
        if beats(Effects.streaksPerSecond, c.age, dt), !c.pitDrop {
            // (What the Foreman or a Bumper throws isn't your doing.)
            let color = c.toss != nil ? Palette.red : c.thrown ? c.team.opponent.color : c.chargedFlight ? Palette.magenta : Palette.gold
            effects.streak(at: c.aimPoint, velocity: c.velocity, color: color, width: c.toss != nil || c.thrown ? 0.034 : c.chargedFlight ? 0.075 : 0.06)
        }
        if c.state == .falling {
            updateFall(c, dt: dt)
            return
        }
        ricochet(c)
        guard c.state == .airborne else { return }
        // Bowling: anything of theirs it hits takes a knock too. (Not a Bumper's.)
        for other in combatants where !c.thrown && other !== c && other.team == c.team && other.isTargetable && !other.isFlying && !c.bowled.contains(other.id) {
            let d = simd_distance(c.flat, other.flat)
            // (A Magnet's pile goes up together.)
            let piled = other.pull != .zero
            guard d < c.stats.radius + other.stats.radius + (piled ? 0.02 : 0.004), c.position.y < (other.isStructure ? 0.08 : piled ? 0.075 : 0.04) else { continue }
            c.bowled.insert(other.id)
            if other.isStructure, let toss = c.toss, toss > 0 {
                damage(other, toss, from: nil, team: c.team.opponent)
                crash(c, into: other)
                continue
            }
            let hit: Float = other.isStructure ? 70 : 30
            damage(other, hit, from: nil, team: c.team.opponent)
            effects.impact(at: other.aimPoint, color: Palette.gold)
            play(.punch, at: other.position)
            // (One the Foreman threw only knocks the rest about.)
            if other.role == .unit && !other.stats.heavy && other.isAlive && c.toss == nil {
                launch(other, along: simd_normalize(c.velocity.flat + SIMD3<Float>(0, 0, 1e-4)), power: 0.9)
            }
            if c.bowled.count == 2 && c.team == .enemy {
                stats.strikes += 1
                popup("STRIKE!", over: other, tone: .gold)
            }
        }
        checkCrateHit(c)
        guard c.position.y <= 0 else { return }
        if c.chargedFlight {
            c.chargedFlight = false
            if onSolidGround(c.position) { chargedShock(at: c.position, team: c.team, sparing: c) }
        }
        if c.bomb && onSolidGround(c.position) {
            detonate(c, flicked: true)
            return
        }
        if onSolidGround(c.position) {
            // A hard landing.
            c.position.y = 0
            let impact = max(0, -c.velocity.y)
            let hurt = c.toss == 0 || c.thrown ? 0 : flickDamage * (0.6 + impact)
            c.toss = nil
            c.velocity = .zero
            c.stun = c.thrown ? 0.35 : 0.7
            c.thrown = false
            c.squash = Combatant.squashTime
            setState(c, .stunned)
            effects.puff(at: c.position + SIMD3<Float>(0, 0.004, 0), color: Palette.smoke, count: 4, size: 0.003, speed: 0.05)
            play(.thud, at: c.position)
            damage(c, hurt, from: nil, team: c.team.opponent)
        } else {
            // Over the edge, or down a pit.
            c.toss = nil
            c.toughFall = survivesFall(c)
            if inPit(c.position) {
                c.pitDrop = true
                c.toughFall = false
                c.velocity = SIMD3<Float>(0, min(c.velocity.y, -0.2), 0)
                if c.team == .enemy { stats.pitDrops += 1 }
            }
            setState(c, .falling)
            c.healthBar?.holder.isEnabled = false
            if c.team == .player {
                // One of yours, run over by the traffic: lost, and nothing for it.
                popup("RUN OVER", at: c.position + SIMD3<Float>(0, 0.04, 0), style: .callout, tone: .red, life: 1)
                play(.fall, at: c.position)
                return
            }
            stats.ringOuts += 1
            if pitch != nil {
                // At Scrap Ball there's no energy to win: they're a robot short for a while.
                popup("OFF THE FIELD", at: c.position + SIMD3<Float>(0, 0.04, 0), tone: .gold, detail: "back in \(Int(Tuning.ballBench)) seconds")
                chargeFist(from: c.position)
                play(.fall, at: c.position)
                return
            }
            // Where the label goes: the edge it went over, or right there if it was out in the room.
            let edge = Layout.inBounds(c.position, margin: 0.05)
                ? SIMD3<Float>(min(max(c.position.x, -Layout.halfWidth), Layout.halfWidth), 0.04,
                               min(max(c.position.z, -Layout.halfDepth), Layout.halfDepth))
                : c.position + SIMD3<Float>(0, 0.04, 0)
            // Ring-outs in quick succession pay more, and from the second on give a flick back.
            let step = registerRingOut()
            let reward = Float(min(step, 3))
            var detail = "+\(Int(reward)) energy"
            if step >= 3 && flickCharges < maxFlickCharges {
                flickCharges += 1
                detail += ", +1 flick"
            }
            popup(GameController.comboName(step), at: edge, style: .callout, tone: .gold, detail: detail)
            if step >= 3 {
                play(.star, at: .zero)
                if slowMo.left <= 0 { slowMo = (0.3, 0.4) }
            }
            winEnergy(reward, from: edge)
            chargeFist(from: edge)
            if c.elite { eliteRingOut(c, at: edge) }
            play(.fall, at: c.position)
        }
    }

    // MARK: - Shields and charged flicks

    /// Gives a robot an energy shield: a bubble that takes the first flick.
    func addShield(_ c: Combatant) {
        c.shield = true
        // Round the whole robot: its picture's edge is a little inside the picture.
        let r = 0.027 * c.stats.scale + 0.003
        let bubble = Models.facing(.bubble, c.team.color, across: r * 2 / 0.94)
        bubble.name = "shield"
        bubble.position.y = r * 0.92 + (c.stats.flying ? c.aimPoint.y - c.position.y - r * 0.92 : 0)
        c.entity.addChild(bubble)
        c.shieldBubble = bubble
    }

    func breakShield(_ c: Combatant) {
        guard c.shield else { return }
        c.shield = false
        c.shieldBubble?.removeFromParent()
        c.shieldBubble = nil
        effects.sparks(at: c.aimPoint, color: c.team.color, count: 10, speed: 0.14)
        effects.shockwave(at: c.position + SIMD3<Float>(0, 0.002, 0), radius: c.stats.radius * 2.5, color: c.team.color, life: 0.3)
        play(.zap, at: c.position)
    }

    /// Where a charged flick lands: every robot of `team` close by is stunned (but the one it came down on).
    func chargedShock(at p: SIMD3<Float>, team: Team, sparing struck: Combatant) {
        effects.shockwave(at: SIMD3<Float>(p.x, 0.002, p.z), radius: Tuning.chargedStunRadius, color: Palette.magenta, life: 0.4)
        effects.sparks(at: p + SIMD3<Float>(0, 0.01, 0), color: Palette.magenta, count: 10, speed: 0.12)
        play(.zap, at: p)
        var hit = 0
        for other in combatants where other !== struck && other.team == team && other.role == .unit && other.isTargetable
            && simd_distance(other.flat, SIMD2<Float>(p.x, p.z)) < Tuning.chargedStunRadius + other.stats.radius {
            other.stun = 0.9
            setState(other, .stunned)
            hit += 1
        }
        if hit > 0 {
            popup("SHOCK ×\(hit)", at: p + SIMD3<Float>(0, 0.04, 0), style: .callout, tone: .magenta)
        }
    }

    // MARK: - Taps

    /// Look-and-pinch (or a direct tap) on something.
    func handleTap(on entity: Entity, worldPoint: SIMD3<Float>) {
        if phase == .placing {
            if let table = tableHighlights.first(where: { isEntity(entity, inside: $0.value) })?.key,
               let surface = tracking.tables[table] {
                placeOnTable(surface)
            }
            return
        }
        if phase == .results, let friend = homecoming?.friend, isEntity(entity, inside: friend.entity) { return bumpFists() }
        guard phase == .battle, !refusesTap() else { return }
        if let slot = cardIndex(of: entity) {
            // (A quick pinch on your arm has already taken it.)
            if carry != nil { cancelDrag() }
            tapCard(slot)
            return
        }
        if let crawler = combatant(owning: entity), crawler.state == .latched {
            knockOff(crawler, along: board?.convert(direction: SIMD3<Float>(Float.random(in: -0.6...0.6), 0, -1), to: root) ?? .zero)
            return
        }
        if let breach, isEntity(entity, inside: breach.entity) {
            sealBreach()
            return
        }
        if let sling, activeSlot == nil, isEntity(entity, inside: sling.pouch) {
            tapSling()
            return
        }
        if let pitch, isEntity(entity, inside: pitch.ball.entity) {
            if !tracking.handTrackingAvailable { tapBall() }
            return
        }
        // A supply crate: pinch it and it's yours.
        if let crate = supply, crate.landed, activeSlot == nil, isEntity(entity, inside: crate.entity) {
            claimSupply(for: .player)
            return
        }
        // Robots on the board are flicked with your finger, never pinched. Out in your room (a
        // sniper on its perch, a climber on the floor) they're out of reach, so a pinch knocks them.
        // Without hand tracking there's no finger to flick with: then a pinch is the flick.
        let reachable = tracking.handTrackingAvailable
        if let unit = combatant(owning: entity), unit.team == .enemy, unit.role == .unit,
           unit.inRoom || unit.hook != nil || !reachable, activeSlot == nil {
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

    /// Routes a drag from the view: cards and the board's handles.
    func handleDrag(on entity: Entity, to world: SIMD3<Float>) {
        if let slot = cardIndex(of: entity) {
            if activeSlot != slot && refusesPinch() || takesDrag(on: slot) { return }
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

    /// One of the system's pinches begins, or is over: let go, or called off halfway (your hand went out of sight, something came up over
    /// the game) with no word of it but this.
    func systemPinch(_ pinch: SystemPinch, on: Bool) { pinchesOver[pinch] = on ? nil : 0 }

    /// Let go, it has had its time to say so (`handleDragEnded`). What it still holds was called off: nothing lands and nothing is shot,
    /// and the board stays where it got to.
    func clearPinches(dt: Float) {
        for (pinch, time) in pinchesOver {
            guard time > 0.1 else {
                pinchesOver[pinch] = time + dt
                continue
            }
            pinchesOver[pinch] = nil
            switch pinch {
            case .drag:
                pinchRefused = false
                if carry == nil, let i = activeSlot, cards[i]?.carried != nil { cancelDrag() }
                endHandleDrag()
            case .sling:
                pinchRefused = false
                if sling?.grip == .drag { dropSling() }
            case .zoom:
                endPinchZoom()
            }
        }
    }

    func handleDragEnded(on entity: Entity) {
        pinchRefused = false
        if let slot = cardIndex(of: entity) {
            // Off your arm it's your fingers that say so. (The system is quicker to notice them open.)
            if let carry {
                if hands[carry.hand].pinch.isOpening { letGoOfCard() }
            } else {
                dropCard(slot)
            }
            return
        }
        endHandleDrag()
    }
}
