// The board on your table: placing it, its handles, both hands on it, and floating it.
import Foundation
import RealityKit
import simd

extension World {
    /// A corner of the board's slab, on the deck, in the room (0 near left, 1 near right, 2 far right, 3 far left).
    func corner(_ i: Int) -> SIMD3<Float> {
        let c = GameController.boardCorners[i]
        return world(SIMD3(c.x * (Layout.halfWidth + Slab.rim), 0, c.y * (Layout.halfDepth + Slab.rim)))
    }

    /// Drags a handle from where it is to `by` further: metres along the board's own right, up and toward you.
    func pull(_ handle: String, by: SIMD3<Float>, letGo: Bool = true) {
        let from = game.board!.findEntity(named: handle)!.position(relativeTo: nil)
        let along = yawRotation(game.boardPose.yaw).act(by)
        for k in 0...8 {
            game.dragHandle(named: handle, to: from + along * (Float(k) / 8))
            step()
        }
        guard letGo else { return }
        game.endHandleDrag()
        step()
    }

    /// Both hands pinching at two spots, held there for `seconds`.
    func hold(_ left: SIMD3<Float>, _ right: SIMD3<Float>, _ seconds: Float = 0.4) {
        for _ in 0..<max(1, Int(seconds / dt)) { step(left: HandPose(pinchAt: left), right: HandPose(pinchAt: right)) }
    }

    /// How high the board's underside lies in the room.
    var underside: Float { game.board!.position.y - game.deckLift * game.boardScale }
    /// How far the board leans toward you (radians).
    var lean: Float { acos(min(1, game.board!.orientation.act(SIMD3<Float>(0, 1, 0)).y)) }
    var towers: [Combatant] { game.combatants.filter { if case .tower = $0.role { return true } else { return false } } }
}

@MainActor
func placementChecks() {
    print("Placement and the board")
    let w = World()
    w.setUp()
    let g = w.game
    check(g.phase == .ready, "placing the board shows the level brief")
    check(g.combatants.filter { $0.isBaseBuilding }.count == 6, "two turrets and a core each side")
    check(["handle-corner-0", "handle-corner-3", "handle-move", "handle-turn"].allSatisfy { g.board?.findEntity(named: $0) != nil },
          "the board has a bracket on each corner, a bar to move it and a knob to turn it")
    check(g.handles?.isEnabled == true, "handles show before the fight")
    let p0 = g.board!.position
    w.pull("handle-move", by: SIMD3(0.1, 0, -0.05))
    check(simd_distance(g.board!.position, p0 + yawRotation(g.boardPose.yaw).act(SIMD3(0.1, 0, -0.05))) < 0.002, "the move bar slides the board")
    g.setBoardSize(1.0)
    check(abs(g.boardScale - 1) < 0.001, "the size buttons set the size")
    g.setBoardSize(50)
    check(g.boardScale == Tuning.boardScaleRange.upperBound, "and stop at the biggest")
    g.setBoardSize(1.0)

    // Touch-the-table placement.
    let t = World()
    t.game.boardSize = 1
    let tip = SIMD3<Float>(0.1, 0.75, -0.4)
    var pose = HandPose(flickAt: tip, loaded: false)
    pose.indexTip = tip
    pose.indexKnuckle = tip + SIMD3(0, 0.02, 0.08)
    pose.middleTip = pose.middleKnuckle + SIMD3(0, -0.02, 0.01)
    pose.ringTip = pose.ringKnuckle + SIMD3(0, -0.02, 0.01)
    pose.littleTip = pose.littleKnuckle + SIMD3(0, -0.02, 0.01)
    t.idle(1.0, right: pose)
    check(t.game.board != nil && t.game.phase == .ready, "pointing and holding a fingertip on the table drops the board")
    if let b = t.game.board {
        let near = b.convert(position: SIMD3(0, 0, Layout.halfDepth), to: nil)
        check(simd_distance(SIMD2(near.x, near.z), SIMD2(tip.x, tip.z)) < 0.04, "your edge of the board is where you touched")
    }
}

