import Foundation
import RealityKit
import UIKit
import simd

/// Their tyrant on Neon City's skyline, as tall as a hill. He's painted (tools/assets/render_city.py), and what he does is laid
/// over that. His eyes and his core breathe. Win a fight out on the rooftop and something hits him: his lights stutter, and he's
/// still there. Beat a boss of his and he goes up: explosions all over him, then his lights fail. He stands there smoking until the
/// next fight, when he gets them back.
@MainActor
final class Tyrant {
    let root = Entity()
    /// The glow on his core and in his eyes, and how far across it is (m).
    private(set) var embers: [(glow: Entity, across: Float)] = []
    private(set) var down = false
    /// Your last win has reached him.
    private(set) var struck = false
    /// How much of his light is out, 0 to 1.
    private(set) var dark: Float = 0
    /// They've won, and he likes it.
    var gloating = false
    /// The game's own explosions, as big as he is and as slow as that makes them. A metre in here is as far as he's off.
    let blasts = Effects()
    /// The piece of the picture without his lights, and the same in the puddles.
    private var out: [Entity] = []
    private var age: Float = 0
    /// Since he last went down or got up (s).
    private(set) var since: Float = 100
    private var nextPuff: Float = 0
    private var nextFlame: Float = 0

    /// Degrees to the right of straight ahead, and up, and how many degrees the glow there is across: his core, then his eyes.
    static let emberSpots: [(at: SIMD2<Float>, across: Float)] = [(SIMD2(37.2, 9.1), 13), (SIMD2(38.6, 16.6), 5), (SIMD2(40.5, 15.9), 4)]
    /// Where his horns, his face and his core are on the picture ahead of you, for each metre it's off (FACE in tools/assets/render_city.py).
    private static let face = (x: Float(0.55)...Float(1), y: Float(0.05)...Float(0.79))
    /// What goes up when he's beaten: after how long (s), where on him (across, up) and how big. The big one is his core: that's
    /// when his lights go. (tools/make_sounds.py has the same times.)
    private static let finale: [(after: Float, at: SIMD2<Float>, size: Float)] = [
        (0.8, SIMD2(0, 0.16), 0.034), (1.35, SIMD2(-0.171, 0.222), 0.028), (1.8, SIMD2(0.155, 0.231), 0.026),
        (2.3, SIMD2(0, 0.16), 0.07), (2.9, SIMD2(0.023, 0.315), 0.032),
    ]
    private static let blackout: Float = 2.3
    /// An ordinary win: one on his shoulder. His lights stutter for this long (s) after it.
    private static let hit: (after: Float, at: SIMD2<Float>, size: Float) = (0.8, SIMD2(-0.171, 0.222), 0.05)
    private static let shaken: Float = 1.2
    /// His lights take this long (s) to catch again.
    private static let waking: Float = 1.2
    private static let pace: Float = 0.42
    /// How long his core burns (s).
    private static let burning: Float = 25
    /// Smoke with the city's light on it. Plain grey looks green against that sky.
    private static let smoke = UIColor(red: 0.55, green: 0.32, blue: 0.55, alpha: 1)

    init() {
        root.name = "tyrant"
        let ahead = City.toward(Self.emberSpots[0].at.x, up: 0), off = City.far * 0.93
        blasts.root.position = ahead * off + SIMD3<Float>(0, City.eye, 0)
        blasts.root.orientation = facing(-ahead)
        blasts.root.scale = SIMD3<Float>(repeating: off)
        blasts.eye = SIMD3<Float>(0, 0, 1)
        blasts.air = UIColor(red: 1, green: 0.84, blue: 1, alpha: 1)
        blasts.ground = { _ in -1 }
        root.addChild(blasts.root)
    }

