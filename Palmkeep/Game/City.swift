import Foundation
import RealityKit
import UIKit
import simd

/// Neon City: what's round you while the launcher is open. You stand on a rooftop platform at
/// night; Kenney's towers (recoloured for night, lit windows) stand in two rings below and
/// around you with red warning lights blinking on their tops, neon signs hang off the nearest
/// ones, streams of traffic and hover cars circle between them, and behind it all a real night
/// skyline (Poly Haven's Shanghai Bund, CC0, graded to the city's colours) rings the horizon,
/// open to you straight ahead.
/// Press Continue and it fades out for the board on your table (the arena is a separate space).
@MainActor
final class City {
    let root = Entity()
    /// Each hover car's pivot (it turns about the vertical through you) and its speed (rad/s).
    private(set) var cars: [(pivot: Entity, speed: Float)] = []
    /// Streams of traffic: rings of light dashes turning round you (rad/s).
    private(set) var lanes: [(ring: Entity, speed: Float)] = []
    /// The red warning lights on the tower tops, in two groups that blink in turn.
    private(set) var beacons: [Entity] = []
    /// The real night skyline round the horizon, if its texture loaded.
    private(set) var skyline: Entity?
    private var clock: Float = 0
    private(set) var built = false
    var subscription: EventSubscription?

    static let towerNames = ["Skyline1", "Skyline2", "Skyline3", "Skyline4", "Skyline5"]
    static let signNames = ["PropNeonSign", "PropHoloSign"]
    /// How far below your rooftop the streets are (m).
    static let street: Float = 38
    /// Half the angle straight ahead (-Z) kept clear of towers, so the far skyline shows (rad).
    static let openView: Float = 0.62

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
        let skyline = Self.skylineMaterial
        let haze = Models.glow(UIColor(red: 0.75, green: 0.15, blue: 0.6, alpha: 1), opacity: 0.22)
        for k in 0..<4 {
            let turn = yawRotation(Float(k) * .pi / 2)
            let wall = Models.add(root, .generatePlane(width: 2 * r, height: 2 * r), night, at: turn.act(SIMD3<Float>(0, 0, -r)))
            wall.orientation = turn
            guard skyline == nil else { continue }
            // No skyline texture: a plain magenta glow on the horizon instead.
            for (height, y) in [(Float(90), Float(20)), (Float(40), Float(4))] {
                let glow = Models.add(root, .generatePlane(width: 2 * r, height: height), haze,
                                      at: turn.act(SIMD3<Float>(0, y, -r + 2)))
                glow.orientation = turn
            }
        }
        if let skyline {
            // The far city: a band round the horizon, the skyline twice (once mirrored), each half
            // the way round and as tall as its picture allows (8192 x 723: 125 m at 225 m out);
            // its foot below your eye line, where the streets would be.
            self.skyline = Models.add(root, Models.band(radius: 225, bottom: -30, top: 95, name: "citySkyline"), skyline, at: .zero)
            self.skyline?.name = "skyline"
        }
        let top = Models.add(root, .generatePlane(width: 2 * r, depth: 2 * r), night, at: SIMD3<Float>(0, r, 0))
        top.orientation = simd_quatf(angle: .pi, axis: SIMD3<Float>(1, 0, 0))
        Models.add(root, .generatePlane(width: 2 * r, depth: 2 * r), Models.glow(UIColor(red: 0.08, green: 0.03, blue: 0.1, alpha: 1)),
                   at: SIMD3<Float>(0, -Self.street - 1, 0))
        // The streets' light coming up between the towers.
        Models.add(root, Models.cylinder(0.01, 1), Models.glow(UIColor(red: 0.85, green: 0.2, blue: 0.65, alpha: 1), opacity: 0.2),
                   at: SIMD3<Float>(0, -Self.street + 0.5, 0), scale: SIMD3<Float>(170, 1, 170))

