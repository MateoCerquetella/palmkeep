import Foundation
import RealityKit
import UIKit
import simd

/// Each campaign level has its own map, the same every time you play it, each with one rule you
/// can read at a glance. A Gauntlet run rolls from its seed, so a Daily Run is the same map for
/// everyone.
enum MapLayout: CaseIterable, Equatable {
    /// No pits (the first district).
    case open
    /// A coolant channel across the midline, bridged at the two outer lanes.
    case canal
    /// Two pits on the midline between the lanes.
    case twinShafts
    /// Two pits out by the rims, past the outer lanes.
    case gutters
    /// One pit in the middle lane and one by each rim.
    case sinkholeRow
    /// Three blast-door pits on the midline: the middle one and the outer two take turns open.
    case shutters
    /// A conveyor across the midline that carries robots toward a pit at each end, and reverses.
    case grinder
    /// Last Stand's map: no enemy base, a portal gate at the far end, and two drops either side
    /// of the gate's path.
    case gate

    var name: String {
        switch self {
        case .open: "Neon Plaza"
        case .canal: "The Canal"
        case .twinShafts: "Twin Shafts"
        case .gutters: "Side Drops"
        case .sinkholeRow: "Sinkhole Row"
        case .shutters: "Shutter Row"
        case .grinder: "The Grinder"
        case .gate: "The Gate"
        }
    }

    /// The map's one rule, shown on the brief and as the fight starts.
    var note: String? {
        switch self {
        case .open: "Open board. Flick them off the sides"
        case .canal: "Two bridges. Knock them into the coolant"
        case .twinShafts: "Two drops beside the middle"
        case .gutters: "Drops by both edges. Push them sideways"
        case .sinkholeRow: "Three drops across the middle"
        case .shutters: "The holes swap every \(Int(Tuning.shutterHalf)) s"
        case .grinder: "The belt reverses every \(Int(Tuning.beltHalf)) s"
        case .gate: "Drops by the gate. Flick them in as they come"
        }
    }

    /// Pit centres on the board.
    var pits: [SIMD3<Float>] {
        let w = Layout.halfWidth
        switch self {
        case .open, .canal: return []
        case .twinShafts: return [SIMD3(-w * 0.31, 0, 0), SIMD3(w * 0.31, 0, 0)]
        case .gutters: return [SIMD3(-w * 0.86, 0, 0), SIMD3(w * 0.86, 0, 0)]
        case .sinkholeRow: return [SIMD3(0, 0, 0), SIMD3(-w * 0.86, 0, 0), SIMD3(w * 0.86, 0, 0)]
        case .shutters: return [SIMD3(0, 0, 0), SIMD3(-w * 0.34, 0, 0), SIMD3(w * 0.34, 0, 0)]
        case .grinder: return [SIMD3(-w * 0.86, 0, 0), SIMD3(w * 0.86, 0, 0)]
        case .gate: return [SIMD3(-w * 0.38, 0, -0.1), SIMD3(w * 0.38, 0, -0.1)]
        }
    }

    /// Shutter Row: which turn each pit opens on (the middle first, then the outer two).
    func shutterGroup(_ i: Int) -> Int { self == .shutters && i > 0 ? 1 : 0 }
}

extension GameController {
    /// When off (the checks), every map is the plain one for its district: Twin Shafts, or Open.
    static var randomMaps = true

    /// Each campaign level's map. Mostly Neon Plaza and The Canal; one new arena every few levels;
    /// the moving maps only for the bosses that open the later districts' finales.
    static let campaignMaps: [Int: MapLayout] = [
        1: .open, 2: .open, 3: .open, 4: .open,
        5: .canal, 6: .twinShafts, 7: .canal, 8: .shutters,
        9: .gutters, 10: .canal, 11: .twinShafts, 12: .grinder,
    ]

    /// Sets this battle's map: the level's own, or for a Gauntlet round one rolled from `seed`.
    func rollMap(seed: UInt64) {
        var rng = SplitMix(seed: seed)
        if siege != nil {
            mapLayout = .gate
        } else if level.district < 1 {
            mapLayout = .open
        } else if !Self.randomMaps {
            mapLayout = .twinShafts
        } else if gauntlet != nil {
            let pool: [MapLayout] = [.open, .canal, .canal, .twinShafts, .gutters, .sinkholeRow, .shutters, .grinder]
            mapLayout = pool.randomElement(using: &rng)!
        } else {
            mapLayout = Self.campaignMaps[level.id] ?? .open
        }
    }

    /// The seed for this battle's map: the run's for a Gauntlet round, otherwise fresh.
    var nextMapSeed: UInt64 {
        if let run = gauntlet { return run.seed &+ UInt64(run.round) &* 0x9E37_79B9 }
        return UInt64.random(in: 0...UInt64.max)
    }
}
