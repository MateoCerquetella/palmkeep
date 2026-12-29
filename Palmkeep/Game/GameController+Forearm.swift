import Foundation
import simd

/// The arm deck (optional: Settings > Cards on your arm). Raise either forearm across your view,
/// like checking a watch, and your four cards hop off the tray to a row above it, facing you, with
/// your energy under them; pinch one off with your other hand and drop it on the board. Lower the
/// arm and they hop back to the tray: they're always out somewhere.
@MainActor
final class ArmDeck {
    /// The cards are on an arm, and which.
    var raised = false
    var onLeft = true
    /// How long the arm has been up (or down), for a steady show and hide.
    var pending: Float = 0
    /// Where the row of cards sits, the way it runs (your left to your right), and the eye it faces (world).
    var center = SIMD3<Float>.zero
    var along = SIMD3<Float>(1, 0, 0)
    var eye = SIMD3<Float>.zero
}

extension Tuning {
    /// Metres between cards on the arm, and how high the row stands above the forearm.
    static let armCardSpacing: Float = 0.068
    static let armLift: Float = 0.11
    /// The arm has to be up this long to bring the cards over, and down this long to send them back.
    static let armShowDelay: Float = 0.15
    static let armHideDelay: Float = 0.5
    /// The other hand this near the row holds it still, to pinch a card.
    static let armFreeze: Float = 0.22
    /// The cards' size on the arm in metres across, the next card's share of it, and the energy
    /// bar's share of its size by the board (it's a hand's width there): the board's scale is out of it.
    static let armCardScale: Float = 1.0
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
        return board?.convert(position: seat, to: nil) ?? seat
    }

    /// Your eye and where you're looking (world): the head pose if ARKit has it, else from your
    /// seat toward the board.
    func viewer() -> (eye: SIMD3<Float>, look: SIMD3<Float>) {
        if let head = tracking.devicePose() {
            let z = SIMD3<Float>(head.columns.2.x, head.columns.2.y, head.columns.2.z)
            return (head.translation, -simd_normalize(z))
        }
        let eye = seatEye
        let center = board?.convert(position: .zero, to: nil) ?? .zero
        return (eye, simd_normalize(center - eye))
    }

    /// Watches both forearms: whether one is up, and where the cards stand over it.
    func updateArmDeck(dt: Float) {
        guard armDeckActive, let board else {
            armDeck.raised = false
            armDeck.pending = 0
            return
        }
        let (eye, look) = viewer()
        let deckY = board.position(relativeTo: nil).y
        // The arm that has the cards keeps them; and once up, it can sag a little.
        let kept = armDeck.raised
        let arms = [(left: true, pose: tracking.leftHand), (left: false, pose: tracking.rightHand)]
        var up: (left: Bool, mid: SIMD3<Float>)?
        for arm in arms where up == nil && (!kept || arm.left == armDeck.onLeft) {
            guard let pose = arm.pose else { continue }
            let elbow = pose.forearm ?? (pose.wrist - simd_normalize(pose.middleKnuckle - pose.wrist) * 0.24)
            let mid = (pose.wrist + elbow) * 0.5
            let away = simd_distance(mid, eye)
            guard away > 0.15, away < (kept ? 0.8 : 0.7), mid.y > deckY + (kept ? 0.04 : 0.08),
                  simd_dot((mid - eye) / away, look) > (kept ? 0.64 : 0.79),
                  abs(simd_dot(simd_normalize(pose.wrist - elbow), look)) < (kept ? 0.75 : 0.6) else { continue }
            up = (arm.left, mid)
        }
        // A steady show and hide: an arm passing by does nothing, a glance away doesn't lose them.
        if (up != nil) != armDeck.raised {
            armDeck.pending += dt
            if armDeck.pending >= (up != nil ? Tuning.armShowDelay : Tuning.armHideDelay) {
                armDeck.raised = up != nil
                armDeck.onLeft = up?.left ?? armDeck.onLeft
                armDeck.pending = 0
                play(up != nil ? .cardLift : .whoosh, at: GameController.cardHome(1))
            }
        } else {
            armDeck.pending = 0
        }
        guard let up else { return }
        // Reaching for a card: they hold still for you.
        if kept, let other = armDeck.onLeft ? tracking.rightHand : tracking.leftHand,
           simd_distance(other.pinchPoint, armDeck.center) < Tuning.armFreeze { return }
        let toEye = simd_normalize(eye - up.mid)
        let across = simd_cross(SIMD3<Float>(0, 1, 0), toEye)
        armDeck.along = simd_length(across) > 1e-3 ? simd_normalize(across) : SIMD3<Float>(1, 0, 0)
        armDeck.eye = eye
        armDeck.center = up.mid + SIMD3<Float>(0, Tuning.armLift, 0) + toEye * 0.02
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
        let p = local(armDeck.center + armDeck.along * x - SIMD3<Float>(0, below, 0))
        return CardPose(position: p, orientation: cardFacing(from: p, eye: local(armDeck.eye)), scale: scale / max(boardScale, 0.01))
    }

    /// Where the energy bar sits when the cards are on your arm: under the row, facing you.
    var armTrayPose: CardPose? {
        guard armDeck.raised else { return nil }
        let p = local(armDeck.center - SIMD3<Float>(0, 0.058, 0) + simd_normalize(armDeck.eye - armDeck.center) * 0.01)
        return CardPose(position: p, orientation: turnToward(from: p, eye: local(armDeck.eye)), scale: Tuning.armTrayScale / max(boardScale, 0.01))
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
