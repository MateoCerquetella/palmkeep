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
    /// The grappling hook: winding up the throw, the hook's flight, the tug to test it, the hop
    /// over the lip (seconds).
    static let hookAim: Float = 0.55
    static let hookFlight: Float = 0.4
    static let hookTug: Float = 0.3
    static let mantleTime: Float = 0.32
    /// Reeling up the cable (board units a second); the whole zip takes 0.6 to 1.6 s.
    static let zipSpeed: Float = 0.3
}

/// The grappling hook a robot on your floor throws at the table's lip to climb back: the claw,
/// its cable, where it bit, and how far through the climb it is.
@MainActor
final class ClimbHook {
    enum Phase { case aim, flight, tug, zip, mantle }
    let root: Entity
    let claw: Entity
    let cable: Entity
    /// Where the claw bites: on the lip of the table (or the board).
    let anchor: SIMD3<Float>
    /// Where the robot stands, at the foot of the edge.
    let base: SIMD3<Float>
    /// Into the table from the edge, level.
    let inward: SIMD3<Float>
    var phase: Phase = .aim
    var time: Float = 0
    let zipTime: Float

    init(root: Entity, claw: Entity, cable: Entity, anchor: SIMD3<Float>, base: SIMD3<Float>, inward: SIMD3<Float>) {
        self.root = root
        self.claw = claw
        self.cable = cable
        self.anchor = anchor
        self.base = base
        self.inward = inward
        zipTime = min(1.6, max(0.6, (anchor.y - base.y) / Tuning.zipSpeed))
    }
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
        let ground = groundY(at: c.position)
        guard c.position.y <= ground else { return }
        c.position.y = ground
        // (Past the table a floating board hangs over, it's too far to climb.)
        if c.toughFall, room.below.map({ Room.inside($0, c.position) }) ?? true {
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
        if c.position.y < lipY - 0.002 {
            // On the floor: to the foot of the table's nearest edge.
            let edge = tableEdge(near: c.position)
            var out = (c.position - edge).flat
            out = simd_length(out) > 1e-4 ? simd_normalize(out) : SIMD3<Float>(0, 0, -1)
            let foot = edge + out * 0.008
            c.climbTo = SIMD3<Float>(foot.x, groundY(at: foot + out * 0.002), foot.z)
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
        let below = c.position.y < lipY - 0.002
        if c.hook == nil && (below || c.position.y <= foot.y + 0.001) && simd_length(gap) > 0.003 {
            let step = min(simd_length(gap), max(c.stats.speed * 1.5, Tuning.scrambleSpeed) * dt)
            c.position += simd_normalize(gap) * step
            if below { c.position.y = groundY(at: c.position) }
            face(c, toward: foot, rate: 10 * dt)
            return
        }
        let board = edgePoint(near: c.position)
        if c.position.y < lipY - 0.002 || c.hook != nil {
            // At the foot of the table: throw the hook up and reel in.
            if c.hook == nil { throwHook(c) }
            if !updateHook(c, dt: dt) { return }
        }
        // On the tabletop: if the board isn't right here, walk over to it first.
        if simd_length((board - c.position).flat) > 0.01 {
            c.climbTo = board
            return
        }
        var inward = (SIMD3<Float>.zero - board).flat
        inward = simd_length(inward) > 1e-4 ? simd_normalize(inward) : SIMD3<Float>(0, 0, 1)
        // Up the slab's edge and onto the deck in a hop.
        if c.position.y < -0.001 || c.hop != nil {
            let t = (c.hop ?? 0) + dt
            c.hop = t
            let k = min(1, t / Tuning.mantleTime)
            face(c, toward: board + inward, rate: 12 * dt)
            let from = SIMD3<Float>(board.x, lipY, board.z) - inward * 0.006
            let to = board + inward * 0.014
            c.position = from * (1 - k) + to * k + SIMD3<Float>(0, 0.014 * sin(k * .pi), 0)
            if k < 1 { return }
            c.hop = nil
        }
        c.position = board + inward * 0.014
        c.climbTo = nil
        c.stun = 0.4
        setState(c, .stunned)
        roomStats.climbed += 1
        effects.puff(at: c.position, color: Palette.smoke, count: 3, size: 0.003, speed: 0.04)
        play(.thud, at: c.position)
    }
}

// MARK: - The grappling hook

extension GameController {
    /// The height robots climb to: the real tabletop beside the board, or the board's own deck.
    var lipY: Float { room.table != nil ? -deckLift : 0 }

