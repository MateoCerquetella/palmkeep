import Foundation
import RealityKit
import simd

/// A star you've just won, on its way from what you brought down to its place on the scoreboard.
struct StarFlight {
    let star: Entity
    let from: SIMD3<Float>
    /// Which of the three it is.
    let place: Int
    /// Seconds since it came out of the blast. (Less than none: it's waiting for its turn.)
    var age: Float
}

extension Tuning {
    /// It rises out of the fire and turns there, for you to see, and then it's off.
    static let starRise: Float = 0.6
    static let starFlight: Float = 0.6
    static let starLift: Float = 0.05
}

/// The big moments: what you've won flies to the scoreboard, and the word for it stands over that, clear of the fight. All on the
/// real clock, whatever slow motion is up to.
extension GameController {
    /// The scoreboard, over their edge of the board: where its lower edge hangs, before `panelTurn`.
    static let scoreboardFoot = SIMD3<Float>(0, 0.169, -Layout.halfDepth - 0.03)

    /// How much of it there is above that edge, in points: the clock, a boss's bar with the room under it, and an event's line.
    private var scoreboardTop: Float { 112 + scoreboardExtra }
    private var scoreboardExtra: Float { (bossUp == nil ? 0 : 140) + (eventLine == nil ? 0 : 56) }

    /// Says something big, over the scoreboard.
    func headline(_ text: String, tone: Popup.Tone, detail: String? = nil, life: Float) {
        let over: Float = detail == nil ? 72 : 92
        let id = popup(text, at: headlineSpot(over), style: .headline, tone: tone, detail: detail, life: life)
        popupAnchors[id]?.over = over
    }

    func headlineSpot(_ over: Float) -> SIMD3<Float> { Self.scoreboardFoot + SIMD3<Float>(0, (scoreboardTop + over) / 1360, 0.01) }

    /// Where your `i`th star goes, in front of the scoreboard's.
    func starSpot(_ i: Int) -> SIMD3<Float> {
        let half = Self.scoreboardHeight / 2
        let middle = mounted["scoreboard"]?.position ?? Self.scoreboardFoot + SIMD3<Float>(0, half / 1360, 0)
        return middle + panelTurn.act(SIMD3<Float>(Float(i - 1) * 47 - 242, 71 + scoreboardExtra - half, 6) / 1360)
    }

    func sendStar(_ place: Int, from p: SIMD3<Float>, after wait: Float = 0) {
        guard let board else { return }
        let star = Self.trophyStar(lit: true)
        star.name = "flyingStar"
        star.position = p
        star.scale = .zero
        board.addChild(star)
        starFlights.append(StarFlight(star: star, from: p, place: place, age: -wait))
    }

    func tickStars(dt: Float) {
        guard !starFlights.isEmpty else { return }
        for k in starFlights.indices {
            starFlights[k].age += dt
            let flight = starFlights[k], age = flight.age
            guard age > 0 else { continue }
            let top = flight.from + SIMD3<Float>(0, Tuning.starLift, 0)
            // It springs open, a turn and a half as it does.
            let open = 1 - exp(-age * 8) * cos(age * 15)
            flight.star.orientation = simd_quatf(angle: 3 * .pi * exp(-age * 4) + 0.25 * sin(age * 5), axis: SIMD3<Float>(0, 1, 0))
            guard age > Tuning.starRise else {
                flight.star.position = lerp(flight.from, top, 1 - exp(-6 * age))
                flight.star.scale = SIMD3<Float>(repeating: open)
                continue
            }
            // Off slowly, there fast, in an arc toward you.
            let k = min((age - Tuning.starRise) / Tuning.starFlight, 1), gone = k * k * (1.6 - 0.6 * k)
            let last = flight.star.position
            let p = lerp(top, starSpot(flight.place), gone) + SIMD3<Float>(0, 0.02, 0.05) * sin(gone * .pi)
            flight.star.position = p
            flight.star.scale = SIMD3<Float>(repeating: 1 - 0.55 * gone)
            if dt > 0, beats(Effects.streaksPerSecond, age, dt) { effects.streak(at: p, velocity: (p - last) / dt, color: Palette.gold, width: 0.03) }
            if k >= 1 { landStar(flight) }
        }
        starFlights.removeAll { $0.star.parent == nil }
    }

    private func landStar(_ flight: StarFlight) {
        flight.star.removeFromParent()
        starsShown = max(starsShown, flight.place + 1)
        let p = starSpot(flight.place)
        effects.sparks(at: p, color: Palette.gold, count: 10, speed: 0.2, size: 0.0018)
        effects.glow(at: p, color: Palette.gold)
        play(.star, at: p)
    }

    /// Whatever's still on its way is there.
    func clearStars() {
        starFlights.forEach { $0.star.removeFromParent() }
        starFlights.removeAll()
        if starsShown != playerStars { starsShown = playerStars }
    }

    /// It's decided: what only mattered while it wasn't goes from the board, so there's nothing on it but who won.
    func clearTheAir() {
        for c in combatants {
            if c.isBoss { dropTrick(c) }
            c.shield = false
            c.shieldBubble?.removeFromParent()
            c.shieldBubble = nil
        }
        pendingSpells.removeAll()
        clearPods()
        lowerSight()
    }
}
