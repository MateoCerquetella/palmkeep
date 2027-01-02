import SwiftUI
import RealityKit

/// Neon City (City.swift) as an immersive space, with rain on device. The launcher plays the music.
/// Through your walls, it looks for them and keeps a window in each.
struct CityView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let city = appModel.city
        let roomWalls = appModel.roomWalls
        let throughWalls = appModel.cityThroughWalls
        RealityView { content in
            await City.load()
            print("Palmkeep: building Neon City")
            city.build()
            print("Palmkeep: Neon City built")
            city.show(throughWalls: throughWalls)
            city.root.removeFromParent()
            content.add(city.root)
            #if os(visionOS) && !targetEnvironment(simulator)
            if city.root.findEntity(named: "rain") == nil {
                let rain = Entity()
                rain.name = "rain"
                rain.position = SIMD3<Float>(0, 9, -2)
                var emitter = ParticleEmitterComponent.Presets.rain
                emitter.emitterShapeSize = SIMD3<Float>(14, 1, 14)
                rain.components.set(emitter)
                city.world.addChild(rain)
                city.raining = !throughWalls
            }
            #endif
            city.subscription = content.subscribe(to: SceneEvents.Update.self) { event in
                let dt = Float(event.deltaTime)
                MainActor.assumeIsolated {
                    city.audible = appModel.game.soundEffectsOn
                    if !appModel.game.photoFreeze { city.update(dt: dt) }
                    if throughWalls { city.follow(roomWalls) }
                }
            }
        }
        .task {
            if throughWalls { await roomWalls.start() }
        }
        // You've closed the menu with its X. Out here there'd be nothing left to press.
        .onChange(of: appModel.launcherOpen) { _, open in
            guard !open, appModel.immersiveState == .closed else { return }
            appModel.launcherOpen = true
            openWindow(id: AppModel.launcherID)
        }
        .onDisappear { roomWalls.stop() }
    }
}
