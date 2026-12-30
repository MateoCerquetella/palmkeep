import Foundation
import RealityKit
import simd

/// The room around the table, in board space, for the fights that spill off it: walls the Rogue
/// AI breaches, the floor robots land on, the ceiling boss pods drop through, and perches its
/// snipers set up on. Built from what ARKit found; anything it didn't find gets a stand-in at a
/// typical distance, so the simulator and the headless checks play the same game. (Out in Neon City it's the rooftop: its deck,
/// and stand-ins for the rest.)
struct Room {
    struct Wall {
        /// Where a breach opens: on the wall, a little above the table.
        var spot: SIMD3<Float>
        /// Points from the wall into the room, toward the board.
        var normal: SIMD3<Float>
    }

    struct Perch {
        /// Where the sniper stands.
        var spot: SIMD3<Float>
        /// What it stands on: a real piece of furniture, or a stack of crates the Rogue AI drops
        /// on your table beside the board (or on the board's far corner) when there's none near.
        var furniture: Bool
        /// The crate stack's height under `spot` (0 on furniture).
        var stack: Float = 0
    }

    /// A real table, in board space.
    struct Tabletop {
        var center: SIMD3<Float>
        var yaw: Float
        var halfWidth: Float
        var halfDepth: Float
    }

    /// Whether `p` (board space) is over the tabletop `t`.
    static func inside(_ t: Tabletop, _ p: SIMD3<Float>) -> Bool {
        let q = yawRotation(-t.yaw).act(p - t.center)
        return abs(q.x) <= t.halfWidth && abs(q.z) <= t.halfDepth
    }

    /// The floor's height under the middle of the board.
    var floorY: Float = -0.74
    /// Straight up: a floating board hangs tilted.
    var up = SIMD3<Float>(0, 1, 0)
    /// The table the board lies on, when ARKit found it: robots knocked off the board but still
    /// over it land on the tabletop, and climbers scale its edge, not the board's.
    var table: Tabletop?
    /// The table a floating board hangs over: they fall onto it, and climb straight up to the board.
    var below: Tabletop?
    var ceilingY: Float = 1.6
    var walls: [Wall] = []
    var perches: [Perch] = []
    /// How much of it came from ARKit rather than stand-ins.
    var scannedWalls = 0
    var scannedPerches = 0
    var scannedFloor = false
}

/// What happened out in the room this battle.
struct RoomStats {
    var breaches = 0
    var nests = 0
    var pods = 0
    var sealed = 0
    var snipers = 0
    var scrapped = 0
    var climbed = 0
}

extension Tuning {
    /// A typical table's height, for the floor when ARKit hasn't found it.
    static let tableHeight: Float = 0.74
    /// Breaches open this far above the table (meters).
    static let breachHeight: Float = 0.45
    /// Walls further than this from the board (meters) are left out.
    static let roomReach: Float = 4
    /// Furniture further than this from the board's centre (meters) is too far for a sniper.
    static let perchReach: Float = 1.4
    /// Out in Neon City pods come from this far above the roof (meters): you'd miss one from any higher.
    static let citySky: Float = 3.4
    /// A two-crate stack (board units).
    static let crateStack: Float = 0.04
}

extension GameController {
    /// The Rogue AI pays for what it sends through the room out of its own energy, like a card.
    /// Returns false (and it tries again a little later) when it can't afford it yet.
    func aiAfford(_ cost: Float) -> Bool {
        guard ai.energy >= cost else { return false }
        ai.energy -= cost
        return true
    }

