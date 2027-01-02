import Foundation
import RealityKit
import simd

/// visionOS fades what's too near your face: lean in, and the game is drawn further off and bigger, so it looks the same and stays.
@MainActor
func leanInChecks() {
    print("Leaning in")
    let w = World()
    w.setUp(level: 2)
    let g = w.game
    g.ai.enabled = false
    defer { w.tracking.injectHead(nil) }
    w.fight()
    for c in w.enemies { g.kill(c, by: nil) }
    let robot = g.spawn(.scrappers, team: .enemy, at: SIMD3(0.08, 0, 0.1), cardLevel: 1, count: 1).first!
    w.idle(0.7)
    robot.stats.speed = 0
    /// Your head at `p` in the room, looking at the robot.
    let there = w.world(robot.aimPoint)
    func head(at p: SIMD3<Float>) {
        let z = simd_normalize(p - there), x = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), z)), y = simd_cross(z, x)
        w.tracking.injectHead(simd_float4x4(SIMD4(x, 0), SIMD4(y, 0), SIMD4(z, 0), SIMD4(p, 1)))
    }
    let way = simd_normalize(SIMD3<Float>(0.1, 0.8, 0.6))
    w.step()
    check(g.root.transform == .identity, "with no head pose the game is where it is")
    head(at: there + way * 0.75)
    w.step()
    check(g.root.transform == .identity, "nor does anything change at arm's length")
    var sat = true
    for up in stride(from: Float(0.46), through: 0.6, by: 0.02) {
        for back in stride(from: Float(0.08), through: 0.4, by: 0.04) {
            head(at: w.world(SIMD3(0, up / g.boardScale, Layout.energyBar.z + back / g.boardScale)))
            w.step()
            sat = sat && g.root.transform == .identity
        }
    }
    check(sat, "nor while you sit up at your table, your eyes 46 cm over it or more")

    let eye = there + way * 0.22
    head(at: eye)
    w.step()
    let drawn = robot.entity.position(relativeTo: nil), real = robot.entity.position(relativeTo: g.root)
    let near = simd_distance(real, eye), far = simd_distance(drawn, eye)
    check(near < 0.3 && far >= Tuning.clearOfEyes - 1e-3, "your face \(Int(near * 100)) cm from a robot, it's drawn \(Int(far * 100)) cm off: too far to fade")
    check(simd_distance(simd_normalize(drawn - eye), simd_normalize(real - eye)) < 1e-3, "in the same place before your eyes")
    let grown = robot.entity.convert(position: SIMD3(0, 0.03, 0), to: nil) - drawn, was = robot.entity.convert(position: SIMD3(0, 0.03, 0), to: g.root) - real
    check(abs(simd_length(grown) / far - simd_length(was) / near) < 1e-3, "and as big in your view as it would have been")
    check(simd_distance(g.inRoom(drawn), real) < 1e-4, "what you look at and pinch is found where it is in the room")

    // Your real finger flicks it where it is, which is as far as your table lets it go, and where you see it.
    let right = w.board.convert(direction: SIMD3(1, 0, 0), to: g.root)
    for (place, spot) in [("on your table", real), ("halfway", lerp(real, drawn, 0.5)), ("where you see it", drawn)] {
        let one = g.spawn(.scrappers, team: .enemy, at: SIMD3(0.08, 0, 0.1), cardLevel: 1, count: 1).first!
        w.idle(0.7)
        one.stats.speed = 0
        for other in w.enemies where other !== one { g.kill(other, by: nil) }
        g.flickCharges = g.maxFlickCharges
        let beside = spot + (robot.aimPoint - robot.position) * g.boardScale - right * 0.02
        for _ in 0..<12 { w.step(right: HandPose(flickAt: beside, loaded: true)) }
        check(one.flinch != .zero, "held by a robot \(place), your finger makes it lean away")
        for k in 1...6 { w.step(right: HandPose(flickAt: beside + right * (0.02 * Float(k)), loaded: false)) }
        check(one.state == .airborne || one.state == .falling, "and flicks it there")
    }

    // All the way in and out again, a centimetre at a time: it never jumps, and nothing comes too near before your nose is on it.
    var last: Float = 1, jump: Float = 0, closest: Float = 1
    for cm in stride(from: 90, through: 16, by: -1) {
        let p = there + way * (Float(cm) / 100)
        head(at: p)
        w.step()
        let now = g.root.scale.x
        jump = max(jump, abs(now - last))
        last = now
        for c in g.combatants where c.isAlive && c.isStructure { closest = min(closest, simd_distance(c.entity.position(relativeTo: nil), p)) }
    }
    check(jump < 0.3 && last > 1.5, "it grows smoothly as you come closer (\(last) times, at most \(jump) in one step)")
    check(closest >= Tuning.clearOfEyes - 0.02, "no building ever comes nearer than \(Int(closest * 100)) cm")
    head(at: there + way * 0.9)
    w.step()
    check(g.root.transform == .identity, "sit back, and it's all where it was")

    boardInHand()
    onYourHands()
}

