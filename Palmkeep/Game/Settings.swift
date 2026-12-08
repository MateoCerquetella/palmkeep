import Foundation

/// UserDefaults keys in one place.
enum Prefs {
    static let soundEffects = "soundEffects"
    static let music = "music"
    static let handGlow = "handGlow"
    static let boardSlab = "boardSlab"
    static let boardSize = "boardSize"
    static let flickSensitivity = "flickSensitivity"

    static func bool(_ key: String, default value: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) == nil ? value : UserDefaults.standard.bool(forKey: key)
    }

    static func float(_ key: String, default value: Float) -> Float {
        UserDefaults.standard.object(forKey: key) == nil ? value : UserDefaults.standard.float(forKey: key)
    }
}
