import Foundation
#if canImport(AVFoundation)
import AVFoundation
#endif

/// Sounds and music for the launcher window. The game's own play from the board, which only exists
/// while the arena is open, so a deck upgrade bought between fights would be silent.
@MainActor
enum UISounds {
    #if canImport(AVFoundation)
    private static var players: [String: AVAudioPlayer] = [:]
    private static var loops: [String: AVAudioPlayer] = [:]
    /// The ones that should be playing.
    private static var wanted: Set<String> = []
    #endif

    /// The menu's music, one of its two songs each time.
    static func music(_ on: Bool) { loop("music", on, file: Bool.random() ? "music_menu.m4a" : "music_menu2.m4a", volume: 0.3) }

    /// Rain on your rooftop, and the city far below it.
    static func rain(_ on: Bool) { loop("rain", on, file: "cityRain.wav", volume: 0.3) }

    /// Wind up there instead, for a fight.
    static func wind(_ on: Bool) { loop("wind", on, file: "cityAir.wav", volume: 0.3) }

    /// The system stops them while you're away (Home, a call).
    static func goOn() {
        #if canImport(AVFoundation)
        for name in wanted { loops[name]?.play() }
        #endif
    }

    /// Round and round, faded in and out. Whatever you were already listening to keeps playing under it.
    private static func loop(_ name: String, _ on: Bool, file: String, volume: Float) {
        #if canImport(AVFoundation)
        if on { wanted.insert(name) } else { wanted.remove(name) }
        if on {
            if loops[name] == nil, let url = Bundle.main.url(forResource: file, withExtension: nil) {
                try? AVAudioSession.sharedInstance().setCategory(.ambient)
                loops[name] = try? AVAudioPlayer(contentsOf: url)
                loops[name]?.numberOfLoops = -1
                loops[name]?.volume = 0
            }
            loops[name]?.play()
            loops[name]?.setVolume(volume, fadeDuration: 2)
        } else if let playing = loops[name], playing.isPlaying {
            playing.setVolume(0, fadeDuration: 0.8)
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(0.9))
                // Unless it was asked for again meanwhile.
                guard playing.volume < 0.01, loops[name] === playing else { return }
                playing.stop()
                loops[name] = nil
            }
        }
        #endif
    }

    static func play(_ sound: Sound, after delay: Double = 0, volume: Float = 0.8) {
        #if canImport(AVFoundation)
        let name = sound.rawValue
        if players[name] == nil, let url = Bundle.main.url(forResource: name, withExtension: "wav") {
            players[name] = try? AVAudioPlayer(contentsOf: url)
            players[name]?.prepareToPlay()
        }
        guard let player = players[name] else { return }
        player.volume = volume
        player.currentTime = 0
        if delay > 0 { player.play(atTime: player.deviceCurrentTime + delay) } else { player.play() }
        #endif
    }
}
