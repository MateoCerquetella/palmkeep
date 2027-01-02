import Foundation

/// How the Rogue AI plays a level.
struct AIProfile {
    enum Style { case balanced, rusher, turtler, swarmer }
    var style: Style
    /// Multiplies the AI's energy income.
    var income: Float
    /// Seconds the AI takes to answer a push.
    var reaction: Float
    /// Energy it saves up before starting a push of its own.
    var pushAt: Float
}

struct Level: Identifiable {
    let id: Int
    let name: String
    let district: Int
    let enemyDeck: [CardKind]
    var ai: AIProfile
    /// Multiplies the robots' health and damage.
    var toughness: Float = 1
    /// Who comes down at how many seconds into the battle.
    var boss: (who: Boss, at: Float)?
    /// First clear unlocks this card.
    var unlocks: CardKind?
    var tutorial = false
    /// One line under the level name.
    let brief: String

    var isBoss: Bool { boss != nil }
    /// How hard their robots hold on to the board against a flick (or a sling): the same step
    /// every level, from 1 on the first to 1.6 on the last, so flicks get harder as evenly as the
    /// rest of the fight does.
    var grip: Float { 1 + 0.055 * Float(id - 1) }
    var districtName: String { Campaign.districts[district] }
    var challenge: Challenge { Campaign.challenge(for: id) }
}

/// A level's bonus goal, on top of winning. Worth scrap the first time you meet it.
enum Challenge: Equatable {
    case ringOuts(Int)
    case strikes(Int)
    /// Win without losing a tower.
    case flawless
    /// Win with this many seconds or less on the battle clock.
    case fast(Int)
    /// Win playing at most this many cards.
    case thrifty(Int)

    static let reward = 120

    var text: String {
        switch self {
        case .ringOuts(let n): return "Flick \(n) robots off the board"
        case .strikes(let n): return n == 1 ? "Bowl a strike" : "Bowl \(n) strikes"
        case .flawless: return "Don't lose a tower"
        case .fast(let s): return "Win inside \(s / 60):" + String(format: "%02d", s % 60)
        case .thrifty(let n): return "Win playing \(n) cards or fewer"
        }
    }

    /// What to do for it, where its name alone doesn't say.
    var rule: String? { if case .strikes = self { "Flick one robot into two others" } else { nil } }

    var symbol: String {
        switch self {
        case .ringOuts: return "arrow.down.forward.circle.fill"
        case .strikes: return "burst.fill"
        case .flawless: return "shield.fill"
        case .fast: return "stopwatch.fill"
        case .thrifty: return "rectangle.stack.fill"
        }
    }
}

enum Campaign {
    static let districts = ["Neon Docks", "Chrome Heights", "The Core"]
    /// Stars needed to enter each district.
    static let districtGate = [0, 7, 18]

    /// Each level's bonus goal: a reason to flick more, defend cleaner or win faster.
    static func challenge(for id: Int) -> Challenge {
        switch id {
        case 1: return .ringOuts(2)
        case 2: return .ringOuts(4)
        case 3: return .flawless
        case 4: return .strikes(1)
        case 5: return .fast(135)
        case 6: return .flawless
        case 7: return .ringOuts(4)
        case 8: return .strikes(2)
        case 9: return .thrifty(14)
        case 10: return .fast(120)
        case 11: return .ringOuts(8)
        default: return .flawless
        }
    }

    static let starterDeck: [CardKind] = [.troopers, .scrappers, .hazmat, .turret, .orbital]

