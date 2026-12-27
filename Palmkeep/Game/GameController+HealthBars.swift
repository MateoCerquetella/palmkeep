import Foundation
import RealityKit
import UIKit
import simd

/// The bases' health bars, as plain 3D bars over each building: a dark backing and a fill in the
/// side's colour, scaled to the health left. They were SwiftUI attachments, which re-rendered all
/// six as textures whenever anything took a hit; scaling an entity costs nothing.
extension GameController {
    /// Bar widths (board units): the core's is wider.
    static let barWidth: (core: Float, tower: Float) = (0.088, 0.062)
    static let barHeight: Float = 0.0085

    private func makeHealthBar(_ k: Int, in board: Entity) -> Entity {
        let team: Team = k < 3 ? .player : .enemy
        let width = k % 3 == 1 ? Self.barWidth.core : Self.barWidth.tower
        let bar = Entity()
        bar.name = "hpBar\(k)"
        let back = ModelEntity(mesh: Models.box(width + 0.003, Self.barHeight + 0.003, 0.0008, corner: 0.0015),
                               materials: [Models.glow(UIColor(red: 0.04, green: 0.045, blue: 0.06, alpha: 1))])
        bar.addChild(back)
        // The fill grows from the left edge: its pivot is there, so scaling x shrinks it toward it.
        let pivot = Entity()
        pivot.name = "hpFill"
        pivot.position = SIMD3<Float>(-width / 2, 0, 0.0006)
        let fill = ModelEntity(mesh: Models.box(width, Self.barHeight, 0.0006, corner: 0.0012),
                               materials: [Models.glow(team.color)])
        fill.position.x = width / 2
        pivot.addChild(fill)
        bar.addChild(pivot)
        bar.components.set(BillboardComponent())
        board.addChild(bar)
        return bar
    }

    /// Places, shows and fills the six bars; called with the panels' layout, every frame, so the
    /// bars are kept in a list rather than looked up by name.
    func layoutHealthBars() {
        guard let board else { return }
        let shown = phase == .battle || phase == .results
        if healthBars.count != 6 || healthBars.first?.parent !== board {
            guard shown else { return }
            healthBars.forEach { $0.removeFromParent() }
            healthBars = (0..<6).map { makeHealthBar($0, in: board) }
        }
        for (k, bar) in healthBars.enumerated() {
            let value = Float(structureHealth[k])
            let team: Team = k < 3 ? .player : .enemy
            let slot = k % 3
            let spot = slot == 1 ? Layout.coreSpot(team) : Layout.turretSpot(team, lane: slot == 0 ? 0 : 2)
            // Yours clears the slingshot on top of your core.
            bar.position = spot + SIMD3<Float>(0, k == 1 ? 0.165 : slot == 1 ? 0.135 : 0.125, 0)
            // A fallen building's wreck says it all: its bar goes.
            // Last Stand has no enemy base to show.
            bar.isEnabled = shown && value > 0 && (team == .player || siege == nil)
            guard bar.isEnabled, let fill = bar.children.first(where: { $0.name == "hpFill" }) else { continue }
            let x = max(value, 0.0001)
            if abs(fill.scale.x - x) > 0.0005 { fill.scale = SIMD3<Float>(x, 1, 1) }
        }
    }
}
