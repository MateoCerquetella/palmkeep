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
    static let handFeel = "handFeel"
    static let handGlow = "handGlow"
    static let boardSize = "boardSize"
    static func bestStars(_ difficulty: Difficulty) -> String { "bestStars.\(difficulty.rawValue)" }

    static func bool(_ key: String, default value: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) == nil ? value : UserDefaults.standard.bool(forKey: key)
    }
}

/// How the hands feel: thresholds a player can adjust in the launcher while wearing the headset,
/// since every hand is different and the first guesses were made without one. Saved as JSON.
struct HandFeel: Codable, Equatable {
    /// Thumb-to-index distance that starts a pinch (m). Higher = a lighter pinch grabs.
    var pinchClose: Float = 0.018
    /// Multiplies how close your pinch must be to a raider to grab it.
    var reach: Float = 1
    /// Multiplies throw speed.
    var throwPower: Float = 1
    /// Downward fist speed that counts as a slam (m/s). Lower = a gentler slam works.
    var slamSpeed: Float = 0.45
    /// Height of the HUD panel's lower edge above the board (m).
    var hudFloor: Float = Arena.hudFloor

    /// A pinch lets go once the fingers open this much past `pinchClose`.
    var pinchOpen: Float { pinchClose + 0.017 }

    static let ranges = (pinchClose: Float(0.012)...Float(0.03), reach: Float(0.8)...Float(1.6),
                         throwPower: Float(0.6)...Float(1.8), slamSpeed: Float(0.25)...Float(0.8),
                         hudFloor: Float(0.1)...Float(0.4))

    static func load() -> HandFeel {
        guard let data = UserDefaults.standard.data(forKey: Prefs.handFeel),
              let feel = try? JSONDecoder().decode(HandFeel.self, from: data) else { return HandFeel() }
        return feel
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Prefs.handFeel) }
    }
}
