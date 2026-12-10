import Foundation
import RealityKit
import UIKit
import simd

/// Your hand of cards on your left forearm. Raise the arm in front of you and the four cards
/// stand in a row above it, facing you, with your energy under them; pinch one off with your
/// right hand and drop it on the board. Lower the arm and they fold away into the gauntlet's
/// wrist screen, which always shows which of your four you can afford. Without hand tracking
/// (or with Settings > Cards on your arm off) the cards stay on the tray past your edge of the board.
@MainActor
final class ArmDeck {
    /// The arm is up and in view: the cards are on it.
    var raised = false
    /// How long the arm has been in (or out of) the pose, for a steady show and hide.
    var pending: Float = 0
    /// Where the row of cards sits (world), the direction it runs, and the eye it faces.
    var center = SIMD3<Float>.zero
    var along = SIMD3<Float>(1, 0, 0)
    var eye = SIMD3<Float>.zero
    /// The gauntlet: armour on the forearm and the wrist screen with a light for each card.
    var gauntlet: Entity?
    var pips: [ModelEntity] = []
    var pipLook = ""
}

extension Tuning {
    /// Metres between cards on the arm, and how high the row stands above the forearm.
    static let armCardSpacing: Float = 0.068
    static let armLift: Float = 0.095
    /// The arm has to be up this long to bring the cards out, and down this long to fold them.
    static let armShowDelay: Float = 0.12
    static let armHideDelay: Float = 0.45
    /// How far off where you're looking the arm can be (degrees), and still count as raised.
    static let armViewAngle: Float = 50
    /// A card's size on the arm, in metres across, whatever the board's scale.
    static let armCardWorldScale: Float = 1.0
    /// The energy bar on the arm, as a share of its size by the board (it's a hand's width there).
    static let armTrayWorldScale: Float = 0.3
}

extension GameController {
    /// The cards ride on your arm this fight (rather than the tray).
    var armDeckActive: Bool {
        cardsOnArm && tracking.handTrackingAvailable && phase == .battle && result == nil
    }

    /// The cards are up on your arm right now.
    var cardsUpOnArm: Bool { armDeckActive && armDeck.raised }

    /// Where you sit, a little behind your edge of the board at head height: the eye the cards
    /// face when ARKit gives no head pose.
    var seatEye: SIMD3<Float> {
        let s = max(boardScale, 0.01)
        let seat = SIMD3<Float>(0, 0.38 / s, Layout.halfDepth + 0.42 / s)
        return board?.convert(position: seat, to: nil) ?? seat
    }

