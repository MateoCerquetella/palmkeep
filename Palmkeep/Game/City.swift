import Foundation
import RealityKit
import UIKit
import simd

/// Neon City: what's round you while the launcher is open. Two ways to see it (Settings >
/// Advanced):
/// - Through your walls (the default): you stay in your real room, and every wall the headset
///   finds becomes a neon-framed window looking out on the city from high up a tower.
/// - All round you: the city replaces your room and you stand on a rooftop.
/// Either way it's the same city: Kenney's towers (recoloured for night, lit windows) in three
/// rings below you, neon signs on the nearest, hover cars circling between them.
@MainActor
final class City {
    let root = Entity()
    /// The city itself: sky, towers, signs, stars and cars. Through the walls it's a portal world,
    /// seen only through the windows.
    let world = Entity()
    /// The rooftop you stand on when the city is all round you.
    let roof = Entity()
    /// The windows in your walls.
    let windows = Entity()
    /// Each hover car's pivot (it turns about the vertical through you) and its speed (rad/s).
    private(set) var cars: [(pivot: Entity, speed: Float)] = []
    private(set) var built = false
    private(set) var throughWalls = false
    var subscription: EventSubscription?

    static let towerNames = ["Skyline1", "Skyline2", "Skyline3", "Skyline4", "Skyline5"]
    static let signNames = ["PropNeonSign", "PropHoloSign"]
    /// How far below you the streets are (m).
    static let street: Float = 38

    /// A window in one of your walls: its centre, the way it faces (into the room), its size (m).
    struct Window: Equatable {
        var center: SIMD3<Float>
        var facing: SIMD3<Float>
        var width: Float
        var height: Float
    }

    /// Before any wall is found (or without permission to look): one wide window ahead of you,
    /// a backdrop round the menu.
    static let fallbackWindow = Window(center: SIMD3<Float>(0, 1.6, -2.8), facing: SIMD3<Float>(0, 0, 1), width: 3.2, height: 1.8)
    /// Through the walls, your room is a penthouse: the city sits this much lower, so the windows
    /// look out over the near rooftops at the skyline instead of into the next tower's wall.
    static let penthouseDrop: Float = 28
    /// At most this many windows, the nearest walls first.
    static let maxWindows = 6

    init() {
        root.name = "city"
        world.name = "cityWorld"
        roof.name = "cityRoof"
        windows.name = "cityWindows"
        for part in [world, roof, windows] { root.addChild(part) }
    }

    /// Through your walls, or all round you.
    func show(throughWalls on: Bool) {
        throughWalls = on
        world.position.y = on ? -Self.penthouseDrop : 0
        if on {
            world.components.set(WorldComponent())
        } else {
            world.components.remove(WorldComponent.self)
        }
        roof.isEnabled = !on
        windows.isEnabled = on
        if on && windows.children.isEmpty { placeWindows([Self.fallbackWindow]) }
    }

    /// Where the windows go for these walls: one per wall big enough, centred on it at about eye
    /// height, framed in from its edges, facing you. None found: the window ahead of you.
    static func windowPlan(for walls: [WallSurface], from viewer: SIMD3<Float> = .zero) -> [Window] {
        func flat(_ v: SIMD3<Float>) -> SIMD3<Float> { SIMD3<Float>(v.x, 0, v.z) }
        var plan: [Window] = []
        for wall in walls.sorted(by: { simd_length(flat($0.center - viewer)) < simd_length(flat($1.center - viewer)) }) {
            let toYou = flat(viewer - wall.center)
            let distance = simd_length(toYou)
            guard distance > 0.4, distance < 12, simd_length(flat(wall.normal)) > 1e-3 else { continue }
            var facing = simd_normalize(flat(wall.normal))
            if simd_dot(facing, toYou) < 0 { facing = -facing }
            // A frame's width in from the wall's edges, no wider than a big picture window.
            let width = min(wall.width - 0.4, 3.2)
            let height = min(wall.height - 0.4, 1.7)
            guard width >= 0.6, height >= 0.6 else { continue }
            let bottom = wall.center.y - wall.height / 2 + 0.2 + height / 2
            let top = wall.center.y + wall.height / 2 - 0.2 - height / 2
            let y = min(max(1.45, bottom), top)
            let center = SIMD3<Float>(wall.center.x, y, wall.center.z) + facing * 0.01
            // The same wall found twice (or two pieces of one): one window.
            let overlaps = plan.contains { other in
                simd_dot(other.facing, facing) > 0.9 && abs(simd_dot(other.center - center, facing)) < 0.3
                    && simd_length(flat(other.center - center)) < (other.width + width) / 2
            }
            if overlaps { continue }
            plan.append(Window(center: center, facing: facing, width: width, height: height))
            if plan.count == maxWindows { break }
        }
        return plan.isEmpty ? [fallbackWindow] : plan
    }

