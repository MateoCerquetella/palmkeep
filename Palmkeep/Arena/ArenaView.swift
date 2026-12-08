import SwiftUI
import RealityKit

/// The mixed-reality space: the board, the units, and the SwiftUI panels and labels that float
/// over it as RealityView attachments.
struct ArenaView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    static let panelIDs = ["scoreboard", "panel", "tray", "lab", "hp-0", "hp-1", "hp-2", "hp-3", "hp-4", "hp-5",
                           "cost-0", "cost-1", "cost-2", "cost-3"]

    var body: some View {
        let game = appModel.game
        RealityView { content, _ in
            await Art.preload()
            game.root.removeFromParent()
            content.add(game.root)
            let frame = content.subscribe(to: SceneEvents.Update.self) { event in
                let dt = Float(event.deltaTime)
                MainActor.assumeIsolated { game.update(dt: dt) }
            }
            game.subscriptions = [frame]
        } update: { _, attachments in
            // Reading these makes the view re-run this when the board or the labels change.
            _ = game.boardVersion
            _ = game.phase
            _ = game.hand
            for id in ArenaView.panelIDs {
                if let entity = attachments.entity(for: id) { game.mount(id, entity) }
            }
            for popup in game.popups {
                if let entity = attachments.entity(for: popup.attachmentID) { game.mount(popup.attachmentID, entity) }
            }
        } attachments: {
            Attachment(id: "scoreboard") { Scoreboard(game: game, openMenu: showLauncher) }
            Attachment(id: "panel") { CenterPanel(game: game, openMenu: showLauncher) }
            Attachment(id: "tray") { TrayBar(game: game) }
            Attachment(id: "lab") { LabPanel(game: game) }
            Attachment(id: "hp-0") { StructureBar(game: game, index: 0) }
            Attachment(id: "hp-1") { StructureBar(game: game, index: 1) }
            Attachment(id: "hp-2") { StructureBar(game: game, index: 2) }
            Attachment(id: "hp-3") { StructureBar(game: game, index: 3) }
            Attachment(id: "hp-4") { StructureBar(game: game, index: 4) }
            Attachment(id: "hp-5") { StructureBar(game: game, index: 5) }
            Attachment(id: "cost-0") { CardLabel(game: game, slot: 0) }
            Attachment(id: "cost-1") { CardLabel(game: game, slot: 1) }
            Attachment(id: "cost-2") { CardLabel(game: game, slot: 2) }
            Attachment(id: "cost-3") { CardLabel(game: game, slot: 3) }
            ForEach(game.popups) { popup in
                Attachment(id: popup.attachmentID) { PopupView(popup: popup) }
            }
        }
        .gesture(
            SpatialTapGesture()
                .targetedToAnyEntity()
                .onEnded { value in
                    let point = value.convert(value.location3D, from: .local, to: .scene)
                    game.handleTap(on: value.entity, worldPoint: point)
                }
        )
        // Cards and the board's handles: pinch them directly, or look at them and pinch, then move.
        .simultaneousGesture(
            DragGesture()
                .targetedToAnyEntity()
                .onChanged { value in
                    let point = value.convert(value.location3D, from: .local, to: .scene)
                    game.handleDrag(on: value.entity, to: point)
                }
                .onEnded { value in game.handleDragEnded(on: value.entity) }
        )
        // Look at the board and pinch with both hands, then pull apart or together: resize it.
        .simultaneousGesture(
            MagnifyGesture()
                .targetedToAnyEntity()
                .onChanged { value in game.pinchZoom(Float(value.magnification)) }
                .onEnded { _ in game.endPinchZoom() }
        )
        .task {
            await appModel.tracking.start()
        }
        #if DEBUG
        .task { await Demo.run(game) }
        #endif
        .onChange(of: game.phase) { old, new in
            // Once the board is down, the launcher steps aside; the menu button brings it back.
            if old == .placing && new != .placing { dismissWindow(id: AppModel.launcherID) }
            if new == .placing { showLauncher() }
        }
        .onChange(of: appModel.launcherOpen) { _, open in
            if !open && game.phase == .placing && appModel.immersiveState == .open { showLauncher() }
        }
        .onDisappear { showLauncher() }
        .onChange(of: scenePhase) { _, newPhase in
            // Taking the headset off or opening Control Center pauses the battle.
            if newPhase != .active { appModel.game.pause() }
        }
    }

    private func showLauncher() {
        if !appModel.launcherOpen { openWindow(id: AppModel.launcherID) }
    }
}
