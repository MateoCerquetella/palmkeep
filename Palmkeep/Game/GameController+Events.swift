import Foundation
import RealityKit
import UIKit
import simd

/// Grid events: every half minute or so (from level 3) the city's grid glitches and the fight
/// changes for a few seconds, so no two battles play out the same.
enum GridEvent: String, CaseIterable {
    /// Every turret on the board, theirs and yours, goes offline: a window to push.
    case emp
    /// Gravity fails: flicks cost nothing and throw harder.
    case zeroG
    /// After a warning, a laser wall sweeps across the board and fries every robot on the ground, both sides'.
    case laser
    /// Hover cars cut across the board in lit lanes and knock off whatever's in the way (GameController+Traffic).
    case traffic

    var title: String {
        switch self {
        case .emp: return "EMP BURST"
        case .zeroG: return "GRAVITY GLITCH"
        case .laser: return "LASER SWEEP"
        case .traffic: return "HOVER TRAFFIC"
        }
    }

    /// The scoreboard's sentence-case name (banners shout the title).
    var label: String {
        switch self {
        case .emp: return "EMP burst"
        case .zeroG: return "Gravity glitch"
        case .laser: return "Laser sweep"
        case .traffic: return "Hover traffic"
        }
    }

    /// Seconds it lasts once it starts (the laser's includes its warning; traffic's is per level,
    /// GameController.eventLength).
    var length: Float {
        switch self {
        case .emp: return Tuning.empLength
        case .zeroG: return Tuning.zeroGLength
        case .laser: return Tuning.laserWarning + Tuning.laserSweep
        case .traffic: return Tuning.trafficWarning + Tuning.trafficCross + Tuning.trafficStagger
        }
    }

    /// The events a level can roll, one more kind every district or so: none before level 3,
    /// hover traffic from Skyline (level 5), the laser from level 6.
    static func pool(for level: Level) -> [GridEvent] {
        guard level.id >= 3 else { return [] }
        if level.district == 0 { return [.emp, .zeroG] }
        return level.id >= 6 ? allCases : [.emp, .zeroG, .traffic]
    }

    /// The first campaign level that rolls this event (the brief marks it new there).
    var firstLevel: Int? { Campaign.levels.first { GridEvent.pool(for: $0).contains(self) }?.id }

    /// Seconds between events: 36 on level 3, a second and a half less every level after, so the
    /// city gets busier as you go (24 by the Overlord).
    static func gap(for level: Level) -> Float {
        max(22, Tuning.eventEvery - 1.5 * Float(max(level.id - 3, 0)))
    }
}

extension Tuning {
    static let firstEvent: Float = 40
    static let eventEvery: Float = 36
    static let empLength: Float = 6
    static let zeroGLength: Float = 7
    /// Zero-G flicks throw this much harder.
    static let zeroGPower: Float = 1.3
    static let laserWarning: Float = 2.5
    static let laserSweep: Float = 3
    static let laserDamage: Float = 140
    /// Half the laser wall's thickness, for hits.
    static let laserReach: Float = 0.012
}

/// The event running now.
struct ActiveEvent {
    let kind: GridEvent
    var time: Float = 0
    /// Robots the laser has already burned this sweep.
    var burned: Set<ObjectIdentifier> = []
}

extension GameController {
    var zeroG: Bool { activeEvent?.kind == .zeroG || gauntlet?.twist == .zeroG }

    func tickEvents(dt: Float) {
        guard tutorialStep == nil, board != nil else { return }
        guard var event = activeEvent else {
            let twist = gauntlet?.twist
            // The Gauntlet keeps the three original events (a Grid Storm round rolls them all): it
            // is tuned on its own, and traffic's free ring-outs carried skilled runs to the end.
            let base = gauntlet != nil ? GridEvent.allCases.filter { $0 != .traffic } : GridEvent.pool(for: level)
            let pool = (twist == .storm ? GridEvent.allCases : base).filter { !(twist == .zeroG && $0 == .zeroG) }
            guard !pool.isEmpty, battleTime >= nextEvent else { return }
            // Never the same twice in a row.
            let pick = pool.filter { $0 != lastEvent }.randomElement() ?? pool[0]
            startEvent(pick)
            return
        }
        event.time += dt
        activeEvent = event
        if event.kind == .laser { tickLaser(dt: dt) }
        if event.kind == .traffic { tickTraffic(time: event.time) }
        let length = eventLength(event.kind)
        let left = Int((length - event.time).rounded(.up))
        let line = event.kind == .laser && event.time < Tuning.laserWarning ? "\(event.kind.label) in \(left)" : "\(event.kind.label) · \(left)s"
        if line != eventLine { eventLine = line }
        if event.time >= length { endEvent() }
    }