@MainActor
func handleChecks() {
    print("Resizing: the corner follows your fingers")
    let w = World()
    w.setUp()
    let g = w.game
    g.setBoardSize(1)
    func off(_ i: Int, _ p: SIMD3<Float>) -> Float { simd_distance(w.corner(i).flat, p.flat) }
    func width() -> Float { 2 * (Layout.halfWidth + Slab.rim) * g.boardScale }
    func depth() -> Float { 2 * (Layout.halfDepth + Slab.rim) * g.boardScale }

    var across = w.corner(3), held = w.corner(1), deep = depth()
    let wide = width()
    w.pull("handle-corner-1", by: SIMD3(0.07, 0, 0), letGo: false)
    let right = yawRotation(g.boardPose.yaw).act(SIMD3<Float>(1, 0, 0))
    check(off(1, held + right * 0.07) < 0.001, "the corner you hold is where your fingers are")
    check(off(3, across) < 0.001, "and the one across from it hasn't moved")
    check(abs(depth() - deep) < 0.001 && abs(width() - wide - 0.07) < 0.001, "pulled sideways it only gets wider (\(width()) x \(depth()) m)")
    check(w.towers.contains { abs(abs($0.position.x) - Layout.halfWidth * 0.625) < 0.001 }, "the turrets keep to their lanes while it stretches")
    let old = g.board
    g.endHandleDrag()
    w.step()
    check(g.board !== old && g.builtHalfWidth == Layout.halfWidth && g.phase == .ready && g.combatants.filter { $0.isBaseBuilding }.count == 6,
          "letting go builds the board at its new width")
    check(off(3, across) < 0.001 && off(1, held + right * 0.07) < 0.001, "in the same place")

    let wideNow = width()
    across = w.corner(1); held = w.corner(3); deep = depth()
    w.pull("handle-corner-3", by: SIMD3(0, 0, -0.1))
    check(abs(depth() - deep - 0.1) < 0.001 && abs(width() - wideNow) < 0.002, "pulled away from you it only gets deeper (\(width()) x \(depth()) m)")
    check(off(1, across) < 0.002, "and your own corner stays put")
    check(abs(g.boardSize - g.boardScale) < 1e-5, "the new size is remembered")
    let span = g.boardSpan
    check(abs(Float(span.x) - width() * 100) < 1 && abs(Float(span.y) - depth() * 100) < 1, "the brief shows it in centimetres (\(span.x) x \(span.y))")

    across = w.corner(2)
    w.pull("handle-corner-0", by: SIMD3(-4, 0, 4))
    check(g.boardScale <= Tuning.boardScaleRange.upperBound + 1e-4 && Layout.halfWidth <= Layout.widthRange.upperBound + 1e-4, "it stops at the biggest board")
    check(off(2, across) < 0.002, "still held by the far corner")
    w.pull("handle-corner-0", by: SIMD3(4, 0, -4))
    check(g.boardScale >= Tuning.boardScaleRange.lowerBound - 1e-4 && Layout.halfWidth >= Layout.widthRange.lowerBound - 1e-4, "and at the smallest")
    let handle = g.board!.findEntity(named: "handle-corner-0")!
    check(abs(handle.scale.x * g.boardScale - 1) < 0.001, "the handles stay finger-sized on any board")

    // The knob turns it, about its middle.
    g.setBoardSize(1)
    let yaw = g.boardYaw, middle = g.board!.position
    let knob = g.board!.findEntity(named: "handle-turn")!.position(relativeTo: nil)
    g.dragHandle(named: "handle-turn", to: knob)
    g.dragHandle(named: "handle-turn", to: middle + simd_quatf(angle: 0.3, axis: SIMD3(0, 1, 0)).act(knob - middle))
    g.endHandleDrag()
    check(abs((g.boardYaw - yaw).remainder(dividingBy: 2 * .pi) - 0.3) < 0.01 && simd_distance(g.board!.position, middle) < 1e-4,
          "swinging the knob round turns the board on the spot (\(g.boardYaw - yaw))")

    // Mid-fight: only when paused, and then only its size, never its shape.
    w.fight()
    let p = g.board!.position
    g.dragHandle(named: "handle-surface", to: p + SIMD3(0.1, 0, 0))
    check(g.handleDrag == nil, "dragging the board mid-fight does nothing")
    g.pause()
    let shape = Layout.halfWidth, size = g.boardScale
    across = w.corner(3)
    w.pull("handle-corner-1", by: SIMD3(0.06, 0, 0.09))
    check(g.boardScale > size * 1.05 && Layout.halfWidth == shape, "paused, a corner makes it bigger but keeps its shape")
    check(off(3, across) < 0.002, "from the corner across")
    let at = g.board!.position
    w.pull("handle-surface", by: SIMD3(0.05, 0, 0))
    check(abs(simd_distance(g.board!.position, at) - 0.05) < 0.002, "and dragging the board itself slides it")
    g.resume()
    w.idle(0.5)
}

