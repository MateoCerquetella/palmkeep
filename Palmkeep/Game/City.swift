import Foundation
import RealityKit
import UIKit
import simd

/// Neon City: what's round you while the launcher is open. You stand on a rooftop at night,
/// inside a parapet with a neon top; round you, three rings of city buildings (Quaternius'
/// Downtown City MegaKit, CC0, their rooms lit) turn their fronts to you, neon signs and strips
/// on the nearer ones, red warning lights blinking on every roof, the streets glowing magenta
/// between them, and hover cars with light trails circle overhead.
/// Press Continue and it fades out for the board on your table (the arena is a separate space).
@MainActor
final class City {
    let root = Entity()
    /// Each hover car's pivot (it turns about the vertical through you) and its speed (rad/s).
    private(set) var cars: [(pivot: Entity, speed: Float)] = []
    /// The red warning lights on the roofs, the parapet and the antenna, in two groups that
    /// blink in turn.
    private(set) var beacons: [Entity] = []
    /// The buildings round you, nearest ring first: each one's ring and which of `buildings` it is.
    private(set) var towers: [(entity: Entity, ring: Int, kind: Int)] = []
    private var clock: Float = 0
    private(set) var built = false
    var subscription: EventSubscription?

    /// How far below your rooftop the streets are (m).
    static let street: Float = 20
    /// The rooftop's radius and its parapet's height (m).
    static let roof: Float = 5
    static let parapet: Float = 0.9
    /// The buildings as exported (tools/assets/import_kaykit.py: real size, front to +Z, centred
    /// on the footprint, base at 0): width (x), depth (z) and height (m). They're only ever
    /// scaled evenly, never stretched. The far rings use their low-detail copies (name + "Far").
    static let buildings: [(name: String, width: Float, depth: Float, height: Float)] = [
        ("CityTowerA", 20.6, 16.6, 28), ("CityTowerB", 15.1, 13.1, 25), ("CityTowerC", 12.4, 14.5, 17),
    ]
    static let signNames = ["PropNeonSign", "PropHoloSign"]
    /// The rings: how far out, how many, how tall (m), and how far each building may be scaled
    /// up (more and its windows would look giant). Packed side by side, like a city block.
    static let rings: [(radius: ClosedRange<Float>, count: Int, height: ClosedRange<Float>, maxScale: Float)] = [
        (50...54, 14, 20...34, 1.3), (80...88, 20, 30...50, 1.7), (120...130, 26, 42...70, 2.2),
    ]
    /// How much of its share of the ring a building may fill (the rest is the street between).
    static let packing: Float = 0.94
    /// The city's glow on the horizon: this many 8 m rings, from the streets up.
    static let hazeBands = 10

    init() { root.name = "city" }