/// Every way to move the board by hand, with your head over it. What it's drawn like follows your eyes, and your hand follows that: if it
/// changed while you hold it, it'd go round and round, and the board came at your face.
@MainActor
private func boardInHand() {
    let w = World()
    w.setUp(level: 2)
    let g = w.game
    defer {
        w.tracking.injectHead(nil)
        w.tracking.injectTable(nil)
    }
    func head(at p: SIMD3<Float>) {
        var pose = matrix_identity_float4x4
        pose.columns.3 = SIMD4(p, 1)
        w.tracking.injectHead(pose)
    }
    var slip: Float = 0, grew = 0, runs = 0, nearest: Float = 1, leap: Float = 0
    for table in [false, true] {
        for handle in ["handle-move", "handle-surface", "handle-corner-1", "handle-corner-3"] {
            for up in stride(from: Float(0.24), through: 0.48, by: 0.08) {
                for way in [SIMD3<Float>(0, 0, 0.14), SIMD3(0.05, 0.12, 0.1), SIMD3(0, 0.16, 0), SIMD3(-0.08, -0.05, -0.1)] {
                    g.boardFloats = false
                    w.neverSized()
                    g.boardSize = 1
                    g.resetToPlacement()
                    let surface = TableSurface(center: SIMD3(0, 0.74, -0.8), yaw: 0, width: 1.2, depth: 0.8)
                    w.tracking.injectTable(table ? surface : nil)
                    w.tracking.injectHead(nil)
                    if table { g.placeOnTable(surface) } else { g.placeInFront() }
                    w.step()
                    // (Your head never keeps still either.)
                    let eye = w.world(SIMD3(0, up / g.boardScale, Layout.halfDepth + 0.1))
                    head(at: eye)
                    w.idle(0.5)
                    let grip = g.board!.findEntity(named: handle)!, before = g.lean.grown
                    // Where your fingers close on it, and where they go.
                    let hold = grip.position(relativeTo: nil), axis = g.boardPose.yaw
                    g.handleDrag(on: grip, to: g.inRoom(hold))
                    for k in 0...54 {
                        let t = min(Float(k) / 36, 1)
                        let hand = hold + yawRotation(axis).act(way) * t
                        head(at: eye + SIMD3(sin(Float(k) * 0.2) * 0.01, 0, sin(Float(k) * 0.13) * 0.01))
                        w.step()
                        g.handleDrag(on: grip, to: g.inRoom(hand))
                        let off = (grip.position(relativeTo: nil) - hand)
                        // A corner keeps to the table and to the sizes there are, and a board on a table to the table.
                        if handle == "handle-move" || handle == "handle-surface" { slip = max(slip, simd_length(table ? off.flat : off)) }
                        if abs(g.lean.grown - before) > 1e-4 { grew += 1 }
                    }
                    runs += 1
                    let held = simd_distance(grip.position(relativeTo: nil), eye)
                    nearest = min(nearest, held)
                    // Let go: it goes as far off as it should be, and not all at once.
                    g.handleDragEnded(on: grip)
                    for _ in 0..<90 {
                        let was = g.lean.grown
                        w.step()
                        leap = max(leap, abs(g.lean.grown - was))
                    }
                }
            }
        }
    }
    check(grew == 0, "in your hand the board keeps the size it's drawn at (\(runs) drags)")
    check(slip < 0.012, "and goes exactly where your hand does (\(slip * 1000) mm off at most)")
    check(nearest > 0.1, "it never comes at your face (\(nearest * 100) cm at the nearest)")
    check(leap < 0.15, "let go, it settles without a jump (\(leap) times in a frame)")

    // Both hands.
    g.boardFloats = false
    w.neverSized()
    g.boardSize = 1
    w.tracking.injectTable(nil)
    w.tracking.injectHead(nil)
    g.resetToPlacement()
    g.placeInFront()
    w.step()
    head(at: w.world(SIMD3(0, 0.3, 0.4)))
    w.idle(0.5)
    let grown = g.lean.grown, spots = [SIMD3<Float>(-0.15, 0, 0.1), SIMD3(0.15, 0, 0.1)]
    let from = spots.map { w.board.convert(position: $0, to: nil) }
    var most: Float = 0
    w.hold(from[0], from[1], 0.1)
    for k in 0...60 {
        let by = SIMD3<Float>(0.02, 0.1, 0.1) * min(Float(k) / 40, 1)
        w.step(left: HandPose(pinchAt: from[0] + by), right: HandPose(pinchAt: from[1] + by))
        most = max(most, abs(g.lean.grown - grown))
    }
    w.hold(from[0] + SIMD3(0.02, 0.1, 0.1), from[1] + SIMD3(0.02, 0.1, 0.1))
    let now = spots.map { w.board.convert(position: $0, to: nil) }
    check(grown > 1.1 && most == 0, "nor does it change in both hands (\(grown) times as big)")
    let off = (0..<2).map { simd_distance(now[$0], from[$0] + SIMD3(0.02, 0.1, 0.1)) }.max()!
    check(off < 0.02, "and what's between them stays between them (\(off * 1000) mm off)")
    w.step()
}

