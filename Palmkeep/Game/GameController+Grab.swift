import Foundation
import RealityKit
import simd

/// Both hands pinching: the board is in your hands. Pull them apart or together to resize it,
/// turn them to turn it, move them to slide it. Outside a running battle, no need to look at it.
struct BoardGrab {
    let distance: Float
    let mid: SIMD3<Float>
    let angle: Float
    let scale: Float
    let position: SIMD3<Float>
    let yaw: Float
}

extension Tuning {
    /// Thumb to index closer than this on both hands starts a grab; further than `grabRelease` ends it.
    static let grabPinch: Float = 0.02
    static let grabRelease: Float = 0.035
    /// With no table found by then, the board goes down in front of you on its own.
    static let autoPlaceAfter: Float = 2.5
    /// A board on a detected table sits this far above ARKit's plane, so feet never dip below it.
    static let tableLift: Float = 0.004
}

extension GameController {
    /// Whether the board can be grabbed, dragged or pinched right now (not mid-fight).
    var boardAdjustable: Bool { board != nil && (phase != .battle || paused) }

    func updateTwoHandGrab() {
        guard boardAdjustable, handleDrag == nil, let board, let parent = board.parent,
              let left = tracking.leftHand, let right = tracking.rightHand else {
            if boardGrab != nil { endTwoHandGrab() }
            return
        }
        let limit = boardGrab == nil ? Tuning.grabPinch : Tuning.grabRelease
        let pinching = { (h: HandPose) in h.pinchDistance < limit || h.isThreeFingerPinch }
        guard pinching(left), pinching(right) else {
            if boardGrab != nil { endTwoHandGrab() }
            return
        }
        let l = parent.convert(position: left.pinchPoint, from: nil)
        let r = parent.convert(position: right.pinchPoint, from: nil)
        let d = simd_distance(l, r)
        let mid = (l + r) * 0.5
        let angle = atan2(r.x - l.x, r.z - l.z)
        guard let grab = boardGrab else {
            guard d > 0.05 else { return }
            boardGrab = BoardGrab(distance: d, mid: mid, angle: angle, scale: boardScale, position: board.position, yaw: boardYaw)
            board.findEntity(named: "handles")?.children.forEach { $0.scale = SIMD3<Float>(repeating: 1.25) }
            play(.click, at: .zero)
            return
        }
        let scale = min(max(grab.scale * d / grab.distance, Tuning.boardScaleRange.lowerBound), Tuning.boardScaleRange.upperBound)
        var turn = angle - grab.angle
        if turn > .pi { turn -= 2 * .pi } else if turn < -.pi { turn += 2 * .pi }
        let move = mid - grab.mid
        board.scale = SIMD3<Float>(repeating: scale)
        board.orientation = yawRotation(grab.yaw + turn)
        board.position = grab.position + SIMD3<Float>(move.x, move.y * 0.6, move.z)
        let percent = Int((scale * 100).rounded())
        if toast != "Board \(percent)%" { say("Board \(percent)%", for: 0.8) }
    }

    func endTwoHandGrab() {
        boardGrab = nil
        boardSize = boardScale
        board?.findEntity(named: "handles")?.children.forEach { $0.scale = .one }
    }

    /// The system's two-hand pinch while looking at the board (no hand tracking needed).
    func pinchZoom(_ magnification: Float) {
        guard boardAdjustable, let board else { return }
        if pinchStart == nil { pinchStart = boardScale }
        let scale = min(max((pinchStart ?? 1) * magnification, Tuning.boardScaleRange.lowerBound), Tuning.boardScaleRange.upperBound)
        board.scale = SIMD3<Float>(repeating: scale)
        let percent = Int((scale * 100).rounded())
        if toast != "Board \(percent)%" { say("Board \(percent)%", for: 0.8) }
    }

    func endPinchZoom() {
        guard pinchStart != nil else { return }
        pinchStart = nil
        boardSize = boardScale
    }

    /// No board yet: a table in front of you gets it as soon as ARKit finds one; otherwise it goes
    /// down in front of you after a moment. Move or resize it after.
    func autoPlace(dt: Float) {
        guard GameController.autoPlaces, phase == .placing, board == nil else { return }
        placingTime += dt
        if let table = tableInFront() {
            placeOnTable(table, near: table.center)
        } else if placingTime >= Tuning.autoPlaceAfter {
            placeInFront()
        }
    }

    /// The nearest table roughly ahead of you, within reach of a seated or standing player.
    func tableInFront() -> TableSurface? {
        guard let head = tracking.devicePose() else { return tracking.tables.values.first }
        let eye = head.translation
        var forward = -SIMD3<Float>(head.columns.2.x, 0, head.columns.2.z)
        if simd_length(forward) < 0.01 { forward = SIMD3<Float>(0, 0, -1) }
        forward = simd_normalize(forward)
        return tracking.tables.values
            .filter {
                let to = ($0.center - eye).flat
                return simd_length(to) < 2.2 && $0.center.y < eye.y - 0.2 && simd_dot(simd_normalize(to + SIMD3<Float>(0, 0, 1e-5)), forward) > 0.2
            }
            .min { simd_distance($0.center.flat, eye.flat) < simd_distance($1.center.flat, eye.flat) }
    }
}