        // Your rooftop: a dark steel deck with a neon edge, and roof clutter behind you.
        Models.add(root, Models.cylinder(0.3, 1), Models.metal(UIColor(red: 0.07, green: 0.075, blue: 0.09, alpha: 1), roughness: 0.55, metallic: 0.5),
                   at: SIMD3<Float>(0, -0.16, 0), scale: SIMD3<Float>(5, 1, 5))
        Models.add(root, Models.annulus(inner: 0.97, outer: 1.0, name: "cityRim"), Models.glow(Palette.cyan),
                   at: SIMD3<Float>(0, 0.005, 0), scale: SIMD3<Float>(5, 1, 5))
        Models.add(root, Models.annulus(inner: 0.6, outer: 0.61, name: "cityRing"), Models.glow(Palette.magenta, opacity: 0.6),
                   at: SIMD3<Float>(0, 0.004, 0), scale: SIMD3<Float>(5, 1, 5))
        // You face -Z, so angle 0 (+Z) is straight behind you and ±π/2 at your sides.
        for (name, angle, size, wide) in [("PropAirCon", Float(0.35), Float(1.0), false), ("PropAirCon", 0.75, 0.9, false),
                                          ("PropPipes", -0.4, 2.2, true), ("PropAntenna", -0.9, 2.6, false),
                                          ("PropStreetLamp", 1.45, 2.4, false), ("PropStreetLamp", -1.45, 2.4, false)] {
            guard let prop = Art.instance(name, shadows: false) else { continue }
            if wide { fit(prop, width: size) } else { fit(prop, height: size) }
            prop.position = SIMD3<Float>(sin(angle) * 4.3, 0, cos(angle) * 4.3)
            prop.orientation = yawRotation(angle + .pi)
            root.addChild(prop)
        }

        // Two rings of towers standing on the streets below, framing you left, right and behind;
        // straight ahead the view stays open to the far skyline. Each tower gets a slim footprint
        // and is stretched to its height: the skyline models are squat blocks, and scaled up whole
        // they'd be as wide as they're tall and stand on top of you.
        let rings: [(radius: ClosedRange<Float>, count: Int, height: ClosedRange<Float>, width: ClosedRange<Float>)] = [
            (45...55, 12, 45...70, 10...15), (75...95, 14, 45...78, 14...20),
        ]
        var near: [Entity] = []
        for (k, ring) in rings.enumerated() {
            for i in 0..<ring.count {
                let name = Self.towerNames[Int(rand(0...Float(Self.towerNames.count) - 0.001))]
                guard let tower = Art.instance(name, shadows: false) else { continue }
                let angle = (Float(i) + rand(-0.3...0.3)) / Float(ring.count) * 2 * .pi + Float(k) * 0.4
                let r = rand(ring.radius)
                // Straight ahead (-Z, angle 3π/2 here) stays open.
                guard abs(remainder(angle - 1.5 * .pi, 2 * .pi)) > Self.openView else { continue }
                fit(tower, width: rand(ring.width))
                stretch(tower, height: rand(ring.height))
                tower.position = SIMD3<Float>(cos(angle) * r, -Self.street, sin(angle) * r)
                tower.orientation = yawRotation(rand(0...(2 * .pi)))
                root.addChild(tower)
                if k == 0 { near.append(tower) }
                // A red warning light on every roof, blinking.
                do {
                    let top = tower.visualBounds(relativeTo: root).max.y
                    let beacon = Models.add(root, Models.sphere(1), Models.glow(UIColor(red: 1, green: 0.12, blue: 0.1, alpha: 1)),
                                            at: SIMD3<Float>(tower.position.x, top + 0.6, tower.position.z),
                                            scale: SIMD3<Float>(repeating: k == 0 ? 0.35 : 0.6))
                    beacon.name = "beacon"
                    beacons.append(beacon)
                }
            }
        }

