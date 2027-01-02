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
        case .docks: "No walls. Flick their robots off the edge."
        case .heights: "Two bridges. Knock their robots into the gap."
        case .core: "One pit. Drop their robots in the reactor."
        case .gate: "One gate, one pit. Drop their robots in the reactor."
        }
    }

    /// The deck's look (Slab.loadTextures): Last Stand is fought in The Core.
    var skin: String { self == .gate ? MapLayout.core.rawValue : rawValue }

    /// The middle of the shaft, if there is one.
    var shaft: SIMD3<Float>? { self == .core || self == .gate ? .zero : nil }

    /// A mission's.
    static func of(_ level: Level) -> MapLayout { districts[min(max(level.district, 0), districts.count - 1)] }

    static func rolled(_ seed: UInt64) -> MapLayout {
        var rng = SplitMix(seed: seed)
        return districts.randomElement(using: &rng)!
    }
}

extension GameController {
    /// Sets this battle's arena: its district's, or for a Gauntlet round one rolled from `seed`.
    func rollMap(seed: UInt64) {
        mapLayout = siege != nil ? .gate : gauntlet != nil ? .rolled(seed) : ball != nil ? .docks : .of(level)
    }

    /// The seed for this battle's arena: the run's for a Gauntlet round, otherwise fresh.
    var nextMapSeed: UInt64 { gauntlet?.mapSeed ?? .random(in: 0...UInt64.max) }

    /// Where you fight next: after a win the next mission or round, otherwise this one (again).
    var nextArena: MapLayout {
        let won = phase == .results && result?.won == true
        if siege != nil { return .gate }
        if ball != nil { return .docks }
        if var run = gauntlet {
            if won { run.advance() }
            return .rolled(run.mapSeed)
        }
        return .of(won && !lab ? Campaign.level(nextMission) : level)
    }
}
