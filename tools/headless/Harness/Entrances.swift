import Foundation
import RealityKit
import simd

/// Who you're up against, in light, while you read the brief; and the card you've won, before the results say so.
@MainActor
func entranceChecks() {
    print("Before and after a fight")
    let w = World()
    w.setUp(level: 5)
    let g = w.game
    func standing() -> [Herald] { g.heralds.filter { $0.root.parent === g.board && $0.root.isEnabled } }
    check(g.phase == .ready && g.heralds.count == min(3, g.level.enemyDeck.filter { $0.role == .unit }.count) && standing().isEmpty,
          "the brief is up, and they're on their way")
    w.idle(1.5)
    check(standing().count == g.heralds.count, "a second later \(g.heralds.count) of the mission's robots stand there")
    func shadows(_ e: Entity) -> Bool { e.components.has(GroundingShadowComponent.self) || e.children.contains(where: shadows) }
    check(g.heralds.allSatisfy { lights($0.root).contains { if case .transparent = $0.blending { true } else { false } } && !shadows($0.root) }, "made of light: you see through them, and they have no shadow")
    check(g.heralds.allSatisfy { $0.root.position.z < -0.1 && $0.root.position.z > -0.2 && g.onSolidGround($0.root.position) }, "on their half, and not over a hole")
    check(!g.combatants.contains { c in g.heralds.contains { $0.root === c.entity } } && g.combatants.allSatisfy { $0.isBaseBuilding }, "only for show: nobody's in the fight yet")
    let eye = g.effects.eye, one = g.heralds[0], way = simd_normalize((eye - one.root.position).flat)
    check(simd_dot(one.root.orientation.act(SIMD3(0, 0, 1)), way) > 0.99, "it looks at you")
    let size = one.root.scale
    check(simd_distance(size, .one) < 0.02, "and its picture is steady (\(size))")

    // Your finger in it.
    w.tracking.injectHandsAuthorized(true)
    defer { w.tracking.injectHandsAuthorized(false) }
    let there = w.world(one.middle), off = SIMD3<Float>(0, 0.25, 0)
    w.step(left: HandPose(fistAt: there + off))
    check(!one.isShaking, "your hand over the board does nothing to it")
    for k in stride(from: Float(1), through: 0, by: -0.1) { w.step(left: HandPose(fistAt: there + off * k)) }
    check(one.isShaking && g.heralds.dropFirst().allSatisfy { !$0.isShaking }, "your finger in it makes it shake, and only that one")
    for _ in 0..<Int((Tuning.heraldShake + 0.2) / dt) { w.step(left: HandPose(fistAt: there)) }
    check(!one.isShaking, "once: not for as long as you leave it there")
    w.idle(0.2)

    g.startBattle()
    w.idle(0.4)
    check(g.heralds.isEmpty && g.board?.children.contains { $0.name == "herald" } == false, "FIGHT, and they go out")

    // The boss by itself, and nobody in the lab.
    for (level, who) in [(4, Boss.foreman), (8, .architect), (12, .overlord)] {
        w.setUp(level: level)
        w.idle(1)
        check(standing().count == 1 && g.onSolidGround(g.heralds[0].root.position), "mission \(level): \(who.name) alone, and not over the hole")
    }
    g.prepareLevel(12)
    check(g.heralds.count == 1 && g.board!.children.filter { $0.name == "herald" }.count == 1, "set up again, there's still one")
    let room = World()
    room.setUp()
    room.game.startLab()
    room.idle(1)
    check(room.game.lab && room.game.heralds.isEmpty, "the lab has nobody to face")

    // The card you've won.
    w.setUp(level: 2)
    g.progress = Progress()
    g.progress.stars[1] = 1
    w.fight()
    let card = g.level.unlocks!
    check(!g.progress.unlocked.contains(card) && g.prize == nil, "a mission with a new card, \(card.title())")
    let core = w.base(.enemy, .core)!
    g.damage(core, core.hp + 1, from: nil, team: .player)
    w.step()
    check(g.prizeCard == card && g.prize?.root.isEnabled == false, "their core goes: its picture gets ready, out of sight")
    w.idle(2.2)
    check(g.phase == .battle && g.prize?.root.isEnabled == true && g.popups.contains { $0.text == "NEW CARD" && $0.detail == card.title() }, "then it comes up out of the wreck, and says what it is")
    w.idle(1)
    let root = g.prize!.root
    check(g.phase == .battle && simd_distance(root.position, GameController.prizeSpot) < 0.01, "and hangs over their half before the results are up (\(root.position))")
    let towards = simd_normalize(g.effects.eye - root.position)
    check(simd_dot(root.orientation.act(SIMD3(0, 1, 0)), towards) > 0.97 && root.orientation.act(SIMD3(0, 0, -1)).y > 0.5, "its face to you, the right way up")
    check(abs(root.scale.x * Models.cardSize.y - Tuning.prizeHeight) < 0.002, "\(Int(Tuning.prizeHeight * 100)) cm tall")
    w.idle(1.5)
    check(g.phase == .results && g.result?.unlocked == card && g.progress.unlocked.contains(card), "the results come, and it's yours")
    w.idle(Tuning.prizeLeave + 0.1)
    check(g.prize == nil && g.prizeCard == nil && root.parent == nil, "it goes to its place on them")
    g.retry()
    w.fight()
    if let core = w.base(.enemy, .core) { g.damage(core, core.hp + 1, from: nil, team: .player) }
    w.step()
    check(g.prizeCard == nil && (g.endTimer ?? 9) <= 2.2, "won again there's none, and no longer wait")

    // Won on the clock: their core still stands. And off you go before it's over.
    g.prepareLevel(3)
    w.fight()
    g.finish(won: true)
    let second = g.level.unlocks!
    w.idle(1.3)
    check(g.prize?.root.isEnabled == true && g.prize!.from.y > 0.1, "won on the clock, it comes off their core's roof")
    g.prepareLevel(4)
    check(g.prize == nil && g.prizeCard == nil && g.progress.unlocked.contains(second) && g.board?.children.contains { $0.name == "prize" } == false,
          "leave in the middle of it, and it's yours all the same")
    w.fight()
    g.finish(won: false)
    w.step()
    check(g.prizeCard == nil, "a fight you lose brings none")
}
