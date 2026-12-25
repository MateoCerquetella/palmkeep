import Foundation
import RealityKit
import simd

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

/// An upgrade you draft after each Gauntlet round won: one of three, kept (and stacked) for the
/// rest of the run.
enum Augment: String, CaseIterable, Identifiable {
    case spareCell, fastCharge, ironKnuckles, bulwark, hotStart, generator, hardware, payload

    var id: String { rawValue }

    var title: String {
        switch self {
        case .spareCell: return "SPARE CELL"
        case .fastCharge: return "FAST CHARGE"
        case .ironKnuckles: return "IRON KNUCKLES"
        case .bulwark: return "BULWARK"
        case .hotStart: return "HOT START"
        case .generator: return "GENERATOR"
        case .hardware: return "HARDWARE"
        case .payload: return "PAYLOAD"
        }
    }

    var text: String {
        switch self {
        case .spareCell: return "One more flick charge."
        case .fastCharge: return "Flicks recharge 30% faster."
        case .ironKnuckles: return "Flicks and rocks hit 60% harder."
        case .bulwark: return "Your turrets and core get 30% more armor."
        case .hotStart: return "Start each round with 3 more energy."
        case .generator: return "15% more energy, all battle."
        case .hardware: return "Your robots get 12% more health and damage."
        case .payload: return "Your spells hit 25% harder."
        }
    }

    var symbol: String {
        switch self {
        case .spareCell: return "battery.100.bolt"
        case .fastCharge: return "bolt.badge.clock.fill"
        case .ironKnuckles: return "hand.raised.fill"
        case .bulwark: return "building.columns.fill"
        case .hotStart: return "flame.fill"
        case .generator: return "powerplug.fill"
        case .hardware: return "cpu.fill"
        case .payload: return "scope"
        }
    }
}

/// An endless run: battle after battle, each one tougher, until you lose one.
struct GauntletRun {
    let seed: UInt64
    /// Today's shared run (`Gauntlet.today`), or nil for a random one.
    let daily: String?
    private(set) var round = 1
    private(set) var level: Level
    private(set) var twist: GauntletProtocol?
    /// Drafted so far, in order (repeats stack).
    var augments: [Augment] = []
    /// Lost a round: the next battle starts the run again from round one.
    var over = false

    /// The same kind of run (today's again, or a new random one) from round one.
    var restarted: GauntletRun { daily.map { GauntletRun(seed: seed, daily: $0) } ?? GauntletRun() }

    init(seed: UInt64 = .random(in: 1...UInt64.max), daily: String? = nil) {
        self.seed = seed
        self.daily = daily
        (level, twist) = Gauntlet.round(1, seed: seed, after: nil)
    }

    mutating func advance() {
        round += 1
        (level, twist) = Gauntlet.round(round, seed: seed, after: twist)
    }

    var symbol: String { twist?.symbol ?? "flag.checkered" }

    func count(_ a: Augment) -> Int { augments.filter { $0 == a }.count }

    /// The three augments on offer after winning this round (the same every time for this seed).
    var offer: [Augment] {
        var rng = SplitMix(seed: seed ^ (UInt64(round) &* 0xD1B5_4A32_D192_ED03))
        // A run can't hold more than three spare cells.
        let pool = Augment.allCases.filter { $0 != .spareCell || count(.spareCell) < 3 }
        return Array(pool.shuffled(using: &rng).prefix(3))
    }
}

enum Gauntlet {
    /// Beat this campaign level to open the Gauntlet.
    static let unlockLevel = 4
    /// Gauntlet levels use ids from here up, clear of the campaign's.
    static let idBase = 1000
    static let bossEvery = 4

