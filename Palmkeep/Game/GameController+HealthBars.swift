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
    private var beat: Float = 0

    /// Seconds the white stands, and how fast it goes (shares of the bar a second).
    private static let hold: Float = 0.3
    private static let drain: Float = 1.1
    /// Under this much a building's bar beats: it needs you.
    private static let low: Float = 0.25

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

    /// `now`: the share that's left. Nothing hurt shows no bar. `calls`: it asks for help when there's little left.
    func show(_ now: Float, visible: Bool, dt: Float, calls: Bool = false) {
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
        guard calls && share < Self.low || beat != 0 else { return }
        beat = calls && share < Self.low ? (beat + dt * 1.6).truncatingRemainder(dividingBy: 1) + 1e-4 : 0
        // Up fast, and slowly back.
        let swell = beat == 0 ? 0 : exp(-4 * beat)
        holder.scale = SIMD3<Float>(1 + 0.12 * swell, 1 + 0.9 * swell, 1)
    }
}

/// How much of each side's base is left, 0 to 1. If the stars are even when time's up, whoever has more of it wins.
struct BaseLeft: Equatable {
    var you = 1.0
    var them = 1.0
}

extension BaseLeft {
    /// From what's left of the six buildings (`GameController.structureHealth`). Without its core there's nothing left of a base.
    init(_ buildings: [Double]) {
        func share(_ three: ArraySlice<Double>) -> Double {
            three[three.startIndex + 1] == 0 ? 0 : (three.reduce(0, +) / 3 * 40).rounded(.up) / 40
        }
        you = share(buildings[0..<3])
        them = share(buildings[3..<6])
    }
}

extension GameController {
    /// The six base buildings' bars, over each one once it's hurt. Kept in a list rather than looked up by name: this runs
    /// every frame.
    func updateHealthBars(dt: Float) {
        guard let board else { return }
        // (Once it's decided there's nothing left to watch.)
        let live = phase == .battle && endTimer == nil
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
            // Yours is on the front of its foot: over it, it would lie across whoever's fighting behind.
            bar.holder.position = spot + (k == 1 ? SIMD3<Float>(0, 0.014, 0.056) : SIMD3<Float>(0, slot == 1 ? 0.135 : 0.125, 0))
            // Last Stand has no enemy base to show, and Scrap Ball none at all.
            bar.show(Float(structureHealth[k]), visible: live && ball == nil && (team == .player || siege == nil), dt: dt, calls: team == .player)
        }
    }
}
