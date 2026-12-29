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
    private static var song: AVAudioPlayer?
    #endif

    /// The menu's music, one of its two songs each time, faded in and out. Whatever you were already listening to keeps playing under it.
    static func music(_ on: Bool) {
        #if canImport(AVFoundation)
        if on {
            if song == nil, let url = Bundle.main.url(forResource: Bool.random() ? "music_menu" : "music_menu2", withExtension: "m4a") {
                try? AVAudioSession.sharedInstance().setCategory(.ambient)
                song = try? AVAudioPlayer(contentsOf: url)
                song?.numberOfLoops = -1
                song?.volume = 0
            }
            song?.play()
            song?.setVolume(0.3, fadeDuration: 2)
        } else if let playing = song, playing.isPlaying {
            playing.setVolume(0, fadeDuration: 0.8)
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(0.9))
                // Unless it was asked for again meanwhile.
                guard playing.volume < 0.01, song === playing else { return }
                playing.stop()
                song = nil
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