    /// The robot squares up to the edge and winds up the throw.
    func throwHook(_ c: Combatant) {
        guard let board else { return }
        let edge = tableEdge(near: c.position)
        var inward = (edge - c.position).flat
        inward = simd_length(inward) > 1e-4 ? simd_normalize(inward) : SIMD3<Float>(0, 0, 1)
        let anchor = SIMD3<Float>(edge.x, lipY + 0.002, edge.z) + inward * 0.003
        let made = Models.climbHook()
        board.addChild(made.root)
        c.hook = ClimbHook(root: made.root, claw: made.claw, cable: made.cable, anchor: anchor, base: c.position, inward: inward)
        place(made.claw, at: hand(of: c), pointing: SIMD3<Float>(0, 1, 0))
        made.cable.isEnabled = false
        play(.cardLift, at: c.position)
    }

    /// Where a robot holds the hook and the cable: in front of its chest.
    func hand(of c: Combatant) -> SIMD3<Float> {
        let ahead = c.entity.orientation.act(SIMD3<Float>(0, 0, 1))
        return c.position + SIMD3<Float>(0, 0.03 * c.stats.scale, 0) + ahead * 0.006 * c.stats.scale
    }

    /// Runs the hook's throw, the bite, the zip up the cable and the hop over the lip. True once the
    /// robot stands on the lip and the hook is stowed.
    func updateHook(_ c: Combatant, dt: Float) -> Bool {
        guard let hook = c.hook else { return true }
        hook.time += dt
        let holdAt = hand(of: c)
        switch hook.phase {
        case .aim:
            face(c, toward: hook.anchor, rate: 14 * dt)
            // Swinging the hook round before the throw.
            let a = hook.time * 16
            let swing = c.entity.orientation.act(SIMD3<Float>(cos(a) * 0.012, 0.012 + sin(a) * 0.004, sin(a) * 0.012))
            place(hook.claw, at: holdAt + swing * c.stats.scale, pointing: swing)
            if hook.time >= Tuning.hookAim {
                hook.phase = .flight
                hook.time = 0
                hook.cable.isEnabled = true
                play(.whoosh, at: c.position)
            }
        case .flight:
            let k = min(1, hook.time / Tuning.hookFlight)
            let rise = max(0.05, (hook.anchor.y - holdAt.y) * 0.25)
            let p = holdAt * (1 - k) + hook.anchor * k + SIMD3<Float>(0, rise * 4 * k * (1 - k), 0)
            let ahead = hook.anchor - p + SIMD3<Float>(0, rise * (1 - 2 * k), 0)
            place(hook.claw, at: p, pointing: ahead)
            span(hook.cable, from: holdAt, to: p)
            if k >= 1 {
                hook.phase = .tug
                hook.time = 0
                place(hook.claw, at: hook.anchor, pointing: hook.inward - SIMD3<Float>(0, 0.6, 0))
                effects.sparks(at: hook.anchor, color: Palette.orange, count: 5, speed: 0.12)
                play(.hit, at: hook.anchor)
            }
        case .tug:
            // A sharp pull to test it: the robot leans back on the cable.
            let lean = sin(min(1, hook.time / Tuning.hookTug) * .pi) * 0.35
            c.visual.orientation = simd_quatf(angle: -lean, axis: SIMD3<Float>(1, 0, 0))
            span(hook.cable, from: holdAt, to: hook.anchor)
            if hook.time >= Tuning.hookTug {
                hook.phase = .zip
                hook.time = 0
                play(.drill, at: c.position)
            }
        case .zip:
            // Reeled up fast, easing in at the top, feet against the side.
            let k = min(1, hook.time / hook.zipTime)
            let eased = k * k * (3 - 2 * k)
            let top = hook.anchor.y - 0.032 * c.stats.scale
            c.position.y = hook.base.y + (top - hook.base.y) * eased
            c.visual.orientation = simd_quatf(angle: -0.3, axis: SIMD3<Float>(1, 0, 0))
            span(hook.cable, from: hand(of: c), to: hook.anchor)
            if k >= 1 {
                hook.phase = .mantle
                hook.time = 0
            }
        case .mantle:
            // Hands on the lip, a kick, and over.
            let k = min(1, hook.time / Tuning.mantleTime)
            let from = SIMD3<Float>(hook.base.x, hook.anchor.y - 0.032 * c.stats.scale, hook.base.z)
            let to = SIMD3<Float>(hook.anchor.x, lipY, hook.anchor.z) + hook.inward * 0.012
            c.position = from * (1 - k) + to * k + SIMD3<Float>(0, 0.04 * c.stats.scale * sin(k * .pi * 0.5) * (1 - k * 0.5), 0)
            if k >= 1 { c.position.y = lipY }
            c.visual.orientation = simd_quatf(angle: 0.4 * sin(k * .pi), axis: SIMD3<Float>(1, 0, 0))
            // The cable reels back into the robot's arm.
            let reel = hook.anchor * (1 - k) + hand(of: c) * k
            place(hook.claw, at: reel, pointing: hook.inward)
            span(hook.cable, from: hand(of: c), to: reel)
            if k >= 1 {
                stowHook(c)
                effects.puff(at: c.position, color: Palette.smoke, count: 3, size: 0.004, speed: 0.04)
                play(.thud, at: c.position)
                return true
            }
        }
        return false
    }

