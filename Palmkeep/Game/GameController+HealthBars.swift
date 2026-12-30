import Foundation
import RealityKit
import UIKit
import simd

/// A thin bar over something that's been hurt: in its side's colour what's left, and in white what the last hit took, which
/// drains away a moment later. 3D boxes, not SwiftUI: scaling an entity costs nothing.
@MainActor
final class HealthBar {
    let holder = Entity()
    private let left = Entity()
    private let lost = Entity()
    private var share: Float = 1
    /// How far the white reaches, and how long until it starts to drain.
    private var trail: Float = 1
    private var wait: Float = 0

    /// Seconds the white stands, and how fast it goes (shares of the bar a second).
    private static let hold: Float = 0.3
    private static let drain: Float = 1.1

    init(width: Float, height: Float, team: Team) {
        holder.components.set(BillboardComponent())
        holder.isEnabled = false
        // One box, scaled: bars come in as many widths as there are robots, and a new mesh for each held up the frame it landed in.
        let bar = Models.box(1, 1, 1), size = SIMD3<Float>(width, height, 0.0004), edge = SIMD3<Float>(height * 0.7, height * 0.7, 0)
        Models.add(holder, bar, Models.glow(UIColor(red: 0.03, green: 0.03, blue: 0.055, alpha: 1)), at: .zero, scale: size + edge)
        // Each grows from the left end: its pivot is there.
        for (pivot, color, z) in [(lost, Palette.white, Float(0.0004)), (left, team.color, Float(0.0008))] {
            pivot.position = SIMD3<Float>(-width / 2, 0, z)
            holder.addChild(pivot)
            Models.add(pivot, bar, Models.glow(color), at: SIMD3<Float>(width / 2, 0, 0), scale: size)
        }
    }

    /// `now`: the share that's left. Nothing hurt shows no bar.
    func show(_ now: Float, visible: Bool, dt: Float) {
        let now = max(0, min(1, now))
        if now < share - 0.0005 { wait = Self.hold }
        share = now
        wait -= dt
        trail = max(share, wait > 0 ? trail : trail - Self.drain * dt)
        let shown = visible && share < 0.999 && share > 0
        if holder.isEnabled != shown { holder.isEnabled = shown }
        guard shown else { return }
        for (pivot, reach) in [(left, share), (lost, trail)] where abs(pivot.scale.x - reach) > 0.0005 {
            pivot.scale = SIMD3<Float>(max(reach, 0.001), 1, 1)
        }
    }
}

extension GameController {
    /// The six base buildings' bars, over each one once it's hurt. Kept in a list rather than looked up by name: this runs
    /// every frame.
    func updateHealthBars(dt: Float) {
        guard let board else { return }
        let live = phase == .battle || phase == .results
        if healthBars.count != 6 || healthBars.first?.holder.parent !== board {
            guard live else { return }
            healthBars.forEach { $0.holder.removeFromParent() }
            healthBars = (0..<6).map { k in
                let bar = HealthBar(width: k % 3 == 1 ? 0.08 : 0.056, height: 0.0036, team: k < 3 ? .player : .enemy)
                board.addChild(bar.holder)
                return bar
            }
        }
        for (k, bar) in healthBars.enumerated() {
            let team: Team = k < 3 ? .player : .enemy
            let slot = k % 3
            let spot = slot == 1 ? Layout.coreSpot(team) : Layout.turretSpot(team, lane: slot == 0 ? 0 : 2)
            // Yours clears the slingshot on top of your core.
            bar.holder.position = spot + SIMD3<Float>(0, k == 1 ? 0.165 : slot == 1 ? 0.135 : 0.125, 0)
            // Last Stand has no enemy base to show.
            bar.show(Float(structureHealth[k]), visible: live && (team == .player || siege == nil), dt: dt)
        }
    }
}
