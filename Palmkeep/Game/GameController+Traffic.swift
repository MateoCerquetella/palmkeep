import Foundation
import RealityKit
import UIKit
import simd

/// Hover traffic (a grid event from Skyline on): the city's cars cut across your table. A lane
/// lights up amber and blinks, then a hover car screams through it low over the board and knocks
/// every robot in its path off the side, theirs and yours. Clear your robots out of a lit lane,
/// or herd theirs into it. Later districts send more cars.
extension Tuning {
    /// Seconds a lane blinks before its car comes, and the car's crossing.
    static let trafficWarning: Float = 2.2
    static let trafficCross: Float = 0.9
    /// Half a lane's depth: a robot this close to the car's line (plus its own radius) is hit.
    static let trafficReach: Float = 0.03
    /// How hard a car throws what it hits: harder than a strong flick (about 2), so a trooper hit
    /// on the far side still clears the edge.
    static let trafficPower: Float = 3
    /// The car's length along its way, and how high it flies.
    static let trafficCarLength: Float = 0.11
    static let trafficHeight: Float = 0.014
    /// Seconds between one car's lane lighting up and the next's.
    static let trafficStagger: Float = 1.6
}

/// One car's run: its lane (z), which way it flies (+1: toward +x), and when it starts blinking.
struct TrafficRun {
    let z: Float
    let way: Float
    let start: Float
    var lane: Entity?
    var car: Entity?
    var hit: Set<ObjectIdentifier> = []
}

extension GridEvent {
    /// Cars per traffic event: two in Chrome Heights, three in The Core.
    static func trafficCars(district: Int) -> Int { district >= 2 ? 3 : 2 }
}

extension GameController {
    /// The traffic event's length for this level: each car starts a beat after the one before.
    var trafficLength: Float {
        let cars = Float(GridEvent.trafficCars(district: level.district))
        return (cars - 1) * Tuning.trafficStagger + Tuning.trafficWarning + Tuning.trafficCross
    }

    /// The lanes, spread over the middle of the board (never over a base), in a random order.
    func startTraffic() {
        endTraffic()
        let cars = GridEvent.trafficCars(district: level.district)
        let span = Layout.halfDepth * 0.5
        var lanes = (0..<cars).map { i -> Float in
            cars == 1 ? 0 : -span + 2 * span * Float(i) / Float(cars - 1)
        }
        lanes.shuffle()
        // Past the shaft or the gap, not over it.
        let clear = mapLayout == .docks ? 0 : Tuning.shaftRadius + Tuning.trafficReach + 0.02
        traffic = lanes.enumerated().map { i, z in
            TrafficRun(z: (abs(z) < clear ? (Bool.random() ? clear : -clear) : z) + Float.random(in: -0.02...0.02), way: i % 2 == 0 ? 1 : -1, start: Float(i) * Tuning.trafficStagger)
        }
    }

    func endTraffic() {
        for run in traffic {
            run.lane?.removeFromParent()
            run.car?.removeFromParent()
        }
        traffic = []
    }

    /// Where a run's car is across the board (x), or nil before it comes or once it's gone.
    func trafficX(_ run: TrafficRun, at time: Float) -> Float? {
        let t = time - run.start - Tuning.trafficWarning
        guard t >= 0, t <= Tuning.trafficCross else { return nil }
        let edge = Layout.halfWidth + Tuning.trafficCarLength
        return run.way * (-edge + 2 * edge * t / Tuning.trafficCross)
    }

