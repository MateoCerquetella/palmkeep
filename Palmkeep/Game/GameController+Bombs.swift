import Foundation
import RealityKit
import UIKit
import simd

extension Tuning {
    /// A bomb going off: to robots in range, and to a turret it walks into.
    static let bombBlast: Float = 150
    static let bombStructure: Float = 220
    static let bombRadius: Float = 0.06
}

/// Bomb carriers: some of their light robots (from the second district) carry a charge with a
/// blinking light. Let one reach your turret and it blows up on it; flick it and it blows up
/// where it lands, among its own side.
extension GameController {
    /// Share of their light ground robots that carry a bomb (the ones without a shield).
    var bombChance: Float { gauntlet?.twist == .bombRain ? 0.5 : [0, 0.18, 0.25][min(level.district, 2)] }

    func addBomb(_ c: Combatant) {
        c.bomb = true
        let pack = Entity()
        pack.name = "bomb"
        // A dark charge on its back, a red light on top.
        let h = 0.05 * c.stats.scale
        Models.add(pack, Models.sphere(1), Models.metal(UIColor(red: 0.08, green: 0.08, blue: 0.09, alpha: 1), roughness: 0.4, metallic: 0.6),
                   at: SIMD3<Float>(0, h * 0.62, -c.stats.radius * 0.7), scale: SIMD3<Float>(repeating: 0.0065))
        let light = Models.add(pack, Models.sphere(1), Models.glow(Palette.red), at: SIMD3<Float>(0, h * 0.62 + 0.0068, -c.stats.radius * 0.7),
                               scale: SIMD3<Float>(repeating: 0.0026))
        c.visual.addChild(pack)
        c.bombLight = light
    }

    /// Called for every live carrier each frame: blinks, and goes off on a turret it reached.
    func tickBomb(_ c: Combatant) {
        guard c.bomb else { return }
        // Faster as it closes in on something to blow up.
        let rate: Float = c.state == .attacking ? 10 : 4
        let on = Int(c.age * rate) % 2 == 0
        if let light = c.bombLight, light.isEnabled != on { light.isEnabled = on }
        if c.state == .attacking, let target = c.target, target.isStructure, target.team != c.team {
            detonate(c, flicked: false)
        }
    }

    /// Flicked: it goes off among its own side. Walked in: on yours.
    func detonate(_ c: Combatant, flicked: Bool) {
        guard c.bomb else { return }
        c.bomb = false
        c.bombLight = nil
        let p = SIMD3<Float>(c.position.x, 0, c.position.z)
        effects.explosion(at: p + SIMD3<Float>(0, 0.012, 0), size: 0.05, color: Palette.red)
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
        kill(c, by: nil)
        if flicked {
            stats.bombTosses += 1
            popup("BOMB TOSS", at: p + SIMD3<Float>(0, 0.05, 0), style: .callout, tone: .gold, detail: robots > 0 ? "×\(robots)" : nil)
            // A big one gets a beat of slow motion to watch it land.
            if robots >= 2 && slowMo.left <= 0 { slowMo = (0.35, 0.35) }
        }
    }
}
