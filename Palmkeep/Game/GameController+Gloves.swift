import Foundation
import RealityKit
import UIKit
import simd

/// A cyberpunk glove drawn over one tracked hand: armour plates along each finger bone with a
/// neon edge, lit joints and fingertips, a back plate whose lights show your flick charges, and
/// a wrist bracer. The fingertips that flick (or pull the slingshot) go gold when it's ready to let
/// go and pulse magenta at full charge. Everything sits a centimetre toward your eyes so your real hand can't hide it.
@MainActor
final class Glove {
    var root: Entity?
    var plates: [ModelEntity] = []
    var strips: [ModelEntity] = []
    var joints: [ModelEntity] = []
    var tips: [ModelEntity] = []
    var back: ModelEntity?
    var pips: [ModelEntity] = []
    var cuff: ModelEntity?
    var cuffBand: ModelEntity?
    /// The look last applied (idle, loaded, charged), so materials only change when it does.
    var look = ""
    var pipLook = ""
}

extension Tuning {
    /// How far glove parts sit toward the eye from the joints they follow.
    static let gloveLift: Float = 0.011
}

extension GameController {
    private var armor: PhysicallyBasedMaterial {
        Models.metal(UIColor(red: 0.10, green: 0.11, blue: 0.15, alpha: 1), roughness: 0.3, metallic: 0.9)
    }

    func updateGloves() {
        let poses: [HandPose?] = [tracking.leftHand, tracking.rightHand]
        let anyHand = handGlowOn && poses.contains { !($0?.outline.isEmpty ?? true) }
        // Asking ARKit for the head pose is a round trip: only when there's a hand to draw.
        let eye = anyHand ? tracking.devicePose()?.translation : nil
        for i in 0..<2 {
            let glove = gloves[i]
            updateFlickTip(hand: i, pose: handGlowOn ? nil : poses[i])
            guard handGlowOn, let pose = poses[i], pose.outline.count >= 6 else {
                if let root = glove.root, root.isEnabled { root.isEnabled = false }
                continue
            }
            let root = gloveRoot(glove)
            if !root.isEnabled { root.isEnabled = true }
            drawGlove(glove, pose: pose, hand: i, eye: eye)
        }
    }

    /// Your own hand, and between thumb and middle finger a small light while a flick is loaded:
    /// gold, then a magenta pulse once it's charged.
    private func updateFlickTip(hand i: Int, pose: HandPose?) {
        guard let pose, hands[i].middle.loaded else {
            if let tip = flickTips[i], tip.isEnabled { tip.isEnabled = false }
            return
        }
        let tip: ModelEntity
        if let existing = flickTips[i], existing.parent === root {
            tip = existing
        } else {
            tip = ModelEntity(mesh: Models.sphere(0.005), materials: [Models.glow(Palette.gold)])
            tip.name = "flickTip"
            root.addChild(tip)
            flickTips[i] = tip
        }
        let charged = hands[i].middle.isCharged
        let look = charged ? "charged" : "loaded"
        if tip.name != "flickTip-" + look {
            tip.name = "flickTip-" + look
            tip.model?.materials = [Models.glow(charged ? Palette.magenta : Palette.gold)]
        }
        tip.isEnabled = true
        tip.position = (pose.thumbTip + pose.middleTip) * 0.5
        let grow = min(hands[i].middle.heldTime / Tuning.flickChargeTime, 1)
        let pulse: Float = charged ? 1 + 0.25 * sin(Float(clock) * 18) : 1
        tip.scale = SIMD3<Float>(repeating: (0.6 + 0.4 * grow) * pulse)
    }

    private func gloveRoot(_ glove: Glove) -> Entity {
        if let root = glove.root, root.parent === self.root { return root }
        let holder = Entity()
        holder.name = "glove"
        self.root.addChild(holder)
        glove.root = holder
        glove.plates = []; glove.strips = []; glove.joints = []; glove.tips = []; glove.pips = []
        glove.back = nil; glove.cuff = nil; glove.cuffBand = nil
        glove.look = ""; glove.pipLook = ""
        return holder
    }

