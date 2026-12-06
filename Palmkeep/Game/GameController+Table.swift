import Foundation
import RealityKit
import UIKit
import simd

/// Touch your table to set the board, and the glowing outline that traces your hands.
@MainActor
final class TableTouch {
    /// Where the fingertip came to rest, and for how long it has stayed there.
    var anchor: SIMD3<Float>?
    var hold: Float = 0
    var ring: Entity?
    var fill: ModelEntity?
    /// The desk's front-left corner, once touched; the back-right corner finishes the setup.
    var firstCorner: SIMD3<Float>?
    var cornerMark: Entity?
}

@MainActor
final class HandGlow {
    var root: Entity?
    /// Per hand: one thin bar per bone and a dot per fingertip.
    var bones: [[ModelEntity]] = [[], []]
    var tips: [[ModelEntity]] = [[], []]
    var looks: [String] = ["", ""]
}

extension Tuning {
    static let touchHoldTime: Float = 0.8
    /// The fingertip may wander this much while you hold it on the table.
    static let touchStill: Float = 0.012
    /// From the fingertip joint down to the skin touching the table.
    static let fingerPad: Float = 0.007
    /// The outline sits this far toward your eyes from the joints, so your real hands don't hide it.
    static let glowLift: Float = 0.011
    static let glowRadius: Float = 0.0016
    /// The two corners must be at least this far apart (m) to make a desk.
    static let minCornerSpan: Float = 0.25
}

extension GameController {
    // MARK: - Touch the table

    /// While choosing a table: touch the front-left corner of your desk and hold, then the
    /// back-right corner. The board fills the desk between them (with the market stall), flush
    /// with the top: your real desk is the battlefield.
    func updateTouchPlacement(dt: Float) {
        let ring = touchRing()
        var tip: SIMD3<Float>?
        for pose in [tracking.rightHand, tracking.leftHand] {
            if let pose, pose.isPointing {
                tip = pose.indexTip
                break
            }
        }
        // Only below your head: pointing at something across the room isn't touching a table.
        if let t = tip, let head = tracking.devicePose(), t.y > head.translation.y - 0.25 { tip = nil }
        guard let tip else {
            touch.anchor = nil
            touch.hold = 0
            ring.isEnabled = false
            return
        }
        if let anchor = touch.anchor, simd_distance(anchor, tip) < Tuning.touchStill {
            touch.hold += dt
        } else {
            touch.anchor = tip
            touch.hold = 0
        }
        let surface = tableHeight(under: tip) ?? (tip.y - Tuning.fingerPad)
        let corner = SIMD3<Float>(tip.x, surface + 0.001, tip.z)
        // Resting near the corner already set doesn't count as the second one.
        if let first = touch.firstCorner, simd_length((corner - first).flat) < Tuning.minCornerSpan {
            touch.hold = 0
            ring.isEnabled = false
            return
        }
        let progress = min(touch.hold / Tuning.touchHoldTime, 1)
        ring.isEnabled = true
        ring.position = SIMD3<Float>(tip.x, surface + 0.002, tip.z)
        touch.fill?.scale = SIMD3<Float>(0.045 * progress, 1, 0.045 * progress)
        guard touch.hold >= Tuning.touchHoldTime else { return }
        touch.anchor = nil
        touch.hold = 0
        ring.isEnabled = false
        guard let first = touch.firstCorner else {
            touch.firstCorner = corner
            markCorner(corner)
            play(.grab, at: corner)
            say("Front-left corner set. Now touch the back-right corner of your desk and hold.", for: 6)
            return
        }
        let fit = fitDesk(frontLeft: first, backRight: corner)
        touch.firstCorner = nil
        touch.cornerMark?.removeFromParent()
        touch.cornerMark = nil
        boardSize = fit.scale
        placeBoard(at: fit.center, yaw: fit.yaw)
        say("Your desk is the battlefield.", for: 2.5)
    }

    /// The board (and the market stall at its right) fitted inside the rectangle two opposite
    /// desk corners span. The edges line up with the detected table when there is one, else
    /// with the way you face.
    func fitDesk(frontLeft a: SIMD3<Float>, backRight b: SIMD3<Float>) -> (center: SIMD3<Float>, yaw: Float, scale: Float) {
        let mid = (a + b) / 2
        var yaw = yawToward(head: mid)
        if let table = table(under: mid) {
            // Snap to the table's nearest edge direction.
            var best = yaw
            var bestOff = Float.infinity
            for k in 0..<4 {
                let candidate = table.yaw + Float(k) * .pi / 2
                var off = candidate - yaw
                while off > .pi { off -= 2 * .pi }
                while off < -.pi { off += 2 * .pi }
                if abs(off) < bestOff { bestOff = abs(off); best = yaw + off }
            }
            yaw = best
        }
        let d = yawRotation(-yaw).act(b - a)
        let left = -Arena.halfWidth
        let right = Tuning.marketSpot.x + 0.1
        let fit = min(abs(d.x) / (right - left), abs(d.z) / (2 * Arena.halfDepth)) * 0.95
        let scale = min(max(fit, Tuning.boardScaleRange.lowerBound), Tuning.boardScaleRange.upperBound)
        // Centre the board-plus-stall span on the desk.
        let shift = yawRotation(yaw).act(SIMD3<Float>(-(left + right) / 2 * scale, 0, 0))
        let height = max(a.y, b.y)
        return (SIMD3<Float>(mid.x + shift.x, height, mid.z + shift.z), yaw, scale)
    }