/// What's drawn on your real hands stays on them, at its real size, however far you lean in.
@MainActor
private func onYourHands() {
    let w = World()
    w.setUp(level: 5)
    let g = w.game
    g.ai.enabled = false
    w.tracking.injectHandsAuthorized(true)
    defer {
        w.tracking.injectHandsAuthorized(false)
        w.tracking.injectHead(nil)
        g.cardsOnArm = false
        g.handGlowOn = false
    }
    w.fight()
    w.quiet()
    let spot = w.world(SIMD3(0.05, 0.02, 0.1)), up = SIMD3<Float>(0, 1, 0)
    func head(at p: SIMD3<Float>, looking there: SIMD3<Float>) {
        let z = simd_normalize(p - there), x = simd_normalize(simd_cross(up, z)), y = simd_cross(z, x)
        w.tracking.injectHead(simd_float4x4(SIMD4(x, 0), SIMD4(y, 0), SIMD4(z, 0), SIMD4(p, 1)))
    }
    let close = spot + SIMD3(0, 0.22, 0.14), eye = spot + SIMD3(0, 0.5, 0.4)
    head(at: eye, looking: spot)

    // A crawler.
    let (on, hand) = w.jam(1, over: SIMD3(0.05, 0, 0.1))
    guard let crawler = on.first, crawler.state == .latched, g.lean.grown == 1 else { return check(false, "a crawler gets on your hand") }
    // (It's only its full size there once it has landed.)
    w.step(right: hand)
    func skin() -> Float { hand.gap(to: crawler.entity.position(relativeTo: nil)) }
    func size() -> Float { crawler.entity.scale.x * g.boardScale * g.lean.grown }
    let away = skin(), big = size()
    var furthest: Float = 0, grown: Float = 1, swells: Float = 0
    for k in 0...40 {
        head(at: lerp(eye, close, Float(k) / 40), looking: spot)
        w.step(right: hand)
        (furthest, grown) = (max(furthest, skin()), max(grown, g.lean.grown))
        swells = max(swells, abs(size() - big))
    }
    check(grown > 1.3 && crawler.state == .latched, "lean in with a crawler on your hand (\(grown) times as big)")
    check(furthest < max(away * 1.6, 0.016) && swells < 1e-4, "and it stays on it, no bigger than it was (\(furthest * 1000) mm from the bone, \(away * 1000) before)")
    let there = crawler.entity.position(relativeTo: nil)
    w.keep(left: HandPose(holding: there, gap: 0.05).withOutline(), right: hand, for: 0.3)
    for k in 0...8 { w.step(left: HandPose(holding: there, gap: 0.05 - 0.005 * Float(k)).withOutline(), right: hand) }
    check(!crawler.isAlive && w.says("CRUSHED"), "your other hand crushes it there")

    // A glove, and its arm.
    g.handGlowOn = true
    w.keep(right: hand, for: 0.1)
    if let glove = g.gloves[1] {
        let wrist = glove.palm.position(relativeTo: nil), finger = glove.fingers[1][0].position(relativeTo: nil)
        check(g.lean.grown > 1.3 && simd_distance(wrist, hand.wrist) < 1e-4 && simd_distance(finger, hand.outline[1][1]) < 1e-4, "your glove is on your hand")
        let long = glove.palm.convert(position: SIMD3(0, 0, -GloveFit.palmLength), to: nil) - wrist
        check(abs(simd_length(long) - simd_distance(hand.wrist, hand.middleKnuckle)) < 1e-4, "and fits it")
    } else {
        check(false, "a tracked hand wears a glove")
    }
    g.handGlowOn = false

    // Cards on your arm.
    g.cardsOnArm = true
    let look = simd_normalize(SIMD3<Float>(0, -0.15, -1)), across = simd_normalize(simd_cross(look, up)), mid = close + look * 0.3
    head(at: close, looking: mid)
    var arm = HandPose(flickAt: mid + across * 0.19, loaded: false)
    (arm.wrist, arm.forearm, arm.middleKnuckle) = (mid + across * 0.11, mid - across * 0.11, mid + across * 0.19)
    w.keep(left: arm, for: 1)
    let middle = (0..<4).map { g.cards[$0]!.root.position(relativeTo: nil) }.reduce(.zero, +) / 4
    check(g.armDeck.raised && g.lean.grown > 1.3 && simd_length((middle - mid).flat) < 0.05 && middle.y > mid.y + 0.05 && middle.y < mid.y + 0.15,
          "the cards stand over your arm (\((middle - mid) * 100) cm from it)")
    check(abs(g.cards[1]!.root.scale.x * g.boardScale * g.lean.grown - Tuning.armCardScale) < 0.12, "at the size they always have")
    let still = (0..<4).map { g.cards[$0]!.root.position(relativeTo: nil) }
    var (strays, least, most): (Float, Float, Float) = (0, g.lean.grown, g.lean.grown)
    for k in 0..<270 {
        let t = Float(k) * dt * 2 * .pi
        head(at: close + SIMD3(sin(t * 0.7), sin(t * 1.3) * 0.5, sin(t * 0.5)) * 0.03, looking: mid)
        w.step(left: arm)
        (least, most) = (min(least, g.lean.grown), max(most, g.lean.grown))
        strays = max(strays, (0..<4).map { simd_distance(g.cards[$0]!.root.position(relativeTo: nil), still[$0]) }.max()!)
    }
    check(most - least > 0.1 && strays < 0.0015, "and as still as ever while your head sways (\(least) to \(most) times, \(strays * 1000) mm)")
    head(at: close, looking: mid)
    // Your other hand takes one.
    let card = g.cards[1]!.root.position(relativeTo: nil)
    for k in 0...10 { w.step(left: arm, right: HandPose(holding: card, gap: 0.06 - 0.005 * Float(k))) }
    check(g.carry?.slot == 1, "and your other hand can take one")
    let out = card + across * 0.2 - up * 0.05
    for k in 0...30 { w.step(left: arm, right: HandPose(holding: lerp(card, out, Float(k) / 20 < 1 ? Float(k) / 20 : 1), gap: 0.01)) }
    check(simd_distance(g.cards[1]!.root.position(relativeTo: nil), out) < 0.02, "it goes where your fingers do")
    g.cancelDrag()
    g.cardsOnArm = false
    w.idle(0.5)

    // The slingshot, taken where it is and where you see it.
    let seat = w.world(Layout.slingRest) + SIMD3(0, 0.26, 0.16)
    head(at: seat, looking: w.world(Layout.slingRest))
    w.idle(0.3)
    let real = w.world(Layout.slingRest), drawn = w.board.convert(position: Layout.slingRest, to: nil)
    check(g.lean.grown > 1.15 && simd_distance(real, drawn) > 0.05, "over the slingshot it's drawn \(Int(simd_distance(real, drawn) * 100)) cm further off")
    for (place, at) in [("where it is", real), ("where you see it", drawn)] {
        for k in 0...12 { w.step(right: HandPose(holding: at, gap: 0.06 - 0.0042 * Float(k))) }
        check(w.sling.grip == .hand(1), "pinch the shockbot \(place) and you have it")
        let pouch = w.sling.pouch.position(relativeTo: nil), pull = SIMD3<Float>(0, 0.01, 0.06)
        for k in 0...40 { w.step(right: HandPose(holding: at + pull * min(Float(k) / 20, 1), gap: 0.01)) }
        let went = w.sling.pouch.position(relativeTo: nil) - pouch
        check(simd_distance(went, pull) < 0.006, "and it comes back as far as your hand does (\(simd_distance(went, pull) * 1000) mm off)")
        g.dropSling()
        w.idle(1)
    }
}
