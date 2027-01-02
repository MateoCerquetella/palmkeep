// The cards on your arm: raised, held still, taken and carried to the board with simulated hands.
import Foundation
import RealityKit
import simd

@MainActor
func armDeckChecks() {
    print("Cards on your arm")
    let w = World()
    w.setUp(level: 2)
    let g = w.game
    g.setBoardSize(1)
    g.ai.enabled = false
    w.tracking.injectHandsAuthorized(true)
    defer {
        w.tracking.injectHandsAuthorized(false)
        w.tracking.injectHead(nil)
        g.cardsOnArm = false
    }
    w.fight()
    let eye = g.seatEye
    let look = simd_normalize(w.world(.zero) - eye)
    let right = simd_normalize(w.board.convert(direction: SIMD3(1, 0, 0), to: g.root))
    let up = SIMD3<Float>(0, 1, 0)
    /// A forearm centred on `mid`, running along `way` from elbow to wrist.
    func arm(at mid: SIMD3<Float>, along way: SIMD3<Float>) -> HandPose {
        var pose = HandPose(flickAt: mid + way * 0.19, loaded: false)
        pose.wrist = mid + way * 0.11
        pose.forearm = mid - way * 0.11
        pose.middleKnuckle = pose.wrist + way * 0.08
        return pose
    }
    /// Your head there, looking along `way`.
    func head(at p: SIMD3<Float>, looking way: SIMD3<Float>) {
        let z = -simd_normalize(way), x = simd_normalize(simd_cross(up, z)), y = simd_cross(z, x)
        w.tracking.injectHead(simd_float4x4(SIMD4(x, 0), SIMD4(y, 0), SIMD4(z, 0), SIMD4(p, 1)))
    }
    func hold(left: HandPose? = nil, right: HandPose? = nil, _ seconds: Float) {
        for _ in 0..<Int(seconds / dt) { w.step(left: left, right: right) }
    }
    var out: Bool { g.cards.compactMap { $0 }.count == 4 && g.cards.allSatisfy { $0!.root.isEnabled } }
    var onTray: Bool { out && (0..<4).allSatisfy { simd_distance(g.cards[$0]!.root.position, GameController.cardHome($0)) < 0.02 } }
    let mid = eye + look * 0.42
    let across = arm(at: mid, along: right)
    hold(left: across, 0.5)
    check(!g.cardsOnArm && !g.armDeck.raised && onTray, "it's an option: until you turn it on, your cards stay on the tray")
    g.cardsOnArm = true
    hold(0.5)
    check(onTray, "turned on, they still wait on the tray")
    // Reaching over the board, arm pointing away from you: not a raised arm.
    hold(left: arm(at: mid, along: simd_normalize(look + right * 0.3)), 0.5)
    check(!g.armDeck.raised && onTray, "an arm reaching for the board doesn't bring them over")
    hold(left: across, 0.08)
    hold(0.3)
    check(!g.armDeck.raised, "nor does one passing by")

    hold(left: across, 0.6)
    check(g.armDeck.raised && g.armDeck.onLeft && out, "raise your left forearm across your view: the cards hop to it")
    /// Card `i`, where you see it (your hands are there too), the way it faces, and how big it is (1 is life size).
    func at(_ i: Int) -> SIMD3<Float> { g.cards[i]!.root.position(relativeTo: nil) }
    func face(_ i: Int) -> SIMD3<Float> { simd_normalize(w.board.convert(direction: g.cards[i]!.root.orientation.act(up), to: g.root)) }
    func size(_ i: Int) -> Float { g.cards[i]!.root.scale.x * g.boardScale * g.lean.grown }
    check((0..<4).allSatisfy { at($0).y > mid.y + 0.06 && simd_distance(at($0), mid) < 0.2 } && simd_dot(at(3) - at(0), right) > 0.15 && abs(at(3).y - at(0).y) < 0.01,
          "in a level row above it, left to right")
    check(simd_dot(face(1), simd_normalize(eye - at(1))) > 0.98, "facing you")
    check((1..<4).allSatisfy { simd_dot(face($0), face(0)) > 0.9999 }, "all four at one tilt")

    // Steady: an arm is never quite still, and nor are you.
    hold(left: across, 0.5)
    var from = (0..<4).map(at), most: Float = 0
    for k in 0..<Int(3 / dt) {
        let t = Float(k) * dt * 2 * .pi
        let tremble = SIMD3<Float>(sin(t * 9) * 0.006, sin(t * 7.3) * 0.007 + sin(t * 0.4) * 0.008, sin(t * 11) * 0.006)
        head(at: eye + SIMD3(sin(t * 0.7) * 0.02, sin(t * 1.3) * 0.01, sin(t * 0.5) * 0.02), looking: look)
        w.step(left: arm(at: mid + tremble, along: simd_normalize(right + up * sin(t * 6) * 0.05)))
        most = max(most, (0..<4).map { simd_distance(at($0), from[$0]) }.max()!)
    }
    check(most < 0.0015, "a trembling arm and a swaying head don't move them (\(most * 1000) mm)")
    g.rattle(1)
    from = (0..<4).map(at)
    most = 0
    for _ in 0..<30 {
        w.step(left: across)
        most = max(most, (0..<4).map { simd_distance(at($0), from[$0]) }.max()!)
    }
    check(most < 0.0015, "nor does a boss's stomp on the board (\(most * 1000) mm)")
    // They come along when it really moves.
    var step: Float = 0
    for k in 1...150 {
        let was = at(1)
        w.step(left: arm(at: mid + (right * 0.1 + up * 0.05) * min(Float(k) / 30, 1), along: right))
        step = max(step, simd_distance(at(1), was))
    }
    let moved = mid + right * 0.1 + up * 0.05
    check(simd_distance((at(1) + at(2)) / 2, moved + up * Tuning.armLift) < 0.04 && step < 0.02,
          "move it and they glide after it (\(step * 1000) mm a frame at most)")
    hold(left: across, 1.5)
    // Looking down at the board to see where a card should go: they stay.
    head(at: eye, looking: simd_normalize(SIMD3(look.x, look.y, look.z) - right * 1.6))
    hold(left: across, 1.5)
    check(g.armDeck.raised, "look somewhere else and they stay on your arm")
    head(at: eye, looking: look)

    // Your other hand comes for one: they hold still, whatever the arm does, and they don't leave.
    let reaching = HandPose(holding: at(0) + (eye - at(0)) * 0.08, gap: 0.06)
    hold(left: across, right: reaching, 0.1)
    let centre = g.armDeck.center
    hold(left: arm(at: mid + SIMD3(0, 0.06, 0), along: right), right: reaching, 0.3)
    check(g.armDeck.center == centre, "they hold still while your other hand reaches for one")
    hold(right: reaching, 2)
    check(g.armDeck.raised && g.armDeck.center == centre, "even when it hides your arm from the headset")
    hold(left: across, 0.5)
    hold(0.9)
    let kept = g.armDeck.raised
    hold(0.6)
    check(kept && !g.armDeck.raised, "an arm out of sight for a moment keeps them; for longer, they go back")
    hold(left: across, 1)

    // Taking one: the card at your fingertips stands out, and comes when they close.
    g.energy = 10
    let plain = size(2)
    /// The free hand at a card, fingers apart, then closed on it.
    func reach(_ i: Int) { for _ in 0..<30 { w.step(left: across, right: HandPose(holding: at(i), gap: 0.05)) } }
    func pinch(_ p: SIMD3<Float>, left: HandPose? = nil) {
        for k in 1...8 { w.step(left: left ?? across, right: HandPose(holding: p, gap: 0.05 - 0.005 * Float(k))) }
    }
    func open(_ p: SIMD3<Float>, left: HandPose? = nil) {
        for k in 1...8 { w.step(left: left ?? across, right: HandPose(holding: p, gap: 0.01 + 0.005 * Float(k))) }
    }
    reach(2)
    check(g.armDeck.near == 2 && size(2) > plain * 1.05, "the card at your fingertips stands out")
    let units = w.mine.count
    let kind = g.hand[2]!
    let place = at(2)
    pinch(place)
    check(g.carry?.hand == 1 && g.activeSlot == 2 && g.cards[2]!.carried != nil, "close them and it's yours")
    // Over to the board, with the system's own idea of the drag shouting over it, and the arm coming down halfway.
    let spot = SIMD3<Float>(Layout.lanes[0], 0, Layout.deployFront + 0.08)
    let over = w.board.convert(position: spot + SIMD3(0, 0.06, 0), to: nil)
    var off: Float = 0, seen: Float = 1, sizes: [Float] = [], others: Float = 0
    let rest = [0, 1, 3].map(at)
    let down = arm(at: mid - SIMD3(0, 0.45, 0) - look * 0.3, along: right)
    for k in 1...90 {
        let t = min(Float(k) / 70, 1)
        let hand = lerp(place, over, t * t * (3 - 2 * t))
        g.handleDrag(on: g.cards[2]!.root, to: SIMD3(3, 3, 3))
        w.step(left: k < 40 ? across : down, right: HandPose(holding: hand, gap: 0.01))
        if k > 10 { off = max(off, simd_distance(at(2), hand)) }
        if g.seen(at(2)).y * g.boardScale > 0.22 {
            seen = min(seen, simd_dot(face(2), simd_normalize(eye - at(2))))
            sizes.append(size(2))
        }
        others = max(others, zip([0, 1, 3].map(at), rest).map { simd_distance($0, $1) }.max()!)
    }
    check(off < 0.06, "it goes where your fingers go (\(off * 1000) mm behind at most)")
    check(seen > 0.9, "facing you all the way, not edge on (\(seen))")
    check(sizes.allSatisfy { $0 > 0.45 && $0 < 1.15 } && size(2) < 0.6, "no bigger than it was, and small over the board (\(sizes.first!) to \(size(2)))")
    check(others < 0.002 && g.armDeck.raised, "the others wait where they are, even with your arm down")
    check(g.ghost?.root.isEnabled == true && simd_distance(g.ghost!.root.position.xz, spot.xz) < 0.02, "its robots show where they'll land")
    let paid = g.energy
    let next = g.nextCard
    open(over, left: down)
    check(g.carry == nil && g.energy < paid - Float(kind.cost) + 0.3 && g.hand[2] == next, "open them and it plays")
    let mine = w.mine
    check(kind.role != .unit || mine.count > units && mine.allSatisfy { simd_distance($0.flat, spot.xz) < 0.12 }, "right there")
    // The system notices late, and says so about the card that took its place.
    let charged = g.energy
    g.handleDrag(on: g.cards[2]!.root, to: g.inRoom(over))
    let grabbed = g.cards[2]!.carried != nil
    g.handleDragEnded(on: g.cards[2]!.root)
    check(!grabbed && g.energy == charged, "and the system's drag, a moment late, doesn't play the next one too")
    hold(left: down, 1.4)
    check(!g.armDeck.raised && onTray, "lower it and they hop back to the tray, never out of sight")

    // Second thoughts.
    hold(left: across, 1)
    g.energy = 10
    reach(1)
    let home = at(1)
    pinch(home)
    let had = g.carry != nil
    for k in 1...20 { w.step(left: across, right: HandPose(holding: home + up * 0.004 * min(Float(k), 10), gap: 0.01)) }
    open(home + up * 0.04)
    hold(left: across, 0.6)
    check(had && g.carry == nil && g.energy > 9.9 && g.activeSlot == nil && simd_distance(at(1), home) < 0.02, "let go by your arm, it goes back to it")
    // Even with your arm over the board.
    let low = arm(at: w.world(SIMD3(0, 0.12, 0.12)), along: right)
    hold(left: low, 1.5)
    let overBoard = g.seen(at(1)).z < Layout.halfDepth - 0.02
    let there = at(1)
    for _ in 0..<30 { w.step(left: low, right: HandPose(holding: there, gap: 0.05)) }
    pinch(there, left: low)
    let shown = g.ghost?.root.isEnabled ?? false
    open(there, left: low)
    check(overBoard && !shown && g.energy > 9.9, "even when your arm is over the board")
    hold(left: across, 1.5)

    // ARKit loses the hand for a moment on the way.
    reach(0)
    let start = at(0)
    pinch(start)
    hold(left: across, 0.4)
    let still = g.carry != nil
    for _ in 0..<20 { w.step(left: across, right: HandPose(holding: over, gap: 0.01)) }
    check(still && simd_distance(at(0), over) < 0.05, "a hand out of sight for a moment still has it")
    hold(left: across, 1.5)
    check(g.carry == nil && g.activeSlot == nil && g.energy > 9.9 && simd_distance(at(0), start) < 0.02, "for longer, it goes back")

    // Looked at, and pinched from your lap.
    let lap = eye - SIMD3(0, 0.6, 0) + right * 0.2
    for _ in 0..<10 { w.step(left: across, right: HandPose(holding: lap, gap: 0.05)) }
    pinch(lap)
    let before = at(1)
    g.handleDrag(on: g.cards[1]!.root, to: g.inRoom(before))
    let taken = g.carry?.hand == 1
    let way = w.world(SIMD3(0, 0.1, 0.15)) - before
    for k in 1...60 { w.step(left: across, right: HandPose(holding: lap + way * min(Float(k) / 40, 1), gap: 0.01)) }
    check(taken && simd_distance(at(1), before + way) < 0.01, "looked at and pinched from your lap, it moves as your hand does")
    let ready = g.energy
    w.step(left: across, right: HandPose(holding: lap + way, gap: 0.018))
    g.handleDragEnded(on: g.cards[1]!.root)
    check(g.carry == nil && g.energy < ready, "and plays as soon as the system sees them open")
    hold(left: across, 1)

    // The raised hand's own fingers touching.
    var own = across
    for k in 1...10 {
        (own.thumbTip, own.indexTip) = (at(3), at(3) + SIMD3(0, 0.05 - 0.0045 * Float(k), 0))
        w.step(left: own)
    }
    g.handleDrag(on: g.cards[3]!.root, to: g.inRoom(at(3)))
    check(g.carry == nil && g.activeSlot == nil, "the raised hand's own fingers take nothing")
    g.handleDragEnded(on: g.cards[3]!.root)

    // A quick pinch picks it; another on the board plays it there.
    hold(left: across, 0.5)
    g.energy = 10
    reach(1)
    pinch(at(1))
    g.handleTap(on: g.cards[1]!.root, worldPoint: g.inRoom(at(1)))
    open(at(1))
    let picked = g.activeSlot == 1 && g.cards[1]!.carried == nil
    g.handleTap(on: w.board, worldPoint: w.world(spot))
    check(picked && g.energy < 9.9, "a quick pinch picks one, and a tap on the board plays it")

    // The other arm, and the same size whatever the board's.
    hold(2)
    hold(right: arm(at: mid, along: -right), 0.6)
    check(g.armDeck.raised && !g.armDeck.onLeft && simd_dot(at(3) - at(0), right) > 0.15, "the right arm does it too, and the row still reads left to right")
    for board: Float in [0.5, 1.8] {
        w.setUp(level: 2)
        g.setBoardSize(board)
        w.fight()
        let eye = g.seatEye, look = simd_normalize(w.world(.zero) - eye)
        head(at: eye, looking: look)
        let across = arm(at: eye + look * 0.42 + up * 0.05, along: right)
        hold(left: across, 1)
        let on = size(1)
        for _ in 0..<20 { w.step(left: across, right: HandPose(holding: at(1), gap: 0.05)) }
        pinch(at(1), left: across)
        for _ in 0..<40 { w.step(left: across, right: HandPose(holding: eye + look * 0.3 + up * 0.1, gap: 0.01)) }
        check(g.armDeck.raised && abs(on / Tuning.armCardScale - 1) < 0.05 && abs(size(1) / Tuning.armCardScale - 0.85) < 0.1, "a board at \(board): \(on) on your arm, \(size(1)) in your fingers")
        g.cancelDrag()
        w.setUp(level: 2)
        g.setBoardSize(1)
        g.boardSized = false
    }
    w.fight()
    hold(left: across, 0.6)
    // Hand tracking off mid-fight: back on the tray.
    w.tracking.injectHandsAuthorized(false)
    w.idle(1)
    check(!g.armDeckActive && onTray, "with tracking gone, they're back on the tray")
}
