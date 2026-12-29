// Things nobody would call a crash, seen from the couch: a piece that stands somewhere else for the one frame before it's put in
// place (a climber's cable did: a metre of black wire on the board), and a robot that swaps clips back and forth every frame (at
// the edge of its reach, or jostling for its post). Whole fights, looked at frame by frame.

import Foundation
import RealityKit
import simd

/// How far a turn turns, in radians.
func tilt(_ q: simd_quatf) -> Float { 2 * acos(min(1, abs(q.real))) }

@MainActor
final class FlickerWatch {
    private struct Look {
        var at: SIMD3<Float>
        var size: Float
        var name: String
    }

    private var last: [UInt64: Look] = [:]
    /// What the last frame was the first to show.
    private var fresh: Set<UInt64> = []
    /// What jumped, or changed size, right after it appeared.
    private(set) var jumps: [String: String] = [:]
    /// The clips each robot has been through, newest last, and the frame each began.
    private var clips: [Int: [(clip: Puppet.Clip, frame: Int)]] = [:]
    /// Back to the clip from before the last within a few frames: how often, by who and what.
    private(set) var twitches: [String: Int] = [:]
    /// Robots on their feet, where they were a frame ago, and those that were suddenly somewhere else.
    private var feet: [Int: SIMD3<Float>] = [:]
    private(set) var leaps: [String: Float] = [:]
    /// Which way up each robot was a frame ago, and those that were suddenly another way up: a flick's tumble takes no more than
    /// a third of a radian a frame, and landing upside down a second's fraction to get up from.
    private var ways: [Int: (way: simd_quatf, state: Combatant.State)] = [:]
    private(set) var snaps: [String: Float] = [:]
    /// Where those on their feet were heading, and those that flipped round.
    private var headings: [Int: simd_quatf] = [:]
    private(set) var flips: [String: Float] = [:]
    private(set) var frames = 0

    func look(at game: GameController) {
        frames += 1
        var now: [UInt64: Look] = [:]
        now.reserveCapacity(last.count)
        visit(game.root, "", &now)
        for id in fresh {
            guard let was = last[id], let look = now[id] else { continue }
            let moved = simd_distance(was.at, look.at)
            let grew = max(was.size, look.size) / max(min(was.size, look.size), 1e-5)
            guard moved > 0.05 || (grew > 3 && abs(was.size - look.size) > 0.05) else { continue }
            jumps[look.name] = String(format: "%.3f m across, then %.3f, %.3f m away", was.size, look.size, moved)
        }
        fresh = Set(now.keys.filter { last[$0] == nil })
        last = now
        var standing: [Int: SIMD3<Float>] = [:]
        var heading: [Int: simd_quatf] = [:]
        for c in game.combatants where c.role == .unit && c.state != .dead {
            let way = c.visual.orientation
            if let was = ways[c.id] {
                let turn = tilt(was.way.inverse * way)
                let tumbling = [.airborne, .falling, .stunned, .climbing].contains { $0 == was.state || $0 == c.state }
                if turn > (tumbling ? 1 : 0.06) { snaps["\(c.card?.rawValue ?? "?") \(was.state) to \(c.state)"] = turn }
            }
            ways[c.id] = (way, c.state)
        }
        for c in game.combatants where c.role == .unit && c.isAlive {
            note(c)
            guard [.moving, .attacking, .stunned].contains(c.state), !c.inRoom, c.inbound == nil else { continue }
            standing[c.id] = c.position
            heading[c.id] = c.entity.orientation
            if let was = headings[c.id] {
                let turn = tilt(was.inverse * c.entity.orientation)
                if turn > 0.25 { flips["\(c.card?.rawValue ?? "?") \(c.state)"] = turn }
            }
            guard let was = feet[c.id] else { continue }
            let step = simd_distance(was, c.position)
            if step > 0.012 { leaps["\(c.card?.rawValue ?? "?") \(c.team) \(c.state)"] = step }
        }
        feet = standing
        headings = heading
    }

