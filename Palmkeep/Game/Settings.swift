import Foundation

/// Chosen in the launcher window; takes effect when a run starts.
enum Difficulty: String, CaseIterable, Identifiable {
    case easy, normal, hard

    var id: String { rawValue }

    var title: String {
        switch self {
        case .easy: return "Squire"
        case .normal: return "Knight"
        case .hard: return "Warlord"
        }
    }

    var detail: String {
        switch self {
        case .easy: return "Fewer raiders, a sturdier keep and more embers. Good for learning the gestures."
        case .normal: return "The intended challenge."
        case .hard: return "Bigger hordes and tougher raiders. Every gesture counts."
        }
    }

    /// Multiplies the size of every wave (bosses excluded).
    var crowd: Float {
        switch self {
        case .easy: return 0.7
        case .normal: return 1
        case .hard: return 1.3
        }
    }

    var enemyHP: Float {
        switch self {
        case .easy: return 0.8
        case .normal: return 1
        case .hard: return 1.2
        }
    }

    var keepHP: Float {
        switch self {
        case .easy: return Tuning.keepHP * 1.3
        case .normal: return Tuning.keepHP
        case .hard: return Tuning.keepHP * 0.85
        }
    }

    var startingEmbers: Int {
        switch self {
        case .easy: return Tuning.startingEmbers + 80
        case .normal: return Tuning.startingEmbers
        case .hard: return Tuning.startingEmbers - 20
        }
    }
}

/// UserDefaults keys in one place.
enum Prefs {
    static let difficulty = "difficulty"
    static let soundEffects = "soundEffects"
    static let music = "music"
    static let recordWave = "recordWave"
    static let recordChain = "recordChain"
    static let feats = "feats"

    static func bool(_ key: String, default value: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) == nil ? value : UserDefaults.standard.bool(forKey: key)
    }
}