    /// Reads the room from ARKit, in board space. Call when the board is placed and whenever it moves.
    func scanRoom() -> Room {
        guard let board else { return Room() }
        let s = max(boardScale, 0.01)
        let origin = board.convert(position: .zero, to: root)
        var room = Room()

        // Floor and ceiling.
        let floors = cityOut.map { [$0.root.position.y] } ?? tracking.floors.values.filter { $0 < origin.y - 0.25 }
        let floor = floors.max() ?? origin.y - Tuning.tableHeight
        room.scannedFloor = !floors.isEmpty
        let ceiling = inCity ? floor + Tuning.citySky : tracking.ceilings.values.filter { $0 > origin.y + 0.4 }.min() ?? floor + 2.5
        room.floorY = (floor - origin.y) / s
        room.ceilingY = (ceiling - origin.y) / s
        room.up = simd_normalize(board.convert(direction: SIMD3<Float>(0, 1, 0), from: root))
        if !inCity, let t = table(under: origin, reach: boardFloats ? 0.7 : 0.05) {
            var top = Room.Tabletop(center: board.convert(position: t.center, from: root), yaw: t.yaw - boardYaw,
                                    halfWidth: t.width / 2 / s, halfDepth: t.depth / 2 / s)
            if boardFloats {
                room.below = top
            } else {
                top.center.y = 0
                room.table = top
            }
        }

        // Walls: a breach spot on each, facing the board.
        for wall in tracking.walls.values where !inCity {
            var n = wall.normal
            n.y = 0
            guard simd_length(n) > 1e-3 else { continue }
            n = simd_normalize(n)
            if simd_dot(origin - wall.center, n) < 0 { n = -n }
            let away = simd_dot(origin - wall.center, n)
            guard away > 0.3, away < Tuning.roomReach else { continue }
            // Straight across from the board, kept a little in from the wall's ends.
            let along = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), n))
            let halfWidth = max(0, wall.width / 2 - 0.15)
            let slide = min(max(simd_dot(origin - wall.center, along), -halfWidth), halfWidth)
            let halfHeight = max(0, wall.height / 2 - 0.12)
            let y = min(max(origin.y + Tuning.breachHeight, wall.center.y - halfHeight), wall.center.y + halfHeight)
            var spot = wall.center + along * slide + n * 0.01
            spot.y = y
            room.walls.append(Room.Wall(spot: board.convert(position: spot, from: root),
                                        normal: simd_normalize(board.convert(direction: n, from: root))))
        }
        room.scannedWalls = room.walls.count
        if room.walls.isEmpty {
            // Stand-in walls: left, right and beyond the far edge, about a metre out.
            let up = Tuning.breachHeight / s
            room.walls = [
                Room.Wall(spot: SIMD3<Float>(-(Layout.halfWidth + 1.0 / s), up, -0.1), normal: SIMD3<Float>(1, 0, 0)),
                Room.Wall(spot: SIMD3<Float>(Layout.halfWidth + 1.0 / s, up, -0.1), normal: SIMD3<Float>(-1, 0, 0)),
                Room.Wall(spot: SIMD3<Float>(0, up, -(Layout.halfDepth + 1.2 / s)), normal: SIMD3<Float>(0, 0, 1)),
            ]
        }

        // Perches: other surfaces near the board (a seat, a shelf, a side table), never the board's own table.
        for surface in tracking.perches.values where !inCity {
            let offset = origin - surface.center
            let local = yawRotation(-surface.yaw).act(offset)
            let underBoard = abs(local.x) < surface.width / 2 + 0.05 && abs(local.z) < surface.depth / 2 + 0.05
            let distance = simd_length(offset.flat)
            guard !underBoard, distance > 0.4, distance < Tuning.perchReach,
                  surface.center.y > floor + 0.25, surface.center.y < origin.y + 0.8 else { continue }
            // The point of it nearest the board, a little in from its edge.
            let x = min(max(local.x, -surface.width / 2 + 0.08), surface.width / 2 - 0.08)
            let z = min(max(local.z, -surface.depth / 2 + 0.08), surface.depth / 2 - 0.08)
            let spot = surface.center + yawRotation(surface.yaw).act(SIMD3<Float>(x, 0, z))
            room.perches.append(Room.Perch(spot: board.convert(position: spot, from: root), furniture: true))
        }
        room.scannedPerches = room.perches.count
        // Nearest first: a sniper picks from the two closest.
        room.perches.sort { simd_length($0.spot.flat) < simd_length($1.spot.flat) }
        room.perches = Array(room.perches.prefix(2))
        if room.perches.isEmpty, let t = room.table {
            // No furniture near: crates on your table beside the board, on their half, when the
            // table has room there.
            for side: Float in [-1, 1] {
                let base = SIMD3<Float>(side * (Layout.halfWidth + Slab.rim + 0.055), -deckLift, -0.17)
                let clear = [SIMD3<Float>(0.03, 0, 0.03), SIMD3<Float>(-0.03, 0, -0.03), SIMD3<Float>(0.03, 0, -0.03), SIMD3<Float>(-0.03, 0, 0.03)]
                if clear.allSatisfy({ Room.inside(t, base + $0) }) {
                    room.perches.append(Room.Perch(spot: base + SIMD3<Float>(0, Tuning.crateStack, 0), furniture: false,
                                                   stack: Tuning.crateStack))
                }
            }
        }
        if room.perches.isEmpty {
            // The table is all board: crates on the board's far corners.
            room.perches = [-1, 1].map { (side: Float) in
                Room.Perch(spot: SIMD3<Float>(side * (Layout.halfWidth - 0.03), Tuning.crateStack, -(Layout.halfDepth - 0.03)),
                           furniture: false, stack: Tuning.crateStack)
            }
        }
        return room
    }

    /// The nearest point on the board's edge to `p`, at table height.
    func edgePoint(near p: SIMD3<Float>) -> SIMD3<Float> {
        var e = SIMD3<Float>(min(max(p.x, -Layout.halfWidth), Layout.halfWidth), 0, min(max(p.z, -Layout.halfDepth), Layout.halfDepth))
        // Never into the gap: onto the nearer bank.
        if inPit(e) { e.z = (e.z >= 0 ? 1 : -1) * (Tuning.gapHalf + 0.012) }
        return e
    }

    /// How high the ground is where something falling at `p` lands: the tabletop beside the board,
    /// the table under a floating one, or your floor.
    func groundY(at p: SIMD3<Float>) -> Float {
        /// A level surface that passes through `c`, seen from a board that may be tilted.
        func level(_ c: SIMD3<Float>) -> Float { c.y - (room.up.x * (p.x - c.x) + room.up.z * (p.z - c.z)) / max(room.up.y, 0.1) }
        if let below = room.below, Room.inside(below, p) { return level(below.center) }
        let beside = room.table.map { Room.inside($0, p) } ?? (room.below == nil && Layout.inBounds(p))
        return beside ? -deckLift : level(SIMD3<Float>(0, room.floorY, 0))
    }

    /// What a loose piece at `p` comes down on: the deck, nothing over a hole, and past the board's edge your table or floor.
    func landing(at p: SIMD3<Float>) -> Float {
        if Layout.inBounds(p) {
            if inPit(p) { return -10 }
            if p.y > -0.02 { return 0 }
        }
        return groundY(at: p)
    }

    /// The nearest point on the real table's edge to `p` (the board's, with no table), at table height.
    func tableEdge(near p: SIMD3<Float>) -> SIMD3<Float> {
        guard let t = room.table else { return edgePoint(near: p) }
        let q = yawRotation(-t.yaw).act((p - t.center).flat)
        let clamped = SIMD3<Float>(min(max(q.x, -t.halfWidth), t.halfWidth), 0, min(max(q.z, -t.halfDepth), t.halfDepth))
        return t.center + yawRotation(t.yaw).act(clamped)
    }
}

extension GameController {
    /// Whether a room spot (board space) is in front of you: within `within` degrees of straight
    /// ahead, seen from where you sit, a little behind the board's near edge.
    func inFront(_ spot: SIMD3<Float>, within degrees: Float = 65) -> Bool {
        let seat = SIMD3<Float>(0, 0, Layout.halfDepth + 0.45 / max(boardScale, 0.01))
        let d = SIMD2<Float>(spot.x - seat.x, spot.z - seat.z)
        let length = simd_length(d)
        guard length > 1e-4 else { return false }
        return -d.y / length >= cos(degrees * .pi / 180)
    }
}