    func startEvent(_ kind: GridEvent) {
        lastEvent = kind
        activeEvent = ActiveEvent(kind: kind)
        let gap = gauntlet?.twist == .storm ? Tuning.stormEvery : (gauntlet != nil || siege != nil ? Tuning.eventEvery : GridEvent.gap(for: level)) + Float.random(in: -4...4)
        nextEvent = battleTime + eventLength(kind) + gap
        let at = SIMD3<Float>(0, 0.09, 0.02)
        switch kind {
        case .emp:
            popup(kind.title, at: at, style: .banner, tone: .cyan, detail: "ALL TURRETS OFFLINE · PUSH!", life: 2)
            effects.shockwave(at: SIMD3<Float>(0, 0.003, 0), radius: Layout.halfDepth, color: Palette.cyan, life: 0.6)
            for c in combatants where c.isAlive && c.isStructure && c.role != .core {
                c.stun = max(c.stun, Tuning.empLength)
                setState(c, .stunned)
                effects.sparks(at: c.aimPoint, color: Palette.cyan, count: 8, speed: 0.12)
            }
            play(.zap)
            play(.alarm)
        case .zeroG:
            popup(kind.title, at: at, style: .banner, tone: .magenta, detail: "FREE FLICKS · \(Int(Tuning.zeroGLength))s", life: 2)
            effects.shockwave(at: SIMD3<Float>(0, 0.003, 0), radius: Layout.halfDepth, color: Palette.magenta, life: 0.6)
            play(.whoosh)
            play(.star)
        case .laser:
            popup(kind.title, at: at, style: .banner, tone: .red, detail: "KEEP YOUR ROBOTS BACK", life: 2)
            showLaser()
            play(.alarm)
        case .traffic:
            popup(kind.title, at: at, style: .banner, tone: .gold, detail: "CLEAR THE LIT LANES", life: 2)
            startTraffic()
            play(.horn)
        }
    }

    /// How long an event runs on this level.
    func eventLength(_ kind: GridEvent) -> Float { kind == .traffic ? trafficLength : kind.length }

    func endEvent() {
        guard activeEvent != nil else { return }
        activeEvent = nil
        laser?.removeFromParent()
        laser = nil
        endTraffic()
        eventLine = nil
    }

    // MARK: - The laser

    /// Where the wall is across the board (x), or nil while it's still a warning line at the edge.
    var laserX: Float? {
        guard let event = activeEvent, event.kind == .laser, event.time >= Tuning.laserWarning else { return nil }
        let k = min(1, (event.time - Tuning.laserWarning) / Tuning.laserSweep)
        let edge = Layout.halfWidth + 0.02
        return -edge + 2 * edge * k
    }

    private func showLaser() {
        guard let board else { return }
        laser?.removeFromParent()
        let wall = Entity()
        wall.name = "laser"
        let depth = Layout.halfDepth * 2
        // The beam: a bright core in a soft red glow, tall enough to read, thin enough to dodge.
        Models.add(wall, Models.box(0.003, 0.035, depth), Models.glow(Palette.red), at: SIMD3<Float>(0, 0.0175, 0))
        Models.add(wall, Models.box(0.012, 0.04, depth), Models.glow(Palette.red, opacity: 0.25), at: SIMD3<Float>(0, 0.02, 0))
        // Emitters at both ends of the board.
        for z in [-1, 1] as [Float] {
            Models.add(wall, Models.box(0.01, 0.05, 0.01), Models.glow(Palette.magenta), at: SIMD3<Float>(0, 0.025, z * (Layout.halfDepth + 0.006)))
        }
        wall.position = SIMD3<Float>(-(Layout.halfWidth + 0.02), 0, 0)
        board.addChild(wall)
        laser = wall
    }

    private func tickLaser(dt: Float) {
        guard let wall = laser, var event = activeEvent else { return }
        guard let x = laserX else {
            // The warning: the wall flickers at the edge.
            wall.isEnabled = Int(event.time * 8) % 2 == 0
            return
        }
        wall.isEnabled = true
        wall.position.x = x
        var fried = 0
        for c in combatants where c.role == .unit && c.isTargetable && !c.isFlying
            && !event.burned.contains(ObjectIdentifier(c)) && abs(c.position.x - x) < Tuning.laserReach + c.stats.radius {
            event.burned.insert(ObjectIdentifier(c))
            damage(c, Tuning.laserDamage, from: nil, team: c.team == .player ? .enemy : .player)
            effects.sparks(at: c.aimPoint, color: Palette.red, count: 6, speed: 0.14)
            fried += 1
        }
        activeEvent = event
        if fried > 0 { play(.laser, at: SIMD3<Float>(x, 0.02, 0)) }
    }
}
