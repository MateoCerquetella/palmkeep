import Foundation
import UIKit
import simd

enum GamePhase: Equatable {
    case placing, tutorial, building, wave, victory, defeat
}

/// Board layout, in board-local meters. +Z points at the player, y = 0 is the table top.
enum Arena {
    static let halfWidth: Float = 0.35
    static let halfDepth: Float = 0.225
    static let keepCenter = SIMD3<Float>(0, 0, 0.06)
    /// Height of the HUD's lower edge above the board: seen from a seated or standing player,
    /// the keep's flag stays below it.
    static let hudFloor: Float = 0.2
    static let keepRadius: Float = 0.068
    static let totalWaves = 5

    /// Holes the ground raiders climb out of: three on the far edge, one on each side.
    static let burrows: [SIMD3<Float>] = [
        SIMD3<Float>(-0.22, 0, -0.195),
        SIMD3<Float>(0, 0, -0.2),
        SIMD3<Float>(0.22, 0, -0.195),
        SIMD3<Float>(-0.315, 0, -0.06),
        SIMD3<Float>(0.315, 0, -0.06),
    ]

    static func inBounds(_ p: SIMD3<Float>, margin: Float = 0) -> Bool {
        abs(p.x) <= halfWidth + margin && abs(p.z) <= halfDepth + margin
    }
}

enum Tuning {
    static let startingEmbers = 200
    static let keepHP: Float = 400
    static var slamCooldown: Float = 5
    static var wardCooldown: Float = 8
    static let wardHoldTime: Float = 1
    static let chainWindow: Double = 1.5
    static let mendCost = 50
    static let mendAmount: Float = 120

    // Defenses. They should help, not win on their own: the hands are the game.
    static var towerDamage: Float = 16
    /// Defense ranks, bought by pinching a defense you own during the build phase.
    /// Index 0 is rank 1 (as built).
    static let maxRank = 3
    static let towerRankInterval: [Float] = [1, 0.88, 0.76]
    static let towerRankRange: [Float] = [1, 1.06, 1.12]
    static let towerRankDamage: [Float] = [1, 1, 1.1]
    static let wardenRankDamage: [Float] = [1, 1.25, 1.55]
    static let wardenRankInterval: [Float] = [1, 0.9, 0.8]
    static let wardenRankReach: [Float] = [0.08, 0.085, 0.09]
    static let wallHP: [Float] = [120, 200, 300]
    /// Bramble patches, by rank: radius, walking-speed multiplier inside, thorn damage per second.
    static let brambleRadius: [Float] = [0.034, 0.04, 0.046]
    static let brambleSlow: [Float] = [0.5, 0.42, 0.34]
    static let brambleDPS: [Float] = [3, 4.5, 6]
    /// Extra damage to a raider that lands in the thorns after being thrown or launched.
    static let brambleLanding: Float = 18
    static var towerInterval: Float = 1.1
    static var towerRange: Float = 0.22
    static var wardenDamage: Float = 14
    static var wardenInterval: Float = 0.8
    /// Raider HP grows by this fraction per wave after the first.
    static var hpGrowthPerWave: Float = 0.15
    /// Stone Fist damage: `slamBaseDamage` at the edge of the blast, plus up to `slamCenterDamage` at its center.
    static var slamBaseDamage: Float = 10
    static var slamCenterDamage: Float = 28
    /// The board holds at most this many of each defense.
    static let maxPerDefense = 4
    /// Multiplies how many raiders every wave sends.
    static var crowd: Float = 1.8

    // The Warlord (boss of wave 5 and every fifth endless wave)
    static var bossHP: Float = 560
    /// Seconds between rallies; each rally calls `bossRallySize` gnawlings to its side.
    static var bossRallyEvery: Float = 8
    static var bossRallySize = 2
    /// Share of the keep left standing for two and three stars.
    static let twoStarKeep: Float = 0.5
    static let threeStarKeep: Float = 0.85
    /// A Ward can't banish the Warlord; it burns this share of its max HP instead.
    static var bossWardShare: Float = 0.22
}

enum ShopItem: String, CaseIterable, Identifiable {
    case palisade, archerTower, warden, bramble

    var id: String { rawValue }

    var title: String {
        switch self {
        case .palisade: return "Palisade"
        case .archerTower: return "Archer Tower"
        case .warden: return "Warden"
        case .bramble: return "Bramble Patch"
        }
    }

    var blurb: String {
        switch self {
        case .palisade: return "Blocks a lane until raiders chew through it."
        case .archerTower: return "Shoots the nearest raider, kites included."
        case .warden: return "A knight who strikes any raider that gets close."
        case .bramble: return "Thorns slow raiders. Throw one in for extra pain."
        }
    }