    static let levels: [Level] = [
        Level(id: 1, name: "First Contact", district: 0, enemyDeck: [.scrappers, .troopers],
              ai: AIProfile(style: .balanced, income: 0.55, reaction: 2.5, pushAt: 7), toughness: 0.75,
              unlocks: .drones, tutorial: true,
              brief: "A scouting party. Learn the ropes."),
        Level(id: 2, name: "Dock Rats", district: 0, enemyDeck: [.scrappers, .troopers, .drones],
              ai: AIProfile(style: .swarmer, income: 0.7, reaction: 2, pushAt: 6), toughness: 0.85,
              unlocks: .bumper, brief: "They come in swarms. Flick the strays."),
        Level(id: 3, name: "Crane Yard", district: 0, enemyDeck: [.scrappers, .troopers, .drones, .turret],
              ai: AIProfile(style: .turtler, income: 0.82, reaction: 1.8, pushAt: 8), toughness: 0.92,
              unlocks: .crusher, brief: "They dig in behind turrets, and send crawlers after your hands."),
        Level(id: 4, name: "The Foreman", district: 0, enemyDeck: [.scrappers, .troopers, .crusher],
              ai: AIProfile(style: .balanced, income: 0.78, reaction: 1.6, pushAt: 7), toughness: 0.86,
              boss: (.foreman, 50), unlocks: .magnet, brief: "It runs the docks, and it throws whatever it can grab."),

        Level(id: 5, name: "Skyline", district: 1, enemyDeck: [.scrappers, .drones, .crusher, .emp],
              ai: AIProfile(style: .rusher, income: 0.92, reaction: 1.4, pushAt: 5), toughness: 1.02,
              unlocks: .mech, brief: "Rushers. Hold the line early."),
        Level(id: 6, name: "Mirror Towers", district: 1, enemyDeck: [.turret, .troopers, .orbital, .crusher],
              ai: AIProfile(style: .turtler, income: 0.95, reaction: 1.4, pushAt: 8), toughness: 1.0,
              unlocks: .gunship, brief: "Turrets everywhere. Bring a tank, or fly over them."),
        Level(id: 7, name: "Drone Nest", district: 1, enemyDeck: [.drones, .scrappers, .gunship, .emp],
              ai: AIProfile(style: .swarmer, income: 1.28, reaction: 1.1, pushAt: 6), toughness: 1.48,
              unlocks: .emp, brief: "The sky is full. Bring ranged."),
        Level(id: 8, name: "The Architect", district: 1, enemyDeck: [.crusher, .troopers, .orbital, .turret, .drones],
              ai: AIProfile(style: .balanced, income: 1.1, reaction: 1.1, pushAt: 7), toughness: 1.12,
              boss: (.architect, 50), unlocks: .titan, brief: "It builds faster than you can break."),

        Level(id: 9, name: "Server Farm", district: 2, enemyDeck: [.scrappers, .troopers, .drones, .emp, .orbital],
              ai: AIProfile(style: .balanced, income: 1.26, reaction: 1, pushAt: 7), toughness: 1.42,
              unlocks: .hack, brief: "Every trick they have."),
        Level(id: 10, name: "Firewall", district: 2, enemyDeck: [.turret, .crusher, .troopers, .orbital, .emp],
              ai: AIProfile(style: .turtler, income: 1.34, reaction: 0.9, pushAt: 9), toughness: 1.5,
              unlocks: .buzzsaw, brief: "Break the wall before it breaks you."),
        Level(id: 11, name: "Overclock", district: 2, enemyDeck: [.scrappers, .drones, .crusher, .emp, .gunship, .buzzsaw],
              ai: AIProfile(style: .rusher, income: 1.26, reaction: 0.85, pushAt: 5), toughness: 1.42,
              brief: "Everything, faster. Mind their buzzsaw."),
        Level(id: 12, name: "The Overlord", district: 2,
              enemyDeck: [.scrappers, .troopers, .drones, .gunship, .crusher, .orbital, .emp, .turret],
              ai: AIProfile(style: .balanced, income: 1.2, reaction: 0.9, pushAt: 7), toughness: 1.15,
              boss: (.overlord, 45), brief: "The last one. End it."),
    ]

    static func level(_ id: Int) -> Level { levels.first { $0.id == id } ?? levels[0] }
}

/// Everything the campaign remembers between launches.
struct Progress: Codable, Equatable {
    var stars: [Int: Int] = [:]
    var scrap = 0
    var cardLevels: [CardKind: Int] = [:]
    var unlocked: [CardKind] = Campaign.starterDeck
    /// Cards you've got and haven't looked at in the deck yet.
    var fresh: [CardKind] = []
    /// Up to 8 cards; empty means "everything unlocked".
    var deck: [CardKind] = []
    var tutorialDone = false
    /// Levels whose bonus goal you've met.
    var challenges: [Int] = []
    /// The most Gauntlet rounds cleared in one run.
    var gauntletBest = 0
    /// The most Last Stand waves held in one go.
    var siegeBest = 0
    /// The most warlords beaten in one Boss Rush, and the fastest run that beat them all (seconds; 0: none yet).
    var rushBeaten = 0
    var rushBest = 0
    /// How many of Scrap Ball's sides you've beaten, one after the other.
    var ballWins = 0
    /// The Daily Run's day and the most rounds cleared on it.
    var dailyDay = ""
    var dailyBest = 0
    /// Lifetime counters (`Lifetime` raw values) and the feats already paid.
    var counters: [String: Int] = [:]
    var feats: [Feat] = []
    /// You've seen the closing film.
    var endingSeen = false

