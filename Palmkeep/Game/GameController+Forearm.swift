import Foundation
import RealityKit
import simd

/// The arm deck (optional: Settings > Cards on your arm). Raise either forearm across your view,
/// like checking a watch, and your four cards hop off the tray to a row above it, facing you, with
/// your energy under them; pinch one off with your other hand and drop it on the board. The row stands
/// still: a trembling arm or a glance away doesn't move it, and while your other hand is at it, or has a
/// card, nothing does. Lower the arm and they hop back to the tray: they're always out somewhere.
@MainActor
final class ArmDeck {
    /// The cards are on an arm, and which.
    var raised = false
    var onLeft = true
    /// How long the arm has been up (or down), for a steady show and hide.
    var pending: Float = 0
    /// Where the middle of the row sits, the eye it faces, and the way it runs: your left to your right (world).
    var row = Steady()
    var viewer = Steady()
    var along = SIMD3<Float>(1, 0, 0)
    var center: SIMD3<Float> { row.at }
    var eye: SIMD3<Float> { viewer.at }
    /// The card your other hand is about to take.
    var near: Int?
}

/// A point that goes after another without its trembling: it stays where it is until the other is `slack` away, then
/// glides all the way there.
struct Steady {
    private(set) var at: SIMD3<Float>
    private var gliding = false

    init(_ at: SIMD3<Float> = .zero) { self.at = at }

    mutating func follow(_ goal: SIMD3<Float>, slack: Float, dt: Float) {
        let off = simd_distance(goal, at)
        if off > slack { gliding = true } else if off < slack * 0.2 { gliding = false }
        if gliding { at += (goal - at) * (1 - exp(-Tuning.armGlide * dt)) }
    }
}

/// A card off your arm in the fingers that took it: right at it, or from afar while you looked at it. It goes where they
/// go until they open.
struct CardCarry {
    let slot: Int
    let hand: Int
    /// The fingers, steadied, and from there to the card (world).
    var fingers: SIMD3<Float>
    let offset: SIMD3<Float>
    /// Seconds since ARKit last saw them.
    var unseen: Float = 0
}

extension Tuning {
    /// Metres between cards on the arm, and how high the row stands above the forearm.
    static let armCardSpacing: Float = 0.058
    static let armLift: Float = 0.095
    /// The arm has to be up this long to bring the cards over, and down this long to send them back. (Out of ARKit's
    /// sight, behind your other hand perhaps, a little longer.)
    static let armShowDelay: Float = 0.15
    static let armHideDelay: Float = 0.5
    static let armLostDelay: Float = 1.2
    /// How far the arm, or your head, moves before the row follows (metres), and how quickly it does.
    static let armSlack: Float = 0.025
    static let armEyeSlack: Float = 0.06
    static let armGlide: Float = 10
    /// The other hand this near the row holds it still, to pinch a card.
    static let armFreeze: Float = 0.16
    /// A card let go this near its place in the row goes back to it.
    static let armReturn: Float = 0.07
    /// A card whose hand has been out of sight this long goes back.
    static let carryUnseen: Float = 0.6
    /// The cards' size on the arm in metres across, the next card's share of it, and the energy
    /// bar's share of its size by the board (it's a hand's width there): the board's scale is out of it.
    static let armCardScale: Float = 0.85
    static let nextCardScale: Float = 0.58
    static let armTrayScale: Float = 0.3
}

/// Where a card, or the energy bar, stands (board space).
struct CardPose {
    var position: SIMD3<Float>
    var orientation: simd_quatf
    var scale: Float
}

extension GameController {
    /// Raising an arm brings the cards over to it.
    var armDeckActive: Bool {
        cardsOnArm && tracking.handTrackingAvailable && phase == .battle && result == nil
    }