    func stowHook(_ c: Combatant) {
        c.hook?.root.removeFromParent()
        c.hook = nil
        c.visual.orientation = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
    }

    /// Points the claw's tip (+Y) along `dir`, at `p`.
    private func place(_ e: Entity, at p: SIMD3<Float>, pointing dir: SIMD3<Float>) {
        e.position = p
        e.orientation = Self.turn(SIMD3<Float>(0, 1, 0), to: dir)
    }

    /// Stretches a unit-length cable (along +Y) between two points.
    private func span(_ cable: Entity, from a: SIMD3<Float>, to b: SIMD3<Float>) {
        let d = b - a
        let length = simd_length(d)
        cable.isEnabled = length > 1e-4
        guard length > 1e-4 else { return }
        cable.position = (a + b) / 2
        cable.orientation = Self.turn(SIMD3<Float>(0, 1, 0), to: d)
        cable.scale = SIMD3<Float>(1, length, 1)
    }

    /// The shortest rotation taking direction `a` onto `b`.
    static func turn(_ a: SIMD3<Float>, to b: SIMD3<Float>) -> simd_quatf {
        guard simd_length(b) > 1e-5 else { return simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0)) }
        let u = simd_normalize(a), v = simd_normalize(b)
        let axis = simd_cross(u, v)
        let dot = max(-1, min(1, simd_dot(u, v)))
        if simd_length(axis) < 1e-5 {
            return dot > 0 ? simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0)) : simd_quatf(angle: .pi, axis: SIMD3<Float>(1, 0, 0))
        }
        return simd_quatf(angle: acos(dot), axis: simd_normalize(axis))
    }
}

extension Models {
    /// A three-pronged grappling claw and its cable. The claw's tip points along +Y; the cable is
    /// a unit length along +Y, stretched between two points each frame.
    static func climbHook() -> (root: Entity, claw: Entity, cable: Entity) {
        let root = Entity()
        root.name = "climbHook"
        let steel = metal(UIColor(red: 0.32, green: 0.34, blue: 0.38, alpha: 1), roughness: 0.3, metallic: 0.9)
        let claw = Entity()
        add(claw, cylinder(0.006, 0.0014), steel, at: SIMD3<Float>(0, -0.002, 0))
        add(claw, sphere(0.0012), glow(Palette.red), at: SIMD3<Float>(0, -0.0055, 0))
        for k in 0..<3 {
            let a = Float(k) / 3 * 2 * .pi
            let out = SIMD3<Float>(cos(a), 0, sin(a))
            // Each prong flares out, then hooks back down.
            let tilt = simd_quatf(angle: 0.7, axis: simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), out)))
            add(claw, box(0.0011, 0.0055, 0.0011), steel, at: out * 0.0016 + SIMD3<Float>(0, 0.0022, 0), rotation: tilt)
            let back = simd_quatf(angle: 2.4, axis: simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), out)))
            add(claw, box(0.0011, 0.003, 0.0011), steel, at: out * 0.0042 + SIMD3<Float>(0, 0.0038, 0), rotation: back)
        }
        root.addChild(claw)
        let cable = add(root, cylinder(1, 0.0006), matte(UIColor(red: 0.08, green: 0.08, blue: 0.09, alpha: 1), roughness: 0.6), at: .zero)
        return (root, claw, cable)
    }
}
