import Foundation
import RealityKit
import UIKit
import simd

/// Short-lived particles, flashes, beams and debris. Everything lives under `root`, which sits on
/// the board, so positions are board-local.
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
        var spin: Float = 0
        /// Bounces once on the table instead of falling through it.
        var floor = false
        /// The opacity last written, so it's only set again when it visibly changes.
        var shown: Float = 1
    }

    private var live: [Live] = []
    /// Spent particles, parked disabled under `root` and handed out again by mesh.
    private var pool: [ObjectIdentifier: [ModelEntity]] = [:]
    private var pooled: Set<ObjectIdentifier> = []
    private var parked = 0
    /// Keeps the scene light when a lot happens at once.
    var budget = 130

    init() {
        root = Entity()
        root.name = "effects"
    }

    var count: Int { live.count }

    func update(dt: Float) {
        var i = live.count - 1
        while i >= 0 {
            live[i].age += dt
            let item = live[i]
            if item.age >= item.life {
                retire(item.entity)
                live.remove(at: i)
            } else {
                live[i].velocity.y -= item.gravity * dt
                var p = item.entity.position + live[i].velocity * dt
                if item.floor && p.y < 0.001 {
                    p.y = 0.001
                    live[i].velocity = SIMD3<Float>(live[i].velocity.x * 0.4, -live[i].velocity.y * 0.25, live[i].velocity.z * 0.4)
                }
                item.entity.position = p
                let k = item.age / item.life
                // Opaque bits that don't fade hold their size, then shrink away.
                let grow = !item.fade && item.hold > 0 ? max(0, (k - item.hold) / (1 - item.hold)) : k
                item.entity.scale = lerp(item.scaleFrom, item.scaleTo, grow)
                if item.spin != 0 {
                    item.entity.orientation = simd_quatf(angle: item.spin * item.age, axis: simd_normalize(SIMD3<Float>(1, 0.6, 0.3)))
                }
                if item.fade {
                    let opacity = max(0, k <= item.hold ? 1 : 1 - (k - item.hold) / (1 - item.hold))
                    if abs(opacity - item.shown) > 0.04 || (opacity == 0 && item.shown != 0) {
                        item.entity.components.set(OpacityComponent(opacity: opacity))
                        live[i].shown = opacity
                    }
                }
            }
            i -= 1
        }
    }

    func clear() {
        live.forEach { retire($0.entity) }
        live.removeAll()
    }

    /// Fills the pool before a fight, parked and hidden: the first big explosion used to make a
    /// few dozen entities in one frame (an 18 ms frame in the simulator).
    func stock(_ wanted: [(mesh: MeshResource, count: Int)]) {
        let material = Models.glow(.white)
        for (mesh, count) in wanted {
            let have = pool[ObjectIdentifier(mesh)]?.count ?? 0
            for _ in 0..<max(0, count - have) where parked < budget {
                let made = ModelEntity(mesh: mesh, materials: [material])
                pooled.insert(ObjectIdentifier(made))
                made.isEnabled = false
                root.addChild(made)
                pool[ObjectIdentifier(mesh), default: []].append(made)
                parked += 1
            }
        }
    }

    /// A glowing bit from the pool, or a new one. Making entities is what effects cost most.
    func particle(_ mesh: MeshResource, _ material: any RealityKit.Material) -> ModelEntity {
        if let reused = pool[ObjectIdentifier(mesh)]?.popLast() {
            parked -= 1
            reused.model?.materials = [material]
            reused.orientation = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
            reused.components.remove(OpacityComponent.self)
            reused.isEnabled = true
            return reused
        }
        let made = ModelEntity(mesh: mesh, materials: [material])
        pooled.insert(ObjectIdentifier(made))
        return made
    }

    private func retire(_ entity: Entity) {
        guard pooled.contains(ObjectIdentifier(entity)), let model = entity as? ModelEntity, let mesh = model.model?.mesh,
              entity.parent === root, parked < budget else {
            pooled.remove(ObjectIdentifier(entity))
            entity.removeFromParent()
            return
        }
        parked += 1
        entity.isEnabled = false
        pool[ObjectIdentifier(mesh), default: []].append(model)
    }

    @discardableResult
    func spawn(_ entity: Entity, at position: SIMD3<Float>, life: Float,
               velocity: SIMD3<Float> = .zero, gravity: Float = 0,
               scaleFrom: SIMD3<Float> = .one, scaleTo: SIMD3<Float> = .one, fade: Bool = true, hold: Float = 0,
               spin: Float = 0, floor: Bool = false) -> Entity {
        guard live.count < budget else {
            retire(entity)
            return entity
        }
        entity.position = position
        entity.scale = scaleFrom
        if entity.parent !== root { root.addChild(entity) }
        live.append(Live(entity: entity, life: life, velocity: velocity, gravity: gravity,
                         scaleFrom: scaleFrom, scaleTo: scaleTo, fade: fade, hold: hold, spin: spin, floor: floor))
        return entity
    }

    // MARK: - Library

    /// A robot that's down: its death plays out where it stood (`length` seconds), it lies there a moment, then fades.
    /// `height` is what it has to fall for that.
    func corpse(_ body: Entity, at position: SIMD3<Float>, falling height: Float, for length: Float) {
        body.components.remove(CollisionComponent.self)
        let life = length + 1
        spawn(body, at: position, life: life, gravity: 2 * height / (0.55 * 0.55),
              fade: true, hold: (length + 0.45) / life, floor: height > 0)
    }

    /// Glowing bits that burst out and fall.
    func sparks(at p: SIMD3<Float>, color: UIColor, count: Int = 6, speed: Float = 0.16, size: Float = 0.0016) {
        for _ in 0..<count where live.count < budget {
            // One shared mesh scaled to size: a new size would be a new mesh to build mid-fight.
            let bit = particle(Models.box(1, 1, 3), Models.glow(color))
            let dir = simd_normalize(SIMD3<Float>(Float.random(in: -1...1), Float.random(in: 0.2...1.2), Float.random(in: -1...1)))
            bit.orientation = rotation(from: SIMD3<Float>(0, 0, 1), to: dir)
            spawn(bit, at: p, life: Float.random(in: 0.22...0.4), velocity: dir * speed * Float.random(in: 0.6...1.2), gravity: 0.9,
                  scaleFrom: SIMD3<Float>(repeating: size), scaleTo: SIMD3<Float>(repeating: size * 0.05), fade: false)
        }
    }

    func puff(at p: SIMD3<Float>, color: UIColor, count: Int = 6, size: Float = 0.004, speed: Float = 0.08, life: Float = 0.6) {
        for _ in 0..<count where live.count < budget {
            let bit = particle(Models.sphere(1), Models.glow(color, opacity: 0.55))
            let v = SIMD3<Float>(Float.random(in: -1...1), Float.random(in: 0.3...1), Float.random(in: -1...1)) * speed
            spawn(bit, at: p, life: life * Float.random(in: 0.7...1.2), velocity: v, gravity: -0.02,
                  scaleFrom: SIMD3<Float>(repeating: size * 0.6), scaleTo: SIMD3<Float>(repeating: size * 2.2))
        }
    }

    /// Chunks of a broken robot: tumbling metal and team-coloured panels that bounce on the table.
    func debris(at p: SIMD3<Float>, color: UIColor, count: Int = 7, size: Float = 0.004) {
        let metal = Models.metal(Palette.smoke, roughness: 0.4)
        let panel = Models.metal(color, roughness: 0.4)
        for i in 0..<count where live.count < budget {
            // One shared mesh, scaled: each distinct size would be a new mesh to build.
            let s = size * [0.7, 1, 1.3][i % 3]
            let chunk = particle(Models.box(1, 0.6, 1.2), i % 3 == 0 ? panel : metal)
            let v = SIMD3<Float>(Float.random(in: -0.12...0.12), Float.random(in: 0.12...0.3), Float.random(in: -0.12...0.12))
            spawn(chunk, at: p, life: Float.random(in: 0.9...1.4), velocity: v, gravity: 1.2,
                  scaleFrom: SIMD3<Float>(repeating: s), scaleTo: SIMD3<Float>(repeating: s * 0.05), fade: false, hold: 0.6,
                  spin: Float.random(in: 8...18), floor: true)
        }
    }

    /// A ball of fire with a flash, smoke and sparks. `size` is the fireball's radius.
    func explosion(at p: SIMD3<Float>, size: Float, color: UIColor = Palette.orange) {
        let flash = particle(Models.sphere(1), Models.glow(.white, opacity: 0.9))
        spawn(flash, at: p, life: 0.12, scaleFrom: SIMD3<Float>(repeating: size * 0.4), scaleTo: SIMD3<Float>(repeating: size * 1.1))
        let fire = particle(Models.sphere(1), Models.glow(color, opacity: 0.8))
        spawn(fire, at: p, life: 0.38, velocity: SIMD3<Float>(0, size * 0.8, 0),
              scaleFrom: SIMD3<Float>(repeating: size * 0.5), scaleTo: SIMD3<Float>(repeating: size * 1.5))
        let core = particle(Models.sphere(1), Models.glow(Palette.gold, opacity: 0.9))
        spawn(core, at: p, life: 0.25, scaleFrom: SIMD3<Float>(repeating: size * 0.3), scaleTo: SIMD3<Float>(repeating: size * 0.9))
        puff(at: p, color: Palette.smoke, count: 3, size: size * 0.4, speed: size * 2.2, life: 1.1)
        sparks(at: p, color: Palette.gold, count: 6, speed: size * 9)
        shockwave(at: SIMD3<Float>(p.x, 0.001, p.z), radius: size * 2.4, color: color)
    }

    /// A flat ring that races outward along the table.
    func shockwave(at p: SIMD3<Float>, radius: Float, color: UIColor, life: Float = 0.35) {
        let ring = Models.ring(color, fill: 0.15)
        spawn(ring, at: p + SIMD3<Float>(0, 0.001, 0), life: life,
              scaleFrom: SIMD3<Float>(radius * 0.1, 1, radius * 0.1), scaleTo: SIMD3<Float>(radius, 1, radius))
    }

    func muzzle(at p: SIMD3<Float>, color: UIColor) {
        let flash = particle(Models.sphere(1), Models.glow(color))
        spawn(flash, at: p, life: 0.07, scaleFrom: SIMD3<Float>(repeating: 0.004), scaleTo: SIMD3<Float>(repeating: 0.0008), fade: false)
    }

    /// Small impact: sparks in the shooter's colour.
    func impact(at p: SIMD3<Float>, color: UIColor) {
        sparks(at: p, color: color, count: 3, speed: 0.1, size: 0.0012)
        let flash = particle(Models.sphere(1), Models.glow(.white))
        spawn(flash, at: p, life: 0.06, scaleFrom: SIMD3<Float>(repeating: 0.0035), scaleTo: SIMD3<Float>(repeating: 0.0006), fade: false)
    }

    func flame(from a: SIMD3<Float>, to b: SIMD3<Float>) {
        for k in 0..<4 {
            let t = Float(k) / 4
            let bit = particle(Models.sphere(0.004), Models.glow(k % 2 == 0 ? Palette.orange : Palette.gold, opacity: 0.75))
            let start = lerp(a, b, t * 0.5)
            spawn(bit, at: start, life: 0.3, velocity: (b - start) / 0.3 + SIMD3<Float>(0, 0.02, 0),
                  scaleFrom: SIMD3<Float>(repeating: 0.5), scaleTo: SIMD3<Float>(repeating: 2.2))
        }
    }

    /// The teleport-in column for a deploy.
    func beamIn(at p: SIMD3<Float>, color: UIColor, radius: Float = 0.014, height: Float = 0.12) {
        let column = Models.beam(color, opacity: 0.45)
        spawn(column, at: p, life: 0.45, scaleFrom: SIMD3<Float>(radius, height, radius), scaleTo: SIMD3<Float>(radius * 0.1, height * 1.2, radius * 0.1))
        shockwave(at: p, radius: radius * 2.2, color: color, life: 0.4)
        sparks(at: p + SIMD3<Float>(0, 0.01, 0), color: color, count: 5, speed: 0.12, size: 0.0014)
    }

    /// The orbital strike: a warning ring, then (call `orbitalHit`) the beam.
    func orbitalWarning(at p: SIMD3<Float>, radius: Float, delay: Float) {
        let ring = Models.ring(Palette.orange, fill: 0.18)
        spawn(ring, at: p, life: delay, scaleFrom: SIMD3<Float>(radius * 1.3, 1, radius * 1.3), scaleTo: SIMD3<Float>(radius, 1, radius),
              fade: false)
        let pin = Models.beam(Palette.orange, opacity: 0.25)
        spawn(pin, at: p, life: delay, scaleFrom: SIMD3<Float>(0.002, 0.6, 0.002), scaleTo: SIMD3<Float>(0.006, 0.6, 0.006), fade: false)
    }

    func orbitalHit(at p: SIMD3<Float>, radius: Float) {
        // A narrow, hot beam that pinches out fast, a ground flash and a ring racing outward.
        let column = Models.beam(Palette.gold, opacity: 0.55)
        spawn(column, at: p, life: 0.35, scaleFrom: SIMD3<Float>(radius * 0.45, 0.45, radius * 0.45),
              scaleTo: SIMD3<Float>(radius * 0.02, 0.45, radius * 0.02), hold: 0.12)
        shockwave(at: p, radius: radius * 1.4, color: Palette.orange, life: 0.45)
        explosion(at: p + SIMD3<Float>(0, 0.01, 0), size: radius * 0.45)
        scorch(at: p, radius: radius * 0.8)
    }

    func empBurst(at p: SIMD3<Float>, radius: Float) {
        let dome = particle(Models.sphere(1), Models.glow(Palette.cyan, opacity: 0.35))
        spawn(dome, at: p, life: 0.45, scaleFrom: SIMD3<Float>(repeating: radius * 0.2), scaleTo: SIMD3<Float>(radius, radius * 0.6, radius))
        shockwave(at: p, radius: radius * 1.1, color: Palette.cyan, life: 0.5)
        sparks(at: p + SIMD3<Float>(0, 0.01, 0), color: .white, count: 10, speed: 0.25, size: 0.0012)
    }

    /// Stunned: a few sparks orbiting the head.
    func stunSparks(at p: SIMD3<Float>) {
        sparks(at: p, color: Palette.cyan, count: 2, speed: 0.04, size: 0.001)
    }

    /// A dark burn mark that fades over a few seconds.
    func scorch(at p: SIMD3<Float>, radius: Float) {
        let mark = particle(Models.cylinder(0.0004, 1), Models.glow(.black, opacity: 0.55))
        spawn(mark, at: SIMD3<Float>(p.x, 0.0011, p.z), life: 5, scaleFrom: SIMD3<Float>(radius, 1, radius),
              scaleTo: SIMD3<Float>(radius * 1.1, 1, radius * 1.1), hold: 0.6)
    }

    func smoke(at p: SIMD3<Float>) {
        let wisp = particle(Models.sphere(0.006), Models.glow(Palette.smoke, opacity: 0.45))
        let drift = SIMD3<Float>(Float.random(in: -0.006...0.006), Float.random(in: 0.02...0.035), Float.random(in: -0.006...0.006))
        spawn(wisp, at: p, life: 2.2, velocity: drift, scaleFrom: SIMD3<Float>(repeating: 0.6), scaleTo: SIMD3<Float>(repeating: 2.6))
    }

    /// A streak left behind a flicked robot.
    func trail(at p: SIMD3<Float>, color: UIColor) {
        let bit = particle(Models.sphere(0.003), Models.glow(color))
        spawn(bit, at: p, life: 0.3, scaleFrom: SIMD3<Float>(repeating: 0.8), scaleTo: SIMD3<Float>(repeating: 0.05), fade: false)
    }

    /// A shot's trail while it flies.
    func tracer(from a: SIMD3<Float>, to b: SIMD3<Float>, color: UIColor) {
        let length = simd_distance(a, b)
        guard length > 1e-4 else { return }
        let line = particle(Models.box(0.0008, 0.0008, 1), Models.glow(color))
        line.orientation = rotation(from: SIMD3<Float>(0, 0, 1), to: (b - a) / length)
        spawn(line, at: (a + b) / 2, life: 0.08, scaleFrom: SIMD3<Float>(0.7, 0.7, length), scaleTo: SIMD3<Float>(0.1, 0.1, length), fade: false)
    }

    /// Energy orbs flowing from a point toward another (reward feedback).
    func orbs(from a: SIMD3<Float>, to b: SIMD3<Float>, color: UIColor, count: Int = 5) {
        for k in 0..<count {
            let orb = particle(Models.sphere(0.003), Models.glow(color))
            let life: Float = 0.55 + Float(k) * 0.05
            let jitter = SIMD3<Float>(Float.random(in: -0.02...0.02), Float.random(in: 0.02...0.05), Float.random(in: -0.02...0.02))
            spawn(orb, at: a + jitter, life: life, velocity: (b - a - jitter) / life, scaleFrom: .one, scaleTo: SIMD3<Float>(repeating: 0.1),
                  fade: false, hold: 0.7)
        }
    }
}

/// Rotation turning unit vector `a` onto unit vector `b`.
func rotation(from a: SIMD3<Float>, to b: SIMD3<Float>) -> simd_quatf {
    let d = simd_dot(a, b)
    if d > 0.9999 { return simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0)) }
    if d < -0.9999 {
        var axis = simd_cross(SIMD3<Float>(1, 0, 0), a)
        if simd_length(axis) < 1e-4 { axis = simd_cross(SIMD3<Float>(0, 1, 0), a) }
        return simd_quatf(angle: .pi, axis: simd_normalize(axis))
    }
    let axis = simd_normalize(simd_cross(a, b))
    return simd_quatf(angle: acos(min(max(d, -1), 1)), axis: axis)
}