    /// Follows the left forearm: decides whether it's raised and where the cards stand.
    func updateArmDeck(dt: Float) {
        guard armDeckActive, let board, let pose = tracking.leftHand else {
            armDeck.pending = 0
            if armDeck.raised { armDeck.raised = false }
            armDeck.gauntlet?.isEnabled = false
            return
        }
        let (eye, look) = viewer()
        let hand = simd_normalize(pose.middleKnuckle - pose.wrist)
        let elbow = pose.forearm ?? (pose.wrist - hand * 0.24)
        let mid = (pose.wrist + elbow) * 0.5
        let tableCenter = board.convert(position: .zero, to: nil)
        let toArm = mid - eye
        let distance = simd_length(toArm)
        let inView = distance > 0.1 && simd_dot(toArm / distance, look) > cos(Tuning.armViewAngle * .pi / 180)
        let lifted = mid.y > tableCenter.y + 0.06
        let up = inView && lifted && distance < 0.8
        // A steady show and hide: a glance away doesn't drop your cards.
        if up != armDeck.raised {
            armDeck.pending += dt
            if armDeck.pending >= (up ? Tuning.armShowDelay : Tuning.armHideDelay) {
                armDeck.raised = up
                armDeck.pending = 0
                play(up ? .cardLift : .whoosh, at: local(pose.wrist))
            }
        } else {
            armDeck.pending = 0
        }
        // The row: above the forearm, leaning toward you, running elbow to wrist across your view.
        let toEye = simd_normalize(eye - mid)
        var along = pose.wrist - elbow
        along -= toEye * simd_dot(along, toEye)
        along = simd_length(along) > 1e-4 ? simd_normalize(along) : SIMD3<Float>(1, 0, 0)
        armDeck.along = along
        armDeck.eye = eye
        armDeck.center = mid + SIMD3<Float>(0, Tuning.armLift, 0) + toEye * 0.03
        drawGauntlet(wrist: pose.wrist, elbow: elbow, eye: eye)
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

    /// Slot `i`'s spot on the arm and its turn to face you (board space), or nil off the arm.
    func armSpot(_ i: Int) -> (position: SIMD3<Float>, orientation: simd_quatf, scale: Float)? {
        guard cardsUpOnArm else { return nil }
        let world = armDeck.center + armDeck.along * (Float(i) - 1.5) * Tuning.armCardSpacing
        let p = local(world)
        return (p, cardFacing(from: p, eye: local(armDeck.eye)), Tuning.armCardWorldScale / max(boardScale, 0.01))
    }

    /// The next card, smaller, past the wrist end of the row.
    func armNextSpot() -> (position: SIMD3<Float>, orientation: simd_quatf, scale: Float)? {
        guard cardsUpOnArm else { return nil }
        let world = armDeck.center + armDeck.along * 2.35 * Tuning.armCardSpacing - SIMD3<Float>(0, 0.012, 0)
        let p = local(world)
        return (p, cardFacing(from: p, eye: local(armDeck.eye)), Tuning.armCardWorldScale * 0.58 / max(boardScale, 0.01))
    }

    /// Where the energy bar sits on the arm (board space): under the row, facing you.
    func armTraySpot() -> (position: SIMD3<Float>, orientation: simd_quatf, scale: Float)? {
        guard cardsUpOnArm else { return nil }
        let world = armDeck.center - SIMD3<Float>(0, 0.052, 0) + simd_normalize(armDeck.eye - armDeck.center) * 0.01
        let p = local(world)
        return (p, turnToward(from: p, eye: local(armDeck.eye)), Tuning.armTrayWorldScale / max(boardScale, 0.01))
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

    // MARK: - The gauntlet

    /// Armour along the left forearm, a cyan seam and a magenta stripe, and the wrist screen
    /// with a light for each of your four cards (lit when you can afford it).
    private func drawGauntlet(wrist: SIMD3<Float>, elbow: SIMD3<Float>, eye: SIMD3<Float>) {
        let g = gauntletRoot()
        g.isEnabled = true
        // Its frame: x along the forearm, y toward your eyes, so its face is always the one you see.
        let length = max(simd_length(wrist - elbow), 0.12)
        let x = simd_normalize(wrist - elbow)
        var y = eye - (wrist + elbow) * 0.5
        y -= x * simd_dot(y, x)
        y = simd_length(y) > 1e-4 ? simd_normalize(y) : SIMD3<Float>(0, 1, 0)
        let z = simd_cross(x, y)
        g.orientation = basisRotation(x: x, y: y, z: z)
        g.position = (wrist + elbow) * 0.5 + y * Tuning.gloveLift
        g.scale = SIMD3<Float>(length / 0.24, 1, 1)
        // The screen's lights: one per hand slot, lit when you can afford that card.
        let look = (0..<4).map { i -> String in
            guard let kind = hand[i] else { return "0" }
            return energy >= Float(kind.cost) - 0.001 ? "2" : "1"
        }.joined()
        if look != armDeck.pipLook {
            armDeck.pipLook = look
            for (i, pip) in armDeck.pips.enumerated() {
                let state = look[look.index(look.startIndex, offsetBy: i)]
                pip.model?.materials = [Models.glow(Palette.cyan, opacity: state == "2" ? 1 : state == "1" ? 0.3 : 0.08)]
            }
        }
    }

    private func gauntletRoot() -> Entity {
        if let g = armDeck.gauntlet, g.parent === root { return g }
        let g = Entity()
        g.name = "gauntlet"
        // Built 24 cm long along x (wrist at +x), its face toward +y; stretched to your forearm.
        let armor = Models.metal(UIColor(red: 0.26, green: 0.28, blue: 0.34, alpha: 1), roughness: 0.28, metallic: 0.85)
        let dark = Models.metal(UIColor(red: 0.08, green: 0.09, blue: 0.12, alpha: 1), roughness: 0.4, metallic: 0.6)
        // Two armour plates, each framed by thin neon edges so they read as lit gear, not slabs.
        for (x, length, width) in [(Float(-0.055), Float(0.1), Float(0.05)), (0.025, 0.05, 0.046)] {
            Models.add(g, Models.box(1, 1, 1, corner: 0.002), armor, at: SIMD3<Float>(x, 0, 0), scale: SIMD3<Float>(length, 0.008, width))
            for side: Float in [-1, 1] {
                Models.add(g, Models.box(1, 1, 1), Models.glow(Palette.cyan, opacity: 0.85),
                           at: SIMD3<Float>(x, 0.0042, side * (width / 2 - 0.0015)), scale: SIMD3<Float>(length - 0.004, 0.001, 0.0012))
            }
        }
        // The neon: a cyan seam along the arm and a magenta stripe near the elbow.
        Models.add(g, Models.box(1, 1, 1), Models.glow(Palette.cyan), at: SIMD3<Float>(-0.03, 0.0045, -0.018), scale: SIMD3<Float>(0.15, 0.0012, 0.0018))
        Models.add(g, Models.box(1, 1, 1), Models.glow(Palette.magenta), at: SIMD3<Float>(-0.075, 0.0045, 0.012), scale: SIMD3<Float>(0.05, 0.0012, 0.003))
        // The wrist screen, and its four lights.
        Models.add(g, Models.box(1, 1, 1, corner: 0.002), dark, at: SIMD3<Float>(0.08, 0.001, 0), scale: SIMD3<Float>(0.05, 0.01, 0.036))
        Models.add(g, Models.box(1, 1, 1), Models.glow(Palette.cyan, opacity: 0.6), at: SIMD3<Float>(0.08, 0.0062, 0.0165), scale: SIMD3<Float>(0.05, 0.0008, 0.0012))
        armDeck.pips = (0..<4).map { i in
            Models.add(g, Models.box(1, 1, 1), Models.glow(Palette.cyan, opacity: 0.3),
                       at: SIMD3<Float>(0.064 + Float(i) * 0.0105, 0.0062, -0.002), scale: SIMD3<Float>(0.008, 0.0008, 0.016))
        }
        armDeck.pipLook = ""
        root.addChild(g)
        armDeck.gauntlet = g
        return g
    }
}