    private func drawGlove(_ glove: Glove, pose: HandPose, hand i: Int, eye: SIMD3<Float>?) {
        guard let holder = glove.root else { return }
        let lift: (SIMD3<Float>) -> SIMD3<Float> = { p in
            guard let eye else { return p }
            let to = eye - p
            let d = simd_length(to)
            return d > 1e-4 ? p + to / d * Tuning.gloveLift : p
        }
        let chains = pose.outline.map { $0.map(lift) }
        // Finger bones: the thumb from its base, the fingers from the knuckle (the back plate covers the palm).
        var bones: [(SIMD3<Float>, SIMD3<Float>, Float)] = []
        for (c, chain) in chains.prefix(5).enumerated() {
            let start = (c == 1 || c == 4) ? 1 : 0
            guard chain.count > start + 1 else { continue }
            for k in (start + 1)..<chain.count {
                let width: Float = c == 0 ? 0.0125 : (c == 4 ? 0.0095 : 0.011)
                bones.append((chain[k - 1], chain[k], width))
            }
        }
        for (n, (a, b, width)) in bones.enumerated() {
            let length = simd_distance(a, b)
            let plate = part(&glove.plates, n, in: holder, mesh: Models.box(1, 1, 1, corner: 0), material: armor)
            let strip = part(&glove.strips, n, in: holder, mesh: Models.box(1, 1, 1, corner: 0), material: Models.glow(Palette.cyan))
            let joint = part(&glove.joints, n, in: holder, mesh: Models.sphere(1), material: Models.glow(Palette.magenta, opacity: 0.9))
            let ok = length > 1e-4
            plate.isEnabled = ok; strip.isEnabled = ok; joint.isEnabled = ok
            guard ok else { continue }
            let dir = (b - a) / length
            let turn = rotation(from: SIMD3<Float>(0, 1, 0), to: dir)
            plate.position = (a + b) / 2
            plate.orientation = turn
            plate.scale = SIMD3<Float>(width, length * 0.86, width * 0.75)
            // The neon edge rides on the eye-facing side of the plate.
            var toward = SIMD3<Float>(0, 1, 0)
            if let eye { toward = simd_normalize(eye - plate.position) }
            let side = toward - dir * simd_dot(toward, dir)
            let offset = simd_length(side) > 1e-4 ? simd_normalize(side) * width * 0.4 : .zero
            strip.position = plate.position + offset
            strip.orientation = turn
            strip.scale = SIMD3<Float>(0.0016, length * 0.7, 0.0016)
            joint.position = a
            joint.scale = SIMD3<Float>(repeating: width * 0.42)
        }
        for k in bones.count..<glove.plates.count {
            glove.plates[k].isEnabled = false; glove.strips[k].isEnabled = false; glove.joints[k].isEnabled = false
        }
        // Fingertips: the thumb and the finger on it (the middle for a flick, the index on the slingshot) show what's ready.
        let slinging = isSlinging(i)
        let finger = slinging ? 1 : 2
        let snap = hands[i].middle
        let charged = slinging ? sling?.aim?.isFull ?? false : snap.isCharged
        let loaded = slinging ? sling?.aim != nil : snap.loaded
        let state = flickCharges == 0 && !zeroG && !slinging ? "empty" : (charged ? "charged" : (loaded ? "loaded" : "idle"))
        let tipColor: UIColor = state == "charged" ? Palette.magenta : (state == "loaded" ? Palette.gold : (state == "empty" ? Palette.smoke : Palette.cyan))
        for (c, chain) in chains.prefix(5).enumerated() {
            guard let last = chain.last else { continue }
            let tip = part(&glove.tips, c, in: holder, mesh: Models.sphere(1), material: Models.glow(Palette.cyan))
            tip.position = last
            let flicking = c == 0 || c == finger
            let pulse: Float = charged && flicking ? 1 + 0.35 * sin(Float(clock) * 18) : 1
            tip.scale = SIMD3<Float>(repeating: (flicking ? 0.0052 : 0.0038) * pulse)
        }
        let look = state + (slinging ? "-sling" : "")
        if look != glove.look {
            glove.look = look
            for (c, tip) in glove.tips.enumerated() {
                let flicking = c == 0 || c == finger
                tip.model?.materials = [Models.glow(flicking ? tipColor : Palette.cyan, opacity: flicking ? 1 : 0.8)]
            }
            for strip in glove.strips { strip.model?.materials = [Models.glow(charged ? Palette.magenta : Palette.cyan)] }
        }
        drawBack(glove, pose: pose, chains: chains, eye: eye, in: holder)
    }

