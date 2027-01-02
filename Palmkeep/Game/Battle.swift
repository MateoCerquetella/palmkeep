import Foundation
import UIKit
import simd

enum GamePhase: Equatable {
    /// Looking for a table.
    case placing
    /// The board is down: resize it, read the level brief, press Fight.
    case ready
    /// 3-2-1, then the battle.
    case battle
    /// Victory or defeat panel.
    case results
}

enum Team: Int {
    case player, enemy

    var opponent: Team { self == .player ? .enemy : .player }
    /// Which way is forward along z for this side (the player sits at +z).
    var forward: Float { self == .player ? -1 : 1 }

    var color: UIColor { self == .player ? Palette.cyan : Palette.red }
}

/// The look, in one place.
enum Palette {
    static let cyan = UIColor(red: 0.20, green: 0.90, blue: 1.00, alpha: 1)
    static let red = UIColor(red: 1.00, green: 0.24, blue: 0.32, alpha: 1)
    static let gold = UIColor(red: 1.00, green: 0.80, blue: 0.30, alpha: 1)
    /// Hazard tape, with black: nobody's colour.
    static let hazard = UIColor(red: 1.00, green: 0.74, blue: 0.04, alpha: 1)
    static let magenta = UIColor(red: 1.00, green: 0.30, blue: 0.85, alpha: 1)
    static let lime = UIColor(red: 0.55, green: 1.00, blue: 0.40, alpha: 1)
    static let orange = UIColor(red: 1.00, green: 0.55, blue: 0.18, alpha: 1)
    static let white = UIColor(red: 0.95, green: 0.97, blue: 1.00, alpha: 1)
    static let steel = UIColor(red: 0.16, green: 0.18, blue: 0.24, alpha: 1)
    static let deck = UIColor(red: 0.07, green: 0.08, blue: 0.12, alpha: 1)
    static let smoke = UIColor(red: 0.30, green: 0.30, blue: 0.33, alpha: 1)
    static let stone = UIColor(red: 0.52, green: 0.49, blue: 0.46, alpha: 1)
}

/// Board layout in board-local meters: +z points at the player, y = 0 is the table top.
enum Layout {
    /// Half the board's width. Fitting the board to a real table sets it: a wider table, a wider
    /// field (the depth, and so the walk between bases, never changes).
    static var halfWidth: Float = defaultHalfWidth
    static let defaultHalfWidth: Float = 0.24
    static let widthRange: ClosedRange<Float> = 0.2...0.36
    static let halfDepth: Float = 0.36
    /// The three lanes: the middle one and one each side, five-eighths of the way to the edge.
    static var lanes: [Float] {
        let k = halfWidth * 0.625
        return [-k, 0, k]
    }

    /// How a board fills a real table: its depth runs along whichever of the table's axes points
    /// at you, its width stretches to the other one.
    struct TableFit: Equatable {
        var center: SIMD3<Float>
        var yaw: Float
        var scale: Float
        var halfWidth: Float
    }

    static func fit(_ table: TableSurface, viewer: SIMD3<Float>?, scaleRange: ClosedRange<Float>) -> TableFit {
        let turn = yawRotation(table.yaw)
        let xAxis = turn.act(SIMD3<Float>(1, 0, 0))
        let zAxis = turn.act(SIMD3<Float>(0, 0, 1))
        var toViewer = (viewer ?? table.center + zAxis) - table.center
        toViewer.y = 0
        if simd_length(toViewer) < 1e-3 { toViewer = zAxis }
        let dx = simd_dot(xAxis, toViewer), dz = simd_dot(zAxis, toViewer)
        let along: Float, across: Float, axis: SIMD3<Float>
        if abs(dz) >= abs(dx) {
            (along, across, axis) = (table.depth, table.width, dz >= 0 ? zAxis : -zAxis)
        } else {
            (along, across, axis) = (table.width, table.depth, dx >= 0 ? xAxis : -xAxis)
        }
        // A couple of centimetres in from each edge, so the corner handles stay on the table.
        let margin: Float = 0.03
        // The slab's rim stands outside the play area on every side.
        let rim = Slab.rim
        let scale = min(max((along - margin) / (2 * (halfDepth + rim)), scaleRange.lowerBound), scaleRange.upperBound)
        let width = min(max((across - margin) / scale / 2 - rim, widthRange.lowerBound), widthRange.upperBound)
        // Smaller than the table: at your end of it, within reach.
        let spare = max((along - margin) / 2 - (halfDepth + rim) * scale, 0)
        return TableFit(center: table.center + axis * spare, yaw: atan2(axis.x, axis.z), scale: scale, halfWidth: width)
    }
    /// Your half ends a little short of the middle line.
    static let deployFront: Float = 0.04
    static let deployBack: Float = 0.34
    /// Taking a side turret opens up that lane of their half for deploys, as far as this.
    static let pushFront: Float = -0.14
    static let pushWidth: Float = 0.12