    /// The windows, as planned: each a portal onto the city in a dark frame lined with neon.
    func placeWindows(_ plan: [Window]) {
        while windows.children.count > plan.count { windows.children[windows.children.count - 1].removeFromParent() }
        while windows.children.count < plan.count { windows.addChild(makeWindow()) }
        for (frame, window) in zip(windows.children, plan) {
            frame.position = window.center
            frame.orientation = yawRotation(atan2(window.facing.x, window.facing.z))
            let w = window.width, h = window.height
            frame.findEntity(named: "pane")?.scale = SIMD3<Float>(w, h, 1)
            // The frame's four sides: dark steel, and a neon line just inside it.
            for (name, size, at) in [("top", SIMD2<Float>(w + 0.16, 0.08), SIMD2<Float>(0, h / 2 + 0.04)),
                                     ("bottom", SIMD2<Float>(w + 0.16, 0.08), SIMD2<Float>(0, -h / 2 - 0.04)),
                                     ("left", SIMD2<Float>(0.08, h), SIMD2<Float>(-w / 2 - 0.04, 0)),
                                     ("right", SIMD2<Float>(0.08, h), SIMD2<Float>(w / 2 + 0.04, 0))] {
                frame.findEntity(named: "frame-" + name)?.scale = SIMD3<Float>(size.x, size.y, 0.05)
                frame.findEntity(named: "frame-" + name)?.position = SIMD3<Float>(at.x, at.y, 0.02)
                let horizontal = size.x > size.y
                let inset = SIMD2<Float>(at.x == 0 ? 0 : (at.x > 0 ? -0.045 : 0.045), at.y == 0 ? 0 : (at.y > 0 ? -0.045 : 0.045))
                frame.findEntity(named: "neon-" + name)?.scale = horizontal ? SIMD3<Float>(w, 0.012, 0.012) : SIMD3<Float>(0.012, h, 0.012)
                frame.findEntity(named: "neon-" + name)?.position = SIMD3<Float>(at.x + inset.x, at.y + inset.y, 0.045)
            }
        }
    }

    /// About twice a second (at 90 frames a second): new or moved walls get their windows.
    func follow(_ room: RoomWalls) {
        wallCheckIn -= 1
        guard wallCheckIn <= 0 else { return }
        wallCheckIn = 45
        guard room.version != wallsSeen else { return }
        wallsSeen = room.version
        placeWindows(Self.windowPlan(for: Array(room.walls.values)))
    }
    private var wallsSeen = -1
    private var wallCheckIn = 0

    /// The current windows (for the checks).
    var windowFrames: [Entity] { windows.children.map { $0 } }

    private func makeWindow() -> Entity {
        let frame = Entity()
        frame.name = "cityWindow"
        let pane = ModelEntity(mesh: .generatePlane(width: 1, height: 1), materials: [PortalMaterial()])
        pane.name = "pane"
        var portal = PortalComponent(target: world)
        // Nothing of the city pokes into your room.
        portal.clippingMode = .plane(.positiveZ)
        pane.components.set(portal)
        frame.addChild(pane)
        let steel = Models.metal(UIColor(red: 0.06, green: 0.065, blue: 0.08, alpha: 1), roughness: 0.4, metallic: 0.8)
        for name in ["top", "bottom", "left", "right"] {
            Models.add(frame, Models.box(1, 1, 1), steel, at: .zero).name = "frame-" + name
            Models.add(frame, Models.box(1, 1, 1), Models.glow(name == "top" || name == "bottom" ? Palette.magenta : Palette.cyan),
                       at: .zero).name = "neon-" + name
        }
        return frame
    }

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
        let haze = Models.glow(UIColor(red: 0.75, green: 0.15, blue: 0.6, alpha: 1), opacity: 0.22)
        for k in 0..<4 {
            let turn = yawRotation(Float(k) * .pi / 2)
            let wall = Models.add(world, .generatePlane(width: 2 * r, height: 2 * r), night, at: turn.act(SIMD3<Float>(0, 0, -r)))
            wall.orientation = turn
            // Two overlapping bands, so the glow is brightest at the horizon and fades upward.
            for (height, y) in [(Float(90), Float(20)), (Float(40), Float(4))] {
                let glow = Models.add(world, .generatePlane(width: 2 * r, height: height), haze,
                                      at: turn.act(SIMD3<Float>(0, y, -r + 2)))
                glow.orientation = turn
            }
        }
        let top = Models.add(world, .generatePlane(width: 2 * r, depth: 2 * r), night, at: SIMD3<Float>(0, r, 0))
        top.orientation = simd_quatf(angle: .pi, axis: SIMD3<Float>(1, 0, 0))
        Models.add(world, .generatePlane(width: 2 * r, depth: 2 * r), Models.glow(UIColor(red: 0.08, green: 0.03, blue: 0.1, alpha: 1)),
                   at: SIMD3<Float>(0, -Self.street - 1, 0))