    /// Embers to raise a defense from `rank` to the next one.
    func upgradeCost(from rank: Int) -> Int {
        let raw = Float(cost) * (rank <= 1 ? 2 : 3.5)
        return Int((raw / 5).rounded()) * 5
    }

    /// What the next rank gives, for the toast after an upgrade.
    func perk(rank: Int) -> String {
        switch (self, rank) {
        case (.palisade, 2): return "sturdier, freshly patched"
        case (.palisade, _): return "stone-shod, built to last"
        case (.archerTower, 2): return "faster volleys, longer reach"
        case (.archerTower, _): return "veteran archers: rapid, heavy arrows"
        case (.warden, 2): return "harder, faster strikes"
        case (.warden, _): return "champion: deadly reach"
        case (.bramble, 2): return "wider and thornier"
        case (.bramble, _): return "briar thicket: a crawl, and cruel thorns"
        }
    }

    var cost: Int {
        switch self {
        case .palisade: return 60
        case .archerTower: return 120
        case .warden: return 90
        case .bramble: return 50
        }
    }

    var symbol: String {
        switch self {
        case .palisade: return "rectangle.split.3x1"
        case .archerTower: return "scope"
        case .warden: return "shield.lefthalf.filled"
        case .bramble: return "leaf.fill"
        }
    }
}

enum EnemyKind {
    /// Small, quick and everywhere.
    case gnawling
    /// Big and slow. Too heavy to kill with one toss.
    case brute
    /// Rides a kite in from your real walls and drops rocks on the keep.
    case kite
    /// The boss. Too mighty to lift, rallies gnawlings as it marches. Crush it, shoot it,
    /// spear it, bowl raiders into it, and Ward it for big chunks of health.
    case warlord
    /// Tunnels under the board, palisades and all, and bursts out beside the keep. Arrows and
    /// spears can't reach it underground; a Stone Fist on its mound digs it out.
    case digger

    var isBoss: Bool { self == .warlord }

    /// Order the wave preview lists raiders in.
    static let previewOrder: [EnemyKind] = [.gnawling, .brute, .kite, .digger, .warlord]

    func title(plural: Bool) -> String {
        switch self {
        case .gnawling: return plural ? "Gnawlings" : "Gnawling"
        case .brute: return plural ? "Brutes" : "Brute"
        case .kite: return plural ? "Kite raiders" : "Kite raider"
        case .digger: return plural ? "Diggers" : "Digger"
        case .warlord: return plural ? "Warlords" : "The Warlord"
        }
    }

    /// SF Symbol for the wave preview.
    var symbol: String {
        switch self {
        case .gnawling: return "hare.fill"
        case .brute: return "shield.fill"
        case .kite: return "wind"
        case .digger: return "mountain.2.fill"
        case .warlord: return "crown.fill"
        }
    }

    var maxHP: Float {
        switch self {
        case .gnawling: return 30
        case .brute: return 120
        case .kite: return 20
        case .warlord: return Tuning.bossHP
        case .digger: return 40
        }
    }

    var walkSpeed: Float {
        switch self {
        case .gnawling: return 0.03
        case .brute: return 0.018
        case .kite: return 0.025
        case .warlord: return 0.011
        case .digger: return 0.026
        }
    }

    var flySpeed: Float { 0.09 }

    var damage: Float {
        switch self {
        case .gnawling: return 6
        case .brute: return 18
        case .kite: return 8
        case .warlord: return 32
        case .digger: return 9
        }
    }

    var attackInterval: Float {
        switch self {
        case .gnawling: return 1.0
        case .brute: return 1.4
        case .kite: return 1.6
        case .warlord: return 1.8
        case .digger: return 1.0
        }
    }

    var reward: Int {
        switch self {
        case .gnawling: return 10
        case .brute: return 30
        case .kite: return 15
        case .warlord: return 150
        case .digger: return 20
        }
    }

    /// How much of the hand's speed a throw keeps. Brutes are heavy: they lag behind
    /// your hand and can't be hurled off the board in one flick.
    var throwStrength: Float {
        switch self {
        case .gnawling: return 1
        case .brute: return 0.45
        case .kite: return 1.1
        case .warlord: return 0
        case .digger: return 1
        }
    }

    /// Underground speed: a little slower than walking, but nothing stops it.
    var digSpeed: Float { 0.021 }