    private func markCorner(_ p: SIMD3<Float>) {
        touch.cornerMark?.removeFromParent()
        let mark = Models.marker(color: Models.gold, opacity: 0.8)
        mark.isEnabled = true
        mark.name = "cornerMark"
        mark.scale = SIMD3<Float>(0.02, 1, 0.02)
        mark.position = p + SIMD3<Float>(0, 0.001, 0)
        root.addChild(mark)
        touch.cornerMark = mark
    }

    /// A detected table's height under `point`, if the fingertip is on (or just above) one.
    func tableHeight(under point: SIMD3<Float>) -> Float? {
        table(under: point)?.center.y
    }

    func table(under point: SIMD3<Float>) -> TableSurface? {
        for table in tracking.tables.values {
            let offset = point - table.center
            let local = yawRotation(-table.yaw).act(offset)
            if abs(local.x) <= table.width / 2 + 0.03, abs(local.z) <= table.depth / 2 + 0.03,
               offset.y > -0.03, offset.y < 0.05 {
                return table
            }
        }
        return nil
    }

    private func touchRing() -> Entity {
        if let ring = touch.ring, ring.parent === root { return ring }
        let ring = Entity()
        ring.name = "touchRing"
        let rim = Models.wardRing()
        rim.scale = SIMD3<Float>(0.045, 1, 0.045)
        Models.chargeWardRing(rim, progress: 1)
        ring.addChild(rim)
        let fill = Models.marker(color: Models.gold, opacity: 0.55)
        fill.isEnabled = true
        fill.scale = SIMD3<Float>(0.001, 1, 0.001)
        ring.addChild(fill)
        ring.isEnabled = false
        root.addChild(ring)
        touch.ring = ring
        touch.fill = fill
        return ring
    }

    // MARK: - Hand outline

    /// Thin glowing lines along each finger: gold for bare hands, blue with javelins, bright while
    /// you pinch or make a fist. Drawn slightly toward your eyes so your real hands don't cover it.
    func updateHandGlow() {
        let poses: [HandPose?] = [tracking.leftHand, tracking.rightHand]
        let on = handGlowOn
        if glow.root == nil || glow.root?.parent !== root {
            let holder = Entity()
            holder.name = "handGlow"
            root.addChild(holder)
            glow.root = holder
            glow.bones = [[], []]
            glow.tips = [[], []]
        }
        let eye = tracking.devicePose()?.translation
        for i in 0..<2 {
            guard on, let pose = poses[i], !pose.outline.isEmpty else {
                glow.bones[i].forEach { $0.isEnabled = false }
                glow.tips[i].forEach { $0.isEnabled = false }
                continue
            }
            let bright = hands[i].isPinching || hands[i].isFist
            let look = "\(gauntlet.weapon.rawValue)|\(bright)"
            let material = Models.glow(gauntlet.weapon == .javelin ? Models.wardBlue : Models.gold,
                                       opacity: bright ? 0.95 : 0.5)
            let lift: (SIMD3<Float>) -> SIMD3<Float> = { p in
                guard let eye else { return p }
                let to = eye - p
                let d = simd_length(to)
                return d > 1e-4 ? p + to / d * Tuning.glowLift : p
            }
            var b = 0
            var t = 0
            for (c, chain) in pose.outline.enumerated() {
                let points = chain.map(lift)
                for k in 1..<points.count {
                    let bone = glowPart(&glow.bones[i], b, Models.cylinder(1, Tuning.glowRadius))
                    let a = points[k - 1]
                    let c = points[k]
                    let length = simd_distance(a, c)
                    bone.isEnabled = length > 1e-4
                    if length > 1e-4 {
                        bone.position = (a + c) / 2
                        bone.orientation = rotation(from: SIMD3<Float>(0, 1, 0), to: (c - a) / length)
                        bone.scale = SIMD3<Float>(1, length, 1)
                    }
                    b += 1
                }
                if c < 5, let last = points.last {  // the five fingers, not the knuckle row
                    let dot = glowPart(&glow.tips[i], t, Models.sphere(Tuning.glowRadius * 2))
                    dot.isEnabled = true
                    dot.position = last
                    t += 1
                }
            }
            for k in b..<glow.bones[i].count { glow.bones[i][k].isEnabled = false }
            for k in t..<glow.tips[i].count { glow.tips[i][k].isEnabled = false }
            if look != glow.looks[i] {
                glow.looks[i] = look
                for part in glow.bones[i] + glow.tips[i] { part.model?.materials = [material] }
            }
        }
    }

    private func glowPart(_ parts: inout [ModelEntity], _ index: Int, _ mesh: MeshResource) -> ModelEntity {
        if index < parts.count { return parts[index] }
        let part = ModelEntity(mesh: mesh, materials: [Models.glow(Models.gold, opacity: 0.5)])
        glow.root?.addChild(part)
        parts.append(part)
        // A new part needs the current material on the next pass.
        glow.looks = ["", ""]
        return part
    }
}
