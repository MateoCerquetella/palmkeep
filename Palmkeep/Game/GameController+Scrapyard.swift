import Foundation
import RealityKit
import UIKit
import simd

/// The floor is the scrapyard: robots you flick off the table fall all the way to your real
/// floor. Most break apart there. From the second district a tough one sometimes survives,
/// crosses the floor to the table and climbs back up the side, so finish it with another flick
/// (or a look and a pinch) before it gets back on the board. A second fall always finishes it.
extension Tuning {
    /// Board units a second, up the side of the table.
    static let climbSpeed: Float = 0.14
    /// Board units a second, scrambling across the floor to the table.
    static let scrambleSpeed: Float = 0.1
    /// Climbs back on this hurt (share of its health).
    static let climbToll: Float = 0.3
}

extension GameController {
    /// Share of their robots that survive a fall, per district (elites always do).
    var fallSurvival: Float {
        if lab { return labClimbBack ? 1 : 0 }
        return [0, 0.3, 0.45][min(max(level.district, 0), 2)]
    }

    /// Rolled as a robot goes over the edge.
    func survivesFall(_ c: Combatant) -> Bool {
        guard tutorialStep == nil, c.role == .unit, c.team == .enemy, !c.isFlying, !c.survivedFall, !c.pitDrop,
              level.district >= 1 else { return false }
        return c.elite || Float.random(in: 0..<1) < fallSurvival
    }

    /// A robot that went over the edge, falling into the room.
    func updateFall(_ c: Combatant) {
        if c.pitDrop {
            // Down the pit: gone into the dark under the board.
            if c.position.y < -0.08 { kill(c, by: nil) }
            return
        }
        // Still over the real table: it comes down on the tabletop beside the board (the slab's
        // underside is a slab's thickness below the deck).
        let ground = overTable(c.position) ? -Slab.thickness : room.floorY
        guard c.position.y <= ground else { return }
        c.position.y = ground
        if c.toughFall {
            startClimb(c)
            return
        }
        // Smashed on your floor (or your tabletop).
        let at = c.position + SIMD3<Float>(0, 0.01, 0)
        effects.explosion(at: at, size: 0.01 * c.stats.scale, color: c.team.color)
        effects.debris(at: at, color: c.team.color, count: 6, size: 0.005 * c.stats.scale)
        effects.puff(at: c.position, color: Palette.smoke, count: 4, size: 0.006, speed: 0.05)
        play(.explode, at: c.position)
        roomStats.scrapped += 1
        kill(c, by: nil)
    }

    private func startClimb(_ c: Combatant) {
        c.toughFall = false
        c.survivedFall = true
        c.velocity = .zero
        c.visual.orientation = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
        if c.position.y < 0 {
            // On the floor: to the foot of the table's nearest edge.
            let edge = tableEdge(near: c.position)
            var out = (c.position - edge).flat
            out = simd_length(out) > 1e-4 ? simd_normalize(out) : SIMD3<Float>(0, 0, -1)
            c.climbTo = SIMD3<Float>(edge.x, c.position.y, edge.z) + out * 0.008
        } else {
            // On the tabletop: straight back to the board.
            c.climbTo = edgePoint(near: c.position)
        }
        c.hp = max(1, c.hp - c.maxHP * Tuning.climbToll)
        setState(c, .climbing)
        effects.puff(at: c.position, color: Palette.smoke, count: 6, size: 0.008, speed: 0.06)
        play(.thud, at: c.position)
        popup("IT'S CLIMBING BACK", at: edgePoint(near: c.position) + SIMD3<Float>(0, 0.04, 0), style: .callout, tone: .red,
              detail: "FLICK IT AGAIN", life: 2.2)
    }

    /// Across the floor to the foot of the table, up its side, over the tabletop to the board and
    /// back on, a little dazed.
    func updateClimber(_ c: Combatant, dt: Float) {
        guard let foot = c.climbTo else {
            setState(c, .moving)
            return
        }
        let gap = (foot - c.position).flat
        if c.position.y <= foot.y + 0.001 && simd_length(gap) > 0.003 {
            let step = min(simd_length(gap), max(c.stats.speed * 1.5, Tuning.scrambleSpeed) * dt)
            c.position += simd_normalize(gap) * step
            face(c, toward: foot, rate: 10 * dt)
            return
        }
        let board = edgePoint(near: c.position)
        if c.position.y < 0 {
            // Up the side of the table.
            face(c, toward: board, rate: 10 * dt)
            c.position.y = min(0, c.position.y + Tuning.climbSpeed * dt)
            if c.position.y < 0 { return }
        }
        // On the tabletop: if the board isn't right here, walk over to it first.
        if simd_length((board - c.position).flat) > 0.01 {
            c.climbTo = board
            return
        }
        var inward = (SIMD3<Float>.zero - board).flat
        inward = simd_length(inward) > 1e-4 ? simd_normalize(inward) : SIMD3<Float>(0, 0, 1)
        c.position = board + inward * 0.014
        c.climbTo = nil
        c.stun = 0.4
        setState(c, .stunned)
        roomStats.climbed += 1
        effects.puff(at: c.position, color: Palette.smoke, count: 3, size: 0.003, speed: 0.04)
        play(.thud, at: c.position)
    }
}
