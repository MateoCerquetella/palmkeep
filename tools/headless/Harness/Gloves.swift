import Foundation
import RealityKit
import UIKit
import simd

/// The gauntlets: each part on its own bone, the back of the hand up on either hand, and lamps that say what the hand can do.
@MainActor
func gloveChecks() {
    print("Gloves")
    fitChecks()

    let w = World()
    w.setUp(level: 2)
    let g = w.game
    g.handGlowOn = true
    w.fight()
    let at = w.world(SIMD3(0, 0.05, 0.3))
    w.step(right: HandPose(flickAt: at, loaded: false).withOutline())
    guard let glove = g.gloves[1] else { return check(false, "a tracked hand wears a glove") }
    check(glove.root.isEnabled && glove.root.parent === g.worn && g.gloves[0] == nil, "a tracked hand wears a glove, the other nothing")
    check(glove.palm.name == "PalmR" && glove.fingers.map { $0.map(\.name) } == [["Thumb1", "Finger2", "Finger3"]] + Array(repeating: ["Finger1", "Finger2", "Finger3"], count: 4),
          "a right one, three bones a finger")
    check(glove.lamps.count == 6 && glove.lamps.allSatisfy { !$0.isEmpty }, "with lamps on every finger and on the hand")
    check(glove.shown.allSatisfy { $0 == Palette.cyan }, "all cyan while there's nothing to say")
    check(glove.pips.count == g.maxFlickCharges && glove.pipsLit == g.flickCharges, "a light in the tray for every flick you have")

    for _ in 0..<5 { w.step(right: HandPose(flickAt: at, loaded: true).withOutline()) }
    check(glove.shown[0] == Palette.gold && glove.shown[2] == Palette.gold && glove.shown[1] == Palette.cyan && glove.shown[5] == Palette.cyan,
          "thumb and middle finger go gold with a flick held back, and only those")
    for _ in 0..<Int(Tuning.flickChargeTime * 90 + 5) { w.step(right: HandPose(flickAt: at, loaded: true).withOutline()) }
    var flashes = Set<String>()
    for _ in 0..<40 {
        w.step(right: HandPose(flickAt: at, loaded: true).withOutline())
        flashes.insert(glove.shown[0] == Palette.magenta ? "magenta" : glove.shown[0] == Palette.white ? "white" : "other")
    }
    check(flashes == ["magenta", "white"] && glove.shown[5] == Palette.magenta, "at full charge they flash, and the whole hand is magenta (\(flashes.sorted()))")

    w.idle(1, right: HandPose(flickAt: at, loaded: false).withOutline())
    g.flickCharges = 0
    w.step(right: HandPose(flickAt: at, loaded: false).withOutline())
    check(glove.shown[0] == Palette.steel && glove.shown[2] == Palette.steel && glove.shown[1] == Palette.cyan && glove.pipsLit == 0,
          "with no flicks left the two that flick go out, and so does the tray")

    // A mission that grants more flicks: the tray makes room.
    g.flickCharges = g.maxFlickCharges
    w.step(left: HandPose(flickAt: at, loaded: false).withOutline(), right: HandPose(flickAt: at, loaded: false).withOutline())
    check(g.gloves[0]?.palm.name == "PalmL" && g.gloves[0]?.root.isEnabled == true, "your left hand gets a left one")
    let tray = glove.pips.map { $0.position(relativeTo: glove.palm).x }
    check(zip(tray, tray.dropFirst()).allSatisfy(<) && tray.allSatisfy { abs($0) < 0.022 }, "the lights stand in a row in the tray (\(tray))")

    w.step()
    check(!glove.root.isEnabled && g.gloves[0]?.root.isEnabled == false, "the gloves go when your hands do")
    g.handGlowOn = false
    w.step(right: HandPose(flickAt: at, loaded: false).withOutline())
    check(!glove.root.isEnabled, "and can be turned off in Settings")
    g.handGlowOn = true

    // A crawler gets a grip: every lamp sputters red, out of step.
    let pose = HandPose(flickAt: at, loaded: false).withOutline()
    let pack = g.sendCrawlers(1)
    for _ in 0..<900 where g.clinging(to: 1).isEmpty { w.step(right: pose) }
    if g.clinging(to: 1).isEmpty {
        check(false, "a crawler reaches the gloved hand")
    } else {
        var looks = Set<[Bool]>()
        for _ in 0..<60 where !g.clinging(to: 1).isEmpty {
            w.step(right: pose)
            looks.insert(glove.shown.map { $0 == Palette.red })
        }
        check(looks.count > 3 && glove.shown.allSatisfy { $0 == Palette.red || $0 == Palette.steel }, "a jammed hand's lamps sputter red (\(looks.count) patterns)")
        // (The model's back is 13 to 18 mm over the bones: tools/assets/own_gloves.py.)
        let worn = g.handPose(1)!, size = simd_distance(worn.indexKnuckle, worn.littleKnuckle) / GloveFit.span
        let gap = simd_distance(worn.footing(1, 0.05, round: 0).at, lerp(worn.wrist, worn.middleKnuckle, 0.05 / worn.knuckleReach(1))) / size
        check(worn.gloved && gap > 0.0135 && gap < 0.0185, "and it stands on the armour, not in it (\(gap * 1000) mm out)")
    }
    for c in pack where c.isAlive { g.kill(c, by: nil) }

    // Without the model there's nothing to wear, and your own hand gets its light back.
    Art.removeAll()
    w.step(right: HandPose(flickAt: at, loaded: false).withOutline())
    check(!g.wearsGloves && !glove.root.isEnabled, "without the model your own hands do")
    FakeArt.install()

    // Bare hands (the default): only a small light between thumb and middle finger, while loaded.
    g.handGlowOn = false
    w.idle(1.2, right: HandPose(flickAt: at, loaded: false).withOutline())
    check(g.flickTips[1]?.isEnabled != true, "a bare hand shows nothing while no flick is loaded")
    for _ in 0..<5 { w.step(right: HandPose(flickAt: at, loaded: true).withOutline()) }
    check(g.flickTips[1]?.isEnabled == true && g.flickTips[1]?.name == "flickTip-loaded", "loading a flick lights a gold spark at the fingertips")
    for _ in 0..<Int(Tuning.flickChargeTime * 90 + 5) { w.step(right: HandPose(flickAt: at, loaded: true).withOutline()) }
    check(g.flickTips[1]?.name == "flickTip-charged", "holding it turns it magenta")
    w.step()
    check(g.flickTips[1]?.isEnabled == false, "the light goes with the hand")
    UserDefaults.standard.removeObject(forKey: Prefs.handGlow)
    check(GameController(tracking: w.tracking).handGlowOn == false, "gloves are off unless you turn them on")
}

