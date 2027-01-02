import Foundation
import RealityKit
import UIKit
import simd

extension Tuning {
    /// Chrome Heights: the gap's half depth, and each bridge's half width.
    static let gapHalf: Float = 0.028
    static let bridgeHalf: Float = 0.03
    /// The Core: its shaft's radius.
    static let shaftRadius: Float = 0.045
    /// From a hole's edge to the middle of a turret with room for the biggest robot between them.
    static let passage: Float = 0.066
    /// It drops straight down this far, clear of the deck's edge, before the wind or the reactor has it.
    static let sinkDepth: Float = 0.03
    /// How far down the reactor takes it, and how far it falls to the streets.
    static let reactorDepth: Float = 0.05
    static let streetDepth: Float = 0.85
    /// A heavy robot staggered at the brink reels this long: time for the flick that knocks it in.
    static let brinkStun: Float = 1.2
    /// Under Chrome Heights the wind carries it off, away from you (m/s): straight down, the near edge would hide it.
    static let gapWind: Float = 0.9
}

/// The holes in the deck: Chrome Heights' gap and The Core's shaft. A robot that lands or is knocked over one
/// drops through (a ring-out without reaching the edge); walkers cross by the bridges, or go round.
extension GameController {
    /// Chrome Heights' bridges: over the outer lanes.
    var bridges: [Float] { [Layout.lanes[0], Layout.lanes[2]] }

    /// Over a hole. (Both have their middle on the board's middle line.)
    func inPit(_ p: SIMD3<Float>) -> Bool { holeHalf(at: p.x).map { abs(p.z) < $0 } ?? false }

    /// Half as deep as the hole is, on the line at `x` along the board. Nil where that line stays on the deck.
    func holeHalf(at x: Float) -> Float? {
        if mapLayout == .heights { return bridges.contains { abs(x - $0) < Tuning.bridgeHalf } ? nil : Tuning.gapHalf }
        guard let shaft = mapLayout.shaft, abs(x - shaft.x) < Tuning.shaftRadius else { return nil }
        return (Tuning.shaftRadius * Tuning.shaftRadius - (x - shaft.x) * (x - shaft.x)).squareRoot()
    }

    /// Nothing gets built where it would shut the way across: on a bridge or at its foot, or so near the shaft that a titan
    /// can't walk between the two.
    func shutsTheWay(_ p: SIMD3<Float>) -> Bool {
        if let shaft = mapLayout.shaft { return simd_distance(p.xz, shaft.xz) < Tuning.shaftRadius + Tuning.passage }
        guard mapLayout == .heights else { return false }
        return abs(p.z) < Tuning.gapHalf + 0.03 || abs(p.z) < Tuning.gapHalf + Tuning.passage + 0.01 && bridges.contains { abs(p.x - $0) < 0.045 }
    }

    /// Somewhere a flicked robot can land: on the board and not over a hole.
    func onSolidGround(_ p: SIMD3<Float>) -> Bool { Layout.inBounds(p) && !inPit(p) }

    /// The lanes something can be put down in at the middle of the board: not over the shaft, nor between the bridges.
    var openLanes: [Int] { mapLayout == .docks ? [0, 1, 2] : [0, 2] }

    // MARK: - Walking

    /// Where a robot on its way from `p` to `goal` heads right now: over the nearest bridge, or round the shaft. (One that flies goes
    /// straight over.) `lean` (±1) is the way it goes when both are as short.
    func way(from p: SIMD3<Float>, to goal: SIMD3<Float>, radius: Float, lean: Float, flies: Bool = false) -> SIMD3<Float> {
        var next = goal
        if flies {
            // Only the buildings are as high as that.
        } else if mapLayout == .heights {
            next = wayAcross(from: p, to: goal, radius: radius, lean: lean)
        } else if let shaft = mapLayout.shaft {
            next = round(shaft.xz, clear: Tuning.shaftRadius + radius + 0.003, from: p, to: goal, lean: lean)
        }
        return wayPast(walls, from: p, to: next, radius: radius, lean: lean)
    }

    /// Buildings don't move over, and a robot right behind one would push at it for ever: past the nearest one in its way.
    private func wayPast(_ walls: [(at: SIMD2<Float>, radius: Float)], from p: SIMD3<Float>, to goal: SIMD3<Float>, radius: Float, lean: Float) -> SIMD3<Float> {
        var next = goal, nearest: Float = 0.05
        for wall in walls {
            let clear = wall.radius + radius + 0.002
            let gap = simd_distance(wall.at, p.xz) - clear
            // (Not the one it's after.)
            guard gap < nearest, simd_distance(wall.at, goal.xz) > clear else { continue }
            let past = round(wall.at, clear: clear, from: p, to: goal, lean: lean)
            if past != goal { (next, nearest) = (past, gap) }
        }
        return next
    }