@MainActor
func tableFitChecks() {
    print("The table is the board")
    // A 0.9 x 1.5 m table, you at its short end.
    let table = TableSurface(center: SIMD3(0, 0.75, -1), yaw: 0, width: 0.9, depth: 1.5)
    let end = Layout.fit(table, viewer: SIMD3(0, 1.6, 0), scaleRange: Tuning.boardScaleRange)
    check(abs(end.yaw) < 0.01, "your side faces you")
    check((Layout.halfDepth + Slab.rim) * end.scale <= 0.75 && (Layout.halfDepth + Slab.rim) * end.scale > 0.72, "the board runs the table's length (\(end.scale))")
    check(end.halfWidth * end.scale <= 0.45 && end.halfWidth * end.scale > 0.4, "and fills its width (\(end.halfWidth * end.scale) m of 0.45)")
    // The same table, you at its long side: the board turns and its width is capped.
    let side = Layout.fit(table, viewer: SIMD3(2, 1.6, -1), scaleRange: Tuning.boardScaleRange)
    check(abs(side.yaw - .pi / 2) < 0.01, "sit at the long side and the board turns to face you")
    check(Layout.halfDepth * side.scale <= 0.45 && side.halfWidth <= Layout.widthRange.upperBound, "and still fits (\(side.scale), \(side.halfWidth))")
    // A turned table.
    let turned = TableSurface(center: SIMD3(1, 0.7, -1), yaw: 0.5, width: 0.8, depth: 1.2)
    let t = Layout.fit(turned, viewer: SIMD3(1 + sin(0.5) * 2, 1.6, -1 + cos(0.5) * 2), scaleRange: Tuning.boardScaleRange)
    check(abs(t.yaw - 0.5) < 0.01, "a turned table turns the board with it")

    // Pick the table in the game: the board lands on it, fitted, and the lanes spread to match.
    let w = World()
    w.setUp()
    let g = w.game
    g.resetToPlacement()
    g.tracking.injectTable(table)
    g.placeOnTable(table)
    let rest = table.center.y + Tuning.tableLift
    check(g.phase == .ready && simd_distance(g.board!.position, table.center + SIMD3(0, Tuning.tableLift + Slab.thickness * g.boardScale, 0)) < 0.001,
          "picking a table puts the board on it, a hair above ARKit's plane")
    check(abs(Layout.halfWidth - end.halfWidth) < 0.001 && abs(g.boardScale - end.scale) < 0.001, "fitted edge to edge")
    check(w.towers.allSatisfy { Layout.inBounds($0.position) } && w.towers.contains { abs(abs($0.position.x) - Layout.halfWidth * 0.625) < 0.001 },
          "the side lanes and turrets spread with the width")

    // Smaller, bigger, moved: it lies on the table all along.
    w.pull("handle-corner-1", by: SIMD3(-0.15, 0.03, -0.3), letGo: false)
    check(abs(w.underside - rest) < 1e-4, "resizing keeps it lying on the table")
    g.endHandleDrag()
    check(abs(w.underside - rest) < 1e-4, "and so does letting go")
    g.setBoardSize(g.boardSize - 0.1)
    check(abs(w.underside - rest) < 1e-4, "and the size buttons")
    w.pull("handle-surface", by: SIMD3(0.05, 0.05, 0.02))
    check(abs(w.underside - rest) < 1e-4 && !g.boardFloats && w.lean < 0.001, "sliding it with an unsteady hand doesn't lift it off")
    w.pull("handle-turn", by: SIMD3(0.02, 0, 0))
    check(abs(g.boardYaw) < 1e-4, "nearly square to the table, it turns square (\(g.boardYaw))")
    g.turnBoard(by: 0.26)
    check(abs(g.boardYaw - 0.26) < 1e-4, "but it can be turned any other way")
    g.fitToTable()
    check(abs(g.boardScale - end.scale) < 0.001 && abs(Layout.halfWidth - end.halfWidth) < 0.001 && abs(g.boardYaw) < 1e-4
          && simd_distance(g.board!.position.flat, table.center.flat) < 0.001, "\"Fit to table\" puts it back edge to edge")

    // Sized by hand, that's how the next one comes, at your end of the table: until you ask for a fit.
    w.pull("handle-corner-1", by: SIMD3(-0.12, 0, -0.4))
    let own = (scale: g.boardScale, width: Layout.halfWidth)
    g.resetToPlacement()
    g.placeOnTable(table)
    let edge = g.board!.position.z + (Layout.halfDepth + Slab.rim) * g.boardScale
    check(own.scale < end.scale - 0.1 && abs(g.boardScale - own.scale) < 1e-4 && abs(Layout.halfWidth - own.width) < 1e-4,
          "the size you gave it is the next board's (\(own.scale) x \(own.width), now \(g.boardScale) x \(Layout.halfWidth))")
    check(abs(edge - (table.center.z + table.depth / 2 - 0.015)) < 0.001, "at your end of the table (\(edge))")
    w.pull("handle-surface", by: SIMD3(0, 0, -0.2))
    g.fitToTable()
    check(abs(g.boardScale - end.scale) < 0.001 && !g.boardSized, "and \"Fit\" goes back to edge to edge")
    w.pull("handle-surface", by: SIMD3(0.03, 0, 0))
    g.resetToPlacement()
    g.placeOnTable(table)
    check(abs(g.boardScale - end.scale) < 0.001, "just moving it doesn't give it a size of its own")

    // The board can go: the slab hides, an outline stands in, and the deck drops onto the table.
    let onTable = g.board!.position.y
    g.boardLook = .lanes
    check(g.board?.findEntity(named: "slab") == nil && g.board?.findEntity(named: "bareEdge")?.isEnabled == true,
          "the Lanes look hides the slab and draws the lanes and an outline on the table")
    check(abs(g.board!.position.y - (onTable - Slab.thickness * g.boardScale)) < 1e-5 && g.deckLift == 0 && g.lipY == 0,
          "and the deck comes down onto the table, so robots stand on it")
    g.placeOnTable(table)
    check(g.board?.findEntity(named: "slab") == nil && abs(g.board!.position.y - rest) < 0.001,
          "a board placed again stays off and sits on the table")
    g.boardLook = .none
    check(g.board?.findEntity(named: "slab") == nil && g.board?.findEntity(named: "bareEdge")?.isEnabled == false
          && abs(g.board!.position.y - rest) < 0.001,
          "the None look draws nothing and the deck stays on the table")
    g.boardLook = .board
    check(g.board?.findEntity(named: "slab")?.isEnabled == true && g.board?.findEntity(named: "bareEdge")?.isEnabled == false
          && abs(g.board!.position.y - onTable) < 1e-5, "and turning it back on brings the slab back at its height")
    w.fight()
    w.idle(3)
    check(g.combatants.filter { $0.isAlive && $0.role == .unit }.allSatisfy { Layout.inBounds($0.position, margin: 0.01) }, "units stay on the wider board")
    g.tracking.injectTable(nil)
    g.resetToPlacement()
    g.placeInFront()
    check(abs(Layout.halfWidth - Layout.defaultHalfWidth) < 0.001, "placing in the air goes back to the standard board")
}