        // Your rooftop, when the city is all round you: a square steel deck, and roof clutter
        // behind you.
        Models.add(roof, Models.box(1, 1, 1), Models.metal(UIColor(red: 0.07, green: 0.075, blue: 0.09, alpha: 1), roughness: 0.55, metallic: 0.5),
                   at: SIMD3<Float>(0, -0.15, 0), scale: SIMD3<Float>(10, 0.3, 10))
        // You face -Z, so angle 0 (+Z) is straight behind you and ±π/2 at your sides.
        for (name, angle, size, wide) in [("PropAirCon", Float(0.35), Float(1.0), false), ("PropAirCon", 0.75, 0.9, false),
                                          ("PropPipes", -0.4, 2.2, true), ("PropAntenna", -0.9, 2.6, false),
                                          ("PropStreetLamp", 1.45, 2.4, false), ("PropStreetLamp", -1.45, 2.4, false)] {
            guard let prop = Art.instance(name, shadows: false) else { continue }
            if wide { fit(prop, width: size) } else { fit(prop, height: size) }
            prop.position = SIMD3<Float>(sin(angle) * 4.3, 0, cos(angle) * 4.3)
            prop.orientation = yawRotation(angle + .pi)
            roof.addChild(prop)
        }

        // Three rings of towers, taller the further out, standing on the streets below.
        // Each tower gets a slim footprint and is stretched to its height: the skyline models are
        // squat blocks, and scaled up whole they'd be as wide as they're tall and stand on top of you.
        let rings: [(radius: ClosedRange<Float>, count: Int, height: ClosedRange<Float>, width: ClosedRange<Float>)] = [
            (45...55, 12, 45...70, 10...15), (75...95, 16, 60...100, 14...20), (125...170, 22, 80...140, 18...28),
        ]
        var near: [Entity] = []
        for (k, ring) in rings.enumerated() {
            for i in 0..<ring.count {
                let name = Self.towerNames[Int(rand(0...Float(Self.towerNames.count) - 0.001))]
                guard let tower = Art.instance(name, shadows: false) else { continue }
                let angle = (Float(i) + rand(-0.3...0.3)) / Float(ring.count) * 2 * .pi + Float(k) * 0.4
                let r = rand(ring.radius)
                fit(tower, width: rand(ring.width))
                stretch(tower, height: rand(ring.height))
                tower.position = SIMD3<Float>(cos(angle) * r, -Self.street, sin(angle) * r)
                tower.orientation = yawRotation(rand(0...(2 * .pi)))
                world.addChild(tower)
                if k == 0 { near.append(tower) }
            }
        }

        // Neon signs on the faces of the nearest towers, turned to you, and tall neon strips.
        for (i, tower) in near.enumerated() {
            let toYou = simd_normalize(SIMD3<Float>(-tower.position.x, 0, -tower.position.z))
            let b = tower.visualBounds(relativeTo: world)
            let face = max(b.max.x - b.min.x, b.max.z - b.min.z) * 0.5 + 0.4
            if i % 2 == 0, let sign = Art.instance(Self.signNames[i / 2 % 2], shadows: false) {
                fit(sign, height: rand(6...8.5))
                sign.position = tower.position + toYou * face + SIMD3<Float>(0, Self.street + rand(0...14), 0)
                sign.orientation = yawRotation(atan2(toYou.x, toYou.z))
                world.addChild(sign)
            } else {
                let color = i % 4 == 1 ? Palette.cyan : Palette.magenta
                Models.add(world, Models.box(1, 1, 1), Models.glow(color),
                           at: tower.position + toYou * face + SIMD3<Float>(0, Self.street - 6, 0), scale: SIMD3<Float>(0.5, 36, 0.5))
            }
        }

        // A few stars overhead, where the city's glow doesn't reach.
        for _ in 0..<28 {
            let yaw = rand(0...(2 * .pi))
            let up = rand(0.55...1.35)
            let dir = SIMD3<Float>(cos(up) * sin(yaw), sin(up), cos(up) * cos(yaw))
            Models.add(world, Models.sphere(1), Models.glow(UIColor(red: 1, green: 0.95, blue: 1, alpha: 1), opacity: rand(0.5...0.95)),
                       at: dir * (r - 8), scale: SIMD3<Float>(repeating: rand(0.35...0.7)))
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
            world.addChild(pivot)
            cars.append((pivot, speed))
        }
    }

    /// The cars fly.
    func update(dt: Float) {
        for car in cars {
            car.pivot.orientation = yawRotation(car.speed * dt) * car.pivot.orientation
        }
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