    /// Today's date, as the Daily Run's key ("2026-12-07").
    static func today(_ date: Date = Date()) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// The Daily Run's seed: everyone gets the same rounds on the same day.
    static func seed(for day: String) -> UInt64 {
        var h: UInt64 = 0xCBF2_9CE4_8422_2325
        for b in day.utf8 { h = (h ^ UInt64(b)) &* 0x100_0000_01B3 }
        return h
    }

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
        var income = min(1.7, 0.85 + 0.09 * k)
        if twist == .overclock { income *= 1.6 }
        let ai = AIProfile(style: styles.randomElement(using: &rng)!, income: income,
                           reaction: max(0.6, 2.2 - 0.15 * k), pushAt: Float(Int.random(in: 5...9, using: &rng)))
        let size = min(2 + n / 2, enemyPool.count)
        let deck: [CardKind] = [.scrappers] + Array(enemyPool.shuffled(using: &rng).prefix(size))
        let boss = n % bossEvery == 0
        let level = Level(id: idBase + n, name: names[(n - 1 + Int(seed % 7)) % names.count],
                          district: min((n - 1) / 3, Campaign.districts.count - 1),
                          enemyDeck: deck, ai: ai, toughness: 0.92 + 0.115 * k, bossAt: boss ? 45 : nil,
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
    /// How many of augment `a` the run holds (0 outside the Gauntlet).
    func augments(_ a: Augment) -> Int { gauntlet?.count(a) ?? 0 }

    /// Flick charges you can hold (Overcharge and Spare Cells raise it).
    var maxFlickCharges: Int {
        Tuning.flickCharges + (gauntlet?.twist == .overcharge ? 1 : 0) + augments(.spareCell)
    }
    var flickRechargeTime: Float {
        (gauntlet?.twist == .overcharge ? Tuning.flickRecharge / 2 : Tuning.flickRecharge) * pow(0.7, Float(augments(.fastCharge)))
    }
    var flickDamage: Float { Tuning.flickDamage * (1 + 0.6 * Float(augments(.ironKnuckles))) }
    /// Your robots' health and damage (Hardware).
    var playerToughness: Float { 1 + 0.12 * Float(augments(.hardware)) }
    var playerSpellBoost: Float { 1 + 0.25 * Float(augments(.payload)) }
    var energyBoost: Float { (gauntlet?.twist == .overclock ? 1.6 : 1) * (1 + 0.15 * Float(augments(.generator))) }

    /// After a round is won: take augment `a` and go on to the next round.
    func pickAugment(_ a: Augment) {
        guard let run = gauntlet, result?.won == true, run.offer.contains(a) else { return }
        gauntlet?.augments.append(a)
        nextGauntletRound()
    }

    /// Bulwark: your base buildings come in tougher.
    func applyBulwark() {
        let n = augments(.bulwark)
        guard n > 0 else { return }
        for c in combatants where c.team == .player && c.isBaseBuilding {
            c.maxHP *= 1 + 0.3 * Float(n)
            c.hp = c.maxHP
        }
    }
}

extension Tuning {
    /// Elites appear from this Gauntlet round on, more each round.
    static let eliteFrom = 3
    static let eliteHealth: Float = 1.8
    static let eliteDamage: Float = 1.3
    /// Energy for flicking an elite off the table (on top of the ring-out's).
    static let eliteBounty: Float = 3
}

extension GameController {
    /// The chance an enemy robot of this round spawns elite (none outside the Gauntlet).
    var eliteChance: Float {
        guard let round = gauntlet?.round, round >= Tuning.eliteFrom else { return 0 }
        return min(0.35, 0.1 + 0.03 * Float(round - Tuning.eliteFrom))
    }

    /// Makes `c` an elite: more health and bite, a gold ring and a gold crest.
    func addElite(_ c: Combatant) {
        guard !c.elite else { return }
        c.elite = true
        c.maxHP *= Tuning.eliteHealth
        c.hp = c.maxHP
        c.stats.damage *= Tuning.eliteDamage
        let mark = Entity()
        mark.name = "elite"
        let r = c.stats.radius * 1.35 + 0.003
        Models.add(mark, Models.cylinder(0.0012, 1), Models.glow(Palette.gold, opacity: 0.9), at: SIMD3<Float>(0, 0.0015, 0),
                   scale: SIMD3<Float>(r, 1, r))
        let top = (c.stats.flying ? 0.07 : 0.056) * c.stats.scale + 0.012
        let crest = Models.add(mark, Models.box(1, 1, 1, corner: 0), Models.glow(Palette.gold), at: SIMD3<Float>(0, top, 0),
                               scale: SIMD3<Float>(repeating: 0.0045))
        crest.orientation = simd_quatf(angle: .pi / 4, axis: simd_normalize(SIMD3<Float>(1, 0, 1)))
        c.entity.addChild(mark)
    }

    /// An elite flicked off the table: a bounty and a moment.
    func eliteRingOut(_ c: Combatant, at edge: SIMD3<Float>) {
        stats.elites += 1
        energy = min(Tuning.maxEnergy, energy + Tuning.eliteBounty)
        popup("ELITE DOWN", at: edge + SIMD3<Float>(0, 0.03, 0), style: .callout, tone: .gold, detail: "+\(Int(Tuning.eliteBounty)) energy bounty")
        effects.orbs(from: edge, to: SIMD3<Float>(0, Layout.trayY, Layout.trayZ), color: Palette.gold, count: 6)
        play(.coin, at: .zero)
        if slowMo.left <= 0 { slowMo = (0.3, 0.35) }
    }
}