    /// Where you sit, a little behind your edge of the board at head height: the eye the cards
    /// face when ARKit gives no head pose.
    var seatEye: SIMD3<Float> {
        let s = max(boardScale, 0.01)
        let seat = SIMD3<Float>(0, 0.38 / s, Layout.halfDepth + 0.42 / s)
        return board?.convert(position: seat, to: root) ?? seat
    }

    /// Your eye and where you're looking (world): the head pose if ARKit has it, else from your
    /// seat toward the board.
    func viewer() -> (eye: SIMD3<Float>, look: SIMD3<Float>) {
        if let head = tracking.devicePose() {
            let z = SIMD3<Float>(head.columns.2.x, head.columns.2.y, head.columns.2.z)
            return (head.translation, -simd_normalize(z))
        }
        let eye = seatEye
        let center = board?.convert(position: .zero, to: root) ?? .zero
        return (eye, simd_normalize(center - eye))
    }

    /// Watches both forearms: whether one is up, and where the cards stand over it.
    func updateArmDeck(dt: Float) {
        guard armDeckActive, let board else {
            armDeck.raised = false
            armDeck.pending = 0
            armDeck.near = nil
            return
        }
        // Your other hand is at the row, or has a card off it: it stays as it is, whatever the arm does.
        let kept = armDeck.raised
        if kept, cards.contains(where: { $0?.carried != nil && $0?.offArm == true })
            || handPose(freeHand).map({ gapToRow($0.pinchPoint) < Tuning.armFreeze }) ?? false {
            armDeck.pending = 0
            return
        }
        let (eye, look) = viewer()
        let deckY = board.position(relativeTo: root).y
        // The arm that has the cards keeps them, wherever you look; and once up, it can sag a little.
        let arms = [(left: true, pose: tracking.leftHand), (left: false, pose: tracking.rightHand)]
        var up: (left: Bool, mid: SIMD3<Float>)?
        for arm in arms where up == nil && (!kept || arm.left == armDeck.onLeft) {
            guard let pose = arm.pose else { continue }
            let elbow = pose.forearm ?? (pose.wrist - simd_normalize(pose.middleKnuckle - pose.wrist) * 0.24)
            let mid = (pose.wrist + elbow) * 0.5
            let away = simd_distance(mid, eye), there = (mid - eye) / away
            guard away > 0.15, away < (kept ? 0.85 : 0.7), mid.y > deckY + (kept ? 0.04 : 0.08),
                  kept || simd_dot(there, look) > 0.79,
                  abs(simd_dot(simd_normalize(pose.wrist - elbow), kept ? there : look)) < (kept ? 0.72 : 0.6) else { continue }
            up = (arm.left, mid)
        }
        // A steady show and hide: an arm passing by does nothing, a glance away doesn't lose them.
        if (up != nil) != armDeck.raised {
            armDeck.pending += dt
            let seen = handPose(1 - freeHand) != nil
            if armDeck.pending >= (up != nil ? Tuning.armShowDelay : seen ? Tuning.armHideDelay : Tuning.armLostDelay) {
                armDeck.raised = up != nil
                armDeck.onLeft = up?.left ?? armDeck.onLeft
                armDeck.pending = 0
                armDeck.near = nil
                play(up != nil ? .cardLift : .whoosh, at: GameController.cardHome(1))
            }
        } else {
            armDeck.pending = 0
        }
        guard armDeck.raised, let up else { return }
        if kept { armDeck.viewer.follow(eye, slack: Tuning.armEyeSlack, dt: dt) } else { armDeck.viewer = Steady(eye) }
        let spot = up.mid + SIMD3<Float>(0, Tuning.armLift, 0) + simd_normalize(armDeck.eye - up.mid) * 0.02
        if kept { armDeck.row.follow(spot, slack: Tuning.armSlack, dt: dt) } else { armDeck.row = Steady(spot) }
        let across = simd_cross(SIMD3<Float>(0, 1, 0), armDeck.eye - armDeck.center)
        armDeck.along = simd_length(across) > 1e-3 ? simd_normalize(across) : SIMD3<Float>(1, 0, 0)
    }