@MainActor
func floatChecks() {
    print("Floating over a busy table")
    let w = World()
    w.setUp()
    let g = w.game
    defer { g.boardFloats = false }
    let table = TableSurface(center: SIMD3(0, 0.75, -1), yaw: 0, width: 1.2, depth: 1.1)
    let rest = table.center.y + Tuning.tableLift
    g.resetToPlacement()
    g.tracking.injectTable(table)
    g.placeOnTable(table)
    g.setBoardSize(1)

    // By hand: lift it well clear of the table and it hangs there, tilted toward you.
    w.pull("handle-surface", by: SIMD3(0, Tuning.floatPull + 0.06, 0), letGo: false)
    for _ in 0..<90 { w.step() }
    check(g.boardFloats && abs(w.lean - Tuning.floatTilt) < 0.01, "lifted clear of the table, it floats and tilts toward you (\(w.lean))")
    let near = min(w.corner(0).y, w.corner(1).y), far = w.corner(2).y
    check(near > rest + 0.05 && far > near + 0.08, "its near edge clear of what's on the table, its far edge higher (\(near - rest), \(far - rest))")
    g.endHandleDrag()
    w.pull("handle-surface", by: SIMD3(0, -0.3, 0))
    for _ in 0..<90 { w.step() }
    check(!g.boardFloats && w.lean < 0.001 && abs(w.underside - rest) < 1e-4, "brought back down it lies on the table")

    // With the buttons.
    g.floatBoard(true)
    for _ in 0..<90 { w.step() }
    check(g.boardFloats && abs(w.lean - Tuning.floatTilt) < 0.01 && w.corner(0).y > rest + 0.05, "\"Float\" does the same")

    // A fight up there: robots knocked off land on the table below, not on the floor.
    w.fight()
    check(g.room.table == nil && g.room.below != nil, "the fight knows the table is below the board")
    let off = SIMD3<Float>(Layout.halfWidth + 0.06, 0, 0.1)
    let y = w.world(SIMD3(off.x, g.groundY(at: off), off.z)).y
    check(abs(y - table.center.y) < 0.005, "beside the board the ground is the tabletop (\(y - table.center.y))")
    let past = SIMD3<Float>(1.5, 0, 0.1)
    check(abs(w.world(SIMD3(past.x, g.groundY(at: past), past.z)).y - w.world(SIMD3(0, g.room.floorY, 0)).y) < 0.005, "and past the table, your floor")
    let c = g.spawn(.troopers, team: .enemy, at: SIMD3(Layout.halfWidth - 0.02, 0, 0.1), cardLevel: 1, count: 1)[0]
    c.toughFall = true
    c.position = off
    c.velocity = .zero
    g.setState(c, .falling)
    var landed: Float?
    var climbed = false
    for _ in 0..<(90 * 8) {
        w.step()
        if landed == nil, c.state == .climbing { landed = w.world(c.position).y }
        if landed != nil, c.state != .climbing { climbed = c.isAlive && Layout.inBounds(c.position, margin: 0.01); break }
    }
    check(landed.map { abs($0 - table.center.y) < 0.01 } ?? false, "a tough robot lands on it (\(landed ?? -9))")
    check(climbed, "and climbs its cable back up to the board")
    w.idle(1)

    g.pause()
    g.floatBoard(false)
    for _ in 0..<90 { w.step() }
    check(!g.boardFloats && w.lean < 0.001 && abs(w.underside - rest) < 1e-4, "\"Set it down\" works mid-fight too, paused")
    g.resume()
    g.tracking.injectTable(nil)
}

