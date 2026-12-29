import Foundation
import RealityKit
import UIKit
import simd

extension Tuning {
    /// Seconds a hacked robot fights for you at card level 1; each level adds one.
    static let hackTime: Float = 7
}

/// The Hack card: their biggest robot in range (not the boss) switches sides for a few seconds,
/// turns round and fights for you, then reboots. A hacked bomb carrier walks its bomb to their turret.
extension GameController {
    func hack(at p: SIMD3<Float>, radius: Float, for team: Team, cardLevel: Int) {
        let spot = SIMD2<Float>(p.x, p.z)
        effects.shockwave(at: SIMD3<Float>(p.x, 0.002, p.z), radius: radius, color: Palette.magenta, life: 0.45)
        effects.sparks(at: p + SIMD3<Float>(0, 0.01, 0), color: Palette.magenta, count: 10, speed: 0.12)
        play(.zap, at: p)
        let victim = combatants.filter {
            $0.team != team && $0.role == .unit && $0.isTargetable && !$0.isBoss && $0.hackedFrom == nil
                && simd_distance($0.flat, spot) < radius + $0.stats.radius
        }.max { $0.maxHP < $1.maxHP }
        guard let victim else {
            popup("NO SIGNAL", at: p + SIMD3<Float>(0, 0.03, 0), style: .callout, tone: .magenta, detail: "nothing to hack there", life: 1)
            return
        }
        victim.hackedFrom = victim.team
        victim.team = team
        victim.hackTime = Tuning.hackTime + Float(max(cardLevel - 1, 0))
        if cardLevel >= CardKind.modLevel {
            // Rewire: longer, and it hits harder while it's yours.
            victim.hackTime += Tuning.rewireTime
            victim.hackBoost = Tuning.rewireBoost
            victim.stats.damage *= Tuning.rewireBoost
        }
        victim.target = nil
        if victim.state == .attacking { setState(victim, .moving) }
        // It wears its new side's colour, and stands in the hack's light.
        dress(victim)
        let glow = Models.pool(Palette.magenta, radius: victim.stats.radius * 2 + 0.008)
        glow.name = "hacked"
        victim.entity.addChild(glow)
        victim.hackGlow = glow
        effects.stunSparks(at: victim.aimPoint, color: Palette.magenta)
        stats.hacks += 1
        popup("HACKED", at: victim.aimPoint + SIMD3<Float>(0, 0.04, 0), style: .callout, tone: .magenta,
              detail: "\(victim.card?.title(for: victim.hackedFrom ?? .enemy) ?? "Robot") for \(Int(victim.hackTime)) s")
    }

    /// Paints a robot in the colour of the side it's on (or `side`): gold if it's an elite of theirs.
    func dress(_ c: Combatant, as side: Team? = nil) {
        let side = side ?? c.team
        Art.tint(c.visual, to: c.elite && side == .enemy ? Palette.gold : side.color)
    }

    func tickHack(_ c: Combatant, dt: Float) {
        c.hackTime -= dt
        if let glow = c.hackGlow {
            // It flickers in its last two seconds, and its own colour shows through.
            let on = c.hackTime > 2 || Int(c.hackTime * 8) % 2 == 0
            if glow.isEnabled != on {
                glow.isEnabled = on
                dress(c, as: on ? c.team : c.hackedFrom)
            }
            if Int(c.hackTime * 1.5) != Int((c.hackTime + dt) * 1.5) { effects.stunSparks(at: c.aimPoint, color: Palette.magenta) }
        }
        guard c.hackTime <= 0, let home = c.hackedFrom else { return }
        c.team = home
        c.hackedFrom = nil
        c.stats.damage /= c.hackBoost
        c.hackBoost = 1
        c.target = nil
        c.hackGlow?.removeFromParent()
        c.hackGlow = nil
        dress(c)
        if c.state == .attacking { setState(c, .moving) }
        effects.sparks(at: c.aimPoint, color: Palette.red, count: 6, speed: 0.1)
        popup("REBOOTED", at: c.aimPoint + SIMD3<Float>(0, 0.03, 0), style: .callout, tone: .red, life: 0.9)
    }
}