    init() {}

    /// Older saves lack newer fields: anything missing starts fresh instead of losing the save.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        stars = try c.decodeIfPresent([Int: Int].self, forKey: .stars) ?? [:]
        scrap = try c.decodeIfPresent(Int.self, forKey: .scrap) ?? 0
        cardLevels = try c.decodeIfPresent([CardKind: Int].self, forKey: .cardLevels) ?? [:]
        unlocked = try c.decodeIfPresent([CardKind].self, forKey: .unlocked) ?? Campaign.starterDeck
        deck = try c.decodeIfPresent([CardKind].self, forKey: .deck) ?? []
        tutorialDone = try c.decodeIfPresent(Bool.self, forKey: .tutorialDone) ?? false
        challenges = try c.decodeIfPresent([Int].self, forKey: .challenges) ?? []
        gauntletBest = try c.decodeIfPresent(Int.self, forKey: .gauntletBest) ?? 0
        siegeBest = try c.decodeIfPresent(Int.self, forKey: .siegeBest) ?? 0
        rushBeaten = try c.decodeIfPresent(Int.self, forKey: .rushBeaten) ?? 0
        rushBest = try c.decodeIfPresent(Int.self, forKey: .rushBest) ?? 0
        ballWins = try c.decodeIfPresent(Int.self, forKey: .ballWins) ?? 0
        dailyDay = try c.decodeIfPresent(String.self, forKey: .dailyDay) ?? ""
        dailyBest = try c.decodeIfPresent(Int.self, forKey: .dailyBest) ?? 0
        counters = try c.decodeIfPresent([String: Int].self, forKey: .counters) ?? [:]
        // A feat added later still decodes the rest.
        feats = (try? c.decodeIfPresent([String].self, forKey: .feats))?.compactMap(Feat.init(rawValue:)) ?? []
        endingSeen = try c.decodeIfPresent(Bool.self, forKey: .endingSeen) ?? false
        fresh = try c.decodeIfPresent([CardKind].self, forKey: .fresh) ?? []
        // A card that came with an update is yours if you've won its mission already.
        for card in Campaign.levels.filter({ (stars[$0.id] ?? 0) > 0 }).compactMap(\.unlocks) { win(card) }
    }

    mutating func win(_ card: CardKind) {
        guard !unlocked.contains(card) else { return }
        unlocked.append(card)
        fresh.append(card)
    }

    static let key = "palmkeep.progress.v2"

    static func load() -> Progress {
        guard let data = UserDefaults.standard.data(forKey: key),
              let progress = try? JSONDecoder().decode(Progress.self, from: data) else { return Progress() }
        return progress
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Progress.key) }
    }

    var totalStars: Int { stars.values.reduce(0, +) }

    func level(of card: CardKind) -> Int { cardLevels[card] ?? 1 }

    /// The cards you bring into battle, in a stable order.
    var activeDeck: [CardKind] {
        let chosen = deck.filter { unlocked.contains($0) }
        if chosen.count >= 5 { return Array(chosen.prefix(8)) }
        return Array(CardKind.allCases.filter { unlocked.contains($0) }.prefix(8))
    }

    func isOpen(_ level: Level) -> Bool {
        if level.id == 1 { return true }
        guard totalStars >= Campaign.districtGate[level.district] else { return false }
        return (stars[level.id - 1] ?? 0) > 0
    }

    var gauntletOpen: Bool { (stars[Gauntlet.unlockLevel] ?? 0) > 0 }
    /// The last boss is down.
    var campaignWon: Bool { (stars[Campaign.levels.count] ?? 0) > 0 }

    /// The most rounds cleared on `day`'s Daily Run.
    func dailyBest(on day: String) -> Int { dailyDay == day ? dailyBest : 0 }

    /// The first level you haven't beaten. With the next district still shut, or everything won: the last one that's open.
    var nextLevel: Int {
        (Campaign.levels.first { (stars[$0.id] ?? 0) == 0 && isOpen($0) } ?? Campaign.levels.last { isOpen($0) })?.id ?? 1
    }

    /// How many more stars it takes to open a district.
    func starsShort(of district: Int) -> Int { max(0, Campaign.districtGate[district] - totalStars) }
}
