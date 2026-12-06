import Foundation
import RealityKit
import UIKit
import simd

/// Short-lived particles, rings and floating text. Everything lives under `root`,
/// which sits on the board, so positions are board-local.
@MainActor
final class Effects {
    let root: Entity

    private struct Live {
        let entity: Entity
        var age: Float = 0
        let life: Float
        var velocity: SIMD3<Float>
        let gravity: Float
        let scaleFrom: SIMD3<Float>
        let scaleTo: SIMD3<Float>
        let fade: Bool
        /// Fraction of the life spent fully opaque before fading out.
        var hold: Float = 0
    }

    private var live: [Live] = []
    static let textShadow = UIColor(red: 0.13, green: 0.08, blue: 0.06, alpha: 1)
    /// Recent floating texts (start point and age), so a burst of kill labels stacks into a
    /// readable column instead of printing on top of each other.
    private var recentTexts: [(origin: SIMD3<Float>, age: Float)] = []
    private var textMeshes: [String: MeshResource] = [:]

    init() {
        root = Entity()
        root.name = "effects"
    }

    func update(dt: Float) {
        for k in recentTexts.indices { recentTexts[k].age += dt }
        recentTexts.removeAll { $0.age > 0.45 }
        var i = live.count - 1
        while i >= 0 {
            live[i].age += dt
            let item = live[i]
            if item.age >= item.life {
                item.entity.removeFromParent()
                live.remove(at: i)
            } else {
                live[i].velocity.y -= item.gravity * dt
                item.entity.position += live[i].velocity * dt
                let k = item.age / item.life
                item.entity.scale = lerp(item.scaleFrom, item.scaleTo, k)
                if item.fade {
                    let opacity = k <= item.hold ? 1 : 1 - (k - item.hold) / (1 - item.hold)
                    item.entity.components.set(OpacityComponent(opacity: opacity))
                }
            }
            i -= 1
        }
    }

    func clear() {
        live.forEach { $0.entity.removeFromParent() }
        live.removeAll()
        recentTexts.removeAll()
    }

    private func spawn(_ entity: Entity, at position: SIMD3<Float>, life: Float,
                       velocity: SIMD3<Float> = .zero, gravity: Float = 0,
                       scaleFrom: SIMD3<Float> = .one, scaleTo: SIMD3<Float> = .one, fade: Bool = true, hold: Float = 0) {
        entity.position = position
        entity.scale = scaleFrom
        root.addChild(entity)
        live.append(Live(entity: entity, life: life, velocity: velocity, gravity: gravity,
                         scaleFrom: scaleFrom, scaleTo: scaleTo, fade: fade, hold: hold))
    }

    // MARK: - Library

    /// A fallen raider's body: plays out its death where it fell, then sinks into the board.
    func corpse(_ body: Entity, at position: SIMD3<Float>, orientation: simd_quatf, scale: SIMD3<Float>) {
        body.orientation = orientation
        body.components.remove(CollisionComponent.self)
        spawn(body, at: position, life: 2.2, velocity: SIMD3<Float>(0, -0.006, 0),
              scaleFrom: scale, scaleTo: scale * 0.85, fade: true, hold: 0.55)
    }

    func puff(at p: SIMD3<Float>, color: UIColor, count: Int = 7, size: Float = 0.0035) {
        for _ in 0..<count {
            let bit = ModelEntity(mesh: Models.sphere(size), materials: [Models.glow(color)])
            let v = SIMD3<Float>(Float.random(in: -0.12...0.12),
                                 Float.random(in: 0.05...0.2),
                                 Float.random(in: -0.12...0.12))
            spawn(bit, at: p, life: 0.45, velocity: v, gravity: 0.5,
                  scaleFrom: .one, scaleTo: SIMD3<Float>(repeating: 0.2))
        }
    }

    func sparks(at p: SIMD3<Float>) {
        puff(at: p, color: Models.gold, count: 4, size: 0.002)
    }