    /// 1 = sticks to your fingers. Lower = drags behind the hand.
    var grabFollow: Float {
        switch self {
        case .brute: return 0.12
        case .warlord: return 0
        default: return 1
        }
    }

    /// Ground speed (m/s) at which the walk clip's feet don't slide, at this kind's scale.
    var gaitSpeed: Float {
        switch self {
        case .gnawling, .digger: return 0.032  // a running clip
        case .brute: return 0.02
        case .kite: return 0.022
        case .warlord: return 0.014
        }
    }

    /// USDZ model name in Resources/Models.
    var artName: String {
        switch self {
        case .gnawling: return "Gnawling"
        case .brute: return "Brute"
        case .kite: return "KiteRaider"
        case .warlord: return "Warlord"
        case .digger: return "Digger"
        }
    }

    var scale: Float {
        switch self {
        case .gnawling: return 1
        case .brute: return 1.7
        case .kite: return 0.9
        case .warlord: return 2.3
        case .digger: return 1.05
        }
    }

    var skin: UIColor {
        switch self {
        case .gnawling: return UIColor(red: 0.50, green: 0.40, blue: 0.66, alpha: 1)
        case .brute: return UIColor(red: 0.36, green: 0.30, blue: 0.44, alpha: 1)
        case .kite: return UIColor(red: 0.56, green: 0.46, blue: 0.72, alpha: 1)
        case .warlord: return UIColor(red: 0.30, green: 0.22, blue: 0.40, alpha: 1)
        case .digger: return UIColor(red: 0.52, green: 0.40, blue: 0.50, alpha: 1)
        }
    }

    var belly: UIColor {
        switch self {
        case .brute, .warlord: return UIColor(red: 0.62, green: 0.55, blue: 0.66, alpha: 1)
        default: return UIColor(red: 0.82, green: 0.74, blue: 0.88, alpha: 1)
        }
    }

    var accent: UIColor { UIColor(red: 0.2, green: 0.15, blue: 0.25, alpha: 1) }
}

struct SpawnEvent {
    let time: Float
    let kind: EnemyKind
    let burrow: Int
}

/// Wave tables. Balanced against the real game code with tools/headless (BALANCE_ONLY=1).
/// Endless waves each bring a twist, in rotation, so a long run doesn't feel like the same wave
/// getting bigger. Shown in the build phase's preview and called out when the wave starts.
enum WaveTwist: CaseIterable {
    case swift, swarm, armored, kiteStorm, deepDig

    var title: String {
        switch self {
        case .swift: return "Swift raiders"
        case .swarm: return "Swarm"
        case .armored: return "Armored"
        case .kiteStorm: return "Kite storm"
        case .deepDig: return "Deep dig"
        }
    }

    var detail: String {
        switch self {
        case .swift: return "Everyone marches a quarter faster."
        case .swarm: return "Half again as many gnawlings."
        case .armored: return "Raiders take a third more punishment."
        case .kiteStorm: return "Twice the kites. Keep the towers busy."
        case .deepDig: return "Twice the diggers. Watch for mounds."
        }
    }

    var symbol: String {
        switch self {
        case .swift: return "hare.fill"
        case .swarm: return "ant.fill"
        case .armored: return "shield.fill"
        case .kiteStorm: return "wind"
        case .deepDig: return "mountain.2.fill"
        }
    }

    var speedScale: Float { self == .swift ? 1.25 : 1 }
    var hpScale: Float { self == .armored ? 1.35 : 1 }
}

enum Waves {
    /// Campaign waves have none; endless waves rotate through them.
    static func twist(for number: Int) -> WaveTwist? {
        guard number > Arena.totalWaves else { return nil }
        let all = WaveTwist.allCases
        return all[(number - Arena.totalWaves - 1) % all.count]
    }

    /// One line of a wave: `count` groups of `pack` raiders, the first group at `start` s, then every `every` s.
    struct Group {
        let kind: EnemyKind
        let count: Int
        let start: Float
        let every: Float
        let pack: Int
    }

    static func groups(for number: Int) -> [Group] {
        let base = baseGroups(for: number)
        guard let twist = twist(for: number) else { return base }
        return base.map { g in
            let scale: Float
            switch (twist, g.kind) {
            case (.swarm, .gnawling): scale = 1.5
            case (.kiteStorm, .kite), (.deepDig, .digger): scale = 2
            default: return g
            }
            return Group(kind: g.kind, count: Int((Float(g.count) * scale).rounded()), start: g.start,
                         every: g.every / scale, pack: g.pack)
        }
    }

