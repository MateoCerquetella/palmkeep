import SwiftUI
import RealityKit

/// The mixed-reality space: the board, the raiders and the floating HUD.
struct ArenaView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        let game = appModel.game
        RealityView { content, attachments in
            await Art.preload()
            game.root.removeFromParent()
            content.add(game.root)

            if let hud = attachments.entity(for: "hud") {
                game.hud = hud
            }

            let frame = content.subscribe(to: SceneEvents.Update.self) { event in
                let dt = Float(event.deltaTime)
                MainActor.assumeIsolated { game.update(dt: dt) }
            }
            let hits = content.subscribe(to: CollisionEvents.Began.self) { event in
                let a = event.entityA
                let b = event.entityB
                MainActor.assumeIsolated { game.collision(a, b) }
            }
            game.subscriptions = [frame, hits]
        } update: { _, _ in
        } attachments: {
            Attachment(id: "hud") {
                HUDView(game: game, openMenu: showLauncher)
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
        // The grab bar under the floating panel: drag it anywhere, like a window.
        .simultaneousGesture(
            DragGesture()
                .targetedToAnyEntity()
                .onChanged { value in
                    let point = value.convert(value.location3D, from: .local, to: .scene)
                    game.dragHUD(entity: value.entity, to: point)
                }
                .onEnded { _ in game.endHUDDrag() }
        )
        .task {
            await appModel.tracking.start()
        }
        #if DEBUG
        .task { await Demo.run(game) }
        #endif
        .onChange(of: game.phase) { old, new in
            // Once the board is down, the launcher steps aside so it doesn't hang over the HUD.
            // The HUD's menu button brings it back.
            if old == .placing && new != .placing { dismissWindow(id: AppModel.launcherID) }
            // Back to placing ("Move the board"): the launcher holds the placement buttons.
            if new == .placing { showLauncher() }
        }
        .onChange(of: appModel.launcherOpen) { _, open in
            // Closing the launcher while placing would leave no way to place the board.
            if !open && game.phase == .placing && appModel.immersiveState == .open { showLauncher() }
        }
        .onDisappear { showLauncher() }
        .onChange(of: scenePhase) { _, newPhase in
            // Taking the headset off or opening Control Center shouldn't cost you the keep.
            if newPhase != .active { appModel.game.pause() }
        }
    }

    private func showLauncher() {
        if !appModel.launcherOpen { openWindow(id: AppModel.launcherID) }
    }
}
