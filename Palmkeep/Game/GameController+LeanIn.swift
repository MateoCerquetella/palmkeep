import Foundation
import RealityKit
import simd

extension Tuning {
    /// Nothing on the board comes nearer your eyes than this (metres). Sitting up at your table they're further off than that.
    static let clearOfEyes: Float = 0.4
    /// With your face right in it: drawn this many times further off, and no more.
    static let leanInMost: Float = 3
    /// Once you let go of the board, how quickly it goes as far off as it should be (per second).
    static let leanInGlide: Float = 6
}

/// How far you lean in.
struct LeanIn {
    /// Everything is drawn this many times further off, and this many times bigger.
    var grown: Float = 1
    /// How far that is from what it should be, after you've had the board in your hands.
    var behind: Float = 0
}

/// A real point, your fingertip, and where that is on the board (board space). Leaning in you see things further off than they are,
/// and your finger may have gone to one where it is (on your table it can get no further) or where you see it: any place between counts.
struct Fingertip {
    let there: SIMD3<Float>
    let seen: SIMD3<Float>

    /// For something at `p`.
    func nearest(to p: SIMD3<Float>) -> SIMD3<Float> {
        let way = there - seen, long = simd_length_squared(way)
        return long > 1e-10 ? seen + way * min(max(simd_dot(p - seen, way) / long, 0), 1) : seen
    }
}

/// Leaning in for a closer look. visionOS fades out whatever comes too near your face, and no app can turn that off
/// (developer.apple.com/forums/thread/776195), so the robots used to vanish just as you had them in close-up. Now the whole game is
/// drawn that much further off and that much bigger, about your eyes: every robot stays where you see it and grows as you
/// come closer, and none of them is ever near enough to fade.
///
/// So there are two spaces. `root`'s own is your room at its real size, tables and walls where ARKit has them, and the game reckons in
/// that. The scene is what you see. Your hands are real: they're in the scene, and so is whatever is drawn on them (`worn`).
extension GameController {
    func leanIn(dt: Float) {
        guard let board, let eye = tracking.devicePose()?.translation else {
            lean = LeanIn()
            return draw(grown: 1, about: .zero)
        }
        let goal = min(max(Tuning.clearOfEyes / max(gapToBoard(from: eye, board: board), 0.01), 1), Tuning.leanInMost)
        if handleDrag != nil || boardGrab != nil || pinchStart != nil {
            // In your hands it stays as it is. (It follows them where they're drawn: bigger as it came nearer, it would come nearer
            // still, and bigger again, until it was in your face.)
            lean.behind = lean.grown - goal
        } else {
            lean.behind = abs(lean.behind) < 0.002 ? 0 : lean.behind * exp(-dt * Tuning.leanInGlide)
        }
        lean.grown = max(goal + lean.behind, 1)
        draw(grown: lean.grown, about: eye)
    }

    private func draw(grown: Float, about eye: SIMD3<Float>) {
        func scaled(_ k: Float) -> Transform { k == 1 ? .identity : Transform(scale: SIMD3<Float>(repeating: k), translation: eye * (1 - k)) }
        let drawn = scaled(grown)
        if root.transform != drawn {
            // (They're the board's, but on your arm or in your fingers they stay where those are.)
            let yours = cardsInHand.map { (card: $0, at: $0.position(relativeTo: nil)) }
            root.transform = drawn
            for (card, at) in yours { card.setPosition(at, relativeTo: nil) }
        }
        if worn.parent !== root { root.addChild(worn) }
        // Just that much smaller: in the scene as it is.
        let real = scaled(1 / grown)
        if worn.transform != real { worn.transform = real }
    }

    /// How far your eyes are from the nearest thing there is to see: the board and the heads of the robots on it, your cards, or the top
    /// of a building or a boss.
    private func gapToBoard(from eye: SIMD3<Float>, board: Entity) -> Float {
        let p = board.convert(position: eye, from: root)
        func gap(_ low: SIMD3<Float>, _ high: SIMD3<Float>) -> Float { simd_distance(p, p.clamped(lowerBound: low, upperBound: high)) }
        var least = gap(SIMD3<Float>(-Layout.halfWidth, 0, -Layout.halfDepth), SIMD3<Float>(Layout.halfWidth, 0.05, Layout.trayZ + 0.05))
        for team in [Team.player, .enemy] {
            for spot in [Layout.coreSpot(team), Layout.turretSpot(team, lane: 0), Layout.turretSpot(team, lane: 2)] {
                least = min(least, gap(spot, spot + SIMD3<Float>(0, 0.12, 0)))
            }
        }
        for c in combatants where c.isBoss && c.isAlive { least = min(least, gap(c.position, c.position + SIMD3<Float>(0, c.height, 0))) }
        return least * boardScale
    }

    /// A point of the scene, in your room.
    func inRoom(_ p: SIMD3<Float>) -> SIMD3<Float> { root.convert(position: p, from: nil) }

    /// Where a real point (on your hand) is on the board as you see it (board space).
    func seen(_ p: SIMD3<Float>) -> SIMD3<Float> { local(inRoom(p)) }

    func fingertip(_ p: SIMD3<Float>) -> Fingertip { Fingertip(there: local(p), seen: seen(p)) }

    /// How long a real metre is on the board as you see it (board units).
    var realMetre: Float { 1 / max(boardScale * lean.grown, 0.01) }
}
