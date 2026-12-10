import SwiftUI
import RealityKit

/// Neon City (City.swift) as an immersive space, with the menu music and, on device, rain.
/// Through your walls, it looks for them and keeps a window in each.
struct CityView: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        let city = appModel.city
        let game = appModel.game
        let roomWalls = appModel.roomWalls
        let throughWalls = appModel.cityThroughWalls
        RealityView { content in
            await Art.preload()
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
            }
            #endif
            if game.musicOn, city.root.findEntity(named: "cityMusic") == nil,
               let track = try? AudioFileResource.load(named: "music_menu2.m4a",
                                                       configuration: .init(loadingStrategy: .stream, shouldLoop: true)) {
                let speaker = Entity()
                speaker.name = "cityMusic"
                speaker.components.set(AmbientAudioComponent())
                city.root.addChild(speaker)
                let controller = speaker.playAudio(track)
                controller.gain = -18
            }
            city.subscription = content.subscribe(to: SceneEvents.Update.self) { event in
                let dt = Float(event.deltaTime)
                MainActor.assumeIsolated {
                    city.update(dt: dt)
                    if throughWalls { city.follow(roomWalls) }
                }
            }
        }
        .task {
            if throughWalls { await roomWalls.start() }
        }
        .onDisappear {
            roomWalls.stop()
            // The music stops with the space; the next visit starts it again.
            city.root.findEntity(named: "cityMusic")?.removeFromParent()
        }
    }
}
