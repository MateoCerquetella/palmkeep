import Foundation
import RealityKit
import UIKit
import simd

/// A gauntlet worn on one of your hands: the parts of one model (`tools/assets/own_gloves.py`), each hung on a joint and stretched
/// to your own bones. Its lamps say what that hand can do: gold with a flick held back, flashing magenta at full charge, out with no
/// flicks left, sputtering red while a crawler jams it.
@MainActor
final class Glove {
    /// A surface that lights up: whose, which of its materials, and the picture its light is in (tools/assets/lamps.py).
    struct Lamp {
        let entity: Entity
        let slot: Int
        let picture: TextureResource?
    }

    let root = Entity()
    /// Three a finger, from the hand out; the thumb's first.
    let fingers: [[Entity]]
    let palm: Entity
    let web: Entity
    let arm: Entity
    /// By finger (the thumb is 0), then the rest of the hand's.
    let lamps: [[Lamp]]
    /// A light for every flick, in the tray behind the knuckles.
    var pips: [ModelEntity] = []
    /// From the elbow to the wrist, calmed down: ARKit guesses at an elbow it can't see.
    fileprivate var forearm: SIMD3<Float>?
    /// The colours showing now, so a material only changes when its colour does.
    fileprivate(set) var shown: [UIColor?] = Array(repeating: nil, count: 6)
    fileprivate(set) var pipsLit = -1

    /// Nil without the model: your own hand will do.
    init?(right: Bool) {
        guard let art = Art.instance("Glove", shadows: false) else { return nil }
        func part(_ name: String) -> Entity? { Models.piece(name, of: art) }
        var fingers: [[Entity]] = []
        for finger in 0..<5 {
            let bones = [finger == 0 ? "Thumb1" : "Finger1", "Finger2", "Finger3"].compactMap(part)
            guard bones.count == 3 else { return nil }
            fingers.append(bones)
        }
        guard let palm = part(right ? "PalmR" : "PalmL"), let web = part("Web"), let arm = part("Arm") else { return nil }
        self.fingers = fingers
        self.palm = palm
        self.web = web
        self.arm = arm
        lamps = fingers.map { $0.flatMap(Self.lamps) } + [[palm, web, arm].flatMap(Self.lamps)]
        root.name = "glove"
        for part in fingers.joined() { root.addChild(part) }
        for part in [palm, web, arm] { root.addChild(part) }
    }

    /// The lamps are the only saturated colour in the file, like the robots' eyes.
    private static func lamps(in entity: Entity) -> [Lamp] {
        var found: [Lamp] = []
        if let model = entity.components[ModelComponent.self] {
            for (slot, material) in model.materials.enumerated() where Art.isAccent(material) {
                found.append(Lamp(entity: entity, slot: slot, picture: (material as? PhysicallyBasedMaterial)?.emissiveColor.texture?.resource))
            }
        }
        for child in entity.children { found += lamps(in: child) }
        return found
    }

    /// Lights one finger's lamps (5: the rest of the hand's).
    fileprivate func light(_ group: Int, _ color: UIColor) {
        guard shown[group] != color else { return }
        shown[group] = color
        for lamp in lamps[group] {
            guard var model = lamp.entity.components[ModelComponent.self] else { continue }
            model.materials[lamp.slot] = Art.lamp(color, lamp.picture)
            lamp.entity.components.set(model)
        }
    }

    /// The forearm to draw this frame, on its way to where ARKit has it. (From the wrist: moving your hand about never makes it lag.)
    fileprivate func swing(to pose: HandPose, dt: Float) -> SIMD3<Float>? {
        guard let elbow = pose.forearm else { return forearm }
        let now = pose.wrist - elbow
        forearm = forearm.map { $0 + (now - $0) * min(Tuning.gloveArmGlide * dt, 1) } ?? now
        return forearm
    }

    fileprivate func wear(_ fit: GloveFit) {
        palm.transform = fit.palm
        web.transform = fit.web
        arm.transform = fit.arm
        for (parts, places) in zip(fingers, fit.fingers) {
            for (part, place) in zip(parts, places) { part.transform = place }
        }
    }
}

/// Where a glove's parts go on a hand: each at its joint, along its bone, the back of the hand up.
struct GloveFit {
    let palm: Transform
    let web: Transform
    let arm: Transform
    /// Three a finger, the thumb's first.
    let fingers: [[Transform]]

    /// The hand the model was made on, in metres (own_gloves.py has the same numbers).
    static let bones: [Float] = [0.044, 0.027, 0.024]
    static let thumb: Float = 0.046
    static let span: Float = 0.057
    static let palmLength: Float = 0.095
    static let webLength: Float = 0.040
    static let armLength: Float = 0.24
    /// How thick each finger is against the model's, the thumb's first.
    static let stout: [Float] = [1.16, 1.0, 1.03, 0.98, 0.88]

