import Foundation
import RealityKit
import UIKit
import simd

/// The results' stars, three-dimensional: three dark ones sit on the panel's top edge, and each
/// star you earned spins in over its own with a chime and a burst of gold.
struct Trophy {
    let root: Entity
    let earned: Int
    var age: Float = 0
}

extension GameController {
    /// When the first star lands, and the gap to the next.
    static let trophyFirst: Float = 0.45
    static let trophyGap: Float = 0.32

    func showTrophy(stars: Int) {
        clearTrophy()
        starsLanded = 0
        guard let board else { return }
        let root = Entity()
        root.name = "trophy"
        for i in 0..<3 {
            let slot = Entity()
            slot.name = "trophySlot\(i)"
            slot.position = Self.trophySpot(i)
            slot.scale = SIMD3<Float>(repeating: i == 1 ? 1.2 : 1)
            let hole = Self.trophyStar(lit: false)
            hole.name = "trophySocket"
            hole.scale = SIMD3<Float>(0.92, 0.92, 0.5)
            hole.position.z = -0.002
            slot.addChild(hole)
            if i < stars {
                let gem = Self.trophyStar(lit: true)
                gem.name = "trophyGem"
                gem.scale = .zero
                slot.addChild(gem)
                let halo = ModelEntity(mesh: Models.annulus(inner: 0.029, outer: 0.033, name: "trophyHalo"),
                                       materials: [Models.glow(Palette.gold, opacity: 0.8)])
                halo.name = "trophyHalo"
                halo.orientation = simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(1, 0, 0))
                halo.position.z = -0.004
                halo.scale = .zero
                slot.addChild(halo)
            }
            root.addChild(slot)
        }
        board.addChild(root)
        trophy = Trophy(root: root, earned: stars)
        placeTrophy()
    }

    func clearTrophy() {
        trophy?.root.removeFromParent()
        trophy = nil
    }

    /// Each star's place in the row: the middle one a little higher, like a crown.
    static func trophySpot(_ i: Int) -> SIMD3<Float> {
        SIMD3<Float>(Float(i - 1) * 0.068, i == 1 ? 0.012 : 0, 0)
    }

    /// The boss a campaign win just put down: that's what its results are about.
    var bossBeaten: Boss? {
        guard let r = result, r.won, !lab, r.gauntletRound == nil, r.siegeWaves == nil, r.ball == nil else { return nil }
        return level.boss?.who
    }

    /// Sits on the results panel's top edge, a little in front of it. Bigger for a boss.
    func placeTrophy() {
        guard let trophy, let panel = mounted["panel"] else { return }
        let box = panel.visualBounds(relativeTo: panel)
        let top = box.max.y > box.min.y ? box.max.y : 0.16
        // Sized to the panel: the row spans about two fifths of it.
        let width = box.max.x - box.min.x
        let size = (width > 0.01 ? min(max(width / 0.5, 0.6), 1.6) : 1) * (bossBeaten == nil ? 1 : 1.6)
        trophy.root.scale = SIMD3<Float>(repeating: size)
        trophy.root.position = panel.position + panel.orientation.act(SIMD3<Float>(0, top + 0.006 * size, 0.03))
        trophy.root.orientation = panel.orientation
        trophy.root.isEnabled = phase == .results
    }

    func tickTrophy(dt: Float) {
        guard var t = trophy else { return }
        guard phase == .results else { clearTrophy(); return }
        t.age += dt
        placeTrophy()
        for i in 0..<3 {
            guard let slot = t.root.findEntity(named: "trophySlot\(i)") else { continue }
            let start = Self.trophyFirst + Float(i) * Self.trophyGap
            let local = t.age - start
            // The sockets bob gently from the start; a gem rides with its socket.
            slot.position = Self.trophySpot(i) + SIMD3<Float>(0, 0.002 * sin(t.age * 2.2 + Float(i) * 1.3), 0)
            guard i < t.earned, local > 0,
                  let gem = slot.findEntity(named: "trophyGem"), let halo = slot.findEntity(named: "trophyHalo") else { continue }
            if starsLanded <= i {
                starsLanded = i + 1
                play(.star)
                #if DEBUG
                print("Palmkeep: star \(i + 1) of \(t.earned) landed")
                #endif
                let at = t.root.position + t.root.orientation.act(slot.position * t.root.scale)
                effects.sparks(at: at, color: Palette.gold, count: 14, speed: 0.22, size: 0.002)
                // Three stars: the last lands with a white flash on top.
                if i == 2 { effects.sparks(at: at, color: .white, count: 10, speed: 0.3, size: 0.0016) }
            }
            // Scale: a quick overshoot that settles (a damped spring), then a slow breath.
            let spring = 1 - exp(-local * 7) * cos(local * 16)
            let breath = 1 + 0.03 * sin(t.age * 3 + Float(i))
            gem.scale = SIMD3<Float>(repeating: max(0, spring) * breath)
            // Spins in a full turn and a half, slowing to face you, then sways.
            let spin = 3 * Float.pi * exp(-local * 4.5)
            let sway = 0.22 * sin(t.age * 1.6 + Float(i) * 0.9) * min(1, local)
            gem.orientation = simd_quatf(angle: spin + sway, axis: SIMD3<Float>(0, 1, 0))
            // A thin ring snaps out from the star as it lands and fades away.
            let ring = min(local * 2.2, 1)
            halo.scale = SIMD3<Float>(repeating: 0.8 + 0.9 * ring)
            halo.isEnabled = ring < 1
        }
        trophy = t
    }

    /// A star 52 mm across, middle at the origin: gold, or the dark place where one goes.
    static func trophyStar(lit: Bool) -> Entity {
        let star = Entity()
        if let art = Art.instance("TrophyStar", shadows: false) {
            let b = art.visualBounds(relativeTo: nil)
            art.scale = SIMD3<Float>(repeating: 0.052 / max(b.max.x - b.min.x, 0.001))
            let dark = Models.metal(UIColor(red: 0.2, green: 0.21, blue: 0.25, alpha: 1), roughness: 0.5, metallic: 0.3)
            paint(art) { material in
                guard lit, var gold = material as? PhysicallyBasedMaterial else { return lit ? material : dark }
                // A little light of its own: bare metal mirrors a dark room as black slivers.
                gold.emissiveColor = .init(color: gold.baseColor.tint)
                gold.emissiveIntensity = 0.25
                return gold
            }
            star.addChild(art)
        } else {
            Models.add(star, Models.sphere(0.018), lit ? Models.glow(Palette.gold) : Models.metal(Palette.steel), at: .zero)
        }
        return star
    }

    private static func paint(_ entity: Entity, _ change: (any Material) -> any Material) {
        if var model = entity.components[ModelComponent.self] {
            model.materials = model.materials.map(change)
            entity.components.set(model)
        }
        for child in entity.children { paint(child, change) }
    }
}
