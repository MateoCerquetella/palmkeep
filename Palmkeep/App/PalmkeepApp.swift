import SwiftUI

@main
struct PalmkeepApp: App {
    @State private var appModel = AppModel()
    @State private var cityStyle: any ImmersionStyle = .progressive

    var body: some Scene {
        WindowGroup(id: AppModel.launcherID) {
            ContentView()
                .environment(appModel)
                .font(Look.text(.body))
        }
        .defaultSize(width: 880, height: 780)
        .windowResizability(.contentMinSize)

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
        .upperLimbVisibility(.visible)

        // Neon City round the launcher: the Digital Crown dials it back toward your room.
        ImmersiveSpace(id: AppModel.cityID) {
            CityView()
                .environment(appModel)
                .onAppear { appModel.cityOpen = true }
                .onDisappear { appModel.cityOpen = false }
        }
        .immersionStyle(selection: $cityStyle, in: .progressive)
    }
}