    private func wayAcross(from p: SIMD3<Float>, to goal: SIMD3<Float>, radius: Float, lean: Float) -> SIMD3<Float> {
        let bank = Tuning.gapHalf + radius
        let here: Float = p.z >= 0 ? 1 : -1, there: Float = goal.z >= 0 ? 1 : -1
        guard here != there else { return goal }
        // The bridge that makes the shorter trip.
        func trip(_ x: Float) -> Float { abs(p.x - x) + abs(goal.x - x) }
        let sides = bridges
        let bridge = abs(trip(sides[0]) - trip(sides[1])) < 0.004 ? sides[lean < 0 ? 0 : 1] : sides.min { trip($0) < trip($1) }!
        let room = max(Tuning.bridgeHalf - radius, 0.004)
        let x = bridge + min(max(p.x - bridge, -room), room)
        // On it, or at its foot: straight over. Otherwise to its foot.
        if abs(p.x - bridge) <= room + 0.002, abs(p.z) < bank + 0.005 { return SIMD3<Float>(x, 0, there * (bank + 0.006)) }
        return SIMD3<Float>(x, 0, here * (bank + 0.002))
    }

    /// Two of a side abreast at the foot of a bridge would wedge there. The one nearer its middle goes first, and the
    /// other makes room: whether that's `a`. Nil where there's nothing to settle.
    func givesWay(_ a: Combatant, at p: SIMD3<Float>, to b: Combatant, at q: SIMD3<Float>) -> Bool? {
        guard mapLayout == .heights, a.team == b.team, max(abs(p.z), abs(q.z)) < Tuning.gapHalf + 0.05 else { return nil }
        func off(_ x: Float) -> Float { bridges.map { abs(x - $0) }.min()! }
        let mine = off(p.x), other = off(q.x)
        guard max(mine + a.stats.radius, other + b.stats.radius) > Tuning.bridgeHalf + 0.001 else { return nil }
        return mine == other ? a.id > b.id : mine > other
    }

    /// A big one right behind another of its side on a bridge, or at its foot, waits its turn till that's moved on: pressed up against
    /// its back, the two are one lump.
    func queues(_ c: Combatant, for dest: SIMD3<Float>) -> Bool {
        let way: Float = dest.z > c.position.z ? 1 : -1, foot = Tuning.gapHalf + c.halfWidth
        guard mapLayout == .heights, c.stats.heavy, !c.isFlying, c.position.z * way < foot else { return false }
        return combatants.contains { other in
            // (Behind one that's walking too, it only keeps off its heels.)
            let p = other.position, arms = c.halfWidth + other.halfWidth
            let room = other.state == .moving && !other.waiting ? arms * 0.7 : arms + (c.waiting ? 0.02 : 0.012)
            return other !== c && other.team == c.team && other.stats.heavy && other.role == .unit && other.isAlive && !other.isFlying && !other.inRoom
                && [.moving, .attacking, .stunned].contains(other.state) && abs(p.z) < foot && abs(p.x - c.position.x) < Tuning.bridgeHalf * 1.5
                && (p.z - c.position.z) * way > 0.01 && simd_distance(c.flat, other.flat) < room
        }
    }

    /// Along the line that just clears a circle on the deck, on the side the straight way passes its middle.
    private func round(_ middle: SIMD2<Float>, clear: Float, from p: SIMD3<Float>, to goal: SIMD3<Float>, lean: Float) -> SIMD3<Float> {
        let path = goal.xz - p.xz, to = middle - p.xz
        let length = simd_length(path), d = simd_length(to)
        guard length > 1e-4, d > 1e-4 else { return goal }
        let dir = path / length
        let ahead = simd_dot(to, dir)
        let off = dir.x * to.y - dir.y * to.x
        guard ahead > 0, ahead < length, abs(off) < clear else { return goal }
        let side: Float = abs(off) > 0.001 ? (off > 0 ? -1 : 1) : lean
        let turn = side * (d > clear ? asin(clear / d) : .pi / 2)
        let u = to / d
        let heading = SIMD2<Float>(u.x * cos(turn) - u.y * sin(turn), u.x * sin(turn) + u.y * cos(turn))
        let step = max((d * d - clear * clear).squareRoot(), 0.02)
        return SIMD3<Float>(p.x + heading.x * (d > clear ? step : 0.02), 0, p.z + heading.y * (d > clear ? step : 0.02))
    }

