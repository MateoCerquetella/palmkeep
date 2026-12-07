import Foundation

/// The rule twist on a Gauntlet round. Some help you, some don't; every round from the second
/// rolls one, never the same twice running.
enum GauntletProtocol: CaseIterable {
    case overcharge, bombRain, blackIce, storm, overclock, zeroG

    var title: String {
        switch self {
        case .overcharge: return "OVERCHARGE"
        case .bombRain: return "BOMB RAIN"
        case .blackIce: return "BLACK ICE"
        case .storm: return "GRID STORM"
        case .overclock: return "OVERCLOCK"
        case .zeroG: return "ZERO-G"
        }
    }

    var text: String {
        switch self {
        case .overcharge: return "Three flicks, and they recharge twice as fast."
        case .bombRain: return "Half their robots carry bombs. Toss them back."
        case .blackIce: return "Most of their robots spawn shielded."
        case .storm: return "A grid event every few seconds."
        case .overclock: return "Energy flows 60% faster, both sides."
        case .zeroG: return "No gravity all round: flicks are free and hit harder."
        }
    }

    var symbol: String {
        switch self {
        case .overcharge: return "bolt.fill"
        case .bombRain: return "flame.fill"
        case .blackIce: return "shield.lefthalf.filled"
        case .storm: return "cloud.bolt.fill"
        case .overclock: return "gauge.with.dots.needle.100percent"
        case .zeroG: return "sparkles"
        }
    }

    /// Whether it's on your side.
    var helps: Bool { self == .overcharge || self == .zeroG }
}

/// An endless run: battle after battle, each one tougher, until you lose one.
struct GauntletRun {
    let seed: UInt64
    private(set) var round = 1
    private(set) var level: Level
    private(set) var twist: GauntletProtocol?

    init(seed: UInt64 = .random(in: 1...UInt64.max)) {
        self.seed = seed
        (level, twist) = Gauntlet.round(1, seed: seed, after: nil)
    }

    mutating func advance() {
        round += 1
        (level, twist) = Gauntlet.round(round, seed: seed, after: twist)
    }

    var symbol: String { twist?.symbol ?? "flag.checkered" }
}

enum Gauntlet {
    /// Beat this campaign level to open the Gauntlet.
    static let unlockLevel = 4
    /// Gauntlet levels use ids from here up, clear of the campaign's.
    static let idBase = 1000
    static let bossEvery = 4

    /// Rounds a run has cleared once round `n` ends.
    static func cleared(_ n: Int, won: Bool) -> Int { won ? n : n - 1 }

    static let names = ["Neon Alley", "Chrome Market", "Data Bazaar", "Rust Belt", "Glitch Arcade", "Ghost Relay",
                        "Kilowatt Row", "Static Plaza", "Null Sector", "Synth Docks", "Pixel Slums", "Hex Garden",
                        "Sodium Strip", "Coolant Pits", "Holo Mall", "Black Box"]
    static let enemyPool: [CardKind] = [.troopers, .drones, .turret, .crusher, .emp, .orbital]

    /// Round `n` of the run `seed`: the same seed always deals the same rounds, so a retry is fair.
    static func round(_ n: Int, seed: UInt64, after previous: GauntletProtocol?) -> (Level, GauntletProtocol?) {
        var rng = SplitMix(seed: seed &+ UInt64(n) &* 0x9E37_79B9_7F4A_7C15)
        let k = Float(n - 1)
        let twist: GauntletProtocol? = n == 1 ? nil
            : GauntletProtocol.allCases.filter { $0 != previous }.randomElement(using: &rng)
        let styles: [AIProfile.Style] = [.balanced, .rusher, .turtler, .swarmer]
        var income = min(1.6, 0.85 + 0.08 * k)
        if twist == .overclock { income *= 1.6 }
        let ai = AIProfile(style: styles.randomElement(using: &rng)!, income: income,
                           reaction: max(0.6, 2.2 - 0.15 * k), pushAt: Float(Int.random(in: 5...9, using: &rng)))
        let size = min(2 + n / 2, enemyPool.count)
        let deck: [CardKind] = [.scrappers] + Array(enemyPool.shuffled(using: &rng).prefix(size))
        let boss = n % bossEvery == 0
        let level = Level(id: idBase + n, name: names[(n - 1 + Int(seed % 7)) % names.count],
                          district: min((n - 1) / 3, Campaign.districts.count - 1),
                          enemyDeck: deck, ai: ai, toughness: 0.92 + 0.08 * k, bossAt: boss ? 45 : nil,
                          brief: twist?.text ?? "Round one. Warm up.")
        return (level, twist)
    }
}

/// A tiny seeded generator (SplitMix64), so a run's rounds come out the same every time.
struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

extension Tuning {
    /// Scrap for winning Gauntlet round `n`.
    static func gauntletScrap(_ n: Int) -> Int { 40 + 15 * n }
    /// Grid Storm: the first event comes early and the rest close behind.
    static let stormFirst: Float = 12
    static let stormEvery: Float = 10
}

extension GameController {
    /// Flick charges you can hold (Overcharge raises it).
    var maxFlickCharges: Int { gauntlet?.twist == .overcharge ? Tuning.flickCharges + 1 : Tuning.flickCharges }
    var flickRechargeTime: Float { gauntlet?.twist == .overcharge ? Tuning.flickRecharge / 2 : Tuning.flickRecharge }
}
