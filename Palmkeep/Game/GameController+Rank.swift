import Foundation
import RealityKit
import simd

/// An upgraded robot of yours keeps your blue and has its rank bolted to its back, where you see it: a small gold plate with a chevron for
/// each level from the one that upgraded it. (All its panels in gold, it was nobody's robot.)
extension GameController {
    /// Where it sits on each of them: on which joint, how far from it on the robot's own axes at the model's size, and how far it leans
    /// back to lie flat there (radians). Measured on the models (tools/assets/own_play.py has the plate).
    private static let rankSeats: [String: (joint: String, at: SIMD3<Float>, lean: Float)] = [
        "Trooper": ("Chest", SIMD3<Float>(0, 0.006, -0.0123), 0.03),
        "Scrapper": ("Chest", SIMD3<Float>(0, 0.009, -0.0121), -0.05),
        "Hazmat": ("Chest", SIMD3<Float>(0, 0.007, -0.0184), 0.07),
        "Drone": ("Body", SIMD3<Float>(0, 0.0071, -0.0071), .pi / 4),
        "Gunner": ("Chest", SIMD3<Float>(0, 0.005, -0.0155), 0),
        "Crusher": ("Chest", SIMD3<Float>(0, 0.0115, -0.0108), 0.02),
        "Mech": ("Pod", SIMD3<Float>(0, 0.0155, -0.0144), 0.07),
        "Overlord": ("Chest", SIMD3<Float>(0, -0.0036, -0.0135), 0.19),
    ]

    /// How many chevrons a card of that level gives its robots.
    static func chevrons(_ level: Int) -> Int { min(max(level - CardKind.modLevel + 1, 0), 3) }

    func wearRank(_ c: Combatant) {
        let n = Self.chevrons(c.cardLevel)
        guard n > 0, c.team == .player, let art = Art.instance("RankPlate"), let piece = Models.piece("Rank\(n)", of: art) else { return }
        let plate = Entity()
        plate.name = Art.rankName
        plate.addChild(piece)
        if c.card == .bumper {
            // On its drum, on your side.
            c.visual.addChild(plate)
            plate.position = SIMD3<Float>(0, 0.0075, 0.0185)
            plate.orientation = yawRotation(.pi)
            return
        }
        if c.role == .building, let head = c.head {
            // On the back of its gun, so it turns with it.
            c.visual.addChild(plate)
            plate.position = SIMD3<Float>(0, 0.016, -0.0181)
            head.addChild(plate, preservingWorldTransform: true)
            return
        }
        c.visual.addChild(plate)
        guard let puppet = c.puppet, let seat = Self.rankSeats[puppet.name] else {
            // Between a gunship's tail fins.
            piece.orientation = simd_quatf(angle: 0.87, axis: SIMD3<Float>(1, 0, 0))
            plate.position = SIMD3<Float>(0, 0.0029, -0.0285)
            return
        }
        piece.orientation = simd_quatf(angle: seat.lean, axis: SIMD3<Float>(1, 0, 0))
        // (About where that is on a robot that stands still.)
        plate.position = seat.at + SIMD3<Float>(0, 0.02, 0)
        puppet.carry(plate, on: seat.joint, at: seat.at)
    }
}
