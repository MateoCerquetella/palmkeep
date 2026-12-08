import Foundation
import RealityKit
import simd

/// The room around the table, in board space, for the fights that spill off it: walls the Rogue
/// AI breaches, the floor robots land on, the ceiling boss pods drop through, and perches its
/// snipers set up on. Built from what ARKit found; anything it didn't find gets a stand-in at a
/// typical distance, so the simulator and the headless checks play the same game.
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
        /// No real surface there: a hovering platform holds it up.
        var hover: Bool
    }

    /// The real table under the board, when ARKit found it: robots knocked off the board but
    /// still over it land on the tabletop, and climbers scale its edge, not the board's.
    struct Tabletop {
        var center: SIMD3<Float>
        var yaw: Float
        var halfWidth: Float
        var halfDepth: Float
    }

    var floorY: Float = -0.74
    var table: Tabletop?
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
    var lifts = 0
}

extension Tuning {
    /// A typical table's height, for the floor when ARKit hasn't found it.
    static let tableHeight: Float = 0.74
    /// Breaches open this far above the table (meters).
    static let breachHeight: Float = 0.45
    /// Walls and perches further than this from the board (meters) are left out.
    static let roomReach: Float = 4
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
        let origin = board.convert(position: .zero, to: nil)
        var room = Room()

        // Floor and ceiling.
        let floors = tracking.floors.values.filter { $0 < origin.y - 0.25 }
        let floor = floors.max() ?? origin.y - Tuning.tableHeight
        room.scannedFloor = !floors.isEmpty
        let ceiling = tracking.ceilings.values.filter { $0 > origin.y + 0.4 }.min() ?? floor + 2.5
        room.floorY = (floor - origin.y) / s
        room.ceilingY = (ceiling - origin.y) / s
        if let t = table(under: origin) {
            var c = board.convert(position: t.center, from: nil)
            c.y = 0
            room.table = Room.Tabletop(center: c, yaw: t.yaw - boardYaw, halfWidth: t.width / 2 / s, halfDepth: t.depth / 2 / s)
        }

        // Walls: a breach spot on each, facing the board.
        for wall in tracking.walls.values {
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
            room.walls.append(Room.Wall(spot: board.convert(position: spot, from: nil),
                                        normal: simd_normalize(board.convert(direction: n, from: nil))))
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
        for surface in tracking.perches.values {
            let offset = origin - surface.center
            let local = yawRotation(-surface.yaw).act(offset)
            let underBoard = abs(local.x) < surface.width / 2 + 0.05 && abs(local.z) < surface.depth / 2 + 0.05
            let distance = simd_length(offset.flat)
            guard !underBoard, distance > 0.5, distance < Tuning.roomReach * 0.6,
                  surface.center.y > floor + 0.25, surface.center.y < origin.y + 0.8 else { continue }
            // The point of it nearest the board, a little in from its edge.
            let x = min(max(local.x, -surface.width / 2 + 0.08), surface.width / 2 - 0.08)
            let z = min(max(local.z, -surface.depth / 2 + 0.08), surface.depth / 2 - 0.08)
            let spot = surface.center + yawRotation(surface.yaw).act(SIMD3<Float>(x, 0, z))
            room.perches.append(Room.Perch(spot: board.convert(position: spot, from: nil), hover: false))
        }
        room.scannedPerches = room.perches.count
        if room.perches.isEmpty {
            // Hovering platforms just past the side edges, on their half: within reach.
            room.perches = [-1, 1].map { (side: Float) in
                Room.Perch(spot: SIMD3<Float>(side * (Layout.halfWidth + 0.13), 0.09, -0.17), hover: true)
            }
        }
        return room
    }

    /// The nearest point on the board's edge to `p`, at table height.
    func edgePoint(near p: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3<Float>(min(max(p.x, -Layout.halfWidth), Layout.halfWidth), 0, min(max(p.z, -Layout.halfDepth), Layout.halfDepth))
    }

    /// Whether `p` is over the real table (the board itself when ARKit found no table).
    func overTable(_ p: SIMD3<Float>) -> Bool {
        guard let t = room.table else { return Layout.inBounds(p) }
        let q = yawRotation(-t.yaw).act(p - t.center)
        return abs(q.x) <= t.halfWidth && abs(q.z) <= t.halfDepth
    }

    /// The nearest point on the real table's edge to `p` (the board's, with no table), at table height.
    func tableEdge(near p: SIMD3<Float>) -> SIMD3<Float> {
        guard let t = room.table else { return edgePoint(near: p) }
        let q = yawRotation(-t.yaw).act((p - t.center).flat)
        let clamped = SIMD3<Float>(min(max(q.x, -t.halfWidth), t.halfWidth), 0, min(max(q.z, -t.halfDepth), t.halfDepth))
        return t.center + yawRotation(t.yaw).act(clamped)
    }
}