        // Neon signs on the faces of the nearest towers, turned to you, and tall neon strips.
        for (i, tower) in near.enumerated() {
            let toYou = simd_normalize(SIMD3<Float>(-tower.position.x, 0, -tower.position.z))
            let b = tower.visualBounds(relativeTo: root)
            let face = max(b.max.x - b.min.x, b.max.z - b.min.z) * 0.5 + 0.4
            if i % 2 == 0, let sign = Art.instance(Self.signNames[i / 2 % 2], shadows: false) {
                fit(sign, height: rand(6...8.5))
                sign.position = tower.position + toYou * face + SIMD3<Float>(0, Self.street + rand(0...14), 0)
                sign.orientation = yawRotation(atan2(toYou.x, toYou.z))
                root.addChild(sign)
            } else {
                let color = i % 4 == 1 ? Palette.cyan : Palette.magenta
                Models.add(root, Models.box(1, 1, 1), Models.glow(color),
                           at: tower.position + toYou * face + SIMD3<Float>(0, Self.street - 6, 0), scale: SIMD3<Float>(0.5, 36, 0.5))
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

        // Streams of traffic between the towers: rings of light dashes, headlights one way and
        // tail lights the other, at a few heights.
        lanes = []
        for (radius, y, color, speed, spacing) in [
            (Float(30), Float(4), UIColor(red: 0.6, green: 0.95, blue: 1, alpha: 1), Float(0.05), Float(3.5)),
            (36, -9, UIColor(red: 1, green: 0.2, blue: 0.25, alpha: 1), -0.04, 3.5),
            (62, 9, UIColor(red: 1, green: 0.35, blue: 0.85, alpha: 1), 0.03, 4.5),
            (68, -20, UIColor(red: 1, green: 0.85, blue: 0.55, alpha: 1), -0.025, 4.5),
            (110, 3, UIColor(red: 0.5, green: 0.9, blue: 1, alpha: 1), 0.015, 6),
        ] {
            let count = Int(2 * .pi * radius / spacing)
            let ring = Models.add(root, Models.dashRing(radius: radius, count: count, length: 0.8, thickness: 0.14, name: "lane\(Int(radius))"),
                                  Models.glow(color), at: SIMD3<Float>(0, y, 0))
            ring.name = "lane"
            ring.orientation = yawRotation(rand(0...(2 * .pi)))
            lanes.append((ring, speed))
        }

        // Hover cars on circuits between the towers, each with a light trail.
        cars = []
        for i in 0..<8 {
            let pivot = Entity()
            pivot.position.y = rand(-14...14)
            pivot.orientation = yawRotation(rand(0...(2 * .pi)))
            let radius = i % 2 == 0 ? rand(10...20) : rand(26...34)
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

    /// The cars fly, the traffic streams, the warning lights blink (half on, then the other half).
    func update(dt: Float) {
        clock += dt
        for car in cars {
            car.pivot.orientation = yawRotation(car.speed * dt) * car.pivot.orientation
        }
        for lane in lanes {
            lane.ring.orientation = yawRotation(lane.speed * dt) * lane.ring.orientation
        }
        let phase = clock.truncatingRemainder(dividingBy: 1.6)
        for (i, beacon) in beacons.enumerated() {
            let start: Float = i % 2 == 0 ? 0 : 0.8
            beacon.isEnabled = phase >= start && phase < start + 0.45
        }
    }

    /// The far skyline's material: the graded panorama strip, unlit (it's light, not lit).
    static var skylineMaterial: UnlitMaterial? {
        guard let image = UIImage(named: "city_skyline.jpg")?.cgImage,
              let texture = try? TextureResource(image: image, withName: "city_skyline", options: .init(semantic: .color)) else {
            print("Palmkeep: city skyline texture missing, using the plain horizon glow")
            return nil
        }
        var material = UnlitMaterial(color: .white)
        material.color = .init(tint: .white, texture: .init(texture))
        return material
    }

    /// Scales a model's height alone to `height` metres.
    private func stretch(_ entity: Entity, height: Float) {
        let b = entity.visualBounds(relativeTo: nil)
        if b.max.y - b.min.y > 1e-4 { entity.scale.y *= height / (b.max.y - b.min.y) }
    }

    /// Scales a model so its height (or width) is `height` (or `width`) metres.
    private func fit(_ entity: Entity, height: Float? = nil, width: Float? = nil) {
        let b = entity.visualBounds(relativeTo: nil)
        let size = b.max - b.min
        if let height, size.y > 1e-4 { entity.scale *= height / size.y }
        if let width, max(size.x, size.z) > 1e-4 { entity.scale *= width / max(size.x, size.z) }
    }
}