    /// Lays the city out (once; the same every time, from a fixed seed).
    func build() {
        guard !built else { return }
        built = true
        var rng = SplitMix(seed: 2077)
        func rand(_ r: ClosedRange<Float>) -> Float { Float.random(in: r, using: &rng) }

        // The sky: a night-violet box seen from inside (one colour, so its edges never show), and
        // a magenta glow on the horizon all round: the city's light on the clouds.
        let r: Float = 260
        let night = Models.glow(UIColor(red: 0.075, green: 0.035, blue: 0.17, alpha: 1))
        for k in 0..<4 {
            let turn = yawRotation(Float(k) * .pi / 2)
            let wall = Models.add(root, .generatePlane(width: 2 * r, height: 2 * r), night, at: turn.act(SIMD3<Float>(0, 0, -r)))
            wall.orientation = turn
        }
        // The glow fades upward in thin rings (each fainter than the one below), so it has no edge.
        for j in 0..<Self.hazeBands {
            let k = Float(j) / Float(Self.hazeBands)
            let band = Models.add(root, Models.band(radius: r - 20, bottom: -Self.street + 8 * Float(j), top: -Self.street + 8 * Float(j + 1),
                                                    segments: 64, name: "cityHaze\(j)"),
                                  Models.glow(UIColor(red: 0.75, green: 0.15, blue: 0.6, alpha: 1), opacity: 0.3 * (1 - k) * (1 - k)),
                                  at: .zero)
            band.name = "haze"
        }
        let top = Models.add(root, .generatePlane(width: 2 * r, depth: 2 * r), night, at: SIMD3<Float>(0, r, 0))
        top.orientation = simd_quatf(angle: .pi, axis: SIMD3<Float>(1, 0, 0))
        Models.add(root, .generatePlane(width: 2 * r, depth: 2 * r), Models.glow(UIColor(red: 0.08, green: 0.03, blue: 0.1, alpha: 1)),
                   at: SIMD3<Float>(0, -Self.street - 1, 0))
        // The streets' light coming up between the buildings.
        Models.add(root, Models.cylinder(0.01, 1), Models.glow(UIColor(red: 0.85, green: 0.2, blue: 0.65, alpha: 1), opacity: 0.2),
                   at: SIMD3<Float>(0, -Self.street + 0.5, 0), scale: SIMD3<Float>(170, 1, 170))

        // Your rooftop: a dark steel deck inside a parapet with a neon top, and roof clutter
        // behind you.
        Models.add(root, Models.cylinder(0.3, 1), Models.metal(UIColor(red: 0.07, green: 0.075, blue: 0.09, alpha: 1), roughness: 0.55, metallic: 0.5),
                   at: SIMD3<Float>(0, -0.16, 0), scale: SIMD3<Float>(5, 1, 5))
        Models.add(root, Models.annulus(inner: 0.97, outer: 1.0, name: "cityRim"), Models.glow(Palette.cyan),
                   at: SIMD3<Float>(0, 0.005, 0), scale: SIMD3<Float>(5, 1, 5))
        Models.add(root, Models.annulus(inner: 0.6, outer: 0.61, name: "cityRing"), Models.glow(Palette.magenta, opacity: 0.6),
                   at: SIMD3<Float>(0, 0.004, 0), scale: SIMD3<Float>(5, 1, 5))
        let wall = Models.add(root, Models.band(radius: Self.roof, bottom: -0.02, top: Self.parapet, name: "cityParapet"),
                              Models.metal(UIColor(red: 0.06, green: 0.06, blue: 0.08, alpha: 1), roughness: 0.6, metallic: 0.4), at: .zero)
        wall.name = "parapet"
        Models.add(root, Models.band(radius: Self.roof - 0.01, bottom: Self.parapet - 0.035, top: Self.parapet, name: "cityParapetRim"),
                   Models.glow(Palette.cyan), at: .zero)
        let red = Models.glow(UIColor(red: 1, green: 0.12, blue: 0.1, alpha: 1))
        func beacon(at spot: SIMD3<Float>, size: Float = 0.045) {
            let light = Models.add(root, Models.sphere(1), red, at: spot, scale: SIMD3<Float>(repeating: size))
            light.name = "beacon"
            beacons.append(light)
        }
        // Red warning lights along the parapet, none straight ahead (-Z, angle 3π/2 here).
        for k in 0..<10 {
            let angle = (Float(k) + 0.5) / 10 * 2 * .pi
            guard abs(remainder(angle - 1.5 * .pi, 2 * .pi)) > 0.5 else { continue }
            beacon(at: SIMD3<Float>(cos(angle) * (Self.roof - 0.08), Self.parapet + 0.05, sin(angle) * (Self.roof - 0.08)))
        }
        // You face -Z, so angle 0 (+Z) is straight behind you and ±π/2 at your sides.
        for (name, angle, size, wide) in [("PropAirCon", Float(0.35), Float(1.0), false), ("PropAirCon", 0.75, 0.9, false),
                                          ("PropPipes", -0.4, 2.2, true), ("PropAntenna", -0.9, 2.6, false),
                                          ("PropStreetLamp", 1.45, 2.4, false), ("PropStreetLamp", -1.45, 2.4, false)] {
            guard let prop = Art.instance(name, shadows: false) else { continue }
            if wide { fit(prop, width: size) } else { fit(prop, height: size) }
            prop.position = SIMD3<Float>(sin(angle) * 4.3, 0, cos(angle) * 4.3)
            prop.orientation = yawRotation(angle + .pi)
            root.addChild(prop)
            if name == "PropAntenna" {
                beacon(at: prop.position + SIMD3<Float>(0, prop.visualBounds(relativeTo: root).max.y + 0.05, 0))
            }
        }

        // Rings of buildings standing on the streets, each turned to face you, scaled evenly to
        // its height but never wider than its share of the ring; each ring sits in the gaps of
        // the one inside it.
        towers = []
        for (k, ring) in Self.rings.enumerated() {
            for i in 0..<ring.count {
                let kindIndex = (i * 2 + k) % Self.buildings.count
                let kind = Self.buildings[kindIndex]
                guard let tower = Art.instance(k == 0 ? kind.name : kind.name + "Far", shadows: false) else { continue }
                let angle = (Float(i) + Float(k) * 0.5 + rand(-0.02...0.02)) / Float(ring.count) * 2 * .pi
                let r = rand(ring.radius)
                let share = 2 * .pi * r / Float(ring.count) * Self.packing
                let scale = min(rand(ring.height) / kind.height, share / kind.width, ring.maxScale)
                tower.scale *= scale
                tower.position = SIMD3<Float>(sin(angle) * r, -Self.street, cos(angle) * r)
                let toYou = simd_normalize(SIMD3<Float>(-tower.position.x, 0, -tower.position.z))
                tower.orientation = yawRotation(atan2(toYou.x, toYou.z))
                tower.name = "tower"
                root.addChild(tower)
                towers.append((tower, k, kindIndex))
                let top = -Self.street + kind.height * scale
                if k < 2 || i % 2 == 0 {
                    beacon(at: SIMD3<Float>(tower.position.x, top + 0.8, tower.position.z), size: k == 0 ? 0.3 : 0.5)
                }
                guard k == 0 else { continue }
                // Neon on the near ones: a sign on the front, and a strip up one front corner.
                // Out in front of the facade's trim (cornices and sills stand proud of it).
                let front = tower.position + toYou * (kind.depth * scale / 2 + 1.2)
                let side = SIMD3<Float>(toYou.z, 0, -toYou.x)
                if let sign = Art.instance(Self.signNames[i % 2], shadows: false) {
                    fit(sign, height: rand(9...12))
                    sign.position = front + side * (i % 4 < 2 ? -1 : 1) * kind.width * scale * 0.22
                        + SIMD3<Float>(0, -Self.street + kind.height * scale * rand(0.45...0.7), 0)
                    sign.orientation = tower.orientation
                    sign.name = "sign"
                    root.addChild(sign)
                }
                let color = i % 2 == 0 ? Palette.cyan : Palette.magenta
                let tall = kind.height * scale * 0.8
                Models.add(root, Models.box(1, 1, 1), Models.glow(color),
                           at: front + side * (i % 4 < 2 ? 1 : -1) * kind.width * scale * 0.49 + SIMD3<Float>(0, -Self.street + tall / 2 + 2, 0),
                           scale: SIMD3<Float>(0.35, tall, 0.35))
            }
        }

        // A few stars overhead, where the city's glow doesn't reach.
        for _ in 0..<28 {
            let yaw = rand(0...(2 * .pi))
            let up = rand(0.55...1.35)
            let dir = SIMD3<Float>(cos(up) * sin(yaw), sin(up), cos(up) * cos(yaw))
            Models.add(root, Models.sphere(1), Models.glow(UIColor(red: 1, green: 0.95, blue: 1, alpha: 1), opacity: rand(0.5...0.95)),
                       at: dir * (r - 8), scale: SIMD3<Float>(repeating: rand(0.35...0.7)))
        }

        // Hover cars on circuits overhead, each with a light trail.
        cars = []
        for i in 0..<8 {
            let pivot = Entity()
            pivot.position.y = rand(3...16)
            pivot.orientation = yawRotation(rand(0...(2 * .pi)))
            let radius = i % 2 == 0 ? rand(9...15) : rand(18...24)
            let speed = (i % 2 == 0 ? 1 : -1) * rand(0.05...0.12)
            if let car = Art.instance("PropHoverCar", shadows: false) {
                fit(car, width: 3.2)
                car.position = SIMD3<Float>(radius, 0, 0)
                // Nose along the way it flies.
                car.orientation = yawRotation(speed > 0 ? .pi : 0)
                pivot.addChild(car)
            }
            let trail = i % 2 == 0 ? Palette.cyan : Palette.magenta
            Models.add(pivot, Models.box(1, 1, 1), Models.glow(trail, opacity: 0.55),
                       at: SIMD3<Float>(radius, -0.2, (speed > 0 ? -1 : 1) * 4.5), scale: SIMD3<Float>(0.12, 0.08, 7))
            root.addChild(pivot)
            cars.append((pivot, speed))
        }
    }

    /// The cars fly, the warning lights blink (half on, then the other half).
    func update(dt: Float) {
        clock += dt
        for car in cars {
            car.pivot.orientation = yawRotation(car.speed * dt) * car.pivot.orientation
        }
        let phase = clock.truncatingRemainder(dividingBy: 1.6)
        for (i, beacon) in beacons.enumerated() {
            let start: Float = i % 2 == 0 ? 0 : 0.8
            beacon.isEnabled = phase >= start && phase < start + 0.45
        }
    }

    /// Scales a model so its height (or width) is `height` (or `width`) metres.
    private func fit(_ entity: Entity, height: Float? = nil, width: Float? = nil) {
        let b = entity.visualBounds(relativeTo: nil)
        let size = b.max - b.min
        if let height, size.y > 1e-4 { entity.scale *= height / size.y }
        if let width, max(size.x, size.z) > 1e-4 { entity.scale *= width / max(size.x, size.z) }
    }
}