    /// Rising label. Kill labels are quick (1.1 s, fading all the way); titles pass `life` and
    /// `hold` so they stay readable for a couple of seconds before fading.
    @discardableResult
    func floatText(_ text: String, at p: SIMD3<Float>, color: UIColor = .white, size: Float = 0.01,
                   life: Float = 1.1, hold: Float = 0, rise: Float = 0.035) -> Entity {
        let key = "\(text)|\(size)"
        let mesh: MeshResource
        if let cached = textMeshes[key] {
            mesh = cached
        } else {
            mesh = MeshResource.generateText(text,
                                             extrusionDepth: size * 0.2,
                                             font: .systemFont(ofSize: CGFloat(size), weight: .black),
                                             containerFrame: .zero,
                                             alignment: .center,
                                             lineBreakMode: .byClipping)
            if textMeshes.count > 160 { textMeshes.removeAll() }
            textMeshes[key] = mesh
        }
        let model = ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: color)])
        let center = mesh.bounds.center
        model.position = SIMD3<Float>(-center.x, -center.y, 0)
        // A dark copy just behind and below: keeps the label readable over bright stone, red
        // roofs, grass or whatever the room behind it looks like.
        let shadow = ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: Effects.textShadow)])
        shadow.position = SIMD3<Float>(-center.x + size * 0.07, -center.y - size * 0.09, -size * 0.25)
        let holder = Entity()
        holder.addChild(shadow)
        holder.addChild(model)
        holder.components.set(BillboardComponent())
        // Start above any label that began nearby a moment ago (they rise 0.035 m/s).
        var start = p
        for t in recentTexts where simd_distance(SIMD2(t.origin.x, t.origin.z), SIMD2(p.x, p.z)) < 0.05 {
            start.y = max(start.y, t.origin.y + t.age * 0.035 + max(size, 0.01) * 1.4)
        }
        recentTexts.append((start, 0))
        spawn(holder, at: start, life: life, velocity: SIMD3<Float>(0, rise, 0),
              scaleFrom: SIMD3<Float>(repeating: 1.3), scaleTo: .one, hold: hold)
        return holder
    }

    private var currentTitle: Entity?

    /// Takes a label away early (a newer one says the same thing better).
    func remove(_ entity: Entity) {
        guard let index = live.firstIndex(where: { $0.entity === entity }) else { return }
        live.remove(at: index)
        let p = entity.position
        recentTexts.removeAll { simd_distance(SIMD2($0.origin.x, $0.origin.z), SIMD2(p.x, p.z)) < 0.001 && $0.origin.y <= p.y + 0.001 }
        entity.removeFromParent()
    }

    /// A big title. Only one at a time: a new title (say, "WAVE 3" right after "WAVE CLEARED")
    /// replaces the old one instead of printing over it.
    func title(_ text: String, at p: SIMD3<Float>, color: UIColor) {
        if let old = currentTitle {
            old.removeFromParent()
            live.removeAll { $0.entity === old }
            recentTexts.removeAll { $0.origin.y >= p.y }  // so the new title is not stacked above the old one
        }
        currentTitle = floatText(text, at: p, color: color, size: 0.026, life: 2.8, hold: 0.65, rise: 0.008)
    }

    /// A patch of churned earth left behind a tunnelling digger; fades over a few seconds.
    func furrow(at p: SIMD3<Float>, along direction: SIMD3<Float>) {
        let patch = ModelEntity(mesh: Models.cylinder(0.0008, 1),
                                materials: [Models.glow(UIColor(red: 0.27, green: 0.17, blue: 0.10, alpha: 1), opacity: 0.85)])
        let holder = Entity()
        holder.addChild(patch)
        holder.orientation = simd_quatf(angle: atan2(direction.x, direction.z), axis: SIMD3<Float>(0, 1, 0))
        let size = SIMD3<Float>(0.007, 1, 0.011)
        spawn(holder, at: p + SIMD3<Float>(0, 0.0014, 0), life: 3.5, scaleFrom: size, scaleTo: size * SIMD3<Float>(0.8, 1, 0.8))
    }

    /// A slow grey wisp that swells and fades as it drifts up (smouldering ruins).
    func smoke(at p: SIMD3<Float>) {
        let wisp = ModelEntity(mesh: Models.sphere(0.006), materials: [Models.glow(UIColor(red: 0.42, green: 0.41, blue: 0.40, alpha: 1), opacity: 0.45)])
        let drift = SIMD3<Float>(Float.random(in: -0.006...0.006), Float.random(in: 0.018...0.03), Float.random(in: -0.006...0.006))
        spawn(wisp, at: p, life: 2.4, velocity: drift, scaleFrom: SIMD3<Float>(repeating: 0.6), scaleTo: SIMD3<Float>(repeating: 2.6))
    }

    func shockwave(at p: SIMD3<Float>, radius: Float) {
        let ring = Models.wardDisc(opacity: 0.55)
        ring.model?.materials = [Models.glow(Models.gold, opacity: 0.55)]
        spawn(ring, at: p + SIMD3<Float>(0, 0.002, 0), life: 0.35,
              scaleFrom: SIMD3<Float>(0.01, 1, 0.01), scaleTo: SIMD3<Float>(radius, 1, radius))
        puff(at: p + SIMD3<Float>(0, 0.004, 0), color: Models.stone, count: 10, size: 0.003)
    }

    func wardBurst(at p: SIMD3<Float>, radius: Float) {
        let column = ModelEntity(mesh: Models.cylinder(1, 1), materials: [Models.glow(Models.wardBlue, opacity: 0.4)])
        spawn(column, at: p + SIMD3<Float>(0, 0.06, 0), life: 0.6,
              scaleFrom: SIMD3<Float>(radius, 0.01, radius), scaleTo: SIMD3<Float>(radius * 0.6, 0.12, radius * 0.6))
        puff(at: p + SIMD3<Float>(0, 0.01, 0), color: Models.wardBlue, count: 12, size: 0.003)
    }

    func rock(from p: SIMD3<Float>, to target: SIMD3<Float>) {
        let stone = ModelEntity(mesh: Models.sphere(0.003), materials: [Models.matte(Models.darkStone)])
        let duration: Float = 0.35
        spawn(stone, at: p, life: duration, velocity: (target - p) / duration, fade: false)
    }
}