    /// The hand that isn't under the cards.
    var freeHand: Int { armDeck.onLeft ? 1 : 0 }

    /// How far a point is from the line the cards on your arm stand along (world).
    private func gapToRow(_ p: SIMD3<Float>) -> Float {
        let out = p - armDeck.center, half = 1.5 * Tuning.armCardSpacing
        return simd_length(out - armDeck.along * min(max(simd_dot(out, armDeck.along), -half), half))
    }

    // MARK: - Taking a card off it

    /// Your other hand at the cards on your arm: the one it's about to take, and the one it has, all the way to the board.
    /// (The system's own drag starts a centimetre late and loses its way when your hands cross.)
    func carryCards(dt: Float) {
        if carry != nil { return carryOn(dt: dt) }
        armDeck.near = nil
        let i = freeHand
        guard armDeck.raised, let pose = handPose(i), !isJammed(i), !isSlinging(i),
              !cards.contains(where: { $0?.carried != nil }) else { return }
        armDeck.near = card(at: pose.pinchPoint)
        if let near = armDeck.near, hands[i].change == .closed { take(near, with: i) }
    }

    /// The card at those fingertips (the scene's), a little beyond its edges too.
    private func card(at p: SIMD3<Float>) -> Int? {
        cards.enumerated().compactMap { i, slot -> (slot: Int, off: Float)? in
            guard let q = slot?.root.convert(position: p, from: nil),
                  abs(q.x) < 0.042, abs(q.z) < 0.056, abs(q.y) < 0.04 else { return nil }
            return (i, simd_length(q))
        }.min { $0.off < $1.off }?.slot
    }

    /// Those fingers have that card, from now until they open.
    func take(_ i: Int, with hand: Int) {
        guard let slot = cards[i], let pose = handPose(hand) else { return }
        let at = slot.root.position(relativeTo: nil)
        dragCard(i, to: inRoom(at))
        guard slot.carried != nil else { return }
        carryingHand = hand
        armDeck.near = nil
        carry = CardCarry(slot: i, hand: hand, fingers: pose.pinchPoint, offset: at - pose.pinchPoint)
    }

    private func carryOn(dt: Float) {
        guard var held = carry else { return }
        // It's been put back: the fight's over, or there's a crawler on that hand.
        guard activeSlot == held.slot, cards[held.slot]?.carried != nil else {
            carry = nil
            return
        }
        guard let pose = handPose(held.hand) else {
            held.unseen += dt
            carry = held
            if held.unseen > Tuning.carryUnseen { cancelDrag() }
            return
        }
        // (Straight to where they've come back into sight.)
        held.fingers = lerp(held.fingers, pose.pinchPoint, held.unseen > 0 ? 1 : 1 - exp(-30 * dt))
        held.unseen = 0
        carry = held
        // The fingertips part as they let go: it stays where it was.
        if !hands[held.hand].pinch.isOpening { dragCard(held.slot, to: inRoom(held.fingers + held.offset)) }
        if hands[held.hand].change == .opened { letGoOfCard() }
    }

    /// The cards that follow your hands and not the board: the ones on your arm, and one that's been taken off it.
    var cardsInHand: [Entity] {
        guard armDeck.raised || carry != nil else { return [] }
        let held = cards.enumerated().compactMap { i, slot in slot.flatMap { ($0.carried == nil ? armDeck.raised : carry?.slot == i) ? $0.root : nil } }
        return armDeck.raised ? held + [nextCardEntity].compactMap { $0 } : held
    }

    /// They've opened: it lands, or goes back to your arm.
    func letGoOfCard() {
        guard let held = carry else { return }
        carry = nil
        carryEnded = clock
        dropCard(held.slot)
    }

