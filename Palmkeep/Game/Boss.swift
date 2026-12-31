import Foundation
import simd

/// The three bosses. Each has a body and a trick of its own, and shows it coming: a flick in time stops any of them.
enum Boss: String, CaseIterable {
    /// Neon Docks: a crane on tracks that grabs your robots and throws them at your towers.
    case foreman
    /// Chrome Heights: puts up gun turrets in the middle of the fight.
    case architect
    /// The Core: its hammer hurts everything round it, and it calls for help.
    case overlord

    var name: String {
        switch self {
        case .foreman: return "The Foreman"
        case .architect: return "The Architect"
        case .overlord: return "The Overlord"
        }
    }

    /// Its model and its portrait.
    var artName: String { rawValue.capitalized }

    /// What it's going to do to you, said as it steps out of its pod.
    var warning: String {
        switch self {
        case .foreman: return "It throws your robots at your towers"
        case .architect: return "It builds turrets as it fights"
        case .overlord: return "Its hammer hits everything around it"
        }
    }

    /// And what to do about it, before the fight.
    var advice: String {
        switch self {
        case .foreman: return "The Foreman throws your robots at your towers. Flick it before it lets go."
        case .architect: return "The Architect builds turrets as it fights. Flick it while it's building to stop it."
        case .overlord: return "The Overlord's hammer hits everything around it. Flick it while it's raised."
        }
    }

    /// At half health it goes into Overdrive. What's new.
    var overdrive: String {
        switch self {
        case .foreman: return "NOW IT THROWS CARGO TOO"
        case .architect: return "IT BUILDS TWO AT ONCE"
        case .overlord: return "IT CALLED FOR BACKUP"
        }
    }

    /// What it's worth next to a Titan of yours. All big and slow: a race to bring it down before it flattens a turret, not a sure loss.
    var build: (hp: Float, damage: Float, speed: Float) {
        switch self {
        // What it throws hurts more than its fists.
        case .foreman: return (0.85, 0.55, 0.85)
        // Its turrets do its fighting.
        case .architect: return (0.9, 0.45, 0.75)
        case .overlord: return (1, 0.7, 0.85)
        }
    }

    /// Next to a Titan of yours. The last one has the Titan's body, and towers over it.
    var size: Float { self == .overlord ? 1.32 : 1.15 }

    /// Where the titles about it go: from your seat that's under its feet, with all of it in sight.
    static let titleSpot = SIMD3<Float>(0, 0.06, 0.03)

    /// How high its model gets at its trick, halo, crane or hammer and all.
    var reach: Float {
        switch self {
        case .foreman: return 0.079
        case .architect: return 0.066
        case .overlord: return 0.064
        }
    }

    /// From the blow that fells it to the blast it goes up in, in the effects' time: slow motion stretches the first moments.
    var end: Float {
        switch self {
        case .foreman: return 1.35       // the engine stops, the claw drops, and his hat comes down over his eyes
        case .architect: return 1.45     // it sets its halo straight first
        case .overlord: return 0.8
        }
    }

    /// Its voice.
    var voice: Sound {
        switch self {
        case .foreman: return .foremanHorn
        case .architect: return .architectVoice
        case .overlord: return .roar
        }
    }
}

/// The boss on the board, for the scoreboard.
struct BossUp: Equatable {
    let who: Boss
    var health: Double
}

extension Tuning {
    /// At this much health a boss goes into Overdrive: faster, and with more up its sleeve.
    static let enrageAt: Float = 0.5
    static let enrageSpeed: Float = 1.25
    /// A flick that stops a boss's trick leaves it reeling this long.
    static let interruptStun: Float = 1.6
    /// The first district's boss takes this much longer between its tricks: it's where you learn to flick one.
    static let bossSlack: Float = 3
}

extension Combatant {
    /// Where a part of this robot is, `time` into a clip (ArtClips.points): what a claw holds, the tip of a torch.
    func point(_ label: String, at time: Float) -> SIMD3<Float>? {
        guard let name = puppet?.name, let path = ArtClips.points[name]?[label], path.count >= 3 else { return nil }
        let last = path.count / 3 - 1
        let frame = min(max(time * ArtClips.rate, 0), Float(last))
        let a = min(Int(frame), last), b = min(a + 1, last)
        func spot(_ i: Int) -> SIMD3<Float> { SIMD3<Float>(path[i * 3], path[i * 3 + 1], path[i * 3 + 2]) }
        return entity.position + entity.orientation.act(lerp(spot(a), spot(b), frame - Float(a)) * stats.scale)
    }
}
