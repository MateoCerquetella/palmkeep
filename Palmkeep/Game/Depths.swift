import Foundation
import RealityKit
import UIKit
import simd

/// What's cut into the board, and what lies under it: Chrome Heights' gap with the city far below, The Core's shaft
/// with the reactor in it. The hole is a portal lying on the deck, so you look down through your table into another world.
@MainActor
final class Depths {
    /// The hole and its trim: a child of the board.
    let root = Entity()
    /// The world under the board, on the board's own axes. Only the hole shows it.
    let world = Entity()
    /// The fire down there.
    let effects = Effects()

    private var cars: [(entity: Entity, lane: SIMD3<Float>, along: SIMD3<Float>, speed: Float, offset: Float)] = []
    private var reactor: Entity?
    private var age: Float = 0
    private var heat: Float = 0

    /// The world's far limits along a street (metres, board space).
    private static let street: Float = 1.2

    /// Nil for an arena with no hole in it.
    init?(_ arena: MapLayout) {
        root.name = "depths"
        world.name = "depthsWorld"
        world.components.set(WorldComponent())
        world.addChild(effects.root)
        root.addChild(world)
        switch arena {
        case .docks: return nil
        case .heights: buildGap()
        case .core, .gate: buildShaft()
        }
    }

    // MARK: - Chrome Heights

    private func buildGap() {
        let width = Layout.halfWidth * 2, half = Tuning.gapHalf
        cut(Self.pane, scale: SIMD3<Float>(width, 2 * half, 1))
        let art = Art.instance("ArenaHeights", shadows: false)
        for x in [Layout.lanes[0], Layout.lanes[2]] {
            if let bridge = art.flatMap({ Models.piece("Bridge", of: $0) }) {
                bridge.position.x = x
                root.addChild(bridge)
            } else {
                Models.add(root, Models.box(1, 0.002, 1), Models.metal(UIColor(red: 0.42, green: 0.45, blue: 0.52, alpha: 1), roughness: 0.4, metallic: 0.6),
                           at: SIMD3<Float>(x, 0.0006, 0), scale: SIMD3<Float>(2 * Tuning.bridgeHalf, 1, 2 * half + 0.012))
            }
        }
        // The edge of the drop on both banks, as long as the board is wide.
        for side: Float in [1, -1] {
            let lip: Entity
            if let piece = art.flatMap({ Models.piece("GapLip", of: $0) }) {
                lip = piece
                lip.scale.x = width / 0.1
            } else {
                lip = Entity()
                Models.add(lip, Models.box(1, 0.0012, 0.0022), Models.glow(Palette.gold, opacity: 0.95), at: SIMD3<Float>(0, 0.0006, 0),
                           scale: SIMD3<Float>(width, 1, 1))
            }
            lip.position.z = side * half
            lip.orientation = yawRotation(side > 0 ? 0 : .pi)
            root.addChild(lip)
            // Hazard tape behind it, where there's no bridge to walk onto.
            let clear = Tuning.bridgeHalf + 0.003, end = Layout.halfWidth - Slab.edgeBand
            for (from, to) in [(-end, Layout.lanes[0] - clear), (Layout.lanes[0] + clear, Layout.lanes[2] - clear), (Layout.lanes[2] + clear, end)] where to > from {
                let tape = Models.tape(to - from, depth: 0.005)
                tape.name = "gapTape"
                tape.position = SIMD3<Float>((from + to) / 2, 0.001, side * (half + 0.011))
                root.addChild(tape)
            }
        }
        if let wall = art.flatMap({ Models.piece("GapWall", of: $0) }) {
            wall.position.z = -half
            wall.scale.x = width / 0.1
            // Darker than the deck, and what's below darker than its own lamps: as bright as the deck it was a carpet.
            Art.unlit(wall, tint: UIColor(white: 0.62, alpha: 1))
            world.addChild(wall)
        }
        if let city = Art.instance("CityBelow", shadows: false) {
            Art.unlit(city, tint: UIColor(white: 0.68, alpha: 1))
            world.addChild(city)
        } else {
            Models.add(world, Models.box(1, 1, 1), Models.glow(UIColor(red: 0.1, green: 0.03, blue: 0.16, alpha: 1)), at: SIMD3<Float>(0, -1, -1),
                       scale: SIMD3<Float>(4, 0.02, 4))
        }
        light(at: SIMD3<Float>(0, -0.02, 0.12), color: UIColor(red: 0.85, green: 0.75, blue: 1, alpha: 1), intensity: 900, reach: 1.6)
        // Traffic: two streets, each with a stream either way on two levels.
        var rng = SplitMix(seed: 77)
        for (lane, along) in [(SIMD3<Float>(0, -0.42, -0.47), SIMD3<Float>(1, 0, 0)), (SIMD3<Float>(0, -0.42, -0.53), SIMD3<Float>(-1, 0, 0)),
                              (SIMD3<Float>(0, -0.7, -0.48), SIMD3<Float>(1, 0, 0)), (SIMD3<Float>(0.024, -0.55, -0.9), SIMD3<Float>(0, 0, -1)),
                              (SIMD3<Float>(-0.024, -0.55, -0.9), SIMD3<Float>(0, 0, 1))] {
            let speed = Float.random(in: 0.22...0.34, using: &rng)
            for k in 0..<4 {
                let car = Entity()
                car.name = "depthsCar"
                // Coming toward you a car is two white lamps, going away two red ones: from up here, a light with a tail.
                let toYou = along.z > 0
                Models.add(car, Models.box(0.006, 0.003, 0.012), Models.glow(UIColor(red: 0.08, green: 0.08, blue: 0.12, alpha: 1)), at: .zero)
                Models.add(car, Models.box(0.005, 0.0016, 0.002), Models.glow(UIColor(red: 0.9, green: 0.97, blue: 1, alpha: 1)), at: SIMD3<Float>(0, 0.001, 0.0065))
                Models.add(car, Models.box(0.0045, 0.0014, 0.026), Models.glow(toYou || k % 2 == 0 ? Palette.cyan.dimmed(0.8) : Palette.magenta),
                           at: SIMD3<Float>(0, 0.0008, -0.019))
                car.orientation = yawRotation(atan2(along.x, along.z))
                world.addChild(car)
                cars.append((car, lane, along, speed, (Float(k) + Float.random(in: 0.1...0.8, using: &rng)) / 4))
            }
        }
        placeCars()
    }

