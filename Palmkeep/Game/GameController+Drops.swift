import Foundation
import RealityKit
import UIKit
import simd

/// A supply crate dropped on the midline: pinch it (look at it and pinch, or touch it) and it's
/// yours; otherwise the first robot to reach it claims it for its side. Flicking one of theirs
/// into it sets it off.
@MainActor
final class SupplyDrop {
    let entity: Entity
    /// Board-local spot on the table.
    let spot: SIMD3<Float>
    let lane: Int
    var ground: SIMD2<Float> { SIMD2<Float>(spot.x, spot.z) }
    var age: Float = 0
    var landed = false
    /// The Rogue AI has sent someone for it.
    var contested = false
    var ring: Entity?

    init(entity: Entity, spot: SIMD3<Float>, lane: Int) {
        self.entity = entity
        self.spot = spot
        self.lane = lane
    }
}

extension GameController {
    // MARK: - Flick combos

    /// Counts a ring-out toward the combo; returns its step (1 for a lone one).
    func registerRingOut() -> Int {
        combo = comboTimer > 0 ? combo + 1 : 1
        comboTimer = Tuning.comboWindow
        stats.bestCombo = max(stats.bestCombo, combo)
        return combo
    }

    func tickCombo(dt: Float) {
        guard comboTimer > 0 else { return }
        comboTimer -= dt
        if comboTimer <= 0 { combo = 0 }
    }

    static func comboName(_ step: Int) -> String {
        switch step {
        case 1: return "RING OUT"
        case 2: return "DOUBLE OUT"
        case 3: return "TRIPLE OUT"
        default: return "RAMPAGE ×\(step)"
        }
    }

    // MARK: - Supply drops

    func tickSupply(dt: Float) {
        guard tutorialStep == nil, let board else { return }
        if supply == nil {
            if battleTime >= nextSupply { dropSupply(on: board) }
            return
        }
        guard let crate = supply else { return }
        crate.age += dt
        if !crate.landed {
            // It falls in over the first 0.6 s.
            let k = min(1, crate.age / 0.6)
            crate.entity.position = crate.spot + SIMD3<Float>(0, 0.25 * (1 - k * k), 0)
            if k >= 1 {
                crate.landed = true
                effects.shockwave(at: crate.spot + SIMD3<Float>(0, 0.002, 0), radius: 0.05, color: Palette.gold)
                effects.puff(at: crate.spot, color: Palette.smoke, count: 6, size: 0.004, speed: 0.06)
                play(.thud, at: crate.spot)
            }
            return
        }
        crate.entity.orientation = simd_quatf(angle: sin(crate.age * 2) * 0.08, axis: SIMD3<Float>(0, 1, 0))
        if let ring = crate.ring {
            let pulse = 0.032 + 0.008 * (0.5 + 0.5 * sin(crate.age * 6))
            ring.scale = SIMD3<Float>(pulse, 1, pulse)
        }
        if crate.age >= Tuning.supplyLife {
            effects.puff(at: crate.spot, color: Palette.smoke, count: 8, size: 0.005, speed: 0.05)
            removeSupply()
            return
        }
        // The first robot to walk into it takes it.
        let reach: Float = 0.026
        if let taker = combatants.first(where: {
            $0.role == .unit && $0.isAlive && !$0.isFlying && ($0.state == .moving || $0.state == .attacking)
                && simd_distance($0.flat, crate.ground) < reach + $0.stats.radius
        }) {
            claimSupply(for: taker.team)
        }
    }

