import Foundation
import RealityKit
import UIKit
import simd

/// The results' stars as real 3D gems: three dark sockets sit on the panel's top edge, and each
/// star you earned spins in over its socket with a chime and a burst of gold.
struct Trophy {
    let root: Entity
    let earned: Int
    var age: Float = 0
    var popped = 0
}

extension GameController {
    /// When the first star lands, and the gap to the next.
    static let trophyFirst: Float = 0.45
    static let trophyGap: Float = 0.32

    func showTrophy(stars: Int) {
        clearTrophy()
        guard let board else { return }
        let root = Entity()
        root.name = "trophy"
        let gold = Self.goldGem
        let socket = Models.metal(UIColor(red: 0.2, green: 0.21, blue: 0.25, alpha: 1), roughness: 0.5, metallic: 0.3)
        let mesh = Self.starMesh
        for i in 0..<3 {
            let slot = Entity()
            slot.name = "trophySlot\(i)"
            slot.position = Self.trophySpot(i)
            slot.scale = SIMD3<Float>(repeating: i == 1 ? 1.2 : 1)
            let hole = ModelEntity(mesh: mesh, materials: [socket])
            hole.name = "trophySocket"
            hole.scale = SIMD3<Float>(0.92, 0.92, 0.5)
            hole.position.z = -0.002
            slot.addChild(hole)
            if i < stars {
                let gem = ModelEntity(mesh: mesh, materials: [gold])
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

    /// Sits on the results panel's top edge, a little in front of it.
    func placeTrophy() {
        guard let trophy, let board, let panel = mounted["panel"] else { return }
        let box = panel.visualBounds(relativeTo: board)
        let top = box.max.y > box.min.y ? box.max.y : panel.position.y + 0.16
        // Sized to the panel: the row spans about two fifths of it.
        let width = box.max.x - box.min.x
        let size = width > 0.01 ? min(max(width / 0.5, 0.6), 1.6) : 1
        trophy.root.scale = SIMD3<Float>(repeating: size)
        trophy.root.position = SIMD3<Float>(panel.position.x, top + 0.006 * size, panel.position.z + 0.03)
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
            if t.popped <= i {
                t.popped = i + 1
                play(.star)
                #if DEBUG
                print("Palmkeep: star \(i + 1) of \(t.earned) landed")
                #endif
                let at = t.root.position + slot.position * t.root.scale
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

    /// Gold that reads as gold in any room. Fully metallic, it went black in a dim room (nothing
    /// bright to reflect), so it is half metal and lit from inside: the facets still shade it.
    static let goldGem: PhysicallyBasedMaterial = {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: UIColor(red: 1.0, green: 0.78, blue: 0.22, alpha: 1))
        m.metallic = .init(floatLiteral: 0.45)
        m.roughness = .init(floatLiteral: 0.3)
        m.emissiveColor = .init(color: UIColor(red: 1.0, green: 0.66, blue: 0.16, alpha: 1))
        m.emissiveIntensity = 0.9
        return m
    }()

    static let starMesh = gemStar(radius: 0.026, inner: 0.45, depth: 0.011)

    /// A five-point star cut like a gem: a ridge runs from the centre out to every point, front
    /// and back, each facet flat so it catches the light.
    static func gemStar(radius: Float, inner: Float, depth: Float) -> MeshResource {
        var rim: [SIMD3<Float>] = []
        for k in 0..<10 {
            let a = Float(k) / 10 * 2 * .pi
            let r = k % 2 == 0 ? radius : radius * inner
            rim.append(SIMD3<Float>(sin(a) * r, cos(a) * r, 0))
        }
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        for (apex, front) in [(SIMD3<Float>(0, 0, depth), true), (SIMD3<Float>(0, 0, -depth * 0.6), false)] {
            for k in 0..<10 {
                let a = rim[k], b = rim[(k + 1) % 10]
                // Wound so the face points away from the star's middle plane.
                let tri = front ? [apex, b, a] : [apex, a, b]
                let n = simd_normalize(simd_cross(tri[1] - tri[0], tri[2] - tri[0]))
                let base = UInt32(positions.count)
                positions += tri
                normals += [n, n, n]
                indices += [base, base + 1, base + 2]
            }
        }
        var d = MeshDescriptor(name: "gemStar")
        d.positions = MeshBuffers.Positions(positions)
        d.normals = MeshBuffers.Normals(normals)
        d.primitives = .triangles(indices)
        return (try? MeshResource.generate(from: [d])) ?? Models.sphere(radius * 0.6)
    }
}
