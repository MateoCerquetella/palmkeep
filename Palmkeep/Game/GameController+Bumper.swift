import Foundation
import RealityKit
import UIKit
import simd

extension Tuning {
    /// How far the Bumper throws a light robot and how long that's in the air. (Kickback, its mod: twice as far.)
    static let bumperThrow: Float = 0.045
    static let bumperAir: Float = 0.27
    static let kickback: Float = 2
    /// What it does to a robot you've flicked into it: off again faster than it came and never slower than this, up as if it had
    /// just been flicked, with this much damage and this much energy for you.
    static let ricochet: Float = 1.3
    static let ricochetSpeed: Float = 0.5
    static let ricochetRise: Float = 0.44
    static let ricochetBlow: Float = 20
    static let ricochetEnergy: Float = 1
    /// It reaches up for what flies over it.
    static let bumperHeight: Float = 0.075
}

/// The Bumper card: straight off a pinball table. Whoever walks into it is thrown back the way it came, and a robot you flick
/// into it comes off it harder than it went in.
extension GameController {
    /// It doesn't shoot. Everything that touches it goes at once, and then it needs a moment.
    func tickBumper(_ pad: Combatant, dt: Float) {
        springBack(pad, dt: dt)
        guard pad.cooldown <= 0 else { return }
        let caught = combatants.filter {
            $0.team != pad.team && $0.role == .unit && $0.isTargetable && !$0.isFlying && !$0.inRoom && pad.distance(to: $0) <= pad.stats.range
        }
        guard !caught.isEmpty else { return }
        pad.cooldown = pad.stats.interval
        for c in caught {
            let away = heading(from: pad, to: c)
            kick(pad, away)
            effects.bonk(at: pad.position + away * pad.stats.radius + SIMD3<Float>(0, 0.018, 0), along: away, color: pad.team.color)
            damage(c, pad.stats.damage, from: pad)
            if c.isAlive { throwBack(c, along: away, far: Tuning.bumperThrow * (pad.modded ? Tuning.kickback : 1)) }
        }
        effects.shockwave(at: pad.position, radius: pad.stats.radius + 0.03, color: pad.team.color, life: 0.3)
        play(.bonk, at: pad.position)
    }

    /// Off its feet and back where it came from. The big ones only lose a step.
    private func throwBack(_ c: Combatant, along away: SIMD3<Float>, far: Float) {
        if c.shield { breakShield(c) }
        guard !c.stats.heavy else {
            if !c.isBoss { shove(c, by: away * 0.009) }
            return
        }
        let air = Tuning.bumperAir
        takeOff(c, at: away * (far / air) + SIMD3<Float>(0, Tuning.gravity * air / 2, 0))
        c.thrown = true
    }

    /// A flicked robot on its way past one of your Bumpers: it takes it, and how.
    func ricochet(_ c: Combatant) {
        guard !c.thrown, c.toss == nil, c.position.y < Tuning.bumperHeight else { return }
        guard let pad = combatants.first(where: {
            $0.card == .bumper && $0.team != c.team && $0.isAlive && $0.state != .spawning
                && simd_distance($0.flat, c.flat) < $0.stats.radius + c.stats.radius + 0.006
        }) else { return }
        let away = heading(from: pad, to: c), going = c.velocity.flat, into = simd_dot(going, away)
        // (On its way off it again.)
        guard into < 0 else { return }
        let off = going - 2 * into * away
        c.velocity = simd_normalize(off + away * 0.15) * max(simd_length(going) * Tuning.ricochet, Tuning.ricochetSpeed)
            + SIMD3<Float>(0, max(c.velocity.y, Tuning.ricochetRise), 0)
        c.spin = -c.spin * 1.3
        c.age = 0
        c.bonks += 1
        stats.bonks += 1
        pad.cooldown = max(pad.cooldown, 0.3)
        kick(pad, away)
        let at = pad.position + away * pad.stats.radius + SIMD3<Float>(0, max(0.018, c.position.y + 0.012), 0)
        hitStop(0.05)
        effects.wallop(at: at, along: simd_normalize(c.velocity.flat), color: Palette.gold, side: c.team.color, strong: c.bonks > 1)
        effects.shockwave(at: pad.position, radius: pad.stats.radius + 0.05, color: Palette.gold, life: 0.35)
        play(.bonk, at: pad.position)
        popup(c.bonks == 1 ? "BONK!" : c.bonks == 2 ? "PINBALL!" : "PINBALL ×\(c.bonks)", at: at + SIMD3<Float>(0, 0.035, 0), style: .callout,
              tone: .gold, detail: "+\(Int(Tuning.ricochetEnergy)) energy", life: 0.9)
        winEnergy(Tuning.ricochetEnergy, from: at)
        chargeFist(from: at)
        UserDefaults.standard.set(true, forKey: Prefs.usedBumper)
        damage(c, Tuning.ricochetBlow, from: pad)
    }

    /// From a Bumper to a robot, flat on the board. One right on top of it goes the way it came from: their side.
    private func heading(from pad: Combatant, to c: Combatant) -> SIMD3<Float> {
        let off = (c.position - pad.position).flat, far = simd_length(off)
        return far > 1e-3 ? off / far : SIMD3<Float>(0, 0, pad.team.forward)
    }

    private func kick(_ pad: Combatant, _ away: SIMD3<Float>) {
        pad.kick = (away, 0)
        pad.bleach()
    }

    /// Its cap goes down where it was hit and swings back, more softly each time.
    private func springBack(_ pad: Combatant, dt: Float) {
        guard let kick = pad.kick, let cap = pad.head else { return }
        let age = kick.age + dt, over = age > 0.9
        pad.kick = over ? nil : (kick.way, age)
        let swing = over ? 0 : exp(-5.5 * age) * cos(34 * age)
        cap.orientation = simd_quatf(angle: 0.2 * swing, axis: simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), kick.way)))
        cap.position.y = -0.0036 * abs(swing)
    }
}

extension Models {
    /// The Bumper, and its cap, which moves about where it sits on its spring.
    static func bumper(_ team: Team) -> (root: Entity, head: Entity) {
        let root = Entity(), spring = Entity(), cap = Entity()
        root.name = "bumper"
        cap.name = "bumperCap"
        root.addChild(spring)
        if let art = Art.instance("Bumper", team: team) {
            root.addChild(art)
            hang("BumperCap", of: art, on: spring)
            let parts = Array(spring.children)
            spring.addChild(cap)
            for part in parts { cap.addChild(part, preservingWorldTransform: true) }
        } else {
            spring.position.y = 0.0155
            spring.addChild(cap)
            add(root, cylinder(0.012, 0.02), metal(Palette.steel, roughness: 0.4), at: SIMD3<Float>(0, 0.006, 0))
            add(cap, cylinder(0.01, 0.022), metal(team.color, roughness: 0.3), at: SIMD3<Float>(0, 0.005, 0))
        }
        return (root, cap)
    }
}
