import SwiftUI

@main
struct PalmkeepApp: App {
    @State private var appModel = AppModel()

    var body: some Scene {
        WindowGroup(id: AppModel.launcherID) {
            LauncherView()
                .environment(appModel)
                .font(Look.font(19, .regular))
        }
        // No glass: the launcher is a solid picture, laid out for one size.
        .windowStyle(.plain)
        .defaultSize(width: Menu.width, height: Menu.height)
        .windowResizability(.contentSize)

        ImmersiveSpace(id: AppModel.arenaID) {
            ArenaView()
                .environment(appModel)
                .onAppear { appModel.immersiveState = .open }
                .onDisappear {
                    appModel.immersiveState = .closed
                    appModel.teardown()
                }
        }
        .immersionStyle(selection: .constant(.mixed), in: .mixed)
        // Hands and the game hide each other by which is nearer: a robot on your hand is on it, a
        // card behind it is behind it.
        .upperLimbVisibility(.automatic)

        // Neon City round the launcher: through your walls (your room stays, mixed), or all round
        // you (progressive: the Digital Crown dials it back toward your room).
        ImmersiveSpace(id: AppModel.cityID) {
            CityView()
                .environment(appModel)
                .onAppear { appModel.cityOpen = true }
                .onDisappear { appModel.cityOpen = false }
        }
        .immersionStyle(selection: cityStyle, in: .mixed, .progressive)
    }

    private var cityStyle: Binding<any ImmersionStyle> {
        Binding(get: { appModel.cityThroughWalls ? MixedImmersionStyle.mixed as any ImmersionStyle : ProgressiveImmersionStyle.progressive },
                set: { _ in })
    }
}