    /// The back plate (with a light per flick charge) and the wrist cuff.
    private func drawBack(_ glove: Glove, pose: HandPose, chains: [[SIMD3<Float>]], eye: SIMD3<Float>?, in holder: Entity) {
        let knuckles = chains[5]
        guard knuckles.count == 4, let wrist = chains[1].first else { return }
        let indexK = knuckles[0], littleK = knuckles[3]
        let mid = (knuckles[1] + knuckles[2]) / 2
        var forward = mid - wrist
        let length = simd_length(forward)
        guard length > 1e-3 else { return }
        forward /= length
        var side = indexK - littleK
        side -= forward * simd_dot(side, forward)
        let width = simd_length(side)
        guard width > 1e-3 else { return }
        side /= width
        var up = simd_cross(side, forward)
        if let eye, simd_dot(up, eye - mid) < 0 { up = -up }
        side = simd_cross(forward, up)
        let basis = basisRotation(x: side, y: up, z: forward)
        let center = wrist + (mid - wrist) * 0.55

        let back = glove.back ?? Models.add(holder, Models.box(1, 1, 1, corner: 0), armor, at: .zero)
        glove.back = back
        back.position = center
        back.orientation = basis
        back.scale = SIMD3<Float>(width * 1.15, 0.006, length * 0.8)

        // One light per flick charge across the back of the hand: lit cyan when ready.
        let total = maxFlickCharges
        for k in 0..<total {
            let pip = part(&glove.pips, k, in: holder, mesh: Models.sphere(1), material: Models.glow(Palette.cyan))
            let across = (Float(k) - Float(total - 1) / 2) * width * 0.35
            pip.position = center + side * across + up * 0.0035
            pip.scale = SIMD3<Float>(repeating: 0.0042)
            pip.isEnabled = true
        }
        for k in total..<max(total, glove.pips.count) { glove.pips[k].isEnabled = false }
        let pipLook = "\(flickCharges)/\(total)"
        if pipLook != glove.pipLook {
            glove.pipLook = pipLook
            for (k, pip) in glove.pips.enumerated() {
                pip.model?.materials = [k < flickCharges ? Models.glow(Palette.cyan) : Models.glow(Palette.smoke, opacity: 0.6)]
            }
        }

        // The cuff: a bracer plate over the back of the wrist with a magenta band across it. Flat on
        // purpose: you look down your forearm at your hand, so anything round would show its end cap.
        let cuff = glove.cuff ?? Models.add(holder, Models.box(1, 1, 1, corner: 0), armor, at: .zero)
        glove.cuff = cuff
        let band = glove.cuffBand ?? Models.add(holder, Models.box(1, 1, 1, corner: 0), Models.glow(Palette.magenta, opacity: 0.95), at: .zero)
        glove.cuffBand = band
        let wristAt = wrist - forward * 0.014
        cuff.position = wristAt
        cuff.orientation = basis
        cuff.scale = SIMD3<Float>(width * 0.95, 0.007, 0.03)
        band.position = wristAt + forward * 0.006 + up * 0.0037
        band.orientation = basis
        band.scale = SIMD3<Float>(width * 0.9, 0.0012, 0.0035)
    }

    private func part(_ parts: inout [ModelEntity], _ index: Int, in holder: Entity, mesh: MeshResource, material: any RealityKit.Material) -> ModelEntity {
        if index < parts.count { return parts[index] }
        let made = ModelEntity(mesh: mesh, materials: [material])
        holder.addChild(made)
        parts.append(made)
        return made
    }
}
