import Foundation
import RealityKit
import UIKit
import simd

extension Tuning {
    /// The saw blade's radius (it rolls on its edge), how far it rolls and how fast.
    static let sawBlade: Float = 0.016
    static let sawRange: Float = 0.26
    static let sawSpeed: Float = 0.3
    /// How far it shoves a light robot (heavy ones move half as far).
    static let sawKnock: Float = 0.024
    /// Serrated (the mod): wider and further.
    static let serratedWidth: Float = 1.4
    static let serratedRange: Float = 1.3
}

/// The Buzzsaw card: a saw blade that rolls from where you drop it toward their side, cutting and
/// shoving back every ground robot in its path (each once). Past the far edge it goes over and
/// drops off the table.
final class Buzzsaw {
    let team: Team
    let root: Entity
    let spinner: Entity
    let start: SIMD3<Float>
    let halfWidth: Float
    let range: Float
    let damage: Float
    let size: Float
    var rolled: Float = 0
    var hit: Set<Int> = []
    /// Off the edge: falling, still spinning.
    var drop: (velocity: SIMD3<Float>, time: Float)?
    /// Rolled its distance on the board: shrinking away.
    var fade: Float?

    init(team: Team, root: Entity, spinner: Entity, start: SIMD3<Float>, halfWidth: Float, range: Float, damage: Float, size: Float) {
        self.team = team
        self.root = root
        self.spinner = spinner
        self.start = start
        self.halfWidth = halfWidth
        self.range = range
        self.damage = damage
        self.size = size
    }
}

extension GameController {
    func launchSaw(team: Team, at p: SIMD3<Float>, cardLevel: Int) {
        guard let board else { return }
        let spell = CardKind.buzzsaw.spell
        let modded = cardLevel >= CardKind.modLevel
        let boost = Tuning.levelBoost(cardLevel) * (team == .enemy ? level.toughness : playerSpellBoost)
        let size: Float = modded ? 1.15 : 1
        let halfWidth = spell.radius * (modded ? Tuning.serratedWidth : 1)
        let made = Models.buzzsaw(team, radius: Tuning.sawBlade * size, halfWidth: halfWidth)
        let start = SIMD3<Float>(p.x, 0, p.z)
        made.root.position = start
        board.addChild(made.root)
        saws.append(Buzzsaw(team: team, root: made.root, spinner: made.spinner, start: start,
                            halfWidth: halfWidth,
                            range: Tuning.sawRange * (modded ? Tuning.serratedRange : 1),
                            damage: spell.damage * boost, size: size))
        effects.beamIn(at: start, color: team.color, radius: 0.016, height: 0.06)
        if modded { modFlash(at: start, radius: 0.03) }
        play(.drill, at: start)
    }

    func updateSaws(dt: Float) {
        guard !saws.isEmpty else { return }
        var i = saws.count - 1
        while i >= 0 {
            if tickSaw(saws[i], dt: dt) {
                saws[i].root.removeFromParent()
                saws.remove(at: i)
            }
            i -= 1
        }
    }

    /// Moves one saw on; true once it's gone.
    private func tickSaw(_ saw: Buzzsaw, dt: Float) -> Bool {
        let radius = Tuning.sawBlade * saw.size
        let forward = saw.team.forward
        // It spins as it rolls (and keeps spinning once it's off the edge or fading).
        let spin = -forward * Tuning.sawSpeed * dt / radius
        saw.spinner.orientation = simd_quatf(angle: spin, axis: SIMD3<Float>(1, 0, 0)) * saw.spinner.orientation
        if var drop = saw.drop {
            drop.time += dt
            drop.velocity.y -= Tuning.gravity * dt
            saw.root.position += drop.velocity * dt
            saw.drop = drop
            return drop.time > 1.4
        }
        if let fade = saw.fade {
            let left = fade - dt
            saw.fade = left
            saw.root.scale = SIMD3<Float>(repeating: max(left / 0.25, 0.01))
            return left <= 0
        }
        saw.rolled += Tuning.sawSpeed * dt
        saw.root.position.z = saw.start.z + forward * saw.rolled
        // It's going too fast to fall into a hole: it leaps it.
        saw.root.position.y = 0
        if let half = holeHalf(at: saw.start.x).map({ $0 + radius }), abs(saw.root.position.z) < half {
            saw.root.position.y = cos(saw.root.position.z / half * .pi / 2) * half * 0.45
        }
        let at = saw.root.position
        // Sparks off the deck as it goes.
        if at.y == 0, Int(saw.rolled * 60) != Int((saw.rolled - Tuning.sawSpeed * dt) * 60) {
            effects.sparks(at: at + SIMD3<Float>(0, 0.002, -forward * radius * 0.6), color: Palette.orange, count: 2, speed: 0.1, size: 0.0012)
        }
        for c in combatants where c.team != saw.team && c.isTargetable && !c.isFlying && !saw.hit.contains(c.id) {
            guard abs(c.position.x - at.x) <= saw.halfWidth + c.stats.radius,
                  abs(c.position.z - at.z) <= radius + c.stats.radius else { continue }
            saw.hit.insert(c.id)
            cut(c, by: saw)
        }
        if !Layout.inBounds(at) {
            // Over the edge: it keeps its speed and drops.
            saw.drop = (SIMD3<Float>(0, 0.05, forward * Tuning.sawSpeed), 0)
            play(.fall, at: at)
            return false
        }
        if saw.rolled >= saw.range { saw.fade = 0.25 }
        return false
    }

