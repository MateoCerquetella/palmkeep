import Foundation
import RealityKit

/// Every effect lives in Resources/Sounds as `<rawValue>.wav` (made by tools/make_sounds.py).
enum Sound: String, CaseIterable {
    case deploy, cardLift, cardDrop, nope, laser, cannon, flame, zap, orbitalCharge, orbitalBoom
    case explode, bigExplode, hit, punch, flick, fall, thud, star, horn, countdown, overtime, alarm
    case victory, defeat, coin, whoosh, click, drill, build, roar, upgrade, crawlerSkitter, crawlerLatch, crawlerBite
    case cityRise, tyrantFalls, tyrantHit, powerOut, bombBeep
    /// Your fist: charged, and on the table.
    case fistReady, slam
    /// A robot of yours holds its fist out: well? And yours meets it.
    case fistOut, bump
    /// A Bumper throws something, a Magnet's whole pull, and a robot stuck to it.
    case bonk, magnet, clang
    /// Scrap Ball: off a robot's foot, hard and not, the kick-off, and your crew when it's in, at either end.
    case ballKick, ballTap, whistle, goalFor, goalAgainst
    /// The bosses' own.
    case foremanHorn, clawGrab, clawThrow, architectVoice, weld
    case shockWake, shockGrab, shockHop, shockCharge1, shockCharge2, shockCharge3, shockCrackle, shockLaunch, shockHit
    /// The robots' voices: landing (yours, a big one of yours, theirs), thrown in the air, and losing power.
    case botReady, botHeavy, foeReady, botYelp1, botYelp2, botYelp3, botDown
    /// A finger through a hologram.
    case glitch

    /// Per-sound loudness trim, in decibels.
    var gain: Double {
        switch self {
        case .laser, .hit: return -14
        case .punch, .flame, .cannon: return -9
        case .countdown, .click, .coin, .cardLift, .shockWake, .shockHop, .crawlerSkitter, .crawlerBite, .bombBeep: return -8
        case .shockCrackle, .weld, .ballTap: return -12
        case .botHeavy, .botDown: return -10
        case .botReady, .foeReady, .botYelp1, .botYelp2, .botYelp3, .fistOut: return -7
        case .victory, .defeat, .goalFor, .goalAgainst, .horn, .bigExplode, .roar, .foremanHorn, .architectVoice, .clawGrab, .orbitalBoom, .shockHit, .powerOut: return -3
        case .slam: return -1
        case .clang, .ballKick: return -9
        case .magnet: return -4
        case .bump: return -2
        default: return -5
        }
    }

    /// Minimum seconds between two plays of the same sound, so a big fight doesn't turn into noise.
    var spacing: Double {
        switch self {
        case .laser, .hit: return 0.05
        case .punch, .explode, .flame, .cannon, .clang, .ballTap: return 0.07
        case .botReady, .botHeavy, .foeReady, .botYelp1, .botYelp2, .botYelp3, .botDown: return 0.25
        default: return 0.02
        }
    }

    /// Heard over and over in a fight, so no two are quite alike: how much faster or slower one can be.
    var variety: Double {
        switch self {
        case .laser, .hit, .punch, .cannon, .explode, .flick, .deploy, .shockCrackle, .crawlerSkitter, .weld, .bonk, .glitch, .ballKick: return 0.07
        case .botReady, .botHeavy, .foeReady, .botYelp1, .botYelp2, .botYelp3, .botDown, .shockWake, .shockHop, .clang, .ballTap: return 0.1
        default: return 0
        }
    }

    static var yelp: Sound { [.botYelp1, .botYelp2, .botYelp3].randomElement() ?? .botYelp1 }
}

/// Plays spatial one-shots from short-lived emitter entities placed where the action is.
@MainActor
final class SoundBank {
    private var resources: [Sound: AudioFileResource] = [:]
    private var lastPlayed: [Sound: Double] = [:]
    private var emitters: [(entity: Entity, expires: Double, reuse: Bool)] = []
    /// Finished one-shot emitters, kept for the next sound: a new entity for every laser and punch
    /// was a steady stream of entities made and torn down mid-fight.
    private var spare: [Entity] = []
    private var clock: Double = 0

    var effectsOn = true
    var musicOn = true {
        didSet { if !musicOn { stopMusic() } }
    }

    // MARK: Music

    enum Music: String, CaseIterable {
        case menu = "music_menu", menu2 = "music_menu2"
        case battle = "music_battle", battle2 = "music_battle2", battle3 = "music_battle3", battle4 = "music_battle4"
        case overtime = "music_overtime", overtime2 = "music_overtime2"
        /// The bosses' own (tools/make_boss_music.py), and what it turns into in Overdrive.
        case boss = "music_boss", overdrive = "music_boss2"