@MainActor
func grabChecks() {
    print("Board: two-hand grab, auto placement")
    let w = World()
    w.setUp(level: 2)
    let g = w.game
    g.setBoardSize(1)
    let board = g.board!
    let s0 = g.boardScale, p0 = board.position, y0 = g.boardYaw
    let c = p0 + SIMD3<Float>(0, 0.1, 0.2)
    // Both hands pinch 20 cm apart, then pull to 30 cm apart, both moved 10 cm right.
    w.step(left: HandPose(pinchAt: c + SIMD3(-0.1, 0, 0)), right: HandPose(pinchAt: c + SIMD3(0.1, 0, 0)))
    check(g.boardGrab != nil, "pinching with both hands grabs the board")
    let spot = w.local(c).flat
    let hand = HandPose(pinchAt: .zero).pinchPoint
    for k in 1...10 {
        let t = Float(k) / 10
        let shift = SIMD3<Float>(0.1 * t, 0, 0)
        w.step(left: HandPose(pinchAt: c + shift + SIMD3(-0.1 - 0.05 * t, 0, 0)),
               right: HandPose(pinchAt: c + shift + SIMD3(0.1 + 0.05 * t, 0, 0)))
    }
    let middle = c + SIMD3<Float>(0.1, 0, 0)
    w.hold(middle + SIMD3(-0.15, 0, 0), middle + SIMD3(0.15, 0, 0))
    check(abs(g.boardScale - min(Tuning.boardScaleRange.upperBound, s0 * 1.5)) < 0.01, "pulling the hands apart grows it (\(s0) -> \(g.boardScale))")
    check(simd_distance(w.world(spot).flat, middle.flat) < 0.01 + simd_length(hand.flat), "and what was between your hands still is")
    // Turn the hands: the board turns with them.
    w.hold(middle + SIMD3(-0.15 * cos(0.4), 0, 0.15 * sin(0.4)), middle + SIMD3(0.15 * cos(0.4), 0, -0.15 * sin(0.4)))
    check(abs(abs(g.boardYaw - y0) - 0.4) < 0.02, "turning the hands turns it (\(g.boardYaw - y0))")
    w.step()
    check(g.boardGrab == nil && abs(g.boardSize - g.boardScale) < 1e-4, "letting go keeps the new size")

    // One hand has it by a corner when the other joins in: both have it, and the leftover drag is nothing.
    g.setBoardSize(1)
    let grip = g.board!.position + SIMD3<Float>(0, 0.02, 0.1)
    g.dragHandle(named: "handle-surface", to: grip)
    check(g.handleDrag != nil, "one hand drags it")
    w.step(left: HandPose(pinchAt: grip + SIMD3(-0.15, 0, 0)), right: HandPose(pinchAt: grip + SIMD3(0.15, 0, 0)))
    check(g.boardGrab != nil && g.handleDrag == nil, "the other hand joins in and both have it")
    w.hold(grip + SIMD3(-0.18, 0, 0), grip + SIMD3(0.18, 0, 0))
    g.dragHandle(named: "handle-surface", to: grip + SIMD3(0.5, 0, 0))
    check(g.handleDrag == nil && abs(g.boardScale - 1.2) < 0.01, "the first drag no longer pulls at it (\(g.boardScale))")
    w.step(right: HandPose(pinchAt: grip + SIMD3(0.18, 0, 0)))
    let left = g.board!.position
    g.dragHandle(named: "handle-surface", to: grip + SIMD3(0.5, 0, 0))
    w.step(right: HandPose(pinchAt: grip + SIMD3(0.5, 0, 0)))
    check(g.board!.position == left, "nor does the hand that's still closed when one lets go")
    g.endHandleDrag()
    w.step()
    g.dragHandle(named: "handle-surface", to: left)
    check(g.handleDrag != nil, "a fresh pinch drags it again")
    g.endHandleDrag()

    // The system's own two-hand zoom is the same two hands: it must not pull as well.
    let size = g.boardScale
    g.tracking.injectHandsAuthorized(true)
    g.pinchZoom(1.6)
    g.endPinchZoom()
    check(g.boardScale == size, "with hand tracking on, the system's zoom is left out of it")
    g.tracking.injectHandsAuthorized(false)
    g.pinchZoom(1.1)
    g.endPinchZoom()
    check(abs(g.boardScale - size * 1.1) < 0.001, "without it, the system's zoom resizes the board")
    g.tracking.injectHandsAuthorized(true)

    // Far from the board, two pinching hands are doing something else.
    let away = g.board!.position + SIMD3<Float>(1.5, 0.1, 0)
    w.step(left: HandPose(pinchAt: away), right: HandPose(pinchAt: away + SIMD3(0.2, 0, 0)))
    check(g.boardGrab == nil, "hands far from it don't grab it")

    // Mid-battle it stays put.
    w.step()
    w.fight()
    let held = g.board!.position
    w.step(left: HandPose(pinchAt: held + SIMD3(-0.1, 0.1, 0)), right: HandPose(pinchAt: held + SIMD3(0.1, 0.1, 0)))
    w.step(left: HandPose(pinchAt: held + SIMD3(-0.2, 0.1, 0)), right: HandPose(pinchAt: held + SIMD3(0.2, 0.1, 0.1)))
    check(g.boardGrab == nil && g.board!.position == held, "not during a fight")

    // Auto placement: a table in front gets the board once ARKit has settled on it, and the board
    // goes along with what ARKit learns after that until you touch it.
    GameController.autoPlaces = true
    defer { GameController.autoPlaces = false }
    w.neverSized() // your hands did, above, and a size you gave it stays
    g.resetToPlacement()
    let id = UUID()
    func onTable(_ t: TableSurface) -> Bool {
        g.phase == .ready && simd_distance(g.board!.position(relativeTo: nil), t.center + SIMD3(0, Tuning.tableLift + Slab.thickness * g.boardScale, 0)) < 0.01
    }
    var table = TableSurface(center: SIMD3(0, 0.72, -0.8), yaw: 0, width: 0.4, depth: 0.3)
    for _ in 0..<5 {
        table.width += 0.1
        table.depth += 0.08
        g.tracking.injectTable(table, id: id)
        w.idle(0.2)
    }
    check(g.phase == .placing, "while ARKit is still finding your table, the board waits")
    w.idle(Tuning.tableSteady + 0.05)
    check(onTable(table), "then takes the whole of it")
    let before = g.boardScale
    table.width = 1.4
    table.depth = 0.95
    table.center.z = -0.9
    g.tracking.injectTable(table, id: id)
    w.idle(Tuning.tableSteady + 0.05)
    check(onTable(table) && g.boardScale > before, "the table turns out bigger: so does the board")
    w.pull("handle-surface", by: SIMD3(0.1, 0, 0))
    let mine = g.board!.position
    table.width = 1.8
    table.center.x = 0.3
    g.tracking.injectTable(table, id: id)
    w.idle(Tuning.tableSteady + 0.3)
    check(g.board!.position == mine, "but once you've moved it, it stays where you put it")
    g.tracking.injectTable(nil)
    g.resetToPlacement()
    w.idle(1)
    check(g.phase == .placing, "no table: it waits a moment")
    w.idle(Tuning.autoPlaceAfter)
    check(g.phase == .ready && g.board != nil, "then puts the board in front of you")
    table = TableSurface(center: SIMD3(0, 0.72, -0.8), yaw: 0, width: 1.0, depth: 0.7)
    g.tracking.injectTable(table, id: id)
    w.idle(Tuning.tableSteady + 0.05)
    check(onTable(table), "and onto your table if ARKit finds it a little later")

    // Which of them is yours. You sit at the origin, looking along -z.
    defer { g.tracking.injectHead(nil); g.tracking.injectTable(nil) }
    var head = matrix_identity_float4x4
    head.columns.3 = SIMD4(0, 1.2, 0, 1)
    g.tracking.injectHead(head)
    func picks(_ tables: [TableSurface]) -> TableSurface? {
        g.tracking.injectTable(nil)
        for t in tables { g.tracking.injectTable(t) }
        return g.tableInFront()?.surface
    }
    let dining = TableSurface(center: SIMD3(0, 0.74, -0.7), yaw: 0, width: 1.6, depth: 0.9, isTable: true)
    let desk = TableSurface(center: SIMD3(0, 0.74, -0.5), yaw: 0, width: 1.2, depth: 0.6)
    let stand = TableSurface(center: SIMD3(0.2, 0.5, -2.1), yaw: 0, width: 1.8, depth: 0.4)
    let long = TableSurface(center: SIMD3(0, 0.74, -1.5), yaw: 0, width: 1, depth: 2.6, isTable: true)
    let coffee = TableSurface(center: SIMD3(0.3, 0.42, -0.45), yaw: 0, width: 0.5, depth: 0.5)
    check(picks([stand]) == nil, "a TV stand across the room is no table to play on")
    check(picks([long])?.depth == 2.6, "a long table is, from its end")
    check(picks([desk])?.depth == 0.6, "so is a desk ARKit has no name for")
    check(picks([coffee, dining, stand])?.isTable == true, "but what it calls a table goes before something else a little nearer")
    check(picks([desk, TableSurface(center: SIMD3(1.1, 0.74, -1.2), yaw: 0, width: 0.8, depth: 0.8, isTable: true)])?.depth == 0.6, "unless that one's over at the side")
}

