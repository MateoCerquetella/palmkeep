import SwiftUI
import RealityKit

/// The mixed-reality space: the board, the units, and the SwiftUI panels and labels that float
/// over it as RealityView attachments.
struct ArenaView: View {
    /// The space's own: full while the fight is out in the city, so that nothing of your room is left.
    @Binding var style: any ImmersionStyle
    @Environment(AppModel.self) private var appModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace

    static let panelIDs = ["scoreboard", "panel", "tray", "lab",
                           "face-0", "face-1", "face-2", "face-3", "face-next", "face-prize"]

    var body: some View {
        let game = appModel.game
        let city = appModel.city
        RealityView { content, _ in
            let stage = Entity()
            content.add(stage)
            #if targetEnvironment(simulator)
            // In front of you, until there's a board for it.
            let keeper = TextureKeeper()
            keeper.root.position = SIMD3<Float>(0, 1.5, -1)
            stage.addChild(keeper.root)
            #endif
            let frame = content.subscribe(to: SceneEvents.Update.self) { event in
                MainActor.assumeIsolated {
                    let dt = Float(event.deltaTime) * Puppet.pace
                    #if targetEnvironment(simulator)
                    keeper.update(board: game.board)
                    #if DEBUG
                    if game.bareForCamera { keeper.stay(inSightOf: game.viewer()) }
                    #endif
                    #endif
                    // The board is made of the models: not before they're all here.
                    guard Art.ready else { return }
                    if game.root.parent !== stage { stage.addChild(game.root) }
                    game.update(dt: dt)
                    game.tickCity(city, dt: dt)
                }
            }
            game.subscriptions = [frame]
            Task { await Art.preload() }
        } update: { _, attachments in
            // Reading these makes the view re-run this when the board or the labels change.
            _ = game.boardVersion
            _ = game.phase
            _ = game.hand
            _ = game.nextCard
            _ = game.prizeCard
            for id in ArenaView.panelIDs {
                if let entity = attachments.entity(for: id) { game.mount(id, entity) }
            }
            for popup in game.popups {
                if let entity = attachments.entity(for: popup.attachmentID) { game.mount(popup.attachmentID, entity) }
            }
        } attachments: {
            Attachment(id: "scoreboard") { Scoreboard(game: game) }
            Attachment(id: "panel") { CenterPanel(game: game, quit: quitToLevels).font(Look.font(18)) }
            Attachment(id: "tray") { TrayBar(game: game) }
            Attachment(id: "lab") { LabPanel(game: game).font(Look.font(18)) }
            Attachment(id: "face-0") { TrayCard(game: game, slot: 0) }
            Attachment(id: "face-1") { TrayCard(game: game, slot: 1) }
            Attachment(id: "face-2") { TrayCard(game: game, slot: 2) }
            Attachment(id: "face-3") { TrayCard(game: game, slot: 3) }
            Attachment(id: "face-next") { TrayCard(game: game, slot: nil) }
            Attachment(id: "face-prize") {
                if let card = game.prizeCard { CardFace(card: card, level: 1, type: 1.2, width: TrayCard.width, height: TrayCard.height) }
            }
            ForEach(game.popups) { popup in
                Attachment(id: popup.attachmentID) { PopupView(popup: popup) }
            }
        }
        .modifier(BoardGestures(game: game))
        // Your room steps back while you fight, or goes dark for the city, and the Home bar stays out from under your hands.
        .preferredSurroundingsEffect(dimming)
        .persistentSystemOverlays(game.phase == .battle && !game.paused ? .hidden : .automatic)
        // Bare hands and the game hide each other by which is nearer: a robot on your hand is on it, a card behind it is
        // behind it. Gloves are drawn over your hands, so there the game always is.
        .upperLimbVisibility(game.wearsGloves && game.tracking.handTrackingAvailable ? .hidden : .automatic)
        .task {
            await appModel.tracking.start()
        }
        // Before you need it: it's a lot to read.
        .task(id: game.roomLight) {
            guard game.roomLight == .city else { return }
            await City.load()
            city.build()
        }
        #if DEBUG
        .task {
            Demo.finishInCity = {
                // The launcher first, for a while: the simulator drops the pictures nothing draws (TextureKeeper).
                showLauncher()
                Task {
                    try? await Task.sleep(for: .seconds(10))
                    quitToLevels()
                }
            }
            await Demo.run(game)
        }
        #endif
        .onChange(of: game.phase) { old, new in
            // Once the board is down, the launcher steps aside; the menu button brings it back.
            if old == .placing && new != .placing { dismissWindow(id: AppModel.launcherID) }
            if new == .placing { showLauncher() }
        }
        .onChange(of: game.inCity) { _, out in style = out ? .full : .mixed }
        .onChange(of: game.inCity && game.soundEffectsOn) { _, blowing in UISounds.wind(blowing) }
        .onChange(of: appModel.launcherOpen) { _, open in
            if !open && game.phase == .placing && appModel.immersiveState == .open { showLauncher() }
        }
        .onDisappear {
            UISounds.wind(false)
            showLauncher()
        }
        .onChange(of: scenePhase) { _, newPhase in
            // Taking the headset off or opening Control Center pauses the battle.
            if newPhase != .active { appModel.game.pause() }
            // What only paused goes on by itself. What was stopped meanwhile doesn't.
            if newPhase == .active {
                UISounds.goOn()
                Task { await appModel.tracking.start() }
            }
        }
    }