    func tickTraffic(time: Float) {
        guard let board else { return }
        for i in traffic.indices {
            var run = traffic[i]
            let local = time - run.start
            guard local >= 0 else { continue }
            if run.lane == nil && local < Tuning.trafficWarning + Tuning.trafficCross {
                run.lane = makeLane(z: run.z, way: run.way)
                board.addChild(run.lane!)
                play(.alarm, at: SIMD3<Float>(run.way * -Layout.halfWidth, 0.02, run.z))
            }
            if let x = trafficX(run, at: time) {
                if run.car == nil {
                    let car = makeCar(way: run.way)
                    board.addChild(car)
                    run.car = car
                    play(.whoosh, at: SIMD3<Float>(x, 0.02, run.z))
                }
                run.car?.position = SIMD3<Float>(x, Tuning.trafficHeight, run.z)
                run.lane?.isEnabled = true
                hitTraffic(&run, x: x)
            } else if local >= Tuning.trafficWarning + Tuning.trafficCross {
                run.car?.removeFromParent()
                run.car = nil
                run.lane?.removeFromParent()
                run.lane = nil
            } else {
                // The warning: the lane blinks, faster as the car gets close.
                let rate: Float = local > Tuning.trafficWarning * 0.6 ? 12 : 6
                run.lane?.isEnabled = Int(local * rate) % 2 == 0
            }
            traffic[i] = run
        }
    }

    /// Everything on the ground in the car's way goes flying off the side it's heading for.
    private func hitTraffic(_ run: inout TrafficRun, x: Float) {
        var struck = 0
        for c in combatants where c.role == .unit && c.isTargetable && !c.isFlying && c.state != .airborne
            && !run.hit.contains(ObjectIdentifier(c))
            && abs(c.position.z - run.z) < Tuning.trafficReach + c.stats.radius
            && abs(c.position.x - x) < Tuning.trafficCarLength / 2 + c.stats.radius {
            run.hit.insert(ObjectIdentifier(c))
            let dir = simd_normalize(SIMD3<Float>(run.way, 0, Float.random(in: -0.25...0.25)))
            // A car hits theirs as hard as yours: their grip is for your fingers.
            launch(c, along: dir, power: Tuning.trafficPower * (c.team == .enemy ? grip : 1))
            effects.impact(at: c.aimPoint, color: Palette.gold)
            struck += 1
        }
        if struck > 0 {
            play(.punch, at: SIMD3<Float>(x, 0.02, run.z))
            if struck >= 2 {
                popup("ROADKILL ×\(struck)", at: SIMD3<Float>(x, 0.05, run.z), style: .callout, tone: .gold, life: 1)
            }
        }
    }

    /// The lit lane: an amber strip across the board, and chevrons pointing the car's way.
    private func makeLane(z: Float, way: Float) -> Entity {
        let lane = Entity()
        lane.name = "trafficLane"
        let width = Layout.halfWidth * 2
        let depth = Tuning.trafficReach * 2
        Models.add(lane, Models.box(width, 0.0006, depth), Models.glow(Palette.gold, opacity: 0.22), at: SIMD3<Float>(0, 0.0012, z))
        for edge: Float in [-1, 1] {
            Models.add(lane, Models.box(width, 0.0008, 0.0016), Models.glow(Palette.gold, opacity: 0.9),
                       at: SIMD3<Float>(0, 0.0014, z + edge * depth / 2))
        }
        // Chevrons: two short bars meeting in a point, every few centimetres along the lane.
        let count = Int(width / 0.06)
        for k in 0..<count {
            let x = -width / 2 + 0.03 + Float(k) * 0.06
            for side: Float in [-1, 1] {
                let bar = Models.add(lane, Models.box(0.018, 0.0008, 0.003), Models.glow(Palette.orange, opacity: 0.85),
                                     at: SIMD3<Float>(x, 0.0016, z + side * 0.006))
                bar.orientation = yawRotation(way * side * .pi / 5)
            }
        }
        return lane
    }

    /// Quaternius' hover car, nose first along its way, with a light trail behind it.
    private func makeCar(way: Float) -> Entity {
        let holder = Entity()
        holder.name = "trafficCar"
        let length = Tuning.trafficCarLength
        if let car = Art.instance("PropHoverCar", shadows: true) {
            let b = car.visualBounds(relativeTo: nil)
            let size = b.max - b.min
            if max(size.x, size.z) > 1e-5 { car.scale *= length / max(size.x, size.z) }
            // The model faces +z; turn it to fly along ±x.
            car.orientation = yawRotation(way * .pi / 2)
            holder.addChild(car)
        } else {
            Models.add(holder, Models.box(length, length * 0.25, length * 0.4), Models.metal(Palette.steel, roughness: 0.3, metallic: 0.8),
                       at: .zero)
        }
        Models.add(holder, Models.box(length * 1.4, 0.002, 0.004), Models.glow(Palette.gold, opacity: 0.5),
                   at: SIMD3<Float>(-way * length * 1.1, 0, 0))
        return holder
    }
}

