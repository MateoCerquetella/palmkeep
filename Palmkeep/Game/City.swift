import Foundation
import RealityKit
import UIKit
import simd

/// Neon City: what's round you while the launcher is open. You stand on a rooftop platform at
/// night; Kenney's towers (recoloured for night, lit windows) stand in three rings below and
/// around you, neon signs hang off the nearest ones, and hover cars circle between them. Press
/// Continue and it fades out for the board on your table (the arena is a separate space).
@MainActor
final class City {
    let root = Entity()
    /// Each hover car's pivot (it turns about the vertical through you) and its speed (rad/s).
    private(set) var cars: [(pivot: Entity, speed: Float)] = []
    private(set) var built = false
    var subscription: EventSubscription?

    static let towerNames = ["Skyline1", "Skyline2", "Skyline3", "Skyline4", "Skyline5"]
    static let signNames = ["PropNeonSign", "PropHoloSign"]
    /// How far below your rooftop the streets are (m).
    static let street: Float = 38

    init() { root.name = "city" }

    /// Lays the city out (once; the same every time, from a fixed seed).
    func build() {
        guard !built else { return }
        built = true
        var rng = SplitMix(seed: 2077)
        func rand(_ r: ClosedRange<Float>) -> Float { Float.random(in: r, using: &rng) }

        // The sky: a dark violet dome, and a magenta haze low on the horizon.
        Models.add(root, Models.sphere(1), Models.glow(UIColor(red: 0.035, green: 0.02, blue: 0.09, alpha: 1)),
                   at: .zero, scale: SIMD3<Float>(-320, 320, 320))
        Models.add(root, Models.cylinder(1, 1), Models.glow(UIColor(red: 0.55, green: 0.1, blue: 0.45, alpha: 1), opacity: 0.22),
                   at: SIMD3<Float>(0, -Self.street + 18, 0), scale: SIMD3<Float>(-240, 50, 240))

        // Your rooftop: the cyberpunk platform, its top at your floor.
        if let deck = Art.instance("IslandA") {
            fit(deck, width: 7.5)
            let b = deck.visualBounds(relativeTo: root)
            deck.position.y -= b.max.y + 0.02
            root.addChild(deck)
        }

        // Three rings of towers, taller the further out, standing on the streets below.
        let rings: [(radius: ClosedRange<Float>, count: Int, height: ClosedRange<Float>)] = [
            (16...22, 11, 30...52), (30...40, 15, 45...80), (55...75, 20, 60...115),
        ]
        var near: [Entity] = []
        for (k, ring) in rings.enumerated() {
            for i in 0..<ring.count {
                let name = Self.towerNames[Int(rand(0...Float(Self.towerNames.count) - 0.001))]
                guard let tower = Art.instance(name, shadows: false) else { continue }
                let angle = (Float(i) + rand(-0.3...0.3)) / Float(ring.count) * 2 * .pi + Float(k) * 0.4
                let r = rand(ring.radius)
                fit(tower, height: rand(ring.height))
                tower.position = SIMD3<Float>(cos(angle) * r, -Self.street, sin(angle) * r)
                tower.orientation = yawRotation(rand(0...(2 * .pi)))
                root.addChild(tower)
                if k == 0 { near.append(tower) }
            }
        }

        // Neon signs on the nearest towers, hung facing you.
        for (i, tower) in near.enumerated() where i % 2 == 0 {
            guard let sign = Art.instance(Self.signNames[i / 2 % 2], shadows: false) else { continue }
            fit(sign, height: rand(5...8))
            let toYou = simd_normalize(SIMD3<Float>(-tower.position.x, 0, -tower.position.z))
            sign.position = tower.position + toYou * 4 + SIMD3<Float>(0, Self.street + rand(-6...6), 0)
            sign.orientation = yawRotation(atan2(toYou.x, toYou.z))
            root.addChild(sign)
        }

        // Neon strips: a few tall glowing lines on the near towers, cyan and magenta.
        for (i, tower) in near.enumerated() where i % 3 == 1 {
            let toYou = simd_normalize(SIMD3<Float>(-tower.position.x, 0, -tower.position.z))
            let color = i % 2 == 0 ? Palette.cyan : Palette.magenta
            Models.add(root, Models.box(1, 1, 1), Models.glow(color),
                       at: tower.position + toYou * 3.2 + SIMD3<Float>(0, Self.street - 4, 0), scale: SIMD3<Float>(0.35, 22, 0.35))
        }

        // Hover cars on circuits between the towers, each with a light trail.
        cars = []
        for i in 0..<8 {
            let pivot = Entity()
            pivot.position.y = rand(-14...14)
            pivot.orientation = yawRotation(rand(0...(2 * .pi)))
            let radius = rand(11...44)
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

    /// The cars fly.
    func update(dt: Float) {
        for car in cars {
            car.pivot.orientation = yawRotation(car.speed * dt) * car.pivot.orientation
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
