import Foundation
import RealityKit
import simd

/// The three moves the first mission teaches, and how to get a crawler off your hand: each a short film of your own glove doing it,
/// shot in Blender (tools/assets/render_lessons.py), its pictures laid out on one sheet to be read like a page.
enum Lesson: String, CaseIterable {
    case drag, flick, sling, shake, slam, bump

    static let frames = 36, across = 6, perSecond = 15.0
    static var seconds: Float { Float(frames) / Float(perSecond) }

    /// The one picture that says the most, for whoever wants nothing to move.
    var still: Int {
        switch self {
        case .drag: return 16
        case .flick: return 16
        case .sling: return 17
        case .shake: return 10
        case .slam: return 15
        case .bump: return 16
        }
    }

    var sheet: String { "lesson-" + rawValue }
}

/// Level 1's first run teaches by showing. A film beside the board has your own hand doing it, over and over, and on the board a
/// light goes where your hand should: a card's way to your side, then a ring round a robot to flick, then back with the slingshot
/// and off at one of theirs. A few words each, no paragraphs, and no clock running while you find out.
extension GameController {
    /// Where the films are shown: always beside their half, clear of their towers.
    static var lessonSpot: SIMD3<Float> { SIMD3<Float>(-Layout.halfWidth - 0.075, 0.15, -0.12) }

    /// This fight starts with the lesson: mission 1, until you've been through it.
    var lessonAhead: Bool { level.tutorial && !progress.tutorialDone }

    func beginTutorial() {
        tutorialStep = 0
        lessonTime = 0
        ai.enabled = false
        teach(.drag, "DRAG A CARD", "onto your side of the board", with: Models.guide())
        // Out until the countdown is over.
        tutorialProps.first?.isEnabled = false
    }

    func endTutorial() {
        tutorialProps.forEach { $0.removeFromParent() }
        tutorialProps = []
        for p in popups where p.style == .hint { removePopup(p.id) }
        if tutorialStep != nil { tutorialStep = nil }
    }

    /// The next step: its film and its few words, and what shows it on the board.
    private func teach(_ lesson: Lesson?, _ title: String, _ detail: String, with prop: Entity) {
        for p in popups where p.style == .hint { removePopup(p.id) }
        tutorialProps.forEach { $0.removeFromParent() }
        tutorialProps = [prop]
        board?.addChild(prop)
        tutorialClock = 0
        popup(title, at: Self.lessonSpot, style: .hint, tone: .gold, detail: detail, lesson: lesson)
    }

    /// A film on its own in a later fight, for something you haven't done yet.
    func remind(_ lesson: Lesson, _ title: String, _ detail: String, life: Float) {
        for p in popups where p.style == .hint { removePopup(p.id) }
        popup(title, at: Self.lessonSpot, style: .hint, tone: .gold, detail: detail, life: life, lesson: lesson)
    }

    func tickTutorial(dt: Float) {
        guard let step = tutorialStep else { return }
        tutorialClock += dt
        lessonTime += dt
        let theirs = combatants.filter { $0.team == .enemy && $0.role == .unit && $0.isAlive }
        switch step {
        case 0:
            guard stats.deployed >= 1 else { return showCard(dt: dt) }
            tutorialStep = 1
            if activeSlot == nil {
                hideGhost()
                showZones(false)
            }
            let cue = Models.flickCue()
            cue.scale = SIMD3<Float>(0.03, 1, 0.03)
            _ = spawn(.scrappers, team: .enemy, at: SIMD3<Float>(Layout.lanes[2], 0, -0.1), cardLevel: 1, count: 2)
            // Without your hands to see there's no flick to show: a tap does it.
            let hands = tracking.handTrackingAvailable
            teach(hands ? .flick : nil, "FLICK THEM!", hands ? "middle finger on thumb, then snap it out" : "look at one and tap your fingers", with: cue)
        case 1:
            let robots = theirs.filter(\.isTargetable)
            if let cue = tutorialProps.first, let nearest = robots.max(by: { $0.position.z < $1.position.z }) {
                cue.position = nearest.position + SIMD3<Float>(0, 0.002, 0)
                let pulse = 1 + sin(tutorialClock * 7) * 0.15
                cue.scale = SIMD3<Float>(0.028 * pulse, 1, 0.028 * pulse)
            }
            if stats.flicks >= 1 || lessonTime > 40 || robots.isEmpty && lessonTime > 8 {
                tutorialStep = 2
                tutorialSlingEnds = lessonTime + 25
                teach(.sling, "SLINGSHOT", Self.slingHint, with: Models.guide())
            }
        case 2:
            showSling(at: theirs.min { simd_distance($0.position, Layout.slingRest) < simd_distance($1.position, Layout.slingRest) }, dt: dt)
            // Always something to shoot at.
            if theirs.isEmpty {
                _ = spawn(.scrappers, team: .enemy, at: SIMD3<Float>(Layout.lanes[1], 0, -0.1), cardLevel: 1, count: 2)
            }
            if stats.shockbots >= 1 || lessonTime > tutorialSlingEnds {
                endTutorial()
                headline("DESTROY THEIR CORE", tone: .gold, detail: "each tower is a star", life: 2.6)
                ai.enabled = true
            }
        default:
            tutorialStep = nil
        }
    }