    /// `forearm`: from your elbow to your wrist, if that's known.
    init?(_ pose: HandPose, right isRight: Bool, forearm: SIMD3<Float>? = nil) {
        let chains = pose.outline.prefix(5).map { Array($0.suffix(4)) }
        guard chains.count == 5, chains.allSatisfy({ $0.count == 4 }) else { return nil }
        // From the index finger to the little one: to a right hand's right, its back up, and to a left one's left.
        let row = pose.littleKnuckle - pose.indexKnuckle
        let ahead = pose.middleKnuckle - pose.wrist
        let right = isRight ? row : -row
        guard let palmTurn = Self.turn(along: ahead, right: right) else { return nil }
        let up = palmTurn.act(SIMD3<Float>(0, 1, 0))
        let size = min(max(simd_dot(right, palmTurn.act(SIMD3<Float>(1, 0, 0))) / Self.span, 0.8), 1.25)

        palm = Transform(scale: SIMD3<Float>(size, size, simd_length(ahead) / Self.palmLength), rotation: palmTurn, translation: pose.wrist)

        // The gauntlet lies along your forearm. (Doubled right back under the hand, ARKit has lost the elbow.)
        var along = simd_normalize(ahead) * Self.armLength
        if let forearm, simd_length(forearm) > 0.1, simd_dot(simd_normalize(forearm), simd_normalize(ahead)) > 0 { along = forearm }
        arm = Transform(scale: SIMD3<Float>(size, size, min(max(simd_length(along) / Self.armLength, 0.75), 1.3)),
                        rotation: Self.turn(along: along, right: right) ?? palmTurn, translation: pose.wrist)

        // From inside the palm, just behind the index finger's knuckle, to the thumb's middle joint.
        let root = lerp(pose.indexKnuckle, pose.wrist, 0.42) + palmTurn.act(SIMD3<Float>(isRight ? 0.003 : -0.003, -0.002, 0)) * size
        let reach = chains[0][1] - root
        web = Transform(scale: SIMD3<Float>(size, size, simd_length(reach) / Self.webLength),
                        rotation: Self.turn(along: reach, right: ahead) ?? palmTurn, translation: root)

        // The back of a thumb faces out to the side and up.
        let thumbBack = up * 0.55 - simd_normalize(row) * 0.85
        fingers = chains.enumerated().map { finger, chain in
            zip(chain, chain.dropFirst()).enumerated().map { k, bone in
                let way = bone.1 - bone.0
                let model = finger == 0 && k == 0 ? Self.thumb : Self.bones[k]
                // (The thumb's first bone is a part of its own, made stout.)
                let thick = size * (finger == 0 && k == 0 ? 1 : Self.stout[finger])
                return Transform(scale: SIMD3<Float>(thick, thick, max(simd_length(way) / model, 0.05)),
                                 rotation: Self.turn(along: way, right: finger == 0 ? simd_cross(way, thumbBack) : right) ?? palmTurn,
                                 translation: bone.0)
            }
        }
    }

    /// Lying along `way`, its right side as near `right` as that allows. Nil with no way to tell.
    static func turn(along way: SIMD3<Float>, right: SIMD3<Float>) -> simd_quatf? {
        let long = simd_length(way)
        guard long > 1e-4 else { return nil }
        let ahead = way / long
        let side = right - ahead * simd_dot(right, ahead)
        guard simd_length(side) > 1e-5 else { return nil }
        let x = simd_normalize(side)
        return basisRotation(x: x, y: simd_cross(x, ahead), z: -ahead)
    }
}

extension Tuning {
    /// How quickly the gauntlet follows your elbow (per second): it swings round, it doesn't shake.
    static let gloveArmGlide: Float = 14
}

extension GameController {
    /// Whether you have gloves on (the model may be missing: then your own hands do).
    var wearsGloves: Bool { handGlowOn && Art.has("Glove") }

    /// Every frame, paused or not. Your hands are drawn where they'll be when the frame is on screen.
    func updateGloves(dt: Float) {
        let on = wearsGloves
        drawnHands = on || combatants.contains(where: { $0.state == .latched }) ? tracking.handsToDraw() : [tracking.leftHand, tracking.rightHand]
        for i in 0..<2 {
            updateFlickTip(hand: i, pose: on ? nil : drawnHands[i], dt: dt)
            guard on, let pose = drawnHands[i], let glove = glove(i), let fit = GloveFit(pose, right: i == 1, forearm: glove.swing(to: pose, dt: dt)) else {
                if let glove = gloves[i], glove.root.isEnabled {
                    glove.root.isEnabled = false
                    glove.forearm = nil
                }
                continue
            }
            if !glove.root.isEnabled { glove.root.isEnabled = true }
            glove.wear(fit)
            lightGlove(glove, hand: i)
            countFlicks(on: glove, right: i == 1)
        }
    }