    /// `picture`: him without his lights. `mask`: how solid it is, so that its edges don't show.
    func build(_ picture: TextureResource?, mask: TextureResource?) {
        if let lit = Sprites.material(.glow, tint: City.ruby, step: Sprites.step(0.5)) {
            let off = City.far * 0.97
            for spot in Self.emberSpots {
                let ahead = City.toward(spot.at.x, up: spot.at.y), across = 2 * tan(spot.across / 2 * .pi / 180) * off
                let glow = Models.add(root, Sprites.card(.glow, frame: 0), lit, at: ahead * off + SIMD3<Float>(0, City.eye, 0), scale: SIMD3<Float>(repeating: across))
                glow.orientation = facing(-ahead)
                embers.append((glow, across))
            }
            // White-hot in the middle, like every lamp in the game: painted, his core is a flat disc and his eyes are slits of paper.
            if let hot = Sprites.material(.glow, tint: UIColor(red: 1, green: 0.84, blue: 0.74, alpha: 1), step: Sprites.step(0.9)) {
                for (ember, (wide, high, tilt)) in zip(embers, [(Float(0.44), Float(0.4), Float(0)), (0.8, 0.26, -0.33), (0.7, 0.26, 0.28)]) {
                    Models.add(ember.glow, Sprites.card(.glow, frame: 0), hot, at: SIMD3<Float>(0, 0, 0.01), scale: SIMD3<Float>(wide, high, 1),
                               rotation: simd_quatf(angle: tilt, axis: SIMD3<Float>(0, 0, 1)))
                }
            }
        }
        guard let picture, let mask else { return }
        var paint = UnlitMaterial(applyPostProcessToneMap: false)
        paint.color = .init(tint: .white, texture: .init(picture))
        paint.blending = .transparent(opacity: .init(scale: 1, texture: .init(mask)))
        paint.writesDepth = false
        let (x, y) = Self.face
        let corners = [(x.lowerBound, y.lowerBound), (x.upperBound, y.lowerBound), (x.upperBound, y.upperBound), (x.lowerBound, y.upperBound)]
        // A little this side of the picture.
        let dark = Models.add(root, City.sheet(corners.map { SIMD3<Float>($0.0, $0.1, -1) }), paint, at: SIMD3<Float>(0, City.eye, 0),
                              scale: SIMD3<Float>(repeating: City.far * 0.985))
        dark.name = "tyrantOut"
        dark.isEnabled = false
        out = [dark]
    }

    /// Another of that piece, which comes and goes with it.
    func twin() -> Entity? {
        guard let copy = out.first?.clone(recursive: true) else { return nil }
        out.append(copy)
        return copy
    }

    /// You've won, over a boss of his or not. Says whether he hadn't heard yet.
    func fall(boss: Bool) -> Bool {
        guard !struck else { return false }
        (struck, down, since) = (true, boss, 0)
        for blow in boss ? Self.finale : [Self.hit] {
            blasts.later(blow.after * Self.pace) { [weak self] in
                let at = SIMD3<Float>(blow.at.x, blow.at.y, 0.02)
                self?.blasts.explosion(at: at, size: blow.size)
                self?.blasts.debris(at: at, color: Palette.red, count: 6, size: blow.size * 0.12)
            }
        }
        return true
    }

    /// Another fight. Says whether he had to get up for it.
    func rise() -> Bool {
        struck = false
        guard down else { return false }
        (down, since) = (false, 0)
        return true
    }

    /// As he was before any fight.
    func reset() {
        (down, struck, since, gloating) = (false, false, 100, false)
        blasts.clear()
        shade(0)
    }

    private func shade(_ to: Float) {
        guard to != dark else { return }
        dark = to
        for piece in out {
            piece.components.set(OpacityComponent(opacity: to))
            piece.isEnabled = to > 0
        }
    }

    func update(dt: Float, still: Bool) {
        age += dt
        since += dt
        // His lights stutter on their way out, and back.
        let stutter: Float = still ? 0 : [0.5, 0, 0.7, 0.2, 0.9, 0.3, 0.6][Int(since * 9) % 7]
        if down {
            shade(since < Self.finale[0].after ? 0 : since < Self.blackout ? stutter : 1)
        } else if struck {
            shade(since > Self.hit.after && since < Self.hit.after + Self.shaken ? stutter : 0)
        } else {
            shade(since < Self.waking ? 1 - stutter : 0)
        }
        // A slow breath, the eyes a little after the core.
        let (deep, quick): (Float, Float) = gloating ? (0.45, 4) : (0.2, 1.4)
        for (k, ember) in embers.enumerated() {
            let breath = still ? 1 : 1 + deep * sin(age * quick - Float(k) * 0.35)
            ember.glow.scale = SIMD3<Float>(repeating: max(ember.across * breath * (1 - dark), 0.001))
        }
        if down, since > Self.blackout {
            // Where his core was. It burns for a while, and smokes for as long as he's down.
            let hole = SIMD3<Float>(Self.finale[0].at.x + Float.random(in: -0.025...0.025), Self.finale[0].at.y + Float.random(in: -0.015...0.015), 0.01)
            if age > nextPuff {
                nextPuff = age + 0.8
                blasts.billow(at: hole + SIMD3<Float>(0, 0.02, 0), color: Self.smoke, size: 0.3, rising: 0.075, life: 3.6)
            }
            if since < Self.burning, age > nextFlame {
                nextFlame = age + 0.3
                blasts.burn(at: hole, size: Float.random(in: 0.045...0.08))
            }
        }
        if struck, !down, since > Self.hit.after, since < 9, age > nextPuff {
            nextPuff = age + 0.8
            blasts.billow(at: SIMD3<Float>(Self.hit.at.x, Self.hit.at.y + 0.015, 0.01), color: Self.smoke, size: 0.16, rising: 0.06, life: 3)
        }
        blasts.update(dt: dt * Self.pace)
    }
}