/// A hand held out flat: palm down, fingers away from you (-z), the wrist at the origin. `right`: or the same hand mirrored.
@MainActor
private func flatHand(right: Bool) -> HandPose {
    let s: Float = right ? 1 : -1
    func p(_ x: Float, _ y: Float, _ z: Float) -> SIMD3<Float> { SIMD3(s * x, y, z) / 1000 }
    var pose = HandPose(flickAt: .zero, loaded: false)
    pose.wrist = .zero
    let chains = [
        [p(0, 0, 0), p(-20, -7, -20), p(-46, -18, -53), p(-61, -23, -80), p(-70, -26, -105)],
        [p(0, 0, 0), p(-24, 2, -92), p(-24, 2, -136), p(-24, 2, -162), p(-24, 2, -186)],
        [p(-3, 4, -95), p(-3, 4, -143), p(-3, 4, -173), p(-3, 4, -198)],
        [p(16, 2.5, -89), p(16, 2.5, -134), p(16, 2.5, -162), p(16, 2.5, -187)],
        [p(0, 0, 0), p(33, -1, -78), p(33, -1, -113), p(33, -1, -134), p(33, -1, -156)],
        [p(-24, 2, -92), p(-3, 4, -95), p(16, 2.5, -89), p(33, -1, -78)],
    ]
    pose.outline = chains
    pose.indexKnuckle = chains[1][1]; pose.middleKnuckle = chains[2][0]; pose.ringKnuckle = chains[3][0]; pose.littleKnuckle = chains[4][1]
    pose.thumbTip = chains[0][4]; pose.indexTip = chains[1][4]; pose.middleTip = chains[2][3]; pose.ringTip = chains[3][3]; pose.littleTip = chains[4][4]
    pose.forearm = p(4, -6, 240)
    return pose
}