        var gain: Double { self == .menu || self == .menu2 ? -16 : -13 }
        /// These start on a blow, not from nothing.
        var cutsIn: Bool { self == .boss || self == .overdrive }

        static let menus: [Music] = [.menu, .menu2]
        static let battles: [Music] = [.battle, .battle2, .battle3, .battle4]
        static let overtimes: [Music] = [.overtime, .overtime2]
    }

    private var musicResources: [Music: AudioFileResource] = [:]
    private var musicPlayer: (track: Music, entity: Entity, controller: AudioPlaybackController)?

    /// Crossfades to `track` (nil = silence). Cheap to call every frame.
    func music(_ track: Music?, in parent: Entity) {
        guard musicOn, let track else {
            stopMusic()
            return
        }
        if let current = musicPlayer, current.track == track, current.entity.parent === parent { return }
        stopMusic()
        if musicResources[track] == nil {
            musicResources[track] = try? AudioFileResource.load(named: "\(track.rawValue).m4a",
                                                                configuration: .init(loadingStrategy: .stream, shouldLoop: true))
        }
        guard let resource = musicResources[track] else { return }
        let entity = Entity()
        entity.components.set(AmbientAudioComponent())
        parent.addChild(entity)
        let controller = entity.playAudio(resource)
        controller.gain = track.cutsIn ? track.gain : -40
        if !track.cutsIn { controller.fade(to: track.gain, duration: 1.2) }
        musicPlayer = (track, entity, controller)
    }

    private func stopMusic() {
        guard let current = musicPlayer else { return }
        musicPlayer = nil
        current.controller.fade(to: -60, duration: 0.8)
        // A looping track only stops when its entity goes: this one isn't reused.
        emitters.append((entity: current.entity, expires: clock + 0.9, reuse: false))
    }

    /// Loading a sound file blocks the frame (all of them at once was a quarter-second stall on the
    /// first sound of a fight), so they load one a frame while you're in the menus.
    private var preloadIndex = 0
    private static let tracks: [Music] = Music.allCases
    var preloaded: Bool { preloadIndex >= Sound.allCases.count + Self.tracks.count }

    func preloadStep() {
        guard !preloaded else { return }
        // The music first (streamed from disk, so only opening the file costs), then the effects.
        let sounds = Sound.allCases
        if preloadIndex >= Self.tracks.count {
            load(sounds[sounds.index(sounds.startIndex, offsetBy: preloadIndex - Self.tracks.count)])
        } else {
            let track = Self.tracks[preloadIndex]
            if musicResources[track] == nil {
                musicResources[track] = try? AudioFileResource.load(named: "\(track.rawValue).m4a",
                                                                    configuration: .init(loadingStrategy: .stream, shouldLoop: true))
            }
        }
        preloadIndex += 1
    }

    /// Whatever the per-frame preload hasn't reached yet, now (the pre-fight warm-up, already a
    /// loading moment), so no sound loads mid-fight.
    func preloadAll() {
        while !preloaded { preloadStep() }
    }

    /// One file, if it isn't in yet (a sound needed before the preload reached it).
    private func load(_ sound: Sound) {
        guard resources[sound] == nil, !failed.contains(sound) else { return }
        if let resource = try? AudioFileResource.load(named: "\(sound.rawValue).wav") {
            resources[sound] = resource
        } else {
            failed.insert(sound)
        }
    }
    private var failed: Set<Sound> = []

    /// Plays `sound` at `position`, in the coordinate space of `parent`.
    func play(_ sound: Sound, at position: SIMD3<Float>, in parent: Entity?) {
        guard effectsOn, let parent else { return }
        load(sound)
        guard let resource = resources[sound] else { return }
        if let last = lastPlayed[sound], clock - last < sound.spacing { return }
        lastPlayed[sound] = clock

        let emitter = spare.popLast() ?? Entity()
        if emitter.parent !== parent { parent.addChild(emitter) }
        emitter.position = position
        let controller = emitter.playAudio(resource)
        controller.gain = sound.gain
        if sound.variety > 0 { controller.speed = .random(in: 1 - sound.variety...1 + sound.variety) }
        emitters.append((entity: emitter, expires: clock + 2.5, reuse: true))
    }

    func update(dt: Float) {
        clock += Double(dt)
        let now = clock
        guard emitters.contains(where: { $0.expires <= now }) else { return }
        emitters.removeAll { item in
            guard item.expires <= now else { return false }
            if item.reuse && spare.count < 32 {
                spare.append(item.entity)
            } else {
                item.entity.removeFromParent()
            }
            return true
        }
    }

    func stopAll() {
        emitters.forEach { $0.entity.removeFromParent() }
        emitters.removeAll()
        spare.forEach { $0.removeFromParent() }
        spare.removeAll()
        musicPlayer?.entity.removeFromParent()
        musicPlayer = nil
    }
}
