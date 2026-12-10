import SwiftUI

@main
struct PalmkeepApp: App {
    @State private var appModel = AppModel()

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
    }
}