    private var dimming: SurroundingsEffect? {
        guard appModel.game.phase == .battle || appModel.game.cityCalled else { return nil }
        switch appModel.game.roomLight {
        case .off: return nil
        case .soft: return .semiDark
        case .dark, .city: return .ultraDark
        }
    }

    private func showLauncher() {
        guard !appModel.launcherOpen else { return }
        // Mark it now: the window's onAppear comes later, and a second call before then (the
        // space's onDisappear right after "Levels") would open a second launcher.
        appModel.launcherOpen = true
        openWindow(id: AppModel.launcherID)
    }

    /// "Levels" on the results and "Quit to levels" on the pause panel: close the battle and land
    /// on the launcher's campaign. The window opens first (an app can't dismiss its last scene);
    /// the space's onDisappear then tears the board down.
    private func quitToLevels() {
        guard appModel.immersiveState == .open else { return }
        appModel.immersiveState = .inTransition
        appModel.launcherTab = .campaign
        appModel.mission = nil
        if appModel.game.endsTheGame { appModel.ending = true }
        showLauncher()
        Task {
            await dismissImmersiveSpace()
        }
    }
}

/// Your fingers, by way of the system. A pinch that's called off halfway never gets to `onEnded`, but its state falls back to false
/// whichever way it's over: that's how the game hears of it (`systemPinch`).
private struct BoardGestures: ViewModifier {
    let game: GameController
    @GestureState private var dragging = false
    @GestureState private var slinging = false
    @GestureState private var zooming = false

    func body(content: Content) -> some View {
        content
            .gesture(
                SpatialTapGesture()
                    .targetedToAnyEntity()
                    .onEnded { value in
                        let point = value.convert(value.location3D, from: .local, to: .scene)
                        game.handleTap(on: value.entity, worldPoint: game.inRoom(point))
                    }
            )
            // Cards and the board's handles: pinch them directly, or look at them and pinch, then move.
            .simultaneousGesture(
                DragGesture()
                    .targetedToAnyEntity()
                    .updating($dragging) { _, on, _ in on = true }
                    .onChanged { value in
                        let point = value.convert(value.location3D, from: .local, to: .scene)
                        game.handleDrag(on: value.entity, to: game.inRoom(point))
                    }
                    .onEnded { value in game.handleDragEnded(on: value.entity) }
            )
            // The slingshot on your core: it's in your fingers the moment they close.
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .targetedToAnyEntity()
                    .updating($slinging) { _, on, _ in on = true }
                    .onChanged { value in
                        game.dragSling(on: value.entity, to: game.inRoom(value.convert(value.location3D, from: .local, to: .scene)))
                    }
                    .onEnded { _ in game.endSlingDrag() }
            )
            // Look at the board and pinch with both hands, then pull apart or together: resize it.
            .simultaneousGesture(
                MagnifyGesture()
                    .targetedToAnyEntity()
                    .updating($zooming) { _, on, _ in on = true }
                    .onChanged { value in game.pinchZoom(Float(value.magnification)) }
                    .onEnded { _ in game.endPinchZoom() }
            )
            .onChange(of: dragging) { _, on in game.systemPinch(.drag, on: on) }
            .onChange(of: slinging) { _, on in game.systemPinch(.sling, on: on) }
            .onChange(of: zooming) { _, on in game.systemPinch(.zoom, on: on) }
    }
}
