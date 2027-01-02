import Foundation
import RealityKit
import UIKit
import simd

extension Tuning {
    /// The Magnet: how long it takes to come on and how long it pulls, how fast a robot slides to it, and the share of that a
    /// heavy one feels while it goes on with what it was doing.
    static let magnetWake: Float = 0.35
    static let magnetTime: Float = 2.6
    static let magnetPull: Float = 0.085
    static let magnetHeavy: Float = 0.35
    /// Discharge (the mod): how much further it reaches, and the shock as it lets go.
    static let dischargeReach: Float = 1.2
    static let dischargeDamage: Float = 60
    static let dischargeStun: Float = 1
}

/// The Magnet card at work.
@MainActor
final class Magnet {
    let team: Team
    let root: Entity
    /// The hoop round its coil.
    let ring: Entity
    let reach: Float
    let level: Int
    var age: Float = 0
    /// Robots that have got to it (each clangs once), and what's left of the moment it takes to go.
    var stuck: Set<Int> = []
    var fade: Float?

    var modded: Bool { level >= CardKind.modLevel }
    /// The lamp on top, where its arcs come from.
    var crown: SIMD3<Float> { root.position + SIMD3<Float>(0, 0.034, 0) }

    init(team: Team, root: Entity, ring: Entity, reach: Float, level: Int) {
        self.team = team
        self.root = root
        self.ring = ring
        self.reach = reach
        self.level = level
    }
}

/// It drags every light robot of theirs in reach across the board to itself, whatever's in between: a pile, just right for your
/// finger, or a fall if there's a hole on the way.
extension GameController {
    func placeMagnet(team: Team, at p: SIMD3<Float>, cardLevel: Int) {
        guard let board else { return }
        let made = Models.magnet(team)
        made.root.position = landing(CardKind.magnet.stats, 0, of: 1, at: p)
        made.root.addChild(Models.shade(0.056, 0.056))
        board.addChild(made.root)
        let magnet = Magnet(team: team, root: made.root, ring: made.ring, reach: Self.reach(of: .magnet, level: cardLevel), level: cardLevel)
        magnets.append(magnet)
        effects.beamIn(at: made.root.position, color: team.color, radius: 0.024, height: 0.1)
        play(.magnet, at: made.root.position)
        if team == .player && !Prefs.bool(Prefs.usedMagnet, default: false) {
            remind(.flick, "MAGNET", "Flick one of the pile into the rest.", life: Tuning.magnetWake + Tuning.magnetTime + 1)
        }
    }

    /// How far a spell reaches at a card level, its mod counted in.
    static func reach(of spell: CardKind, level: Int) -> Float {
        let more: Float = level < CardKind.modLevel ? 1 : spell == .magnet ? Tuning.dischargeReach : spell == .emp ? Tuning.overloadRadius : 1
        return spell.spell.radius * more
    }

    func updateMagnets(dt: Float) {
        guard !magnets.isEmpty else { return }
        for c in combatants where c.pull != .zero { c.pull = .zero }
        for magnet in magnets { tick(magnet, dt: dt) }
        magnets.removeAll { magnet in
            guard let fade = magnet.fade, fade <= 0 else { return false }
            magnet.root.removeFromParent()
            return true
        }
    }

    private func tick(_ magnet: Magnet, dt: Float) {
        magnet.age += dt
        let on = magnet.age - Tuning.magnetWake
        // It spins up, and runs down when it's done.
        let speed = magnet.fade.map { $0 / 0.3 } ?? min(max(on / 0.5, 0), 1)
        magnet.ring.orientation = yawRotation(14 * speed * dt) * magnet.ring.orientation
        if let fade = magnet.fade {
            magnet.fade = fade - dt
            magnet.root.scale = SIMD3<Float>(repeating: max(fade / 0.3, 0.01))
            return
        }
        guard on > 0 else { return }
        guard on < Tuning.magnetTime else {
            letGo(magnet)
            return
        }
        // (The first pulse as it comes on, then two and a half a second.)
        if on <= dt || beats(2.5, on, dt) { effects.pull(to: magnet.root.position, reach: magnet.reach, color: magnet.team.color) }
        let caught = held(by: magnet)
        for c in caught { drag(c, to: magnet, dt: dt) }
        if beats(6, on, dt), let one = caught.filter({ !$0.stats.heavy && $0.isAlive && $0.state != .falling }).randomElement() {
            effects.bolt(from: magnet.crown, to: one.aimPoint, color: magnet.team.color, strikes: 1)
        }
    }