    private func cut(_ c: Combatant, by saw: Buzzsaw) {
        let forward = saw.team.forward
        effects.sparks(at: c.aimPoint, color: Palette.orange, count: 7, speed: 0.15)
        effects.impact(at: c.aimPoint, color: saw.team.color)
        play(.punch, at: c.position)
        if c.isStructure {
            damage(c, saw.damage * CardKind.spellStructureShare, from: nil, team: saw.team)
            return
        }
        // Shoved back the way it rolls (a robot fighting in place loses its spot).
        let knock = Tuning.sawKnock * (c.stats.heavy ? 0.5 : 1)
        var p = c.position + SIMD3<Float>(0, 0, forward * knock)
        p.z = min(max(p.z, -Layout.halfDepth + 0.008), Layout.halfDepth - 0.008)
        c.position = p
        c.target = nil
        damage(c, saw.damage, from: nil, team: saw.team)
        if c.isAlive && inPit(c.position) { dropIntoPit(c) }
    }

    func clearSaws() {
        for saw in saws { saw.root.removeFromParent() }
        saws.removeAll()
    }
}

extension Models {
    /// A shredder drum as wide as its path: three saw blades standing on their edges on an axle in
    /// the team's colour (it rolls along z, spinning about x), the outer two with a hot rim. It
    /// rolls away from you, so it's built to read from behind, like a log, not edge-on.
    static func buzzsaw(_ team: Team, radius r: Float, halfWidth: Float) -> (root: Entity, spinner: Entity) {
        let root = Entity()
        root.name = "buzzsaw"
        let spinner = Entity()
        spinner.position = SIMD3<Float>(0, r, 0)
        root.addChild(spinner)
        let spread = max(halfWidth - 0.002, 0.004)
        let sideways = simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(0, 0, 1))
        for k in [Float(-1), 0, 1] {
            let blade = add(spinner, sawBladeMesh, sawSteel, at: SIMD3<Float>(k * spread, 0, 0), scale: SIMD3<Float>(repeating: r))
            // Each blade a little turned, so the teeth don't line up.
            blade.orientation = simd_quatf(angle: k * 0.15, axis: SIMD3<Float>(1, 0, 0))
            if k != 0 {
                let rim = add(spinner, teamRingMesh, glow(Palette.orange, opacity: 0.85),
                              at: SIMD3<Float>(k * (spread + 0.08 * r + 0.0002), 0, 0), scale: SIMD3<Float>(r * 0.78, 1, r * 0.78))
                rim.orientation = sideways
            }
        }
        // The axle: a glowing bar along x, through all three.
        let axle = add(spinner, cylinder(1, 0.3), glow(team.color), at: .zero,
                       scale: SIMD3<Float>(r, 2 * spread + 0.006, r))
        axle.orientation = sideways
        return (root, spinner)
    }

    static let sawSteel: PhysicallyBasedMaterial = {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: UIColor(red: 0.72, green: 0.74, blue: 0.78, alpha: 1))
        m.metallic = .init(floatLiteral: 0.5)
        m.roughness = .init(floatLiteral: 0.28)
        // A little glow of its own: fully metallic steel goes black in a dim room.
        m.emissiveColor = .init(color: UIColor(red: 0.35, green: 0.36, blue: 0.4, alpha: 1))
        m.emissiveIntensity = 0.5
        return m
    }()

    /// A toothed disc of radius 1 in the YZ plane (faces along ±x), 0.16 thick.
    static let sawBladeMesh: MeshResource = {
        let teeth = 14
        let depth: Float = 0.08
        // The outline: each tooth rises to the outer radius and drops back, raked forward.
        var rim: [SIMD2<Float>] = []
        for k in 0..<teeth {
            let a = Float(k) / Float(teeth) * 2 * .pi
            let step = 2 * Float.pi / Float(teeth)
            rim.append(SIMD2<Float>(cos(a), sin(a)) * 0.8)
            rim.append(SIMD2<Float>(cos(a + step * 0.75), sin(a + step * 0.75)) * 1.0)
        }
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        func tri(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) {
            let n = simd_normalize(simd_cross(b - a, c - a))
            let base = UInt32(positions.count)
            positions += [a, b, c]
            normals += [n, n, n]
            indices += [base, base + 1, base + 2]
        }
        let n = rim.count
        for k in 0..<n {
            let p = rim[k], q = rim[(k + 1) % n]
            let pf = SIMD3<Float>(depth, p.x, p.y), qf = SIMD3<Float>(depth, q.x, q.y)
            let pb = SIMD3<Float>(-depth, p.x, p.y), qb = SIMD3<Float>(-depth, q.x, q.y)
            // Front (+x) and back (-x) faces, fanned from the middle; the edge between them.
            tri(SIMD3<Float>(depth, 0, 0), pf, qf)
            tri(SIMD3<Float>(-depth, 0, 0), qb, pb)
            tri(pf, pb, qb)
            tri(pf, qb, qf)
        }
        var d = MeshDescriptor(name: "sawBlade")
        d.positions = MeshBuffers.Positions(positions)
        d.normals = MeshBuffers.Normals(normals)
        d.primitives = .triangles(indices)
        return (try? MeshResource.generate(from: [d])) ?? cylinder(0.16, 1)
    }()
}
