import Foundation
import RealityKit
import UIKit
import simd

extension Tuning {
    static let pitRadius: Float = 0.02
}

/// Data pits: from the second district, two holes on the midline between the lanes. A robot
/// flicked into one drops through (a ring-out without reaching the edge); walkers go round.
extension GameController {
    /// Pit centres on the board for this level (none in the first district).
    var pits: [SIMD3<Float>] {
        guard level.district >= 1 else { return [] }
        let x = Layout.halfWidth * 0.31
        return [SIMD3<Float>(-x, 0, 0), SIMD3<Float>(x, 0, 0)]
    }

    func inPit(_ p: SIMD3<Float>) -> Bool {
        pits.contains { simd_distance(SIMD2($0.x, $0.z), SIMD2(p.x, p.z)) < Tuning.pitRadius }
    }

    /// Somewhere a flicked robot can land: on the board and not over a pit.
    func onSolidGround(_ p: SIMD3<Float>) -> Bool { Layout.inBounds(p) && !inPit(p) }

    /// Keeps a walker out of the pits (pushed to the rim, so it slides round).
    func avoidPits(_ p: SIMD3<Float>, radius: Float) -> SIMD3<Float> {
        var p = p
        for pit in pits {
            let away = SIMD3<Float>(p.x - pit.x, 0, p.z - pit.z)
            let d = simd_length(away)
            let clear = Tuning.pitRadius + radius
            guard d < clear else { continue }
            let dir = d > 1e-4 ? away / d : SIMD3<Float>(1, 0, 0)
            p = SIMD3<Float>(pit.x, 0, pit.z) + dir * clear
        }
        return p
    }

    func buildPits() {
        guard let board else { return }
        for pit in pits {
            let root = Entity()
            root.name = "pit"
            root.position = pit
            let r = Tuning.pitRadius
            Models.add(root, Models.cylinder(0.001, 1), Models.glow(UIColor(red: 0.01, green: 0.01, blue: 0.03, alpha: 1)),
                       at: SIMD3<Float>(0, 0.0006, 0), scale: SIMD3<Float>(r, 1, r))
            Models.add(root, Models.cylinder(0.0008, 1), Models.glow(Palette.magenta, opacity: 0.85),
                       at: SIMD3<Float>(0, 0.0004, 0), scale: SIMD3<Float>(r * 1.12, 1, r * 1.12))
            Models.add(root, Models.cylinder(0.0012, 1), Models.glow(Palette.cyan, opacity: 0.25),
                       at: SIMD3<Float>(0, 0.0008, 0), scale: SIMD3<Float>(r * 0.55, 1, r * 0.55))
            board.addChild(root)
        }
    }
}
