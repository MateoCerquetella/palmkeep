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
    /// Hover cars cut across the board in lit lanes and knock off whatever's in the way (GameController+Traffic).
    case traffic

    var title: String {
        switch self {
        case .emp: return "EMP BURST"
        case .zeroG: return "GRAVITY GLITCH"
        case .traffic: return "HOVER TRAFFIC"
        }
    }

    /// The scoreboard's sentence-case name (banners shout the title).
    var label: String {
        switch self {
        case .emp: return "EMP burst"
        case .zeroG: return "Gravity glitch"
        case .traffic: return "Hover traffic"
        }
    }

    /// Seconds it lasts once it starts (traffic's is per level, GameController.eventLength).
    var length: Float {
        switch self {
        case .emp: return Tuning.empLength
        case .zeroG: return Tuning.zeroGLength
        case .traffic: return Tuning.trafficWarning + Tuning.trafficCross + Tuning.trafficStagger
        }
    }

    /// The events a level can roll: none before level 3, hover traffic from the second district on.
    static func pool(for level: Level) -> [GridEvent] {
        guard level.id >= 3 else { return [] }
        return level.district == 0 ? [.emp, .zeroG] : allCases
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
}

/// The event running now.
struct ActiveEvent {
    let kind: GridEvent
    var time: Float = 0
}

extension GameController {
    var zeroG: Bool { activeEvent?.kind == .zeroG || gauntlet?.twist == .zeroG }

    func tickEvents(dt: Float) {
        guard tutorialStep == nil, board != nil else { return }
        guard var event = activeEvent else {
            let twist = gauntlet?.twist
            // The Gauntlet has no traffic but in a Grid Storm round: its free ring-outs carried skilled
            // runs to the end.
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
        if event.kind == .traffic { tickTraffic(time: event.time) }
        let length = eventLength(event.kind)
        let left = Int((length - event.time).rounded(.up))
        let line = "\(event.kind.label) \(left)s"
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
            popup(kind.title, at: at, style: .banner, tone: .cyan, detail: "Towers and turrets offline. Push!", life: 2)
            effects.shockwave(at: SIMD3<Float>(0, 0.003, 0), radius: Layout.halfDepth, color: Palette.cyan, life: 0.6)
            for c in combatants where c.isAlive && c.isStructure && c.role != .core {
                c.stun = max(c.stun, Tuning.empLength)
                setState(c, .stunned)
                effects.sparks(at: c.aimPoint, color: Palette.cyan, count: 8, speed: 0.12)
            }
            play(.zap)
            play(.alarm)
        case .zeroG:
            popup(kind.title, at: at, style: .banner, tone: .magenta, detail: "Free flicks for \(Int(Tuning.zeroGLength)) s", life: 2)
            effects.shockwave(at: SIMD3<Float>(0, 0.003, 0), radius: Layout.halfDepth, color: Palette.magenta, life: 0.6)
            play(.whoosh)
            play(.star)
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
        endTraffic()
        eventLine = nil
    }
}
