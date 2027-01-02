import Foundation
import RealityKit
import UIKit
import simd

/// A sniper nest on your furniture: one of their gunbots sets up on a seat, a shelf or a side
/// table (or a hovering platform beside the board when ARKit found none) and takes aimed shots at your
/// troops. A red mark closes on the one it's aiming at and its lens glints. Flick it off its perch, hit it
/// with the slingshot, or look at it and pinch.
@MainActor
final class Nest {
    let sniper: Combatant
    /// The platform or antenna that marks the nest.
    let props: Entity
    /// The mark on its target and the glint on its lens, while it aims.
    var sight: Entity?
    var aim: Float?

    init(sniper: Combatant, props: Entity) {
        self.sniper = sniper
        self.props = props
    }
}

extension Tuning {
    static let firstNest: Float = 50
    /// After a nest is cleared, the next one sets up this long later.
    static let nestEvery: Float = 30
    static let sniperHP: Float = 150
    static let sniperDamage: Float = 45
    /// Aims this long (the mark closing on its target) before it fires.
    static let sniperAim: Float = 1.8
    static let sniperInterval: Float = 4.5
    /// What a nest costs the Rogue AI.
    static let nestCost: Float = 3
}

extension GameController {
    /// Nests from the second district (the Gauntlet's too); never in the tutorial.
    var nestsOn: Bool { tutorialStep == nil && level.district >= 1 && !inRush }

    func tickNests(dt: Float) {
        guard nestsOn, board != nil else { return }
        if let nest {
            guard nest.sniper.perched, nest.sniper.isAlive else {
                clearNest()
                return
            }
            return
        }
        if battleTime >= nextNest {
            if aiAfford(Tuning.nestCost) { placeNest() } else { nextNest = battleTime + 3 }
        }
    }

    func placeNest() {
        let ahead = room.perches.filter { inFront($0.spot, within: 80) }
        guard let board, let perch = (ahead.isEmpty ? room.perches : ahead).randomElement() else { return }
        let land = edgePoint(near: perch.spot)
        guard let sniper = spawn(.troopers, team: .enemy, at: land, cardLevel: 1, toughness: level.toughness,
                                 count: 1, fromRoom: true).first else { return }
        let toughness = level.toughness
        sniper.perched = true
        // It glows when you look at it: on furniture it's out of a finger's reach, so a look and a tap knock it off.
        sniper.entity.components.set(HoverEffectComponent())
        sniper.position = perch.spot
        sniper.hp = Tuning.sniperHP * toughness
        sniper.maxHP = sniper.hp
        sniper.stats.speed = 0
        sniper.stats.damage = Tuning.sniperDamage * toughness
        sniper.stats.interval = Tuning.sniperInterval
        sniper.stats.range = 4
        sniper.stats.sight = 4
        sniper.stats.targetsAir = false
        sniper.cooldown = 1.5
        face(sniper, toward: SIMD3<Float>(0, 0, 0.2))

        let props = Entity()
        props.name = "nest"
        props.position = perch.spot
        if perch.stack > 0 {
            // Two crates, crossed, standing on the table (or the board's corner): its nest.
            let layer = perch.stack / 2
            for k in 0..<2 {
                let y = -perch.stack + layer * Float(k)
                if let crate = Art.instance("SupplyCrate", team: .enemy) {
                    Art.armour(crate, tint: Art.enemyCrate)
                    crate.scale = SIMD3<Float>(repeating: layer / 0.0222)
                    crate.position = SIMD3<Float>(0, y, 0)
                    crate.orientation = yawRotation(k == 0 ? 0.2 : 0.2 + .pi / 2)
                    props.addChild(crate)
                } else {
                    Models.add(props, Models.box(0.045, layer, 0.025, corner: 0.002), Models.metal(Palette.steel),
                               at: SIMD3<Float>(0, y + layer / 2, 0), rotation: yawRotation(k == 0 ? 0.2 : 0.2 + .pi / 2))
                }
            }
        }
        if let antenna = Art.instance("PropAntenna") {
            // Its uplink beside it, in their colour.
            Art.tint(antenna, to: Palette.red)
            antenna.position = SIMD3<Float>(0.022, perch.stack > 0 ? -perch.stack : 0, 0.012)
            antenna.scale = SIMD3<Float>(repeating: 0.8)
            props.addChild(antenna)
        }
        board.addChild(props)
        nest = Nest(sniper: sniper, props: props)
        roomStats.nests += 1
        effects.beamIn(at: perch.spot, color: Palette.red, radius: 0.018, height: 0.12)
        popup("SNIPER NEST", at: perch.spot + SIMD3<Float>(0, 0.07, 0), style: .callout, tone: .red,
              detail: perch.furniture || !tracking.handTrackingAvailable ? "TAP IT, OR USE A SHOCKBOT" : "FLICK IT, OR USE A SHOCKBOT", life: 3)
        play(.alarm, at: perch.spot)
    }