    /// Whoever it has in reach right now. Nothing moves a boss.
    private func held(by magnet: Magnet) -> [Combatant] {
        combatants.filter {
            $0.team != magnet.team && $0.role == .unit && $0.isTargetable && !$0.isBoss && !$0.inRoom
                && simd_distance($0.flat, magnet.root.position.xz) < magnet.reach + $0.stats.radius
        }
    }

    private func drag(_ c: Combatant, to magnet: Magnet, dt: Float) {
        let off = (magnet.root.position - c.position).flat, far = simd_length(off)
        let way = far > 1e-4 ? off / far : SIMD3<Float>(0, 0, 1)
        let left = max(0, far - CardKind.magnet.stats.radius - c.stats.radius - 0.002)
        if c.stats.heavy {
            // Its feet stay under it: it walks on, and gets nowhere.
            let p = c.position + way * min(left, Tuning.magnetPull * Tuning.magnetHeavy * dt)
            c.position = c.isFlying ? p : avoidPits(p, radius: c.stats.radius)
            return
        }
        c.pull = way
        c.stun = max(c.stun, 0.12)
        c.target = nil
        setState(c, .stunned)
        // It struggles to get away from it.
        face(c, toward: c.position - way, rate: 7 * dt)
        c.position += way * min(left, Tuning.magnetPull * dt)
        if !c.isFlying && inPit(c.position) {
            c.pull = .zero
            dropIntoPit(c)
        } else if left < 0.006, magnet.stuck.insert(c.id).inserted {
            effects.impact(at: c.aimPoint, color: magnet.team.color)
            play(.clang, at: c.position)
        }
    }

    private func letGo(_ magnet: Magnet) {
        magnet.fade = 0.3
        let at = magnet.root.position
        guard magnet.modded else {
            effects.shockwave(at: at, radius: 0.05, color: magnet.team.color, life: 0.3)
            return
        }
        // Discharge.
        let caught = held(by: magnet)
        effects.shock(at: magnet.crown, radius: 0.05, color: magnet.team.color, to: caught.prefix(8).map(\.aimPoint))
        modFlash(at: at, radius: magnet.reach)
        play(.shockHit, at: at)
        let boost = Tuning.levelBoost(magnet.level) * (magnet.team == .enemy ? level.toughness : playerSpellBoost)
        for c in caught {
            if !c.stats.heavy {
                c.stun = max(c.stun, Tuning.dischargeStun)
                setState(c, .stunned)
            }
            damage(c, Tuning.dischargeDamage * boost, from: nil, team: magnet.team)
        }
    }

    func clearMagnets() {
        for magnet in magnets { magnet.root.removeFromParent() }
        magnets.removeAll()
        for c in combatants { c.pull = .zero }
    }
}

extension Models {
    static func magnet(_ team: Team) -> (root: Entity, ring: Entity) {
        let root = Entity(), ring = Entity()
        root.name = "magnet"
        ring.name = "magnetRing"
        root.addChild(ring)
        if let art = Art.instance("Magnet", team: team) {
            root.addChild(art)
            hang("MagnetRing", of: art, on: ring)
        } else {
            add(root, cylinder(0.03, 0.016), metal(Palette.orange, roughness: 0.4), at: SIMD3<Float>(0, 0.015, 0))
            add(ring, cylinder(0.003, 0.021), metal(team.color, roughness: 0.3), at: SIMD3<Float>(0, 0.017, 0))
        }
        return (root, ring)
    }
}