/// The system can call a pinch off halfway: your hand goes out of sight, a call comes in. It never says that it's over, only that it isn't
/// there any more (ArenaView's `BoardGestures`).
@MainActor
func calledOffChecks() {
    print("Pinches that are called off")
    let w = World()
    w.setUp(level: 2)
    let g = w.game
    g.ai.enabled = false

    // The board, before a fight.
    let bar = g.board!.findEntity(named: "handle-move")!, from = bar.position(relativeTo: nil)
    func slide(_ by: SIMD3<Float>) {
        for k in 0...8 {
            g.handleDrag(on: bar, to: from + by * (Float(k) / 8))
            w.step()
        }
    }
    g.systemPinch(.drag, on: true)
    slide(SIMD3(0.1, 0, 0))
    g.systemPinch(.drag, on: false)
    w.idle(0.3)
    let there = g.board!.position
    check(g.handleDrag == nil && simd_distance(bar.position(relativeTo: nil), from + SIMD3(0.1, 0, 0)) < 0.002, "the board stays where you'd got it to")
    g.systemPinch(.drag, on: true)
    g.handleDrag(on: bar, to: from)
    w.step()
    check(g.handleDrag != nil && simd_distance(g.board!.position, there) < 0.002, "and the next pinch takes it from there")
    g.systemPinch(.drag, on: false)
    g.handleDragEnded(on: bar)
    w.idle(0.3)

    // A card.
    w.fight()
    w.quiet()
    g.energy = 10
    func carry(_ i: Int) {
        g.systemPinch(.drag, on: true)
        for k in 1...8 {
            g.handleDrag(on: g.cards[i]!.root, to: w.world(lerp(GameController.cardHome(i), SIMD3(0.05, 0.04, 0.2), Float(k) / 8)))
            w.step()
        }
    }
    carry(1)
    check(g.activeSlot == 1 && g.cards[1]?.carried != nil, "a card on its way to the board")
    let energy = g.energy
    g.systemPinch(.drag, on: false)
    w.idle(0.5)
    check(g.activeSlot == nil && g.cards[1]?.carried == nil && g.energy >= energy && w.mine.isEmpty, "goes back to the tray, and costs nothing")
    // Let go as you mean to, whichever of the two comes first.
    for first in [true, false] {
        for c in w.mine { g.kill(c, by: nil) }
        w.force(.troopers)
        g.energy = 10
        carry(0)
        let card = g.cards[0]!.root
        if first { g.systemPinch(.drag, on: false) }
        g.handleDragEnded(on: card)
        if !first { g.systemPinch(.drag, on: false) }
        w.idle(0.5)
        check(!w.mine.isEmpty && g.activeSlot == nil, "but one you let go of lands")
    }

    // The slingshot, from your lap.
    w.quiet()
    let bots = w.sling.left, rest = w.world(Layout.slingRest)
    g.systemPinch(.sling, on: true)
    for k in 0...10 {
        g.dragSling(on: w.sling.pouch, to: rest + SIMD3(0, 0, 0.008 * Float(k)))
        w.step()
    }
    check(w.sling.grip == .drag && w.sling.aim != nil, "the slingshot pulled back")
    g.systemPinch(.sling, on: false)
    w.idle(0.5)
    check(w.sling.grip == nil && w.sling.left == bots, "goes slack and shoots nobody")

    // Both hands at a distance, without hand tracking.
    g.pause()
    g.systemPinch(.zoom, on: true)
    g.pinchZoom(1.2)
    w.step()
    g.systemPinch(.zoom, on: false)
    w.idle(0.3)
    check(g.pinchStart == nil && !g.dragSpent, "and the board isn't left waiting for your hands")
    g.resume()
}
