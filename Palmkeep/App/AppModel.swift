import SwiftUI
import Observation

@MainActor
@Observable
final class AppModel {
    static let launcherID = "launcher"
    static let arenaID = "Arena"
    /// Neon City, round you while the launcher is open (Settings > Neon City).
    static let cityID = "City"

    enum ImmersiveState { case closed, inTransition, open }
    /// The launcher's screens, in the order they stand along its top.
    enum LauncherTab: String, CaseIterable, Identifiable {
        case campaign, modes, deck, feats, settings
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
    }

    var immersiveState: ImmersiveState = .closed
    /// Neon City is open (the arena and the city are never open together).
    var cityOpen = false
    /// Asked for and not open yet (so a second ask doesn't open it twice).
    var cityOpening = false
    var cityOn = Prefs.bool(Prefs.city, default: true) {
        didSet { UserDefaults.standard.set(cityOn, forKey: Prefs.city) }
    }
    /// Neon City all round you on a rooftop (the default), or through your walls (windows in your real room).
    var cityThroughWalls = Prefs.bool(Prefs.cityThroughWalls, default: false) {
        didSet { UserDefaults.standard.set(cityThroughWalls, forKey: Prefs.cityThroughWalls) }
    }
    /// Both of those, as one choice.
    var cityLook: CityLook {
        get { !cityOn ? .off : cityThroughWalls ? .walls : .around }
        set {
            if newValue != .off { cityThroughWalls = newValue == .walls }
            cityOn = newValue != .off
        }
    }
    let city = City()
    /// Your walls, while the city shows through them.
    let roomWalls = RoomWalls()
    /// Whether the launcher window is on screen, so we never open a second copy of it.
    var launcherOpen = false
    /// The opening film has played (IntroScreen); the launcher shows itself then.
    var introDone = false
    /// The closing film is on (EndingScreen).
    var ending = false
    /// The launcher's screen. Leaving a fight brings you back to `.campaign`.
    var launcherTab: LauncherTab = .campaign
    /// The mission you're looking at on the campaign screen, or in; nil is the next one to win.
    var mission: Int?
    let tracking: TrackingService
    let game: GameController

    init() {
        let tracking = TrackingService()
        self.tracking = tracking
        self.game = GameController(tracking: tracking)
        // Start loading the USDZ models while the player reads the launcher window.
        Task { await Art.preload() }
    }

    func teardown() {
        if game.endsTheGame { ending = true }
        // Back from a fight the menu goes on to your next mission. Never got to one: it stays where you were.
        if game.phase != .placing { mission = nil }
        game.resetToPlacement()
        tracking.stop()
    }
}

/// Where Neon City shows while you're in the menu: nowhere, through your own walls, or all round you.
enum CityLook: CaseIterable, Identifiable {
    case off, walls, around
    var id: Self { self }
    var title: String {
        switch self {
        case .off: return "Off"
        case .walls: return "In your walls"
        case .around: return "All round"
        }
    }
}
