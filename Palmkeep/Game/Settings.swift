import Foundation

/// UserDefaults keys in one place.
enum Prefs {
    static let soundEffects = "soundEffects"
    static let music = "music"
    static let handGlow = "handGlow"
    static let cardsOnArm = "cardsOnArm"
    static let city = "city"
    static let boardSlab = "boardSlab"
    static let boardLook = "boardLook"
    static let boardSize = "boardSize"
    static let flickSensitivity = "flickSensitivity"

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

/// How much of the board is drawn on your table.
enum BoardLook: String, CaseIterable, Identifiable {
    /// The slab: body, deck plates, rim.
    case board
    /// No slab: the lanes, the bases' pads, an outline and the midline, drawn on the table.
    case lanes
    /// Nothing drawn: just the robots and the buildings on your table.
    case none

    var id: String { rawValue }
    var title: String {
        switch self {
        case .board: return "Board"
        case .lanes: return "Lanes"
        case .none: return "None"
        }
    }
}