    /// Keeps something on the ground out of the holes: pushed to the shaft's rim, off the gap's edge or back onto its bridge.
    func avoidPits(_ p: SIMD3<Float>, radius: Float) -> SIMD3<Float> {
        if let shaft = mapLayout.shaft {
            let away = p.xz - shaft.xz
            let d = simd_length(away)
            let clear = Tuning.shaftRadius + radius
            guard d < clear else { return p }
            let out = shaft.xz + (d > 1e-4 ? away / d : SIMD2<Float>(1, 0)) * clear
            return SIMD3<Float>(out.x, p.y, out.y)
        }
        return mapLayout == .heights ? keepOffGap(p, radius: radius) : p
    }

    private func keepOffGap(_ p: SIMD3<Float>, radius: Float) -> SIMD3<Float> {
        var p = p
        let bank = Tuning.gapHalf + radius
        guard abs(p.z) < bank else { return p }
        let bridge = bridges.min { abs(p.x - $0) < abs(p.x - $1) }!
        let room = max(Tuning.bridgeHalf - radius, 0.004)
        let off = p.x - bridge
        if abs(off) <= room + 0.003 {
            // On it, or stepping onto its very edge: in line.
            p.x = bridge + min(max(off, -room), room)
            return p
        }
        if abs(p.z) < Tuning.gapHalf && abs(off) < Tuning.bridgeHalf + radius {
            // Stepping off the side of a bridge: back onto it.
            p.x = bridge + (off > 0 ? room : -room)
        } else {
            p.z = (p.z >= 0 ? 1 : -1) * bank
        }
        return p
    }

    // MARK: - Falling through

    /// A robot on the deck that something shoved over a hole. Not a boss: it keeps its footing (walking, it steps back).
    func dropIntoPit(_ c: Combatant) {
        guard c.isAlive, c.role == .unit, !c.isFlying, !c.isBoss, c.state != .airborne, !c.inRoom else { return }
        c.pitDrop = true
        c.toughFall = false
        c.velocity = SIMD3<Float>(0, -0.2, 0)
        c.spin = SIMD3<Float>(1, 0.2, 0.3) * 5
        c.age = 0
        setState(c, .falling)
        c.healthBar?.holder.isEnabled = false
        if c.team == .enemy { stats.pitDrops += 1 } else { play(.fall, at: c.position) }
    }

    /// On its way down, in the world under the board, where you can watch it go.
    func sink(_ c: Combatant, dt: Float) {
        guard let depths else {
            if c.position.y < -0.08 { kill(c, by: nil) }
            return
        }
        depths.take(c.entity)
        guard c.position.y < -Tuning.sinkDepth else { return }
        if mapLayout == .heights {
            c.velocity.z += (-Tuning.gapWind - c.velocity.z) * min(1, 5 * dt)
            if c.position.y < -Tuning.streetDepth {
                depths.burst(at: c.position, size: 0.02)
                kill(c, by: nil)
            }
        } else {
            // Drawn into the reactor.
            let k = min(1, 10 * dt)
            c.position.x -= c.position.x * k
            c.position.z -= c.position.z * k
            guard c.position.y < -Tuning.reactorDepth else { return }
            depths.burst(at: c.position, size: 0.024)
            effects.beamIn(at: .zero, color: Palette.orange, radius: Tuning.shaftRadius * 0.8, height: 0.16)
            effects.shockwave(at: SIMD3<Float>(0, 0.002, 0), radius: Tuning.shaftRadius * 1.9, color: Palette.orange, life: 0.4)
            play(.flame, at: .zero)
            kill(c, by: nil)
        }
    }

    // MARK: - The arena

    /// Lays this battle's arena out: its deck, and what's cut into it.
    func buildArena() {
        guard let board else { return }
        clearArena()
        Art.putOn(slabOut)
        slabOut = []
        if !boardDressed || (boardSlabOn && slabSkin != mapLayout.skin) { applyBoardLook() }
        guard let made = Depths(mapLayout) else { return }
        board.addChild(made.root)
        depths = made
    }

    func clearArena() {
        depths?.root.removeFromParent()
        depths = nil
    }
}
