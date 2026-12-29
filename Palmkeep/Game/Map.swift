import Foundation
import RealityKit
import UIKit
import simd

/// Where you fight: one arena per district, each with one rule you can read at a glance. A Gauntlet
/// round rolls one from its seed, so a Daily Run is the same for everyone.
enum MapLayout: String, CaseIterable, Equatable {
    /// An open cargo deck.
    case docks
    /// A landing deck on top of a tower, cut in two by a gap, with a bridge over each outer lane.
    case heights
    /// The reactor hall's floor, with one shaft in the middle.
    case core
    /// Last Stand: The Core with no enemy base, and a portal gate at the far end.
    case gate

    /// Each district's arena, in order.
    static let districts: [MapLayout] = [.docks, .heights, .core]

    var name: String {
        switch self {
        case .docks: "Neon Docks"
        case .heights: "Chrome Heights"
        case .core: "The Core"
        case .gate: "The Gate"
        }
    }

    /// The arena's one rule, shown on the brief and as the fight starts.
    var note: String {
        switch self {
        case .docks: "Open sides. Flick them off the edge."
        case .heights: "Two bridges. Knock them into the gap."
        case .core: "One shaft. Drop them in the reactor."
        case .gate: "They come through the gate. Drop them in the reactor."
        }
    }

    /// The deck's look (Slab.loadTextures): Last Stand is fought in The Core.
    var skin: String { self == .gate ? MapLayout.core.rawValue : rawValue }

    /// The middle of the shaft, if there is one.
    var shaft: SIMD3<Float>? { self == .core || self == .gate ? .zero : nil }
}

extension GameController {
    /// Sets this battle's arena: its district's, or for a Gauntlet round one rolled from `seed`.
    func rollMap(seed: UInt64) {
        if siege != nil {
            mapLayout = .gate
        } else if gauntlet != nil {
            var rng = SplitMix(seed: seed)
            mapLayout = MapLayout.districts.randomElement(using: &rng)!
        } else {
            mapLayout = MapLayout.districts[min(max(level.district, 0), MapLayout.districts.count - 1)]
        }
    }

    /// The seed for this battle's arena: the run's for a Gauntlet round, otherwise fresh.
    var nextMapSeed: UInt64 {
        if let run = gauntlet { return run.seed &+ UInt64(run.round) &* 0x9E37_79B9 }
        return UInt64.random(in: 0...UInt64.max)
    }
}