/// Skyway: the city's own traffic. Hover cars fly past high above and beside the table, never
/// over the play area, more often every level (one every 15 s on the first, every 4 s by the
/// Overlord), so the later fights feel deeper in the city. Scenery only: they hit nothing.
struct Flyby {
    let car: Entity
    let from: SIMD3<Float>
    let to: SIMD3<Float>
    var time: Float = 0
}

extension Tuning {
    /// Seconds a flyby takes, end to end.
    static let flybyLength: Float = 3.6
    static let flybyCarLength: Float = 0.05
}

extension GameController {
    /// No new flybys while this many robots and buildings are on the board.
    static let flybyCrowd = 36

    /// Seconds between flybys on this level.
    static func flybyGap(for level: Level) -> Float { max(4, 15 - Float(level.id - 1)) }

    func tickSkyway(dt: Float) {
        guard let board else { return }
        for i in flybys.indices.reversed() {
            flybys[i].time += dt
            let k = flybys[i].time / Tuning.flybyLength
            if k >= 1 {
                flybys[i].car.removeFromParent()
                flybys.remove(at: i)
            } else {
                flybys[i].car.position = flybys[i].from + (flybys[i].to - flybys[i].from) * k
            }
        }
        nextFlyby -= dt
        // Scenery gives way to a crowded fight: every model on screen costs frame time.
        guard nextFlyby <= 0, tutorialStep == nil, combatants.count < Self.flybyCrowd else { return }
        nextFlyby = Self.flybyGap(for: level) * Float.random(in: 0.7...1.3)
        // A straight line past the board: tangent to a circle round it, so it never crosses the play
        // area. Its nearest point is behind their end (+z is you), so the line runs across the far
        // end or out past a side, away from you, never over your tray.
        let clear = max(Layout.halfWidth, Layout.halfDepth) + 0.1
        let bearing = Float.random(in: (-.pi + 0.3)...(-0.3))
        let side = SIMD3<Float>(cos(bearing), 0, sin(bearing))
        let along = SIMD3<Float>(-side.z, 0, side.x) * (Bool.random() ? 1 : -1)
        let offset = side * (clear + Float.random(in: 0...0.15)) + SIMD3<Float>(0, Float.random(in: 0.12...0.3), 0)
        let reach: Float = 1.1
        let holder = Entity()
        holder.name = "flyby"
        if let car = Art.instance("PropHoverCar", shadows: false) {
            let b = car.visualBounds(relativeTo: nil)
            let size = b.max - b.min
            if max(size.x, size.z) > 1e-5 { car.scale *= Tuning.flybyCarLength / max(size.x, size.z) }
            holder.addChild(car)
        } else {
            Models.add(holder, Models.box(Tuning.flybyCarLength * 0.4, Tuning.flybyCarLength * 0.25, Tuning.flybyCarLength),
                       Models.metal(Palette.steel, roughness: 0.3, metallic: 0.8), at: .zero)
        }
        // Its light trail, behind it (the model's nose is +z).
        let trail = [Palette.cyan, Palette.magenta, Palette.gold][Int.random(in: 0..<3)]
        Models.add(holder, Models.box(0.0025, 0.0015, Tuning.flybyCarLength * 1.6), Models.glow(trail, opacity: 0.55),
                   at: SIMD3<Float>(0, 0.002, -Tuning.flybyCarLength * 1.2))
        holder.orientation = yawRotation(atan2(along.x, along.z))
        let from = offset - along * reach
        holder.position = from
        board.addChild(holder)
        flybys.append(Flyby(car: holder, from: from, to: offset + along * reach))
    }

    func clearSkyway() {
        for flyby in flybys { flyby.car.removeFromParent() }
        flybys = []
        nextFlyby = 3
    }
}