    /// The perched sniper's turn: pick one of your troops, take aim, fire.
    func thinkSniper(_ c: Combatant, dt: Float) {
        guard let nest, nest.sniper === c else { return }
        setState(c, .attacking)
        c.puppet?.loop(.idle)
        if let left = nest.aim {
            guard let t = c.target, t.isTargetable, t.team != c.team else {
                endAim(nest)
                return
            }
            face(c, toward: t.position, rate: 10 * dt)
            showSight(nest, from: c.muzzle, on: t, left: left)
            nest.aim = left - dt
            guard left - dt <= 0 else { return }
            endAim(nest)
            c.cooldown = c.stats.interval
            c.puppet?.once(.attack, speed: 1.6)
            effects.muzzle(at: c.muzzle, color: Palette.red)
            effects.tracer(from: c.muzzle, to: t.aimPoint, color: Palette.red)
            effects.impact(at: t.aimPoint, color: Palette.red)
            play(.laser, at: c.position)
            damage(t, c.stats.damage, from: c)
            return
        }
        guard c.cooldown <= 0 else { return }
        // Your troops on the board; the nearest one it can see.
        let foes = combatants.filter { $0.team != c.team && $0.role == .unit && $0.isTargetable && !$0.inRoom && !$0.isFlying }
        guard let t = foes.min(by: { simd_distance($0.position, c.position) < simd_distance($1.position, c.position) }) else { return }
        c.target = t
        nest.aim = Tuning.sniperAim
        play(.click, at: c.position)
    }

    /// A ring of light on the ground closes round its target while a glint grows on its lens: who, and when.
    private func showSight(_ nest: Nest, from muzzle: SIMD3<Float>, on t: Combatant, left: Float) {
        guard let board else { return }
        let sight: Entity
        if let existing = nest.sight {
            sight = existing
        } else {
            sight = Entity()
            sight.name = "sniperSight"
            sight.addChild(Models.ring(Palette.red, fill: 0.5))
            sight.addChild(Models.facing(.glow, Palette.red, across: 1))
            board.addChild(sight)
            nest.sight = sight
        }
        let k = 1 - max(0, left) / Tuning.sniperAim
        let ring = sight.children[0], glint = sight.children[1]
        ring.position = SIMD3<Float>(t.position.x, t.position.y + 0.0012, t.position.z)
        let r = t.stats.radius * (3.2 - 1.8 * k)
        ring.scale = SIMD3<Float>(r, 1, r)
        glint.position = muzzle
        glint.scale = SIMD3<Float>(repeating: 0.006 + 0.03 * k)
    }

    private func endAim(_ nest: Nest) {
        nest.aim = nil
        nest.sight?.removeFromParent()
        nest.sight = nil
    }

    func lowerSight() {
        if let nest { endAim(nest) }
    }

    /// Flicked or pinched off its perch: it falls, and the nest is done.
    func knockOffPerch(_ c: Combatant) {
        guard c.perched else { return }
        c.perched = false
        // A sniper never climbs back (it would bring its rifle's reach onto the board).
        c.survivedFall = true
        roomStats.snipers += 1
        if let nest, nest.sniper === c { clearNest() }
        popup("SNIPER DOWN", over: c, tone: .gold, life: 1.6)
    }

    func clearNest() {
        guard let nest else { return }
        endAim(nest)
        effects.puff(at: nest.props.position, color: Palette.smoke, count: 5, size: 0.006, speed: 0.05)
        nest.props.removeFromParent()
        hush("SNIPER NEST")
        self.nest = nil
        nextNest = battleTime + Tuning.nestEvery
    }
}
