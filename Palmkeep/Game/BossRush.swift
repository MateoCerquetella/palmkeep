import Foundation

/// Boss Rush: the three warlords come through Last Stand's gate one after another, and the clock counts up until the last one falls.
/// The board, the gate and the rules are Last Stand's (Siege.swift); only who comes through is different.
extension Siege {
    static let warlords: [Boss] = [.foreman, .architect, .overlord]
    /// Beat the first of them in the campaign to open it.
    static let rushUnlock = 4
    static let rushID = 2001
    /// How much more they can take and dish out than in the campaign, so a run is yours to win or lose, and not your towers'.
    static let rushHP: Float = 1.8
    static let rushDamage: Float = 2.4
    /// From one's fall to the next one's step through the gate.
    static let rushRest: Float = 6
    /// A few robots come along, one lot every so often while the warlord stands. Never more on the board than this.
    static let escortFirst: Float = 5
    static let escortEvery: Float = 9
    static let escortMost = 7

    static let rushLevel = Level(id: rushID, name: "Boss Rush", district: 1,
                                 enemyDeck: [.scrappers, .troopers, .drones],
                                 ai: AIProfile(style: .balanced, income: 1, reaction: 1.5, pushAt: 7),
                                 toughness: 1, brief: "Each of them has a trick. Flick it in the middle of one and it drops it.")

    /// What comes along with warlord `n`, over and over.
    static func escort(_ n: Int) -> [CardKind] {
        switch n {
        case 1: return [.scrappers]
        case 2: return [.drones, .scrappers]
        default: return [.troopers, .scrappers, .drones]
        }
    }

    /// Scrap for a run that beat this many of them.
    static func rushScrap(beaten: Int, medal: Medal?) -> Int { 15 + 30 * beaten + (medal.map { 30 * $0.rawValue } ?? 0) }
}

/// What a Boss Rush was worth: the clock decides.
enum Medal: Int, CaseIterable {
    case bronze = 1, silver, gold

    /// The slowest run that still gets it (seconds). Bronze is for getting there at all.
    var limit: Int? {
        switch self {
        case .bronze: return nil
        case .silver: return 200
        case .gold: return 150
        }
    }

    var name: String {
        switch self {
        case .bronze: return "bronze"
        case .silver: return "silver"
        case .gold: return "gold"
        }
    }

    init(time: Int) {
        self = Medal.allCases.last { time <= $0.limit ?? .max } ?? .bronze
    }

    /// The one above it.
    var next: Medal? { Medal(rawValue: rawValue + 1) }
}

/// Seconds as a clock says them.
func clockTime(_ seconds: Int) -> String { "\(seconds / 60):" + (seconds % 60 < 10 ? "0" : "") + "\(seconds % 60)" }

extension GameController {
    /// A Boss Rush is under way. It's a race, so it's the same every time: no storms, and nothing comes out of your walls.
    var inRush: Bool { siege?.rush == true }
}

extension Progress {
    var rushOpen: Bool { (stars[Siege.rushUnlock] ?? 0) > 0 }
    /// The medal your best time is worth.
    var rushMedal: Medal? { rushBest > 0 ? Medal(time: rushBest) : nil }
}