    /// Gnawlings in a wave before any twist (for checks).
    static func baseGnawlings(_ number: Int) -> Int {
        baseGroups(for: number).filter { $0.kind == .gnawling }.reduce(0) { $0 + $1.count * $1.pack }
    }

    private static func baseGroups(for number: Int) -> [Group] {
        switch number {
        case 1:
            return [Group(kind: .gnawling, count: 8, start: 1, every: 1.8, pack: 1)]
        case 2:
            return [Group(kind: .gnawling, count: 8, start: 1, every: 1.4, pack: 1),
                    Group(kind: .gnawling, count: 3, start: 8, every: 6, pack: 3)]
        case 3:
            return [Group(kind: .gnawling, count: 10, start: 1, every: 1.1, pack: 1),
                    Group(kind: .gnawling, count: 3, start: 5, every: 7, pack: 3),
                    Group(kind: .brute, count: 3, start: 8, every: 7, pack: 1),
                    Group(kind: .digger, count: 2, start: 14, every: 10, pack: 1)]
        case 4:
            return [Group(kind: .gnawling, count: 12, start: 1, every: 1.0, pack: 1),
                    Group(kind: .gnawling, count: 3, start: 4, every: 6, pack: 3),
                    Group(kind: .kite, count: 5, start: 3, every: 3.5, pack: 1),
                    Group(kind: .brute, count: 2, start: 10, every: 8, pack: 1),
                    Group(kind: .digger, count: 3, start: 6, every: 9, pack: 1)]
        case 5:
            return [Group(kind: .gnawling, count: 14, start: 1, every: 0.85, pack: 1),
                    Group(kind: .gnawling, count: 4, start: 4, every: 6, pack: 3),
                    Group(kind: .brute, count: 4, start: 6, every: 6, pack: 1),
                    Group(kind: .kite, count: 6, start: 2, every: 3.5, pack: 1),
                    Group(kind: .digger, count: 3, start: 9, every: 8, pack: 1),
                    Group(kind: .warlord, count: 1, start: 22, every: 0, pack: 1)]
        default:
            // Endless mode: everything grows each wave past the campaign.
            let k = number - Arena.totalWaves
            let f = Float(k)
            let boss = number % 5 == 0 ? [Group(kind: .warlord, count: 1 + (number / 5 - 2) / 2, start: 18, every: 25, pack: 1)] : []
            return boss + [Group(kind: .gnawling, count: 14 + 3 * k, start: 1, every: max(0.4, 0.85 - 0.04 * f), pack: 1),
                    Group(kind: .gnawling, count: 4 + k, start: 3, every: max(2.5, 6 - 0.4 * f), pack: 3),
                    Group(kind: .brute, count: 4 + k, start: 5, every: max(2, 6 - 0.4 * f), pack: 1),
                    Group(kind: .kite, count: 6 + 2 * k, start: 2, every: max(1.2, 3.5 - 0.2 * f), pack: 1),
                    Group(kind: .digger, count: 3 + k / 2, start: 7, every: max(3, 8 - 0.5 * f), pack: 1)]
        }
    }

    /// How many of each raider wave `number` sends, in preview order.
    static func preview(_ number: Int, crowd: Float = Tuning.crowd) -> [(kind: EnemyKind, count: Int)] {
        var counts: [EnemyKind: Int] = [:]
        for group in groups(for: number) {
            counts[group.kind, default: 0] += count(of: group, crowd: crowd) * group.pack
        }
        return EnemyKind.previewOrder.compactMap { kind in counts[kind].map { (kind, $0) } }
    }

    /// The first campaign wave each raider appears in (for the NEW tag in the preview).
    static func debut(of kind: EnemyKind) -> Int {
        (1...Arena.totalWaves).first { n in groups(for: n).contains { $0.kind == kind } } ?? 1
    }

    private static func count(of group: Group, crowd: Float) -> Int {
        // Crowd scales the rank and file, never the number of bosses.
        group.kind.isBoss ? group.count : max(1, Int((Float(group.count) * crowd).rounded()))
    }

    static func make(_ number: Int, crowd: Float = Tuning.crowd) -> [SpawnEvent] {
        var events: [SpawnEvent] = []
        for group in groups(for: number) {
            for i in 0..<count(of: group, crowd: crowd) {
                let burrow = Int.random(in: 0..<Arena.burrows.count)
                for j in 0..<group.pack {
                    let time = group.start + Float(i) * group.every + Float(j) * 0.15
                    events.append(SpawnEvent(time: time, kind: group.kind, burrow: burrow))
                }
            }
        }
        return events.sorted { $0.time < $1.time }
    }
}
