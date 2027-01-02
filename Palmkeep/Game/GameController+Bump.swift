import Foundation
import RealityKit
import simd

extension Tuning {
    /// What a fist bump is worth, once a win (scrap).
    static let bumpScrap = 15
    /// Your hand touches its fist this near to it, and only once it's been so far away: one that was lying there all along doesn't
    /// (metres).
    static let bumpReach: Float = 0.03
    static let bumpClear: Float = 0.06
    /// How fast they come back to your edge, the small ones and the big ones (board metres a second). Whoever isn't there after that
    /// many seconds stays where it is.
    static let homeSpeed: Float = 0.14
    static let homeSpeedHeavy: Float = 0.08
    static let homeTime: Float = 4.5
}

/// You've won: those of yours still standing come back to your edge and cheer, and one of them holds its fist out to yours.
struct Homecoming {
    /// That one.
    let friend: Combatant
    var time: Float = 0
    /// Its fist is out; you've bumped it.
    var waits = false, done = false
    /// Your hands that have been away from it since.
    var clear = [false, false]
    var glow: Float = 0.8
}

extension GameController {
    private static let frontRow = Layout.halfDepth - 0.024, backRow = Layout.halfDepth - 0.072
    /// On either side of your core, from the middle out. (The first is the one that wants its fist bumped.)
    private static let homes: [SIMD3<Float>] = [(0.108, frontRow), (0.155, frontRow), (0.2, frontRow), (0.125, backRow), (0.172, backRow), (0.212, backRow)]
        .flatMap { [SIMD3<Float>($0.0, 0, $0.1), SIMD3<Float>(-$0.0, 0, $0.1)] }

    /// As the results come up.
    func gatherRound() {
        let mine = combatants.filter { $0.team == .player && $0.role == .unit && $0.isAlive && $0.hackedFrom == nil && !$0.inRoom }
        func off(_ c: Combatant) -> Float { Self.homes[..<2].map { simd_distance(c.position, $0) }.min()! }
        // One with a hand to spare. Is there none left, or is it far off, then one comes out of your core.
        let near = mine.filter { $0.card == .troopers && $0.puppet != nil && off($0) < 0.35 }.min { off($0) < off($1) }
        guard let friend = near ?? spawn(.troopers, team: .player, at: Layout.coreSpot(.player) + SIMD3<Float>(0.07, 0, 0.03),
                                         cardLevel: progress.level(of: .troopers), count: 1).first else { return }
        var places = Self.homes
        /// (On Scrap Ball's field, this side of its boards.)
        func place(_ k: Int, for c: Combatant) -> SIMD3<Float> {
            let p = places.remove(at: k)
            return ball == nil ? p : BallField.inside(p - SIMD3<Float>(0, 0, 0.035), radius: c.stats.radius)
        }
        friend.home = place(friend.position.x < 0 ? 1 : 0, for: friend)
        for c in mine where c !== friend {
            guard let k = places.indices.min(by: { simd_distance(places[$0], c.position) < simd_distance(places[$1], c.position) }) else { break }
            c.home = place(k, for: c)
        }
        for c in combatants where c.home != nil {
            (c.state, c.target, c.act, c.guarding, c.waiting) = (.moving, nil, nil, false, false)
            c.stats.speed = c.stats.heavy ? Tuning.homeSpeedHeavy : Tuning.homeSpeed
        }
        Models.interactive(friend.entity, size: SIMD3<Float>(0.05, friend.height + 0.01, 0.05), center: SIMD3<Float>(0, friend.height / 2, 0))
        homecoming = Homecoming(friend: friend)
    }

    func tickHomecoming(dt: Float) {
        guard var h = homecoming else { return }
        guard phase == .results else { return homecoming = nil }
        h.time += dt
        let late = h.time > Tuning.homeTime
        for c in combatants where c.home != nil && c.isAlive {
            let home = c.home!
            if late || simd_distance(c.position.xz, home.xz) < 0.006 {
                // The one you can touch is where you can touch it, whatever was in its way.
                if c === h.friend, simd_distance(c.position, home) > 0.03 {
                    c.position = home
                    effects.beamIn(at: home, color: c.team.color)
                }
                (c.home, c.state, c.stun) = (nil, .stunned, 1000)
            } else {
                walk(c, toward: home, dt: dt)
            }
        }
        if !late { separate() }
        // They look at you, wherever you are.
        for c in combatants where c.team == .player && c.role == .unit && c.isAlive && c.home == nil { face(c, toward: effects.eye, rate: 7 * dt) }
        if !h.waits, h.friend.home == nil {
            h.waits = true
            h.friend.offersFist = true
            play(.fistOut, at: h.friend.position)
            if !Prefs.bool(Prefs.usedBump, default: false) {
                popup("FIST BUMP?", over: h.friend, tone: .gold, detail: tracking.handTrackingAvailable ? "touch its fist with yours" : "look at it and pinch", life: 6)
            }
        }
        homecoming = h
        if h.waits && !h.done { watchForBump(dt: dt) }
    }

    /// Where its fist is (board space): in front of it, as the clip has it (`bump` in tools/assets/robots_squad.py).
    func fist(of c: Combatant) -> SIMD3<Float> { c.position + c.entity.orientation.act(SIMD3<Float>(-0.006, 0.031, 0.026) * c.stats.scale) }

    private func watchForBump(dt: Float) {
        guard var h = homecoming else { return }
        let fist = fist(of: h.friend)
        h.glow -= dt
        if h.glow <= 0 {
            h.glow = 1.2
            effects.glow(at: fist, color: Palette.gold)
        }
        var touched = false
        for i in 0..<2 {
            guard let pose = handPose(i) else { continue }
            let off = (pose.touchPoints.map { simd_distance(fingertip($0).nearest(to: fist), fist) }.min() ?? 1) / realMetre
            if off > Tuning.bumpClear { h.clear[i] = true }
            if off < Tuning.bumpReach && h.clear[i] { touched = true }
        }
        homecoming = h
        if touched { bumpFists() }
    }

    /// Yours and its. (Or you looked at it and pinched.)
    func bumpFists() {
        guard phase == .results, let h = homecoming, h.waits, !h.done else { return }
        homecoming!.done = true
        let fist = fist(of: h.friend)
        h.friend.offersFist = false
        play(.bump, at: fist)
        effects.bump(at: fist)
        hitStop(0.08)
        for p in popups where p.text == "FIST BUMP?" { removePopup(p.id) }
        for c in combatants where c.team == .player && c.role == .unit && c.isAlive { c.squash = Combatant.squashTime }
        UserDefaults.standard.set(true, forKey: Prefs.usedBump)
        // (The lab pays nothing.)
        if !lab {
            progress.scrap += Tuning.bumpScrap
            if GameController.persistsProgress { progress.save() }
            result?.scrap += Tuning.bumpScrap
        }
        popup("FIST BUMP!", over: h.friend, tone: .gold, detail: lab ? nil : "+\(Tuning.bumpScrap) scrap", life: 1.8)
    }
}
