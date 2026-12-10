import Foundation
#if canImport(AVFoundation)
import AVFoundation
#endif

/// Sounds for the launcher window. The game's sounds play from the board, which only exists
/// while the arena is open, so a deck upgrade bought between fights would be silent.
@MainActor
enum UISounds {
    #if canImport(AVFoundation)
    private static var players: [String: AVAudioPlayer] = [:]
    #endif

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