    private func placeCars() {
        for car in cars {
            var t = age * car.speed / (2 * Self.street) + car.offset
            t -= t.rounded(.down)
            car.entity.position = car.lane + car.along * ((t - 0.5) * 2 * Self.street)
            // Small in the distance, at either end: the city goes on past where they turn back.
            car.entity.scale = SIMD3<Float>(repeating: max(0.001, min(1, (0.5 - abs(t - 0.5)) * 8)))
        }
    }

    // MARK: - The Core

    private func buildShaft() {
        let r = Tuning.shaftRadius
        cut(Models.portalDisc, scale: SIMD3<Float>(r, r, 1))
        let art = Art.instance("ArenaCore", shadows: false)
        if let collar = art.flatMap({ Models.piece("ShaftCollar", of: $0) }) {
            root.addChild(collar)
        } else {
            Models.add(root, Models.annulus(inner: 0.98, outer: 1.12, name: "shaftRim"), Models.glow(Palette.orange), at: SIMD3<Float>(0, 0.0008, 0),
                       scale: SIMD3<Float>(r, 1, r))
        }
        if let hall = art.flatMap({ Models.piece("ReactorHall", of: $0) }) {
            // In the dark round the heart, which is what you're meant to see.
            Art.unlit(hall, tint: UIColor(red: 0.34, green: 0.25, blue: 0.23, alpha: 1))
            world.addChild(hall)
        } else {
            // A dark well, seen from inside.
            Models.add(world, Models.cylinder(1, 1), Models.glow(UIColor(red: 0.05, green: 0.015, blue: 0.01, alpha: 1)), at: SIMD3<Float>(0, -0.106, 0),
                       scale: SIMD3<Float>(-0.17, 0.21, 0.17))
        }
        let heart: Entity
        if let piece = art.flatMap({ Models.piece("ReactorCore", of: $0) }) {
            // Toned down like the rest of the picture, white-hot is the cream of an egg.
            Art.unlit(piece, asRendered: true)
            heart = piece
        } else {
            heart = Entity()
            Models.add(heart, Models.sphere(1), Models.glow(UIColor(red: 1, green: 0.75, blue: 0.4, alpha: 1)), at: .zero, scale: SIMD3<Float>(repeating: 0.024))
        }
        heart.position = SIMD3<Float>(0, -0.06, 0)
        world.addChild(heart)
        reactor = heart
        // The well is full of its light, in layers that lie in it: one that stood up would end in a straight line, where it came
        // through the deck. (A glow has all but gone halfway out, and the ball is 4 cm across.)
        for (color, across, up) in [(UIColor(red: 1, green: 0.42, blue: 0.1, alpha: 1), Float(0.3), Float(0.014)), (UIColor(red: 1, green: 0.56, blue: 0.2, alpha: 1), 0.19, 0.022)] {
            world.addChild(Models.patch(color, size: SIMD2<Float>(repeating: across), fade: across / 2, strength: 1, at: heart.position + SIMD3<Float>(0, up, 0)))
        }
        let glare = Models.facing(.glow, UIColor(red: 1, green: 0.86, blue: 0.6, alpha: 1), across: 0.1)
        glare.children.first?.position.z = 0.03
        glare.position = heart.position + SIMD3<Float>(0, 0.006, 0)
        world.addChild(glare)
        light(at: SIMD3<Float>(0, -0.06, 0), color: UIColor(red: 1, green: 0.6, blue: 0.25, alpha: 1), intensity: 120, reach: 0.5)
    }