    // MARK: - The light

    /// It picks up your first card, takes it over to your side, and there stand the robots you'd get. Not with a card in your own hand.
    private func showCard(dt: Float) {
        guard activeSlot == nil, let card = cards[0] else {
            tutorialClock = 0
            return shine(at: .zero, 0, dt: dt)
        }
        // From the start, and again after a card that came back.
        if tutorialClock <= dt { showZones(true) }
        let t = tutorialClock.truncatingRemainder(dividingBy: Lesson.seconds)
        // In front of your own core as you see it, or that would hide it.
        let spot = SIMD3<Float>(Layout.lanes[1], 0, 0.08)
        let over = eased(t, 0.45, 1.15)
        let way = lerp(card.root.position + SIMD3<Float>(0, 0.03, 0.01), spot + SIMD3<Float>(0, 0.02, 0), over)
        shine(at: way + SIMD3<Float>(0, sin(over * .pi) * 0.05, 0), eased(t, 0, 0.25) - eased(t, 1.6, 1.8), dt: dt)
        showGhost(for: card.kind, at: spot, valid: true, shown: t > 0.9 && t < 1.9)
    }

    /// It draws the shockbot back, away from the one it's meant for, and lets go. Not while your own hand is on it.
    private func showSling(at prey: Combatant?, dt: Float) {
        guard sling?.grip == nil, let prey else {
            tutorialClock = 0
            return shine(at: .zero, 0, dt: dt)
        }
        let t = tutorialClock.truncatingRemainder(dividingBy: Lesson.seconds)
        let ahead = simd_normalize((prey.position - Layout.slingRest).flat + SIMD3<Float>(0, 0, -1e-4))
        let drawn = Layout.slingRest - ahead * 0.085 - SIMD3<Float>(0, 0.015, 0)
        let gone = min(max((t - 1.2) / 0.3, 0), 1)
        let way = gone > 0 ? lerp(drawn, prey.aimPoint, gone) : lerp(Layout.slingRest, drawn, eased(t, 0.45, 0.95))
        shine(at: way + SIMD3<Float>(0, sin(gone * .pi) * 0.05, 0), eased(t, 0, 0.25) - eased(t, 1.45, 1.55), dt: dt)
    }

    /// Puts the light at `p`, this big, with a tail behind it when it's on the move.
    private func shine(at p: SIMD3<Float>, _ size: Float, dt: Float) {
        guard let light = tutorialProps.first else { return }
        let on = size > 0.02
        if light.isEnabled != on { light.isEnabled = on }
        guard on else { return }
        let velocity = (p - light.position) / max(dt, 1e-4)
        light.position = p
        light.scale = SIMD3<Float>(repeating: size * (1 + 0.12 * sin(tutorialClock * 9)))
        // (Faster than that it hasn't flown: it's back at the start.)
        if (0.05...4).contains(simd_length(velocity)), beats(Effects.streaksPerSecond, tutorialClock, dt) {
            effects.streak(at: p, velocity: velocity, color: Palette.gold, width: 0.03)
        }
    }
}

/// 0 until `t` is `a`, 1 from `b` on, and gently from one to the other.
private func eased(_ t: Float, _ a: Float, _ b: Float) -> Float {
    let k = min(max((t - a) / (b - a), 0), 1)
    return k * k * (3 - 2 * k)
}
