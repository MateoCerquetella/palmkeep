import Foundation
import RealityKit
import UIKit
import simd

extension Tuning {
    /// Battering Ram: the crusher's first blow on each building.
    static let ramMultiplier: Float = 3
    /// Quake: the titan's stomp.
    static let quakeRadius: Float = 0.05
    static let quakeStun: Float = 1
    /// Napalm: seconds burning, and the burn's damage per second as a share of a flame hit.
    static let napalmTime: Float = 3
    static let napalmShare: Float = 0.6
    /// Overclock: extra seconds a turret lasts.
    static let overclockTime: Float = 15
    /// Aftershock: the orbital's second beam.
    static let aftershockDelay: Float = 0.6
    static let aftershockShare: Float = 0.5
    /// Overload: the EMP's radius and extra stun.
    static let overloadRadius: Float = 1.25
    static let overloadStun: Float = 1
    /// Rewire: a hacked robot's extra seconds and damage.
    static let rewireTime: Float = 2
    static let rewireBoost: Float = 1.5
    /// Scrap Bombs and Payload: what a scrapper and a drone leave behind.
    static let scrapBombRadius: Float = 0.022
    static let payloadRadius: Float = 0.03
}

/// Card mods (CardKind.mod): from level 3 a card does something new. A modded robot wears a gold
/// ring, and each mod has its own moment on the board.
extension GameController {
    /// The gold pulse a mod makes when it goes off.
    func modFlash(at p: SIMD3<Float>, radius: Float) {
        effects.shockwave(at: SIMD3<Float>(p.x, 0.002, p.z), radius: radius, color: Palette.gold, life: 0.4)
    }

    /// Quake: the titan's third blow stuns the robots around it.
    func quake(_ c: Combatant) {
        modFlash(at: c.position, radius: Tuning.quakeRadius)
        effects.puff(at: c.position + SIMD3<Float>(0, 0.003, 0), color: Palette.smoke, count: 6, size: 0.005, speed: 0.07)
        play(.thud, at: c.position)
        for other in combatants where other.team != c.team && other.role == .unit && other.isTargetable && !other.isFlying {
            guard simd_distance(other.flat, c.flat) <= Tuning.quakeRadius + other.stats.radius else { continue }
            other.stun = max(other.stun, Tuning.quakeStun)
            other.target = nil
            setState(other, .stunned)
        }
    }

    /// Napalm: a quarter-second tick of burning.
    func tickBurn(_ c: Combatant, dt: Float) {
        let before = c.burn
        c.burn -= dt
        if Int(before * 4) != Int(max(c.burn, 0) * 4) {
            effects.puff(at: c.aimPoint, color: Palette.orange, count: 2, size: 0.003, speed: 0.05, life: 0.4)
            damage(c, c.burnDPS * 0.25, from: nil, team: c.team.opponent)
        }
        if c.burn <= 0 {
            c.burn = 0
            c.burnDPS = 0
        }
    }

    /// What a modded robot does as it's destroyed on the board.
    func lastWords(_ c: Combatant) {
        let p = c.position
        switch c.card {
        case .scrappers:
            // Scrap Bombs.
            effects.explosion(at: p + SIMD3<Float>(0, 0.006, 0), size: 0.009, color: Palette.gold)
            splash(at: p, radius: Tuning.scrapBombRadius, damage: c.stats.damage * 2.5, team: c.team, except: nil,
                   airToo: false, structureShare: 0.5)
        case .drones:
            // Payload: the bomb falls to the deck and goes off there.
            effects.explosion(at: p + SIMD3<Float>(0, 0.004, 0), size: 0.012, color: Palette.gold)
            modFlash(at: p, radius: Tuning.payloadRadius)
            splash(at: p, radius: Tuning.payloadRadius, damage: c.stats.damage * 5, team: c.team, except: nil,
                   airToo: false, structureShare: 0.5)
            play(.explode, at: p)
        case .mech:
            // Eject: the pilot jumps out and fights on.
            let toughness = c.team == .enemy ? level.toughness : playerToughness
            let pilot = spawn(.troopers, team: c.team, at: p, cardLevel: c.cardLevel, toughness: toughness, count: 1, fromRoom: true)
            if !pilot.isEmpty {
                effects.sparks(at: p + SIMD3<Float>(0, 0.02, 0), color: Palette.gold, count: 8, speed: 0.12)
                modFlash(at: p, radius: 0.02)
                play(.whoosh, at: p)
            }
        default:
            break
        }
    }
}

extension Models {
    /// The gold band a modded robot stands on in place of its team ring (and a modded turret on).
    static func modRing(radius: Float) -> Entity {
        let ring = Entity()
        ring.name = "modRing"
        add(ring, modRingMesh, glow(Palette.gold), at: .zero, scale: SIMD3<Float>(radius, 1, radius))
        ring.position.y = 0.0009
        return ring
    }

    /// Bolder than a team ring.
    static let modRingMesh: MeshResource = annulus(inner: 0.7, outer: 1.0, segments: 32, name: "modRing")
}