    // MARK: - Both

    /// A pane of 1 x 1, standing up and facing +z, like `Models.portalDisc`.
    private static let pane: MeshResource = .generatePlane(width: 1, height: 1)

    /// Cuts a hole of this shape in the deck: a portal lying on it, onto the world below.
    private func cut(_ shape: MeshResource, scale: SIMD3<Float>) {
        let hole = ModelEntity(mesh: shape, materials: [PortalMaterial()])
        hole.name = "hole"
        var portal = PortalComponent(target: world)
        // Nothing down there pokes up out of the table, but a robot can be half in, half out.
        portal.clippingMode = .plane(.positiveZ)
        portal.crossingMode = .plane(.positiveZ)
        hole.components.set(portal)
        hole.scale = scale
        hole.position.y = 0.0004
        hole.orientation = simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0))
        root.addChild(hole)
    }

    /// The scenery has its light painted in; this is for the robots that fall past it (your room's light doesn't reach them).
    private func light(at p: SIMD3<Float>, color: UIColor, intensity: Float, reach: Float) {
        let lamp = PointLight()
        lamp.light.color = color
        lamp.light.intensity = intensity
        lamp.light.attenuationRadius = reach
        lamp.position = p
        world.addChild(lamp)
    }

    /// A robot on its way down is in the world below from the moment it drops: what's still above the deck shows too.
    func take(_ robot: Entity) {
        guard robot.parent !== world else { return }
        robot.components.set(PortalCrossingComponent())
        world.addChild(robot)
    }

    /// Where one ends, in a ball of fire of this radius.
    func burst(at p: SIMD3<Float>, size: Float) {
        effects.explosion(at: p, size: size)
        heat = 1
    }

    /// `eye`: yours, in the board's own space.
    func tick(dt: Float, eye: SIMD3<Float>) {
        effects.eye = eye
        effects.update(dt: dt)
        age += dt
        heat = max(0, heat - dt * 1.6)
        placeCars()
        if let reactor {
            reactor.orientation = yawRotation(dt * (0.7 + 6 * heat)) * reactor.orientation
            reactor.scale = SIMD3<Float>(repeating: 1 + 0.03 * sin(age * 3.2) + 0.16 * heat)
        }
    }
}
