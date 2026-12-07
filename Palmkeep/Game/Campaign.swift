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
    let ai: AIProfile
    /// Multiplies the robots' health and damage.
    var toughness: Float = 1
    /// The Overlord marches in at this many seconds into the battle.
    var bossAt: Float?
    /// First clear unlocks this card.
    var unlocks: CardKind?
    var tutorial = false
    /// One line under the level name.
    let brief: String

    var isBoss: Bool { bossAt != nil }
    var districtName: String { Campaign.districts[district] }
}

enum Campaign {
    static let districts = ["Neon Docks", "Chrome Heights", "The Core"]
    /// Stars needed to enter each district.
    static let districtGate = [0, 7, 18]

    static let starterDeck: [CardKind] = [.troopers, .scrappers, .hazmat, .turret, .orbital]

    static let levels: [Level] = [
        Level(id: 1, name: "First Contact", district: 0, enemyDeck: [.scrappers, .troopers],
              ai: AIProfile(style: .balanced, income: 0.55, reaction: 2.5, pushAt: 7), toughness: 0.75,
              unlocks: .drones, tutorial: true,
              brief: "A scouting party. Learn the ropes."),
        Level(id: 2, name: "Dock Rats", district: 0, enemyDeck: [.scrappers, .troopers, .drones],
              ai: AIProfile(style: .swarmer, income: 0.7, reaction: 2, pushAt: 6), toughness: 0.85,
              unlocks: .emp, brief: "They come in swarms. Flick the strays."),
        Level(id: 3, name: "Crane Yard", district: 0, enemyDeck: [.scrappers, .troopers, .drones, .turret],
              ai: AIProfile(style: .turtler, income: 0.8, reaction: 1.8, pushAt: 8), toughness: 0.9,
              unlocks: .crusher, brief: "They dig in behind turrets."),
        Level(id: 4, name: "The Foreman", district: 0, enemyDeck: [.scrappers, .troopers, .crusher],
              ai: AIProfile(style: .balanced, income: 0.85, reaction: 1.6, pushAt: 7), toughness: 0.92,
              bossAt: 50, brief: "Boss. The Overlord's foreman walks the docks."),

        Level(id: 5, name: "Skyline", district: 1, enemyDeck: [.scrappers, .drones, .crusher, .emp],
              ai: AIProfile(style: .rusher, income: 0.95, reaction: 1.4, pushAt: 5),
              unlocks: .mech, brief: "Rushers. Hold the line early."),
        Level(id: 6, name: "Mirror Towers", district: 1, enemyDeck: [.turret, .troopers, .orbital, .crusher],
              ai: AIProfile(style: .turtler, income: 0.95, reaction: 1.4, pushAt: 8), toughness: 0.98,
              brief: "Turrets everywhere. Bring a tank."),
        Level(id: 7, name: "Drone Nest", district: 1, enemyDeck: [.drones, .scrappers, .troopers, .emp],
              ai: AIProfile(style: .swarmer, income: 1.05, reaction: 1.2, pushAt: 6), toughness: 1.05,
              brief: "The sky is full. Bring ranged."),
        Level(id: 8, name: "The Architect", district: 1, enemyDeck: [.crusher, .troopers, .orbital, .turret, .drones],
              ai: AIProfile(style: .balanced, income: 1.0, reaction: 1.2, pushAt: 7), toughness: 1.0,
              bossAt: 50, unlocks: .titan, brief: "Boss. It builds faster than you can break."),

        Level(id: 9, name: "Server Farm", district: 2, enemyDeck: [.scrappers, .troopers, .drones, .emp, .orbital],
              ai: AIProfile(style: .balanced, income: 1.15, reaction: 1, pushAt: 7), toughness: 1.15,
              brief: "Every trick they have."),
        Level(id: 10, name: "Firewall", district: 2, enemyDeck: [.turret, .crusher, .troopers, .orbital, .emp],
              ai: AIProfile(style: .turtler, income: 1.2, reaction: 0.9, pushAt: 9), toughness: 1.2,
              brief: "Break the wall before it breaks you."),
        Level(id: 11, name: "Overclock", district: 2, enemyDeck: [.scrappers, .drones, .crusher, .emp, .troopers],
              ai: AIProfile(style: .rusher, income: 1.3, reaction: 0.8, pushAt: 5), toughness: 1.2,
              brief: "Everything, faster."),
        Level(id: 12, name: "The Overlord", district: 2,
              enemyDeck: [.scrappers, .troopers, .drones, .crusher, .orbital, .emp, .turret],
              ai: AIProfile(style: .balanced, income: 1.15, reaction: 0.9, pushAt: 7), toughness: 1.15,
              bossAt: 45, brief: "Final boss. End it."),
    ]

    static func level(_ id: Int) -> Level { levels.first { $0.id == id } ?? levels[0] }
}

/// Everything the campaign remembers between launches.
struct Progress: Codable, Equatable {
    var stars: [Int: Int] = [:]
    var scrap = 0
    var cardLevels: [CardKind: Int] = [:]
    var unlocked: [CardKind] = Campaign.starterDeck
    /// Up to 8 cards; empty means "everything unlocked".
    var deck: [CardKind] = []
    var tutorialDone = false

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

    /// The first level you haven't beaten, or the last one.
    var nextLevel: Int {
        Campaign.levels.first { (stars[$0.id] ?? 0) == 0 && isOpen($0) }?.id ?? Campaign.levels.last!.id
    }
}
