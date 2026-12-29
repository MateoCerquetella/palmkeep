import Foundation
import RealityKit
import simd

/// Level 1's first run teaches by showing: a ghost fingertip drags a card onto the board, two
/// robots walk in and a gold ring says "flick me", then the fingertip pulls the slingshot back.
/// Two short words each, no paragraphs.
extension GameController {
    func beginTutorial() {
        tutorialStep = 0
        ai.enabled = false
        let finger = Models.ghostFinger()
        board?.addChild(finger)
        tutorialProps = [finger]
        // Over the middle of your half: any nearer and your own core stands in front of it.
        popup("DRAG A CARD", at: SIMD3<Float>(0, 0.08, 0.1), style: .hint, tone: .gold,
              detail: "onto your side of the board")
    }

    func endTutorial() {
        tutorialProps.forEach { $0.removeFromParent() }
        tutorialProps = []
        for p in popups where p.style == .hint { removePopup(p.id) }
        if tutorialStep != nil { tutorialStep = nil }
    }

    func tickTutorial(dt: Float) {
        guard let step = tutorialStep else { return }
        let t = Float(clock)
        switch step {
        case 0:
            // The ghost fingertip carries an invisible card from the first slot to the lane.
            if let finger = tutorialProps.first {
                let k = (t * 0.6).truncatingRemainder(dividingBy: 1)
                let from = GameController.cardHome(0) + SIMD3<Float>(0, 0.02, 0)
                let to = SIMD3<Float>(Layout.lanes[1], 0.03, 0.16)
                let e = k < 0.75 ? k / 0.75 : 1
                var p = lerp(from, to, e * e * (3 - 2 * e))
                p.y += sin(e * .pi) * 0.04
                finger.position = p
                finger.scale = SIMD3<Float>(repeating: k < 0.75 ? 1 : max(0.01, 1 - (k - 0.75) * 4))
            }
            if stats.deployed >= 1 {
                tutorialStep = 1
                for p in popups where p.style == .hint { removePopup(p.id) }
                tutorialProps.first?.removeFromParent()
                let cue = Models.flickCue()
                cue.scale = SIMD3<Float>(0.03, 1, 0.03)
                board?.addChild(cue)
                tutorialProps = [cue]
                _ = spawn(.scrappers, team: .enemy, at: SIMD3<Float>(Layout.lanes[2], 0, -0.1), cardLevel: 1, count: 2)
                // Behind where they walk in: they come toward you, out from under it.
                popup("FLICK THEM!", at: SIMD3<Float>(Layout.lanes[2], 0.06, -0.16), style: .hint, tone: .gold,
                      detail: tracking.handTrackingAvailable ? "middle finger on thumb, then snap it out" : "look at one and tap your fingers")
            }
        case 1:
            let robots = combatants.filter { $0.team == .enemy && $0.role == .unit && $0.isTargetable }
            if let cue = tutorialProps.first, let nearest = robots.max(by: { $0.position.z < $1.position.z }) {
                cue.position = nearest.position + SIMD3<Float>(0, 0.002, 0)
                let pulse = 1 + sin(t * 7) * 0.15
                cue.scale = SIMD3<Float>(0.028 * pulse, 1, 0.028 * pulse)
            }
            if stats.flicks >= 1 || battleTime > 40 || robots.isEmpty && battleTime > 8 {
                tutorialStep = 2
                tutorialSlingEnds = battleTime + 25
                for p in popups where p.style == .hint { removePopup(p.id) }
                tutorialProps.forEach { $0.removeFromParent() }
                let finger = Models.ghostFinger()
                board?.addChild(finger)
                tutorialProps = [finger]
                popup("SLINGSHOT", at: Self.slingHintSpot, style: .hint, tone: .gold, detail: Self.slingHint)
            }
        case 2:
            // The ghost fingertip closes on the shockbot, draws it back and lets go. Not while your own hand is on it.
            if let finger = tutorialProps.first {
                let k = (t * 0.55).truncatingRemainder(dividingBy: 1)
                let e = min(max((k - 0.15) / 0.55, 0), 1)
                finger.position = Layout.slingRest + SIMD3<Float>(0, -0.015, 0.085) * (e * e * (3 - 2 * e))
                finger.scale = SIMD3<Float>(repeating: k < 0.8 ? 1 : max(0.01, 1 - (k - 0.8) * 8))
                finger.isEnabled = sling?.grip == nil
            }
            // Always something to shoot at.
            if !combatants.contains(where: { $0.team == .enemy && $0.role == .unit && $0.isAlive }) {
                _ = spawn(.scrappers, team: .enemy, at: SIMD3<Float>(Layout.lanes[1], 0, -0.1), cardLevel: 1, count: 2)
            }
            if stats.shockbots >= 1 || battleTime > tutorialSlingEnds {
                tutorialStep = 3
                tutorialProps.forEach { $0.removeFromParent() }
                tutorialProps = []
                for p in popups where p.style == .hint { removePopup(p.id) }
                popup("DESTROY THEIR CORE", at: SIMD3<Float>(0, 0.09, -0.1), style: .banner, tone: .gold,
                      detail: "each turret is a star", life: 2.6)
                ai.enabled = true
                tutorialStep = nil
            }
        default:
            tutorialStep = nil
        }
    }
}
