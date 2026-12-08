import SwiftUI
import Observation

@MainActor
@Observable
final class AppModel {
    static let launcherID = "launcher"
    static let arenaID = "Arena"

    enum ImmersiveState { case closed, inTransition, open }
    /// The launcher window's tabs.
    enum LauncherTab: Hashable { case play, deck, feats, settings }

    var immersiveState: ImmersiveState = .closed
    /// Whether the launcher window is on screen, so we never open a second copy of it.
    var launcherOpen = false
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