    static func turretSpot(_ team: Team, lane: Int) -> SIMD3<Float> {
        SIMD3<Float>(lanes[lane], 0, -team.forward * 0.235)
    }

    static func coreSpot(_ team: Team) -> SIMD3<Float> {
        SIMD3<Float>(0, 0, -team.forward * 0.30)
    }

    /// The card tray floats just past your edge of the board.
    static let trayZ: Float = halfDepth + 0.075
    static let trayY: Float = 0.035
    /// Your energy bar, toward you from the cards, so their names show over it.
    static let energyBar = SIMD3<Float>(0, trayY - 0.023, trayZ + 0.087)
    static let cardSpacing: Float = 0.072

    static func inBounds(_ p: SIMD3<Float>, margin: Float = 0) -> Bool {
        abs(p.x) <= halfWidth + margin && abs(p.z) <= halfDepth + margin
    }

    static func nearestLane(_ x: Float) -> Int {
        var best = 0
        for i in lanes.indices where abs(lanes[i] - x) < abs(lanes[best] - x) { best = i }
        return best
    }
}

enum Tuning {
    static let maxEnergy: Float = 10
    static let startEnergy: Float = 5
    /// Seconds per point of energy (overtime halves it).
    static var energyInterval: Float = 2.2
    static let battleLength: Float = 120
    static let overtimeLength: Float = 60
    static let countdown: Float = 3

    /// Seconds after a ring-out in which the next one builds the combo.
    static let comboWindow: Float = 4
    static let firstSupply: Float = 25
    static let supplyEvery: Float = 30
    /// An unclaimed crate is gone after this long.
    static let supplyLife: Float = 18
    static let supplyEnergy: Float = 3
    static let supplyBlast: Float = 220
    static let supplyBlastRadius: Float = 0.07

    static let flickCharges = 2
    static let flickRecharge: Float = 6
    /// Holding the loaded pose this long charges a flick: harder, through shields, stunning where it lands.
    static let flickChargeTime: Float = 0.7
    static let chargedStunRadius: Float = 0.05
    static let flickDamage: Float = 45
    /// How close to the fingertip a robot must be to get flicked (board space, meters).
    static let flickReach: Float = 0.05
    /// Fingertip speed that counts as a flick (m/s, world space).
    static let flickSpeed: Float = 0.7
    /// How long after coming off the thumb a fingertip can still reach that speed.
    static let snapWindow: Float = 0.25
    /// Board-space gravity for flying robots: toy-scale, a little floaty.
    static let gravity: Float = 2.4
    /// A blow worth this much of a robot's health finishes it in pieces; a smaller one leaves a body.
    static let blownShare: Float = 0.6
    /// A robot in a fight takes this much more distance (metres) before it walks after its target again.
    static let holdOn: Float = 0.006
    /// What two robots that fight leave between their feet, and two big ones. (Less than the shortest arm reaches: 14 mm, and a big
    /// one's 26.)
    static let foeRoom: Float = 0.01
    static let foeRoomHeavy: Float = 0.022
    /// Friends never stand closer than this, and drift apart until their arms are clear of each other: a wish, not a wall, so on a
    /// bridge or in a crowd they make do. A boss's own keep further off.
    static let elbowRoom: Float = 0.005
    static let bossRoom: Float = 0.02
    /// How far off the deck a drone hovers: over the heads of most.
    static let hover: Float = 0.04

    static let boardScaleRange: ClosedRange<Float> = 0.5...2.2

    /// Card levels: +10% health and damage per level above 1.
    static let maxCardLevel = 5
    static func levelBoost(_ level: Int) -> Float { 1 + 0.1 * Float(max(level, 1) - 1) }
    static func upgradeCost(toLevel level: Int) -> Int { [0, 0, 120, 280, 520, 900][min(max(level, 0), 5)] }
}