    private func note(_ c: Combatant) {
        guard let clip = c.puppet?.current else { return }
        var been = clips[c.id] ?? []
        guard been.last?.clip != clip else { return }
        if been.count == 2, been[0].clip == clip, frames - been[1].frame <= 6 {
            twitches["\(c.card?.rawValue ?? "?") \(clip)/\(been[1].clip)", default: 0] += 1
        }
        been.append((clip, frames))
        clips[c.id] = been.suffix(2)
    }

    private func visit(_ e: Entity, _ path: String, _ now: inout [UInt64: Look]) {
        // (A bot takes a card across the board in eight frames: its preview does jump.)
        guard e.isEnabled, e.name != "ghost", (e.components[OpacityComponent.self]?.opacity ?? 1) > 0.02 else { return }
        let name = e.name.isEmpty ? path : path + "/" + e.name
        if let mesh = e.components[ModelComponent.self]?.mesh {
            let middle = (mesh.bounds.min + mesh.bounds.max) / 2, half = (mesh.bounds.max - mesh.bounds.min) / 2
            let at = e.convert(position: middle, to: nil)
            let reach = [SIMD3<Float>(half.x, 0, 0), SIMD3(0, half.y, 0), SIMD3(0, 0, half.z)]
                .map { simd_distance(e.convert(position: middle + $0, to: nil), at) }
            let size = (reach.max() ?? 0) * 2
            // Under two millimetres nobody sees it.
            if size > 0.002 { now[e.id] = Look(at: at, size: size, name: name + ":" + mesh.kind) }
        }
        for child in e.children { visit(child, name, &now) }
    }
}

