import Foundation
import RealityKit
import UIKit
import simd

/// Neon City: what's round you while the launcher is open. You stand on a rooftop at night,
/// inside a parapet with a neon top and red warning lights blinking on it; past it a real night
/// skyline (Poly Haven's Shanghai Bund, CC0, graded to the city's colours) rings the horizon,
/// and hover cars with light trails circle overhead.
/// Press Continue and it fades out for the board on your table (the arena is a separate space).
@MainActor
final class City {
    let root = Entity()
    /// Each hover car's pivot (it turns about the vertical through you) and its speed (rad/s).
    private(set) var cars: [(pivot: Entity, speed: Float)] = []
    /// The red warning lights on the parapet and the antenna, in two groups that blink in turn.
    private(set) var beacons: [Entity] = []
    /// The real night skyline round the horizon, if its texture loaded.
    private(set) var skyline: Entity?
    private var clock: Float = 0
    private(set) var built = false
    var subscription: EventSubscription?

    /// How far below your rooftop the streets are (m).
    static let street: Float = 38
    /// The rooftop's radius and its parapet's height (m): standing, the parapet's top lines up
    /// with the far skyline's foot, so the empty streets far below never show.
    static let roof: Float = 5
    static let parapet: Float = 0.9
    /// The far skyline band: radius, foot and top (m).
    /// Its foot is at the streets and it's as tall as the picture allows (8192 x 983 once round
    /// the horizon: 170 m at 225 m out, the real skyline one and a half times life size).
    static let skylineBand: (radius: Float, bottom: Float, top: Float) = (225, -street, 2 * .pi * 225 * 983 / 8192 - street)
    /// Where across the picture (0 left, 1 right) is straight ahead: between the TV tower and the
    /// Shanghai Tower, so they stand either side of the menu.
    static let skylineAhead: Float = 0.452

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
            // The far city: a band round the horizon, the skyline once round, turned so its middle
            // (the band's middle is at -Z) is where `skylineAhead` says.
            let band = Self.skylineBand
            self.skyline = Models.add(root, Models.band(radius: band.radius, bottom: band.bottom, top: band.top, name: "citySkyline"),
                                      skyline, at: .zero)
            self.skyline?.name = "skyline"
            self.skyline?.orientation = yawRotation(2 * .pi * (Self.skylineAhead - 0.5))
        }
        let top = Models.add(root, .generatePlane(width: 2 * r, depth: 2 * r), night, at: SIMD3<Float>(0, r, 0))
        top.orientation = simd_quatf(angle: .pi, axis: SIMD3<Float>(1, 0, 0))
        Models.add(root, .generatePlane(width: 2 * r, depth: 2 * r), Models.glow(UIColor(red: 0.08, green: 0.03, blue: 0.1, alpha: 1)),
                   at: SIMD3<Float>(0, -Self.street - 1, 0))
        // The streets' light coming up between the towers.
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
        func beacon(at spot: SIMD3<Float>) {
            let light = Models.add(root, Models.sphere(1), red, at: spot, scale: SIMD3<Float>(repeating: 0.045))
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

    /// Scales a model so its height (or width) is `height` (or `width`) metres.
    private func fit(_ entity: Entity, height: Float? = nil, width: Float? = nil) {
        let b = entity.visualBounds(relativeTo: nil)
        let size = b.max - b.min
        if let height, size.y > 1e-4 { entity.scale *= height / size.y }
        if let width, max(size.x, size.z) > 1e-4 { entity.scale *= width / max(size.x, size.z) }
    }
}