    /// The system's drag on a card, for the ones on your arm. True: it's dealt with here.
    func takesDrag(on i: Int) -> Bool {
        if carry != nil || clock - carryEnded < 0.3 { return true }
        guard armDeck.raised, activeSlot != i || cards[i]?.carried == nil, let hand = pinchingHand else { return false }
        // Looked at and pinched from afar. (The raised hand's own fingers touching is no pinch.)
        if hand == freeHand { take(i, with: hand) }
        return true
    }

    /// Where slot `i`'s card stands: over the raised arm, or on the tray.
    func cardPose(_ i: Int) -> CardPose {
        guard armDeck.raised else {
            return CardPose(position: GameController.cardHome(i), orientation: GameController.cardTilt, scale: 1)
        }
        return onArm((Float(i) - 1.5) * Tuning.armCardSpacing, below: 0, scale: Tuning.armCardScale)
    }

    /// The next card, smaller, past the right end of the row.
    var nextCardPose: CardPose {
        guard armDeck.raised else {
            return CardPose(position: SIMD3<Float>(2.5 * Layout.cardSpacing + 0.004, Layout.trayY - 0.012, Layout.trayZ + 0.012),
                            orientation: GameController.cardTilt, scale: Tuning.nextCardScale)
        }
        return onArm(2.35 * Tuning.armCardSpacing, below: 0.012, scale: Tuning.armCardScale * Tuning.nextCardScale)
    }

    private func onArm(_ x: Float, below: Float, scale: Float) -> CardPose {
        let p = seen(armDeck.center + armDeck.along * x - SIMD3<Float>(0, below, 0))
        // All at one tilt: turned to you one by one, they're a loose handful.
        return CardPose(position: p, orientation: cardFacing(from: seen(armDeck.center), eye: seen(armDeck.eye)), scale: scale * realMetre)
    }

    /// Where the energy bar sits when the cards are on your arm: under the row, facing you.
    var armTrayPose: CardPose? {
        guard armDeck.raised else { return nil }
        let p = seen(armDeck.center - SIMD3<Float>(0, 0.058, 0) + simd_normalize(armDeck.eye - armDeck.center) * 0.01)
        return CardPose(position: p, orientation: turnToward(from: seen(armDeck.center), eye: seen(armDeck.eye)), scale: Tuning.armTrayScale * realMetre)
    }

    /// Energy you've won: yours at once, and a dart for each point flies to your bar.
    func winEnergy(_ points: Float, from p: SIMD3<Float>) {
        energy = min(Tuning.maxEnergy, energy + points)
        energyShown = Double(energy)
        effects.darts(Int(points), from: p, to: armTrayPose?.position ?? Layout.energyBar, color: Palette.cyan)
    }

    /// The turn that shows a card (its face is +y, its top edge -z) to `eye`, top edge up.
    func cardFacing(from p: SIMD3<Float>, eye: SIMD3<Float>) -> simd_quatf {
        var y = eye - p
        guard simd_length(y) > 1e-4 else { return GameController.cardTilt }
        y = simd_normalize(y)
        var top = SIMD3<Float>(0, 1, 0) - y * y.y
        if simd_length(top) < 1e-4 { top = SIMD3<Float>(0, 0, -1) }
        top = simd_normalize(top)
        let z = -top
        let x = simd_cross(y, z)
        return basisRotation(x: x, y: y, z: z)
    }

    /// The turn that points a panel's face (+z) at `eye`, kept upright.
    func turnToward(from p: SIMD3<Float>, eye: SIMD3<Float>) -> simd_quatf {
        var z = eye - p
        guard simd_length(z) > 1e-4 else { return simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0)) }
        z = simd_normalize(z)
        var x = simd_cross(SIMD3<Float>(0, 1, 0), z)
        if simd_length(x) < 1e-4 { x = SIMD3<Float>(1, 0, 0) }
        x = simd_normalize(x)
        let y = simd_cross(z, x)
        return basisRotation(x: x, y: y, z: z)
    }
}