@MainActor
func flickerChecks() {
    print("Nothing flickers")
    let watch = FlickerWatch()
    World.watch = watch
    defer { World.watch = nil }

    // One of theirs breaks on your floor, another climbs back up.
    let w = World()
    w.setUp(level: 6)
    let g = w.game
    g.ai.enabled = false
    w.fight()
    for c in g.combatants where c.isStructure { c.stun = 1000; g.setState(c, .stunned) }
    func overTheEdge(tough: Bool) -> Combatant {
        let c = g.spawn(.troopers, team: .enemy, at: SIMD3(Layout.halfWidth - 0.02, 0, -0.1), cardLevel: 1, count: 1).first!
        g.breakShield(c)
        c.bomb = false
        c.elite = tough
        c.survivedFall = !tough // (Survived one: the next is its last.)
        w.idle(0.7)
        g.launch(c, along: SIMD3(1, 0, 0), power: 2.4)
        return c
    }
    let weak = overTheEdge(tough: false)
    for _ in 0..<Int(4 / dt) where weak.state != .dead { w.step() }
    func plates() -> [Entity] { g.effects.root.children.filter { $0.isEnabled && $0.components[ModelComponent.self]?.mesh.kind == "scrap" } }
    w.idle(0.3)
    let pieces = plates()
    check(!weak.isAlive && !pieces.isEmpty && pieces.allSatisfy { abs($0.position.y - g.room.floorY) < 0.1 },
          "a robot that breaks on your floor leaves its pieces there (\(pieces.map(\.position.y).max() ?? 0), the floor is at \(g.room.floorY))")
    // Over the deck they come down on the deck, over a hole they're gone.
    w.idle(2)
    g.effects.debris(at: SIMD3(0.1, 0.03, 0.2), color: Palette.red, count: 6)
    w.idle(0.8)
    check(plates().allSatisfy { $0.position.y > 0 && $0.position.y < 0.05 }, "on the deck they stay on the deck")
    w.idle(2)
    g.effects.debris(at: SIMD3(0, 0.01, 0), color: Palette.red, count: 1)
    w.idle(0.85)
    check(plates().allSatisfy { !g.inPit($0.position) || $0.position.y < -0.1 }, "and over a hole they fall in")
    let back = overTheEdge(tough: true)
    var cable = false, lean: Float = 0
    for _ in 0..<Int(12 / dt) where back.state != .dead {
        w.step()
        cable = cable || back.hook?.cable.isEnabled == true
        if cable && back.hook == nil { break }
        if back.hook != nil { lean = max(lean, tilt(back.visual.orientation)) }
    }
    check(cable && back.isAlive, "a climber throws its hook and gets back up")
    check(lean > 0.25 && lean < 0.6, "leaning on the cable as it's reeled in (\(lean) rad)")

    // A flicked robot tumbles about its middle, not its feet.
    w.idle(1)
    let tossed = g.spawn(.troopers, team: .enemy, at: SIMD3(0.1, 0, -0.1), cardLevel: 1, count: 1).first!
    g.breakShield(tossed)
    tossed.bomb = false
    w.idle(0.7)
    g.launch(tossed, along: SIMD3(-1, 0, 0), power: 0.7)
    var off: Float = 0, turned: Float = 0
    for _ in 0..<Int(2 / dt) where tossed.state == .airborne {
        w.step()
        let v = tossed.visual, height = tossed.aimPoint.y - tossed.position.y
        off = max(off, simd_distance(v.position + v.orientation.act(SIMD3(0, height, 0)), SIMD3(0, height, 0)))
        turned = max(turned, tilt(v.orientation))
    }
    check(turned > 1 && off < 0.001, "a flicked robot tumbles about its middle (\(turned) rad, which is \(off) m off)")
    w.idle(0.5)
    check(tossed.isAlive && tilt(tossed.visual.orientation) < 0.01 && simd_length(tossed.visual.position) < 0.001, "and is back on its feet after")

    // A card on your own core, then a turret on top of the robots.
    g.energy = 10
    w.force(.crusher)
    w.drag(0, to: Layout.coreSpot(.player))
    let mine = w.mine
    func clear(_ c: Combatant, _ b: Combatant) -> Bool { simd_distance(c.flat, b.flat) > c.stats.radius + b.stats.radius - 0.001 }
    check(mine.count == 1 && mine.allSatisfy { clear($0, w.base(.player, .core)!) }, "a robot dropped on your core stands beside it")
    w.idle(1)
    for c in w.mine { c.stats.speed = 0 }
    let turret = g.spawn(.turret, team: .player, at: w.mine[0].position, cardLevel: 1).first!
    w.idle(0.4)
    check(w.mine.allSatisfy { clear($0, turret) }, "and makes room for a turret")

    for level in [5, 9] { _ = play(level: level, style: .skilled) }
    _ = play(level: 6, style: .skilled, siege: true)
    check(watch.jumps.isEmpty, "through two fights and a Last Stand nothing stands somewhere else for a frame (\(watch.jumps))")
    check(watch.leaps.isEmpty, "no robot on its feet leaps from one frame to the next (\(watch.leaps))")
    check(watch.flips.isEmpty, "none flips round from one frame to the next (\(watch.flips))")
    check(watch.snaps.isEmpty, "none is suddenly another way up: a flicked one rolls back onto its feet, a ship eases into its lean (\(watch.snaps))")
    // A robot whose target falls just as it reaches it does swap back: a few in every fight.
    let twitches = watch.twitches.values.reduce(0, +), minutes = Float(watch.frames) * dt / 60
    check(Float(twitches) < minutes * 15, "and no robot twitches between two clips (\(twitches) times in \(Int(minutes)) minutes: \(watch.twitches))")

    // Flicked again before it's up, a robot tumbles on from the way it lay. (It's turned by hand here, so nobody watches.)
    World.watch = nil
    let twice = g.spawn(.troopers, team: .enemy, at: SIMD3(0.1, 0, -0.1), cardLevel: 1, count: 1).first!
    g.breakShield(twice)
    twice.bomb = false
    w.idle(0.7)
    let lay = simd_quatf(angle: 2.4, axis: SIMD3<Float>(1, 0, 0))
    twice.visual.orientation = lay
    g.launch(twice, along: SIMD3(1, 0, 0), power: 0.5)
    w.step()
    let jolt = tilt(lay.inverse * twice.visual.orientation)
    check(twice.state == .airborne && jolt < 0.5, "flicked again before it's up, it goes on from there (\(jolt) rad in a frame)")
}
