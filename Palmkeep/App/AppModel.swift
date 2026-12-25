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
    /// The launcher window's tabs.
    enum LauncherTab: Hashable { case play, deck, feats, settings }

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
    let city = City()
    /// Your walls, while the city shows through them.
    let roomWalls = RoomWalls()
    /// Whether the launcher window is on screen, so we never open a second copy of it.
    var launcherOpen = false
    /// The launcher is up far enough to hold the models' textures (TextureKeeper).
    var launcherKeepsTextures = false
    /// The launcher's tab. Leaving a battle for the levels sets it to `.play`.
    var launcherTab: LauncherTab = .play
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
        game.resetToPlacement()
        tracking.stop()
    }
}
