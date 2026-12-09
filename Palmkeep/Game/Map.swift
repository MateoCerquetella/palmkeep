import Foundation
import RealityKit
import UIKit
import simd

/// Each battle rolls a map: where the data pits are. A Gauntlet run rolls from its seed, so a
/// Daily Run is the same map for everyone.
enum MapLayout: CaseIterable, Equatable {
    /// No pits (the first district).
    case open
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

    var name: String {
        switch self {
        case .open: "Open Grid"
        case .twinShafts: "Twin Shafts"
        case .gutters: "The Gutters"
        case .sinkholeRow: "Sinkhole Row"
        case .shutters: "Shutter Row"
        case .grinder: "The Grinder"
        }
    }

    /// What moves on a map that changes during the fight (nil for the still ones).
    var note: String? {
        switch self {
        case .shutters: "The holes swap every \(Int(Tuning.shutterHalf)) s"
        case .grinder: "The belt reverses every \(Int(Tuning.beltHalf)) s"
        default: nil
        }
    }

    /// Pit centres on the board.
    var pits: [SIMD3<Float>] {
        let w = Layout.halfWidth
        switch self {
        case .open: return []
        case .twinShafts: return [SIMD3(-w * 0.31, 0, 0), SIMD3(w * 0.31, 0, 0)]
        case .gutters: return [SIMD3(-w * 0.86, 0, 0), SIMD3(w * 0.86, 0, 0)]
        case .sinkholeRow: return [SIMD3(0, 0, 0), SIMD3(-w * 0.86, 0, 0), SIMD3(w * 0.86, 0, 0)]
        case .shutters: return [SIMD3(0, 0, 0), SIMD3(-w * 0.34, 0, 0), SIMD3(w * 0.34, 0, 0)]
        case .grinder: return [SIMD3(-w * 0.86, 0, 0), SIMD3(w * 0.86, 0, 0)]
        }
    }

    /// Shutter Row: which turn each pit opens on (the middle first, then the outer two).
    func shutterGroup(_ i: Int) -> Int { self == .shutters && i > 0 ? 1 : 0 }
}

extension GameController {
    /// When off (the checks), every map is the plain one for its district: Twin Shafts, or Open.
    static var randomMaps = true

    /// Rolls this battle's map from `seed`.
    func rollMap(seed: UInt64) {
        var rng = SplitMix(seed: seed)
        if level.district < 1 {
            mapLayout = .open
        } else if Self.randomMaps {
            // The moving maps come in with the second district; the Grinder with the third.
            var pool: [MapLayout] = [.twinShafts, .gutters, .sinkholeRow, .shutters]
            if level.district >= 2 || gauntlet != nil { pool.append(.grinder) }
            mapLayout = pool.randomElement(using: &rng)!
        } else {
            mapLayout = .twinShafts
        }
    }

    /// The seed for this battle's map: the run's for a Gauntlet round, otherwise fresh.
    var nextMapSeed: UInt64 {
        if let run = gauntlet { return run.seed &+ UInt64(run.round) &* 0x9E37_79B9 }
        return UInt64.random(in: 0...UInt64.max)
    }
}
