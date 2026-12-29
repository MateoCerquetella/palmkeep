import RealityKit
import simd

extension Tuning {
    /// Nothing on the board comes nearer your eyes than this (metres).
    static let clearOfEyes: Float = 0.45
    /// With your face right in it: drawn this many times further off, and no more.
    static let leanInMost: Float = 3
}

/// Leaning in for a closer look. visionOS fades out whatever comes too near your face, and no app can turn that off
/// (developer.apple.com/forums/thread/776195), so the robots used to vanish just as you had them in close-up. Now the whole game is
/// drawn that much further off and that much bigger, about your eyes: every robot stays where you see it and grows as you
/// come closer, and none of them is ever near enough to fade.
///
/// `root`'s own space stays your room at its real size, and the game reckons in nothing else: hands, tables and walls are in it as
/// ARKit gives them. Only what SwiftUI hands over is in the scene's (`inRoom`).
extension GameController {
    func leanIn() {
        var drawn = Transform.identity
        if let board, let eye = tracking.devicePose()?.translation {
            let grown = min(max(Tuning.clearOfEyes / max(gapToBoard(from: eye, board: board), 0.01), 1), Tuning.leanInMost)
            drawn = Transform(scale: SIMD3<Float>(repeating: grown), translation: eye * (1 - grown))
        }
        if root.transform != drawn { root.transform = drawn }
    }

    /// How far your eyes are from the nearest place that a robot could be, or a card on its tray in front of the board.
    private func gapToBoard(from eye: SIMD3<Float>, board: Entity) -> Float {
        let p = board.convert(position: eye, from: root)
        let wide = Layout.halfWidth, deep = Layout.halfDepth
        let field = p.clamped(lowerBound: SIMD3<Float>(-wide, 0, -deep), upperBound: SIMD3<Float>(wide, 0.12, deep))
        let tray = p.clamped(lowerBound: SIMD3<Float>(-wide, 0, deep), upperBound: SIMD3<Float>(wide, 0.075, deep + 0.06))
        return min(simd_distance(eye, board.convert(position: field, to: root)), simd_distance(eye, board.convert(position: tray, to: root)))
    }

    /// A point of the scene, in your room.
    func inRoom(_ p: SIMD3<Float>) -> SIMD3<Float> { root.convert(position: p, from: nil) }
}