    private func glove(_ i: Int) -> Glove? {
        if gloves[i] == nil { gloves[i] = Glove(right: i == 1) }
        if let glove = gloves[i], glove.root.parent !== root { root.addChild(glove.root) }
        return gloves[i]
    }

    /// Thumb and the finger on it (the middle one for a flick, the index on the slingshot) show what's ready.
    private func lightGlove(_ glove: Glove, hand i: Int) {
        var trigger = Palette.cyan, rest = Palette.cyan
        let slinging = isSlinging(i)
        let charged = slinging ? sling?.aim?.isFull ?? false : hands[i].middle.isCharged
        let flash = sin(clock * 38) > 0
        if isJammed(i) {
            // A short circuit: on and off, never in step.
            for group in 0..<6 {
                let live = sin(clock * 23 + Double(group) * 2.1) * sin(clock * 11 + Double(group)) > 0.05
                glove.light(group, live ? Palette.red : Palette.steel)
            }
            return
        }
        if charged {
            trigger = flash ? Palette.white : Palette.magenta
            rest = Palette.magenta
        } else if slinging ? sling?.aim != nil : hands[i].middle.loaded {
            trigger = Palette.gold
        } else if flickCharges == 0 && !zeroG && !slinging {
            trigger = Palette.steel
        }
        for group in 0..<6 { glove.light(group, group == 0 || group == (slinging ? 1 : 2) ? trigger : rest) }
    }

    /// The tray behind the knuckles: a light for every flick you have, dark for every one you've spent.
    private func countFlicks(on glove: Glove, right: Bool) {
        let total = maxFlickCharges
        if glove.pips.count != total {
            glove.pips.forEach { $0.removeFromParent() }
            let tray: Float = 0.0372
            let wide = tray / Float(total)
            let side: Float = right ? 1 : -1
            glove.pips = (0..<total).map { k in
                // They run from the thumb's side to the little finger's, on either hand.
                let x = side * (0.0015 + (Float(k) + 0.5) * wide - tray / 2)
                let pip = Models.add(glove.palm, Models.box(1, 1, 1), Models.glow(Palette.steel), at: SIMD3<Float>(x, 0.0164, -0.073 + side * x * 0.07))
                pip.orientation = simd_quatf(angle: side * -0.07, axis: SIMD3<Float>(0, 1, 0))
                pip.scale = SIMD3<Float>(wide - 0.0018, 0.0012, 0.0038)
                return pip
            }
            glove.pipsLit = -1
        }
        guard glove.pipsLit != flickCharges else { return }
        glove.pipsLit = flickCharges
        for (k, pip) in glove.pips.enumerated() {
            pip.model?.materials = [Models.glow(Art.paint(k < flickCharges ? Palette.gold : Palette.steel))]
        }
    }

    /// Your own hand, and between thumb and middle finger a small light while a flick is loaded:
    /// gold, then a magenta pulse and lightning once it's charged.
    private func updateFlickTip(hand i: Int, pose: HandPose?, dt: Float) {
        guard let pose, hands[i].middle.loaded else {
            if let tip = flickTips[i], tip.isEnabled { tip.isEnabled = false }
            return
        }
        let tip: Entity
        if let existing = flickTips[i], existing.parent === root {
            tip = existing
        } else {
            tip = Entity()
            root.addChild(tip)
            flickTips[i] = tip
        }
        let charged = hands[i].middle.isCharged
        let name = charged ? "flickTip-charged" : "flickTip-loaded"
        if tip.name != name {
            tip.name = name
            for old in Array(tip.children) { old.removeFromParent() }
            tip.addChild(Models.spark(charged ? Palette.magenta : Palette.gold, across: 0.07))
        }
        tip.isEnabled = true
        tip.position = (pose.thumbTip + pose.middleTip) * 0.5
        let grow = min(hands[i].middle.heldTime / Tuning.flickChargeTime, 1)
        let pulse: Float = charged ? 1 + 0.25 * sin(Float(clock) * 18) : 1
        tip.scale = SIMD3<Float>(repeating: (0.6 + 0.4 * grow) * pulse)
        if charged, beats(9, hands[i].middle.heldTime, dt) { effects.stunSparks(at: local(tip.position), color: Palette.magenta) }
    }
}
