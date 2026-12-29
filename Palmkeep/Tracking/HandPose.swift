import Foundation
import ARKit
import simd

/// The joints Palmkeep cares about, already in world space.
struct HandPose {
    var wrist: SIMD3<Float>
    var thumbTip: SIMD3<Float>
    var indexTip: SIMD3<Float>
    var middleTip: SIMD3<Float>
    var ringTip: SIMD3<Float>
    var littleTip: SIMD3<Float>
    var indexKnuckle: SIMD3<Float>
    var middleKnuckle: SIMD3<Float>
    var ringKnuckle: SIMD3<Float>
    var littleKnuckle: SIMD3<Float>
    /// Up the forearm toward the elbow (ARKit's forearm joint), when tracked.
    var forearm: SIMD3<Float>?
    /// Joint chains that trace the hand (thumb, four fingers, knuckle row), for the glowing outline.
    /// Empty when built by hand (tests).
    var outline: [[SIMD3<Float>]] = []
    /// How much a glove adds to your skin (metres), for what stands on it.
    var glove: Float = 0

    init?(anchor: HandAnchor) {
        guard anchor.isTracked, let skeleton = anchor.handSkeleton else { return nil }
        let origin = anchor.originFromAnchorTransform
        let point: (HandSkeleton.JointName) -> SIMD3<Float> = { name in
            (origin * skeleton.joint(name).anchorFromJointTransform).translation
        }
        wrist = point(.wrist)
        thumbTip = point(.thumbTip)
        indexTip = point(.indexFingerTip)
        middleTip = point(.middleFingerTip)
        ringTip = point(.ringFingerTip)
        littleTip = point(.littleFingerTip)
        indexKnuckle = point(.indexFingerKnuckle)
        middleKnuckle = point(.middleFingerKnuckle)
        ringKnuckle = point(.ringFingerKnuckle)
        littleKnuckle = point(.littleFingerKnuckle)
        forearm = point(.forearmArm)
        let chains: [[HandSkeleton.JointName]] = [
            [.wrist, .thumbKnuckle, .thumbIntermediateBase, .thumbIntermediateTip, .thumbTip],
            [.wrist, .indexFingerKnuckle, .indexFingerIntermediateBase, .indexFingerIntermediateTip, .indexFingerTip],
            [.middleFingerKnuckle, .middleFingerIntermediateBase, .middleFingerIntermediateTip, .middleFingerTip],
            [.ringFingerKnuckle, .ringFingerIntermediateBase, .ringFingerIntermediateTip, .ringFingerTip],
            [.wrist, .littleFingerKnuckle, .littleFingerIntermediateBase, .littleFingerIntermediateTip, .littleFingerTip],
            [.indexFingerKnuckle, .middleFingerKnuckle, .ringFingerKnuckle, .littleFingerKnuckle],
        ]
        outline = chains.map { $0.map(point) }
    }

    /// Thumb to middle fingertip: short when the thumb holds the middle finger, loading a flick.
    var middleThumb: Float { simd_distance(middleTip, thumbTip) }

    /// Thumb, index and middle fingertips pinched together (one hand of the board grip).
    var isThreeFingerPinch: Bool { pinchDistance < 0.028 && middleThumb < 0.032 }

    /// Index finger straight, the other three curled: pointing (used to touch the table).
    var isPointing: Bool {
        indexCurl > 0.06
            && simd_distance(middleTip, middleKnuckle) < 0.05
            && simd_distance(ringTip, ringKnuckle) < 0.05
            && simd_distance(littleTip, littleKnuckle) < 0.05
    }

    var pinchPoint: SIMD3<Float> { (thumbTip + indexTip) * 0.5 }
    var pinchDistance: Float { simd_distance(thumbTip, indexTip) }

    /// Fingertip-to-knuckle distance for the index finger. Short means curled.
    var indexCurl: Float { simd_distance(indexTip, indexKnuckle) }

    /// Average fingertip-to-knuckle distance over four fingers.
    /// About 3 cm in a fist, 7 to 9 cm with the hand open.
    var curl: Float {
        let index = simd_distance(indexTip, indexKnuckle)
        let middle = simd_distance(middleTip, middleKnuckle)
        let ring = simd_distance(ringTip, ringKnuckle)
        let little = simd_distance(littleTip, littleKnuckle)
        return (index + middle + ring + little) * 0.25
    }

    /// Roughly where a fist hits the table.
    var fistCenter: SIMD3<Float> { (indexKnuckle + littleKnuckle) * 0.5 }
}