    private func dropSupply(on board: Entity) {
        nextSupply = battleTime + Tuning.supplyEvery
        let lane = openLanes.randomElement()!
        let spot = SIMD3<Float>(Layout.lanes[lane], 0, mapLayout == .heights ? 0 : Float.random(in: -0.025...0.025))
        let entity = Entity()
        entity.addChild(Self.supplyCrate())
        // A pulsing gold ring on the table and a beacon of light: it has to read from across the room.
        let ring = Models.add(entity, Models.cylinder(0.0008, 1), Models.glow(Palette.gold, opacity: 0.45), at: SIMD3<Float>(0, 0.0012, 0),
                              scale: SIMD3<Float>(0.032, 1, 0.032))
        ring.name = "supplyRing"
        Models.add(entity, Models.box(0.003, 1, 0.003), Models.glow(Palette.gold, opacity: 0.35), at: SIMD3<Float>(0, 0.09, 0),
                   scale: SIMD3<Float>(1, 0.16, 1))
        entity.name = "supply"
        // Big enough to look at and pinch from your seat.
        Models.interactive(entity, size: SIMD3<Float>(0.045, 0.05, 0.045), center: SIMD3<Float>(0, 0.02, 0))
        entity.position = spot + SIMD3<Float>(0, 0.25, 0)
        board.addChild(entity)
        supply = SupplyDrop(entity: entity, spot: spot, lane: lane)
        supply?.ring = ring
        effects.beamIn(at: spot, color: Palette.gold, radius: 0.016, height: 0.2)
        popup("SUPPLY DROP", at: spot + SIMD3<Float>(0, 0.06, 0), style: .callout, tone: .gold,
              detail: "+\(Int(Tuning.supplyEnergy)) energy · pinch it before their robots get there", life: 3)
        play(.whoosh, at: spot)
    }

    static func supplyCrate() -> Entity {
        let crate = Entity()
        if let art = Art.instance("SupplyCrate") {
            Art.tint(art, to: Palette.gold)
            crate.addChild(art)
        } else {
            Models.add(crate, Models.box(0.034, 0.022, 0.025, corner: 0.002), Models.glow(Palette.gold), at: SIMD3<Float>(0, 0.011, 0))
        }
        crate.scale = SIMD3<Float>(repeating: 1.4)
        return crate
    }

    func claimSupply(for team: Team) {
        guard let crate = supply else { return }
        let top = crate.spot + SIMD3<Float>(0, 0.03, 0)
        if team == .player {
            energy = min(Tuning.maxEnergy, energy + Tuning.supplyEnergy)
            energyShown = Double(energy)
            stats.supplies += 1
            popup("SUPPLY", at: top, style: .callout, tone: .cyan, detail: "+\(Int(Tuning.supplyEnergy)) energy")
            effects.orbs(from: top, to: SIMD3<Float>(0, Layout.trayY, Layout.trayZ), color: Palette.cyan, count: 6)
            play(.coin, at: crate.spot)
        } else {
            ai.energy = min(Tuning.maxEnergy, ai.energy + Tuning.supplyEnergy)
            popup("THEY GOT THE SUPPLY", at: top, style: .callout, tone: .red, detail: "+\(Int(Tuning.supplyEnergy)) energy for them")
            play(.nope, at: crate.spot)
        }
        effects.sparks(at: top, color: team == .player ? Palette.cyan : Palette.red, count: 8)
        removeSupply()
    }

    /// A flicked robot crashing into the crate sets it off.
    func checkCrateHit(_ c: Combatant) {
        guard let crate = supply, crate.landed, c.position.y < 0.05,
              simd_distance(c.flat, crate.ground) < c.stats.radius + 0.018 else { return }
        bombCrate(against: c.team)
    }

    /// Sets the crate off (a flicked robot or a rock hit it): a blast through `side`, and the energy is yours.
    func bombCrate(against side: Team) {
        guard let crate = supply else { return }
        let at = crate.spot + SIMD3<Float>(0, 0.012, 0)
        effects.explosion(at: at, size: 0.05, color: Palette.gold)
        effects.shockwave(at: crate.spot + SIMD3<Float>(0, 0.002, 0), radius: Tuning.supplyBlastRadius, color: Palette.gold)
        effects.scorch(at: crate.spot, radius: Tuning.supplyBlastRadius * 0.6)
        rattle(0.5)
        play(.bigExplode, at: crate.spot)
        for other in combatants where other.team == side && other.isTargetable
            && simd_distance(other.flat, crate.ground) < Tuning.supplyBlastRadius + other.stats.radius {
            damage(other, other.isStructure ? Tuning.supplyBlast * 0.4 : Tuning.supplyBlast, from: nil, team: .player)
        }
        stats.crateBombs += 1
        energy = min(Tuning.maxEnergy, energy + Tuning.supplyEnergy)
        energyShown = Double(energy)
        popup("CRATE BOMB!", at: at + SIMD3<Float>(0, 0.04, 0), style: .callout, tone: .gold, detail: "+\(Int(Tuning.supplyEnergy)) energy")
        removeSupply()
    }

    func removeSupply() {
        supply?.entity.removeFromParent()
        supply = nil
    }
}