@MainActor
private func fitChecks() {
    // A part lies along -z, its back at +y.
    func ahead(_ t: Transform) -> SIMD3<Float> { t.rotation.act(SIMD3(0, 0, -1)) }
    func back(_ t: Transform) -> SIMD3<Float> { t.rotation.act(SIMD3(0, 1, 0)) }
    for right in [true, false] {
        let side = right ? "right" : "left"
        let hand = flatHand(right: right)
        guard let fit = GloveFit(hand, right: right, forearm: hand.wrist - hand.forearm!) else { return check(false, "a \(side) hand can be fitted") }
        check(back(fit.palm).y > 0.97 && ahead(fit.palm).z < -0.97, "\(side): palm down, the armour is on top and the knuckles are away from you")
        var worst: Float = 0
        for (finger, places) in fit.fingers.enumerated() {
            let chain = Array(hand.outline[finger].suffix(4))
            for (k, place) in places.enumerated() {
                let model = finger == 0 && k == 0 ? GloveFit.thumb : GloveFit.bones[k]
                worst = max(worst, simd_distance(place.translation, chain[k]), simd_distance(place.translation + ahead(place) * model * place.scale.z, chain[k + 1]))
            }
        }
        check(worst < 1e-5, "\(side): every bone starts at its joint and ends at the next (\(worst * 1000) mm off)")
        check(fit.fingers.dropFirst().joined().allSatisfy { back($0).y > 0.95 }, "\(side): the fingers' armour is on their backs")
        let out: Float = right ? -1 : 1
        check(fit.fingers[0].allSatisfy { back($0).x * out > 0.5 && back($0).y > 0.1 }, "\(side): the thumb's faces out to the side")
        check(simd_distance(fit.web.translation + ahead(fit.web) * GloveFit.webLength * fit.web.scale.z, hand.outline[0][2]) < 1e-5, "\(side): the web reaches the thumb's middle joint")
        check(ahead(fit.arm).z < -0.99 && back(fit.arm).y > 0.95 && abs(fit.arm.scale.z - 1) < 0.01, "\(side): the gauntlet runs back to the elbow")
        check(abs(fit.palm.scale.x - 1) < 0.03 && abs(fit.palm.scale.z - 1) < 0.02, "\(side): on the hand it was made for it's its own size")

        // Turned any way, it's the same glove on the same hand.
        let spin = simd_quatf(angle: 2.2, axis: simd_normalize(SIMD3(0.4, -0.7, 0.6)))
        var turned = hand
        turned.wrist = spin.act(hand.wrist)
        turned.indexKnuckle = spin.act(hand.indexKnuckle)
        turned.middleKnuckle = spin.act(hand.middleKnuckle)
        turned.littleKnuckle = spin.act(hand.littleKnuckle)
        turned.outline = hand.outline.map { $0.map(spin.act) }
        let again = GloveFit(turned, right: right, forearm: spin.act(hand.wrist - hand.forearm!))
        let backs = zip(fit.fingers.joined(), again?.fingers.joined().map { $0 } ?? []).map { simd_distance(spin.act(back($0)), back($1)) }
        check(backs.count == 15 && backs.allSatisfy { $0 < 1e-3 }, "\(side): and turns with the hand, never round a finger (\(backs.max() ?? 9))")
    }
    // A fist: a finger's armour goes round with it, from the back of the hand to the front of the knuckles.
    var fist = flatHand(right: true)
    let knuckle = fist.middleKnuckle
    fist.outline[2] = [knuckle, knuckle + SIMD3(0, -0.044, -0.006), knuckle + SIMD3(0, -0.044, 0.022), knuckle + SIMD3(0, -0.024, 0.030)]
    if let fit = GloveFit(fist, right: true) {
        check(back(fit.fingers[2][0]).z < -0.9 && back(fit.fingers[2][1]).y < -0.9, "in a fist the armour faces out")
        check(ahead(fit.arm).z < -0.97, "with no elbow in sight the gauntlet lies in line with the hand")
    } else {
        check(false, "a fist can be fitted")
    }
    // ARKit loses the elbow now and then: bent right back over the hand is not a place for it.
    let hand = flatHand(right: true)
    check((GloveFit(hand, right: true, forearm: SIMD3(0, 0, 0.24)).map { ahead($0.arm).z } ?? 0) < -0.97, "an elbow in front of the hand is ignored")
    var gone = hand
    gone.outline = []
    check(GloveFit(gone, right: true) == nil, "and a hand without its joints isn't dressed")
}
