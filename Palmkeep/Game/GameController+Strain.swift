import Foundation

extension Tuning {
    /// How many pieces of effects can be out at once, and how many while the game spares the headset.
    static let effectsAtOnce = 130
    static let effectsSparing = 60
    /// How many more there can be of what makes a blast a blast: the fire in it.
    static let extraFire = 30
    /// A second in which this share of the updates came late is a slow one. This many of them in a row are too many.
    static let lateShare: Float = 0.25
    static let slowSeconds = 4
}

/// Whether the headset keeps up with the fight. (visionOS may draw only every other frame once it runs hot: Apple, "Analyzing the
/// performance of your visionOS app". Then everything judders, however little there is to draw at that moment.)
struct Strain {
    private var time: Float = 0
    private var updates = 0, late = 0, slow = 0

    /// `gap`: seconds since the last update. Once a second: whether it has been slow for too long.
    mutating func count(_ gap: Float) -> Bool? {
        time += gap
        updates += 1
        if gap > 1.5 / 90 { late += 1 }
        guard time >= 1 else { return nil }
        slow = Float(late) > Float(updates) * Tuning.lateShare ? slow + 1 : 0
        (time, updates, late) = (0, 0, 0)
        return slow >= Tuning.slowSeconds
    }
}

extension GameController {
    /// A headset that's hot, or can't keep up, has less to draw for the rest of the fight: smaller bursts, and no cars over the city.
    func watchStrain(_ gap: Float) {
        #if !targetEnvironment(simulator) // (Which is always late.)
        guard phase == .battle, !paused, !sparing, let slow = strain.count(gap), slow || isHot() else { return }
        sparing = true
        #endif
    }

    /// A new fight starts with everything, unless it's still hot.
    func resetStrain() {
        strain = Strain()
        sparing = isHot()
    }
}
