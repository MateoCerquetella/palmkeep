import Foundation

/// UserDefaults keys in one place.
enum Prefs {
    static let soundEffects = "soundEffects"
    static let music = "music"
    static let handGlow = "handGlow"
    /// (Not the old "cardsOnArm": that was on unless you turned it off.)
    static let cardsOnArm = "armCards"
    static let roomLight = "roomLight"
    static let city = "city"
    static let cityThroughWalls = "cityThroughWalls"
    static let boardSlab = "boardSlab"
    static let boardLook = "boardLook"
    static let boardSize = "boardSize"
    static let boardSized = "boardSized"
    static let boardWidth = "boardWidth"
    static let boardFloats = "boardFloats"
    static let flickSensitivity = "flickSensitivity"
    static let difficulty = "difficulty"
    /// Set once you've shot the slingshot: until then each fight points at it.
    static let usedSling = "usedSling"
    /// Set once you've slammed your table: until then a charged fist tells you what it's for.
    static let usedSlam = "usedSlam"
    /// Set once you've bumped a robot's fist: until then the one that holds it out says what it wants.
    static let usedBump = "usedBump"
    /// Set once you've flicked a robot into a Bumper, and out of a Magnet's pile: until then the card says what it's for.
    static let usedBumper = "usedBumper"
    static let usedMagnet = "usedMagnet"
    /// Set once you've flicked Scrap Ball's ball: until then the mode is new, and a match begins with the film of how.
    static let usedBall = "usedBall"
    static let usedRush = "usedRush"
    /// Set once you've got a crawler off your hand: until then the first one on it brings up the film of how.
    static let freedHand = "freedHand"

    static func bool(_ key: String, default value: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) == nil ? value : UserDefaults.standard.bool(forKey: key)
    }

    /// The board's look; an older "Show the board" off becomes Lanes.
    static func savedBoardLook() -> BoardLook {
        if let raw = UserDefaults.standard.string(forKey: boardLook), let look = BoardLook(rawValue: raw) { return look }
        return bool(boardSlab, default: true) ? .board : .lanes
    }

    static func float(_ key: String, default value: Float) -> Float {
        UserDefaults.standard.object(forKey: key) == nil ? value : UserDefaults.standard.float(forKey: key)
    }
}

/// What becomes of your room during a fight: it dims, so the board stands out, or makes way for Neon City (GameController+City).
enum RoomLight: String, CaseIterable, Identifiable {
    case off, soft, dark, city

    var id: String { rawValue }
    var title: String {
        switch self {
        case .off: return "As it is"
        case .soft: return "Dimmed"
        case .dark: return "Dark"
        case .city: return "City"
        }
    }
}

/// How hard the Rogue AI plays, on top of each level's own tuning. Normal is the campaign as tuned.
enum Difficulty: String, CaseIterable, Identifiable {
    case easy, normal, hard

    var id: String { rawValue }
    var title: String {
        switch self {
        case .easy: return "Easy"
        case .normal: return "Normal"
        case .hard: return "Hard"
        }
    }
    /// One line for the picker.
    var detail: String {
        switch self {
        case .easy: return "Weaker robots, a slower AI, lighter flicks."
        case .normal: return "The campaign as it's tuned."
        case .hard: return "Tougher robots, a faster AI, heavier flicks. 50% more scrap."
        }
    }
    /// Multiplies their robots' health and damage.
    var toughness: Float { switch self { case .easy: 0.8; case .normal: 1; case .hard: 1.2 } }
    /// Multiplies the AI's energy income.
    var income: Float { switch self { case .easy: 0.85; case .normal: 1; case .hard: 1.12 } }
    /// Multiplies how hard their robots hold on against a flick.
    var grip: Float { switch self { case .easy: 0.88; case .normal: 1; case .hard: 1.12 } }
    /// Multiplies the scrap a battle pays.
    var scrap: Float { self == .hard ? 1.5 : 1 }

    /// A level as this difficulty plays it.
    func apply(to level: Level) -> Level {
        guard self != .normal else { return level }
        var l = level
        l.toughness *= toughness
        l.ai.income *= income
        return l
    }

    static var saved: Difficulty {
        UserDefaults.standard.string(forKey: Prefs.difficulty).flatMap(Difficulty.init(rawValue:)) ?? .normal
    }
}

/// How much of the board is drawn on your table.
enum BoardLook: String, CaseIterable, Identifiable {
    /// The slab: body, deck plates, rim.
    case board
    /// No slab: the lanes, an outline and the midline, drawn on the table.
    case lanes
    /// Nothing drawn: just the robots and the buildings on your table.
    case none

    var id: String { rawValue }
    var title: String {
        switch self {
        case .board: return "Board"
        case .lanes: return "Lines"
        case .none: return "Nothing"
        }
    }
}
