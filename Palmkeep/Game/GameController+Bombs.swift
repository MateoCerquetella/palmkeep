import Foundation
import RealityKit
import UIKit
import simd

extension Tuning {
    /// A bomb going off: to robots in range, and to a turret it walks into.
    static let bombBlast: Float = 150
    static let bombStructure: Float = 220
    static let bombRadius: Float = 0.06
    /// A carrier this far from the nearest building it can blow up starts to flash faster, and from this near you hear it.
    static let bombHurry: Float = 0.25
    static let bombHeard: Float = 0.1
}

/// Bomb carriers: some of their light robots (from the second district) have a charge strapped to their back with a red lamp on
/// it. Let one reach your turret and it blows up on it; flick it and it blows up where it lands, among its own side.
extension GameController {
    /// Share of their light ground robots that carry a bomb (the ones without a shield).
    var bombChance: Float { gauntlet?.twist == .bombRain ? 0.5 : [0, 0.18, 0.25][min(level.district, 2)] }

    /// Where it sits on each robot that can have one: from its chest, on its own axes at the model's size.
    private static let bombSeats: [String: SIMD3<Float>] = [
        "Gunbot": SIMD3<Float>(0, 0.0074, -0.007), "Scrapper": SIMD3<Float>(0, 0.011, -0.0116), "Hazmat": SIMD3<Float>(0, 0.0283, -0.0095),
    ]

    func addBomb(_ c: Combatant) {
        disarm(c)
        c.bomb = true
        let pack = Entity()
        pack.name = "bomb"
        c.visual.addChild(pack)
        c.bombPack = pack
        let seat = c.puppet.flatMap { Self.bombSeats[$0.name] } ?? SIMD3<Float>(0, 0.011, -0.01)
        // (That's where the chest is on a robot that stands still.)
        pack.position = seat + SIMD3<Float>(0, 0.018, 0)
        if let art = Art.instance("BombPack", team: c.team) {
            art.scale = SIMD3<Float>(repeating: 0.85)
            pack.addChild(art)
            c.bombLamp = art.findEntity(named: "BombLamp")
        } else {
            Models.add(pack, Models.sphere(0.0065), Models.metal(Palette.smoke, roughness: 0.4), at: .zero)
            c.bombLamp = Models.add(pack, Models.sphere(0.0026), Models.glow(c.team.color), at: SIMD3<Float>(0, 0.0068, 0))
        }
        c.puppet?.carry(pack, on: "Chest", at: seat)
        lightBomb(c, c.team.color)
        // The tall one's lamp comes up to where its health is.
        if let bar = c.healthBar?.holder { bar.position.y = max(bar.position.y, (seat.y + 0.05) * c.stats.scale) }
    }

    /// Takes its bomb off it.
    func disarm(_ c: Combatant) {
        c.bomb = false
        c.bombPack?.removeFromParent()
        (c.bombPack, c.bombLamp) = (nil, nil)
    }

    /// The glow round its lamp.
    func lightBomb(_ c: Combatant, _ color: UIColor) {
        guard let lamp = c.bombLamp else { return }
        lamp.findEntity(named: "glow")?.removeFromParent()
        let glow = Models.facing(.glow, color, across: 0.05)
        glow.name = "glow"
        lamp.addChild(glow)
    }

    /// Called for every live carrier each frame: its lamp flashes, faster the nearer it is to a building it can blow up, and close by it
    /// beeps. On one it has reached it goes off.
    func tickBomb(_ c: Combatant, dt: Float) {
        guard c.bomb else { return }
        var near: Float = 1
        for other in combatants where other.isStructure && other.team != c.team && other.isAlive { near = min(near, c.distance(to: other)) }
        // Once a second, and never more than three times (more can be bad for people whom flashing lights make ill).
        c.bombClock += dt * (1 + 2 * max(0, 1 - near / Tuning.bombHurry))
        let on = c.bombClock.truncatingRemainder(dividingBy: 1) < 0.5
        if let lamp = c.bombLamp, lamp.isEnabled != on {
            lamp.isEnabled = on
            if on && near < Tuning.bombHeard { play(.bombBeep, at: c.position) }
        }
        if c.state == .attacking, let target = c.target, target.isStructure, target.team != c.team {
            detonate(c, flicked: false)
        }
    }

    /// Flicked: it goes off among its own side. Walked in: on yours.
    func detonate(_ c: Combatant, flicked: Bool) {
        guard c.bomb else { return }
        disarm(c)
        let p = SIMD3<Float>(c.position.x, 0, c.position.z)
        effects.explosion(at: p + SIMD3<Float>(0, 0.012, 0), size: Effects.bomb, color: Palette.red)
        effects.shockwave(at: p + SIMD3<Float>(0, 0.002, 0), radius: Tuning.bombRadius, color: Palette.red, life: 0.4)
        effects.scorch(at: p, radius: Tuning.bombRadius * 0.7)
        rattle(0.6)
        play(.bigExplode, at: p)
        let side = flicked ? c.team : c.team.opponent
        var robots = 0
        for other in combatants where other !== c && other.team == side && other.isTargetable
            && simd_distance(other.flat, SIMD2<Float>(p.x, p.z)) < Tuning.bombRadius + other.stats.radius {
            damage(other, other.isStructure ? Tuning.bombStructure : Tuning.bombBlast, from: nil, team: side.opponent)
            if other.role == .unit { robots += 1 }
        }
        // (Nothing is left of the one that had it on its back.)
        kill(c, by: nil, blown: true)
        if flicked {
            stats.bombTosses += 1
            popup("BOMB TOSS", at: p + SIMD3<Float>(0, 0.05, 0), style: .callout, tone: .gold, detail: robots > 0 ? "×\(robots)" : nil)
            // A big one gets a beat of slow motion to watch it land.
            if robots >= 2 && slowMo.left <= 0 { slowMo = (0.35, 0.35) }
        }
    }
}
