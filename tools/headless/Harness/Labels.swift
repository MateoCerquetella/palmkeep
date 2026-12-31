import Foundation
import RealityKit
import simd

/// The share of the smaller one's plate that two callouts cover of each other, as you see them. Its own sum, not the game's:
/// where each corner of a plate turned to your eyes lands on a picture taken from there.
@MainActor
private func covered(_ a: Popup, _ b: Popup, in g: GameController) -> Float {
    guard let p = g.popupAnchors[a.id]?.entity.position, let q = g.popupAnchors[b.id]?.entity.position else { return 0 }
    let eye = g.effects.eye, ahead = simd_normalize((p + q) / 2 - eye)
    let right = simd_normalize(simd_cross(ahead, SIMD3<Float>(0, 1, 0))), up = simd_cross(right, ahead)
    func box(_ at: SIMD3<Float>, _ half: SIMD2<Float>) -> (low: SIMD2<Float>, high: SIMD2<Float>) {
        let d = at - eye, far = simd_dot(d, ahead)
        let mid = SIMD2<Float>(simd_dot(d, right), simd_dot(d, up)) / far
        return (mid - half / far, mid + half / far)
    }
    let (m, n) = (box(p, a.half), box(q, b.half))
    let wide = min(m.high.x, n.high.x) - max(m.low.x, n.low.x), high = min(m.high.y, n.high.y) - max(m.low.y, n.low.y)
    let smaller = min((m.high.x - m.low.x) * (m.high.y - m.low.y), (n.high.x - n.low.x) * (n.high.y - n.low.y))
    return max(wide, 0) * max(high, 0) / smaller
}

@MainActor
private func standing(_ g: GameController) -> [Popup] { g.popups.filter { $0.style == .callout && !$0.leaving } }

/// The most any two callouts cover of each other now.
@MainActor
private func worst(_ g: GameController) -> Float {
    let up = standing(g)
    var most: Float = 0
    for (k, a) in up.enumerated() { for b in up[(k + 1)...] { most = max(most, covered(a, b, in: g)) } }
    return most
}

@MainActor
func labelChecks() {
    print("Labels, as you see them")
    let w = World()
    w.setUp(level: 9)
    let g = w.game
    g.ai.enabled = false
    w.fight()

    // Four at one spot, one after another, and four across the board: whatever the angle, each has its own place, all its life.
    for (name, spots) in [("at one spot", [SIMD3<Float>(0.05, 0.06, -0.1)]),
                          ("one behind the other", [SIMD3(0, 0.05, 0.1), SIMD3(0.02, 0.05, 0.02), SIMD3(-0.02, 0.07, -0.05), SIMD3(0, 0.05, -0.12)])] {
        var most: Float = 0
        for k in 0..<Popup.maxCallouts {
            g.popup(["STOMP!", "STRIKE!", "SHIELD DOWN", "HACKED"][k], at: spots[k % spots.count], style: .callout,
                    detail: k % 2 == 0 ? "FLICK IT TO STOP IT" : nil, life: 2)
            for _ in 0..<12 { w.step(); most = max(most, worst(g)) }
        }
        for _ in 0..<60 { w.step(); most = max(most, worst(g)) }
        check(standing(g).count == Popup.maxCallouts && most < 0.001, "four labels \(name) never cover each other (\(percent(most)))")
        w.idle(3)
    }
    let a = g.popup("LEFT", at: SIMD3(-0.15, 0.05, 0)), b = g.popup("RIGHT", at: SIMD3(0.15, 0.05, 0))
    check(g.popupAnchors[a]?.entity.position == SIMD3(-0.15, 0.05, 0) && g.popupAnchors[b]?.entity.position == SIMD3(0.15, 0.05, 0),
          "and one that's in nobody's way stays where it was put")
    w.idle(2)

    let once = g.popup("NO ROOM HERE", at: SIMD3(0, 0.05, 0.1)), again = g.popup("NO ROOM HERE", at: SIMD3(0.01, 0.05, 0.1))
    check(standing(g).map(\.id) == [again] && once != again, "said twice in one place, it's one label")
    w.idle(2)
    // Your eyes right over a label: it still has somewhere to be.
    g.popup("STOMP!", at: g.effects.eye - SIMD3(0, 0.3, 0))
    let over = g.popup("STRIKE!", at: g.effects.eye - SIMD3(0, 0.32, 0))
    check(g.popupAnchors[over].map { ($0.entity.position.x + $0.entity.position.y).isFinite } == true, "even one you look straight down at")
    w.idle(2)
    g.nextSupply = 0
    w.step()
    g.nextSupply = 9999
    check(standing(g).contains { $0.text == "SUPPLY DROP" }, "a supply drop is announced")
    g.claimSupply(for: .player)
    check(!standing(g).contains { $0.text == "SUPPLY DROP" } && standing(g).contains { $0.text == "SUPPLY" }, "and once it's yours, only that is said")
    w.idle(2)

    // What a boss is up to is said over its head, and only while it's up to it.
    for who in Boss.allCases {
        let w = World()
        w.setUp(level: 9)
        let g = w.game
        g.ai.enabled = false
        w.fight()
        g.dropPod(at: SIMD3(0, 0, -0.2), boss: who)
        w.idle(Tuning.podWarning + Tuning.podFall + 1)
        guard let boss = g.combatants.first(where: \.isBoss) else { check(false, "\(who.name) comes"); continue }
        boss.stats.speed = 0
        g.deploy(.troopers, team: .player, at: boss.position + SIMD3(0.05, 0, 0.05))
        var told: Popup?
        for _ in 0..<900 where told == nil {
            w.step()
            told = boss.cue.flatMap { id in g.popups.first { $0.id == id } }
        }
        guard let told, let at = g.popupAnchors[told.id]?.entity.position else { check(false, "\(who.name) says what it's up to"); continue }
        let foot = at.y - told.half.y - boss.position.y
        check(boss.windup != nil && foot >= who.reach * boss.stats.scale, "\(who.name): \"\(told.text)\" clears its head (\(Int(foot * 1000)) mm up, it's \(Int(who.reach * boss.stats.scale * 1000)) mm)")
        g.flickCharges = 2
        g.tapFlick(boss)
        check(!g.popups.contains { $0.id == told.id } && boss.cue == nil && standing(g).contains { $0.text == "INTERRUPTED!" } && worst(g) < 0.001,
              "stopped, it says so in its place")
    }

    // And through whole fights.
    var labels: Set<Int> = [], hit: [String: Float] = [:], frames = 0
    for (run, level) in [3, 6, 9, 12].enumerated() {
        let w = World()
        w.setUp(level: level)
        w.seen = { g in
            frames += 1
            let up = standing(g)
            for a in up { labels.insert(run * 100_000 + a.id) }
            for (k, a) in up.enumerated() {
                for b in up[(k + 1)...] {
                    let much = covered(a, b, in: g)
                    if much > 0.02 { hit["\(level): \(a.text) / \(b.text) #\(a.id)", default: 0] = max(hit["\(level): \(a.text) / \(b.text) #\(a.id)"] ?? 0, much) }
                }
            }
        }
        _ = play(level: level, style: .skilled, in: w)
    }
    for (pair, much) in hit.sorted(by: { $0.value > $1.value }).prefix(12) { print("    \(pair): \(percent(much))") }
    check(labels.count > 60 && hit.isEmpty, "in four fights, \(labels.count) labels, none covers another (\(hit.count) did)")
}

private func percent(_ share: Float) -> String { "\(Int((share * 100).rounded())) %" }
