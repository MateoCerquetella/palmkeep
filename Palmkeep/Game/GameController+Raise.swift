import Foundation
import RealityKit
import UIKit
import simd

/// Raising the core by hand: after you set the board on your desk, the core lies flat with a
/// glowing ring on top. Pinch the ring and lift to raise it; then the training starts.
@MainActor
final class CoreRaise {
    var progress: Float = 0
    var handle: Entity?
    /// The hand holding the ring: where the lift started and how raised the core was then.
    var grab: (hand: Int, startY: Float, startProgress: Float)?
}

extension Tuning {
    /// Lift the ring this far (board m) to raise the core all the way.
    static let coreLift: Float = 0.07
    /// The core's height (board m), for where the ring sits.
    static let coreHeight: Float = 0.06
    /// Pinch within this distance of the ring (m) to take hold of it.
    static let coreGrabReach: Float = 0.035
    /// The flat core before it's raised.
    static let coreFlat: Float = 0.08
}

extension GameController {
    var isRaisingCore: Bool { coreRaise != nil }

    /// Flattens the new core and puts the ring on it.
    func beginCoreRaise() {
        guard let board, let keep else { return }
        let raise = CoreRaise()
        let handle = Entity()
        handle.name = "coreHandle"
        let ring = Models.wardRing()
        ring.scale = SIMD3<Float>(0.03, 1, 0.03)
        Models.chargeWardRing(ring, progress: 1)
        handle.addChild(ring)
        board.addChild(handle)
        raise.handle = handle
        coreRaise = raise
        keep.scale = SIMD3<Float>(1, Tuning.coreFlat, 1)
        layoutCoreRaise()
        say("Pinch the ring on your core and lift to raise it.", for: 8)
    }

    func updateCoreRaise(dt: Float) {
        guard let raise = coreRaise, let board else { return }
        let poses: [HandPose?] = [tracking.leftHand, tracking.rightHand]
        if let grab = raise.grab {
            if let pose = poses[grab.hand], hands[grab.hand].isPinching {
                let y = board.convert(position: pose.pinchPoint, from: nil).y
                raise.progress = min(max(grab.startProgress + (y - grab.startY) / Tuning.coreLift, 0), 1)
            } else {
                raise.grab = nil
            }
        } else if let handle = raise.handle {
            let at = handle.position(relativeTo: nil)
            for i in 0..<2 {
                guard let pose = poses[i], hands[i].isPinching,
                      simd_distance(pose.pinchPoint, at) < Tuning.coreGrabReach * max(boardScale, 0.6) else { continue }
                let y = board.convert(position: pose.pinchPoint, from: nil).y
                raise.grab = (i, y, raise.progress)
                play(.grab, at: Arena.keepCenter)
                break
            }
            // Let go part way: it settles back a little.
            if raise.grab == nil, raise.progress < 1 { raise.progress = max(0, raise.progress - dt * 0.15) }
        }
        layoutCoreRaise()
        if raise.progress >= 1 { finishCoreRaise() }
    }

    private func layoutCoreRaise() {
        guard let raise = coreRaise, let keep else { return }
        let height = Tuning.coreFlat + (1 - Tuning.coreFlat) * raise.progress
        keep.scale = SIMD3<Float>(1, height, 1)
        let bob = raise.grab == nil ? sin(Float(clock) * 3) * 0.002 : 0
        raise.handle?.position = Arena.keepCenter + SIMD3<Float>(0, Tuning.coreHeight * height + 0.014 + bob, 0)
    }

    /// The core stands: the ring goes, and the training raider appears.
    func finishCoreRaise() {
        guard let raise = coreRaise else { return }
        raise.handle?.removeFromParent()
        coreRaise = nil
        keep?.scale = .one
        effects.puff(at: Arena.keepCenter + SIMD3<Float>(0, 0.03, 0), color: Models.wardBlue, count: 16, size: 0.004)
        effects.shockwave(at: Arena.keepCenter, radius: 0.09)
        play(.build, at: Arena.keepCenter)
        say("Core online. Defend it with your hands.", for: 3)
        if phase == .tutorial { spawnTrainingRaider() }
    }
}
