import Foundation
import RealityKit
import UIKit
import simd

/// Touch-the-table placement state.
@MainActor
final class TableTouch {
    var anchor: SIMD3<Float>?
    var hold: Float = 0
    var ring: Entity?
}

/// Where the board sits: the middle of its underside, its turn, and its size. (Its width is
/// `Layout.halfWidth`.) Resizing keeps the underside on your table; floating lifts the board off it.
struct BoardPose {
    var position: SIMD3<Float>
    var yaw: Float
    var scale: Float
}

/// A handle in your fingers: a corner to resize, the bar (or the board itself) to move, the knob to turn.
struct HandleDrag {
    enum Kind: Equatable { case corner(Int), move, turn }
    let kind: Kind
    let startPoint: SIMD3<Float>
    let start: BoardPose
    let halfWidth: Float
    /// How high the deck was, floating included.
    let deckY: Float
}

/// Both hands pinching: the board is in your hands. Pull them apart or together to resize it, turn
/// them to turn it, move them to slide it. What's between your hands stays between them.
struct BoardGrab {
    let distance: Float
    let angle: Float
    let start: BoardPose
    let deckY: Float
    let midY: Float
    /// The spot on the board under the middle of your hands (its own axes, unscaled).
    let spot: SIMD3<Float>
    /// Your hands, steadied.
    var hands: (distance: Float, mid: SIMD3<Float>, turn: Float)
}

/// ARKit's idea of a table grows while you look along it: this waits for one to hold still.
struct TableWatch {
    var id: UUID?
    var seen: TableSurface?
    var steady: Float = 0
}

extension TableSurface {
    /// How far apart two readings of a table are: the most its size or its middle moved (metres).
    func change(from other: TableSurface) -> Float {
        max(abs(width - other.width), abs(depth - other.depth), simd_distance(center, other.center))
    }
}

extension Tuning {
    static let touchHoldTime: Float = 0.8
    static let touchStill: Float = 0.012
    static let fingerPad: Float = 0.007
    /// Thumb to index closer than this on both hands starts a grab; further than `grabRelease` ends it.
    static let grabPinch: Float = 0.02
    static let grabRelease: Float = 0.035
    /// Hands further than this from the board (metres) aren't grabbing it.
    static let grabReach: Float = 0.3
    /// With no table found by then, the board goes down in front of you on its own.
    static let autoPlaceAfter: Float = 2.5
    /// A table has to hold still this long (seconds, to `tableStill` metres) before the board takes
    /// it, but never keeps you waiting longer than `tableWait`.
    static let tableSteady: Float = 0.6
    static let tableStill: Float = 0.02
    static let tableWait: Float = 4
    /// A table whose edge is further from you than this (metres) isn't the one you're at.
    static let tableReach: Float = 1
    /// A flat thing that ARKit doesn't call a table counts as this much further off.
    static let tableDoubt: Float = 0.6
    /// For this long after the board is down it still follows ARKit's better idea of the table.
    static let tableFollow: Float = 8
    /// A board on a detected table sits this far above ARKit's plane, so feet never dip below it.
    static let tableLift: Float = 0.004
    /// Lifted this far off its table, the board floats. It hangs tilted toward you by this much
    /// (radians), its near edge this far clear of whatever is on the table.
    static let floatPull: Float = 0.07
    static let floatTilt: Float = 0.17
    static let floatClear: Float = 0.07
    /// Within this of square to the table (radians), the board turns square to it.
    static let squareSnap: Float = 0.07
}

extension GameController {
    var boardScale: Float { board?.scale.x ?? 1 }
    var boardYaw: Float {
        guard let board else { return 0 }
        let f = board.orientation.act(SIMD3<Float>(0, 0, 1))
        return atan2(f.x, f.z)
    }

    /// Whether the board can be grabbed, dragged or resized right now (not mid-fight).
    var boardAdjustable: Bool { board != nil && (phase != .battle || paused) }

    /// Where "Place it in front of me" puts the board when there is no head pose (the simulator).
    static var fallbackBoardPoint = SIMD3<Float>(0, 0.8, -0.75)

    // MARK: - Finding a table

    func syncTableHighlights() {
        let tables = tracking.tables
        for (id, entity) in tableHighlights where tables[id] == nil {
            entity.removeFromParent()
            tableHighlights[id] = nil
        }
        for (id, table) in tables {
            let pad: Entity
            if let existing = tableHighlights[id] {
                pad = existing
            } else {
                pad = Models.tableHighlight()
                pad.name = "table-\(id.uuidString)"
                root.addChild(pad)
                tableHighlights[id] = pad
            }
            pad.position = table.center + SIMD3<Float>(0, 0.003, 0)
            pad.orientation = yawRotation(table.yaw)
            pad.scale = SIMD3<Float>(table.width, 1, table.depth)
        }
    }

    func clearHighlights() {
        tableHighlights.values.forEach { $0.removeFromParent() }
        tableHighlights.removeAll()
    }

    /// The nearest table roughly ahead of you, within reach. Something else that's flat and as high as one (a TV stand, a bed) has to be
    /// a good deal nearer to be taken for it.
    func tableInFront() -> (id: UUID, surface: TableSurface)? {
        let tables = tracking.tables.map { (id: $0.key, surface: $0.value) }
        guard let head = tracking.devicePose() else { return tables.first }
        let eye = head.translation
        var forward = -SIMD3<Float>(head.columns.2.x, 0, head.columns.2.z)
        if simd_length(forward) < 0.01 { forward = SIMD3<Float>(0, 0, -1) }
        forward = simd_normalize(forward)
        func farness(_ table: TableSurface) -> Float {
            simd_distance(table.center.flat, eye.flat) + (table.isTable ? 0 : Tuning.tableDoubt)
        }
        return tables
            .filter {
                let to = ($0.surface.center - eye).flat
                return $0.surface.gap(to: eye) < Tuning.tableReach && $0.surface.center.y < eye.y - 0.2
                    && simd_dot(simd_normalize(to + SIMD3<Float>(0, 0, 1e-5)), forward) > 0.2
            }
            .min { farness($0.surface) < farness($1.surface) }
    }

    /// The table in front of you, once ARKit has stopped changing its mind about it.
    private func steadyTable(dt: Float) -> TableSurface? {
        guard let found = tableInFront() else {
            tableWatch = TableWatch()
            return nil
        }
        if tableWatch.id == found.id, let seen = tableWatch.seen, found.surface.change(from: seen) < Tuning.tableStill {
            tableWatch.steady += dt
        } else {
            tableWatch = TableWatch(id: found.id, seen: found.surface)
        }
        return tableWatch.steady >= Tuning.tableSteady ? found.surface : nil
    }

    /// No board yet: a table in front of you gets it as soon as ARKit has the whole of it; with none
    /// it goes down in front of you after a moment. Move or resize it after.
    func autoPlace(dt: Float) {
        // (Behind the system's questions there's no telling yet where you are, or your table.)
        guard GameController.autoPlaces, phase == .placing, board == nil, !tracking.isStarting else { return }
        placingTime += dt
        let late = placingTime >= (tracking.tables.isEmpty ? Tuning.autoPlaceAfter : Tuning.tableWait)
        if let table = steadyTable(dt: dt) ?? (late ? tableInFront()?.surface : nil) {
            placeOnTable(table)
        } else if late {
            placeInFront()
        }
    }

    /// Just placed, and you haven't touched it: the board still goes along with what ARKit learns
    /// about your table, or moves onto one it finds only now.
    func followTable(dt: Float) {
        guard GameController.autoPlaces, phase == .ready, !boardMoved, handleDrag == nil, boardGrab == nil, !tracking.isStarting else { return }
        sincePlaced += dt
        guard sincePlaced < Tuning.tableFollow, let table = steadyTable(dt: dt) else { return }
        if let fitted = fittedTable, table.change(from: fitted) < 0.03 { return }
        let waited = sincePlaced
        placeOnTable(table)
        sincePlaced = waited
    }

    /// The table `point` lies on, or, with a longer `reach`, hangs over (metres).
    func table(under point: SIMD3<Float>, reach: Float = 0.05) -> TableSurface? {
        for table in tracking.tables.values {
            let offset = point - table.center
            let local = yawRotation(-table.yaw).act(offset)
            if abs(local.x) <= table.width / 2 + 0.03, abs(local.z) <= table.depth / 2 + 0.03,
               offset.y > -0.03, offset.y < reach {
                return table
            }
        }
        return nil
    }

    // MARK: - Placing the board

    func placeInFront() {
        guard phase == .placing else { return }
        if let table = tableInFront() {
            placeOnTable(table.surface)
            return
        }
        Layout.halfWidth = ownWidth ?? Layout.defaultHalfWidth
        fittedTable = nil
        var point = GameController.fallbackBoardPoint
        if let head = tracking.devicePose() {
            let position = head.translation
            var forward = -SIMD3<Float>(head.columns.2.x, 0, head.columns.2.z)
            if simd_length(forward) < 0.01 { forward = SIMD3<Float>(0, 0, -1) }
            forward = simd_normalize(forward)
            point = position + forward * (0.32 + Layout.halfDepth * boardSize)
            point.y = position.y - 0.55
        }
        point.y -= deckLift * boardSize
        placeBoard(at: point)
    }

    /// The yaw that turns a board at `point` to face you.
    func yawToward(head point: SIMD3<Float>) -> Float {
        guard let head = tracking.devicePose() else { return 0 }
        let toHead = head.translation - point
        return abs(toHead.x) + abs(toHead.z) > 0.01 ? atan2(toHead.x, toHead.z) : 0
    }

    /// The table becomes the board, edge to edge, with your side nearest you. Once you've sized the board yourself it comes
    /// at that size instead, at your end of the table ("Fit" goes back to edge to edge).
    func placeOnTable(_ table: TableSurface) {
        let fit = Layout.fit(table, viewer: tracking.devicePose()?.translation, scaleRange: boardSized ? boardSize...boardSize : Tuning.boardScaleRange)
        Layout.halfWidth = ownWidth ?? fit.halfWidth
        boardSize = fit.scale
        fittedTable = table
        placeBoard(at: fit.center + SIMD3<Float>(0, Tuning.tableLift, 0), yaw: fit.yaw)
    }

    /// How wide you made it, if you pulled on a corner.
    private var ownWidth: Float? {
        boardSized && boardWidth > 0 ? min(max(boardWidth, Layout.widthRange.lowerBound), Layout.widthRange.upperBound) : nil
    }

    /// The table the board could be fitted to: the one under it, else the one in front of you.
    var tableToFit: TableSurface? { table(under: boardPose.position, reach: 0.7) ?? tableInFront()?.surface }

    /// "Fit", on the brief.
    func fitToTable() {
        guard phase == .ready, let table = tableToFit else { return }
        boardFloats = false
        boardSized = false
        boardWidth = 0
        placeOnTable(table)
        boardMoved = true
    }

    /// Point at your table and hold a fingertip still on it: that's where your side of the board
    /// goes, and the board stretches away from you.
    func updateTouchPlacement(dt: Float) {
        let ring = touchRing()
        var tip: SIMD3<Float>?
        for pose in [tracking.rightHand, tracking.leftHand] {
            if let pose, pose.isPointing {
                tip = pose.indexTip
                break
            }
        }
        if let t = tip, let head = tracking.devicePose(), t.y > head.translation.y - 0.25 { tip = nil }
        guard let tip else {
            touch.anchor = nil
            touch.hold = 0
            ring.isEnabled = false
            return
        }
        if let anchor = touch.anchor, simd_distance(anchor, tip) < Tuning.touchStill {
            touch.hold += dt
        } else {
            touch.anchor = tip
            touch.hold = 0
        }
        let surface = table(under: tip)?.center.y ?? (tip.y - Tuning.fingerPad)
        let progress = min(touch.hold / Tuning.touchHoldTime, 1)
        ring.isEnabled = true
        ring.position = SIMD3<Float>(tip.x, surface + 0.002, tip.z)
        ring.scale = SIMD3<Float>(repeating: 0.02 + 0.025 * progress)
        guard touch.hold >= Tuning.touchHoldTime else { return }
        touch.anchor = nil
        touch.hold = 0
        ring.isEnabled = false
        // Touched a table ARKit has found: the whole table becomes the board.
        if let found = table(under: SIMD3<Float>(tip.x, surface, tip.z)) {
            placeOnTable(found)
            return
        }
        Layout.halfWidth = ownWidth ?? Layout.defaultHalfWidth
        fittedTable = nil
        let yaw = yawToward(head: tip)
        // Your edge sits at the fingertip; the rest of the board runs away from you.
        let away = yawRotation(yaw).act(SIMD3<Float>(0, 0, -1))
        let center = SIMD3<Float>(tip.x, surface + Tuning.tableLift, tip.z) + away * (Layout.halfDepth * boardSize + 0.02)
        placeBoard(at: center, yaw: yaw)
        // You showed it where: it stays there.
        boardMoved = true
    }

    private func touchRing() -> Entity {
        if let ring = touch.ring, ring.parent === root { return ring }
        let ring = Models.ring(Palette.gold, fill: 0.7)
        ring.name = "touchRing"
        ring.isEnabled = false
        root.addChild(ring)
        touch.ring = ring
        return ring
    }

    // MARK: - The board

    /// How far the deck (y = 0) sits above the board's underside: the slab's thickness, or nothing without it.
    var deckLift: Float { boardSlabOn ? Slab.thickness : 0 }

    /// How far a floating board of this size hangs above where it would lie: its near edge, tilted
    /// down, still clears the table.
    static func floatHeight(_ scale: Float) -> Float { Tuning.floatClear + sin(Tuning.floatTilt) * 0.45 * scale }

    /// Puts the board where `boardPose` says, lying there or (`floating`, 0...1) above it.
    func poseBoard() {
        guard let board else { return }
        let p = boardPose
        board.position = p.position + SIMD3<Float>(0, deckLift * p.scale + floating * Self.floatHeight(p.scale), 0)
        board.orientation = yawRotation(p.yaw) * simd_quatf(angle: floating * Tuning.floatTilt, axis: SIMD3<Float>(1, 0, 0))
        board.scale = SIMD3<Float>(repeating: p.scale)
        #if DEBUG
        if let shown = posedForCamera { (board.position, board.orientation, board.scale) = shown }
        #endif
        let rim = Slab.rim
        let span = SIMD2<Int>(Int((200 * (Layout.halfWidth + rim) * p.scale).rounded()), Int((200 * (Layout.halfDepth + rim) * p.scale).rounded()))
        if span != boardSpan { boardSpan = span }
    }

    /// Hold down the Digital Crown and everything in the room comes round to you, but your table doesn't: a board that lies on it stays
    /// there. One that was only put in front of you comes along.
    func keepPlace() {
        guard board != nil else { return }
        tracking.hold(boardPose.position)
        guard let move = tracking.takeShift(), fittedTable != nil || boardMoved else { return }
        let turn = atan2(move.columns.2.x, move.columns.2.z)
        func moved(_ p: SIMD3<Float>) -> SIMD3<Float> { (move * SIMD4<Float>(p, 1)).xyz }
        boardPose.position = moved(boardPose.position)
        boardPose.yaw += turn
        if let table = fittedTable {
            fittedTable?.center = moved(table.center)
            fittedTable?.yaw = table.yaw + turn
        }
        // The rooftop you're fighting on goes with it.
        if let city = cityOut?.root {
            city.position = moved(city.position)
            city.orientation = yawRotation(turn) * city.orientation
        }
        // (Where ARKit had your table is news to come: nothing follows it there meanwhile.)
        boardMoved = true
        handleDrag = nil
        boardGrab = nil
        poseBoard()
    }

    /// Something heavy lands: the whole board takes a knock, `hard` from 0 to 1. Not for someone who has asked for less motion.
    func rattle(_ hard: Float) { if !UIAccessibility.isReduceMotionEnabled { jolt = max(jolt, hard) } }

    /// A knock moves it by a couple of millimetres, and has died out in a quarter of a second. (Not while your cards are on
    /// your arm: they'd shake with it.)
    func shakeBoard(dt: Float) {
        guard jolt > 0, let board else { return }
        jolt = max(0, jolt - dt / 0.28)
        guard !armDeck.raised else { return }
        let by = 0.0024 * jolt * jolt * boardPose.scale, t = Float(clock.truncatingRemainder(dividingBy: 60)) * 2 * .pi
        board.position += SIMD3<Float>(sin(t * 23), sin(t * 31 + 1), sin(t * 19 + 2)) * by
    }

    /// Rises off the table, or comes down onto it, over a moment.
    func updateFloating(dt: Float) {
        let goal: Float = boardFloats ? 1 : 0
        guard board != nil, floating != goal, boardAdjustable else { return }
        floating += (goal - floating) * (1 - exp(-dt * 9))
        if abs(floating - goal) < 0.002 { floating = goal }
        poseBoard()
    }

    /// Shows the parts of the board its look asks for. The deck goes up or down with the slab.
    func applyBoardLook() {
        guard let board else { return }
        board.findEntity(named: "slab")?.removeFromParent()
        if boardSlabOn { board.addChild(Models.slab(mapLayout)) }
        slabSkin = boardSlabOn ? mapLayout.skin : nil
        boardDressed = true
        board.findEntity(named: "bareEdge")?.isEnabled = boardLook == .lanes && !boardSlabOn
        poseBoard()
    }

    /// A new board with the middle of its underside at `point`.
    func placeBoard(at point: SIMD3<Float>, yaw fixedYaw: Float? = nil) {
        clearHighlights()
        touch.ring?.isEnabled = false
        boardPose = BoardPose(position: point, yaw: fixedYaw ?? yawToward(head: point), scale: boardSize)
        floating = boardFloats ? 1 : 0
        boardMoved = false
        sincePlaced = 0
        Profile.measure("board") { buildBoard() }
        play(.build, at: .zero)
        effects.shockwave(at: .zero, radius: 0.35, color: Palette.cyan, life: 0.6)
        prepareLevel(levelID)
    }

    /// Builds the board at `boardPose`, as wide as `Layout.halfWidth`.
    private func buildBoard() {
        board?.removeFromParent()
        let newBoard = Models.board()
        root.addChild(newBoard)
        board = newBoard
        builtHalfWidth = Layout.halfWidth
        // The level that comes next lays its own deck on it (buildArena).
        boardDressed = false
        poseBoard()
        lightBoard()
        newBoard.addChild(effects.root)
        let grips = Models.handles()
        newBoard.addChild(grips)
        // The whole board is a grip outside battle: pinch anywhere on it and drag to slide it.
        let surface = Entity()
        surface.name = "handle-surface"
        Models.interactive(surface, size: SIMD3<Float>(Layout.halfWidth * 2, 0.004, Layout.halfDepth * 2),
                           center: SIMD3<Float>(0, -0.001, 0), hover: false)
        newBoard.addChild(surface)
        handles = grips
        layoutHandles()
        let newTray = Entity()
        newTray.name = "tray"
        newBoard.addChild(newTray)
        tray = newTray
        mounted.removeAll()
        boardVersion += 1
    }

    /// Back to picking a table ("Move the board" with a fresh spot).
    func resetToPlacement() {
        bankResult()
        placingTime = 0
        tableWatch = TableWatch()
        clearBattlefield()
        board?.removeFromParent()
        board = nil
        cityCalled = false
        comeHome()
        handles = nil
        tray = nil
        handleDrag = nil
        boardGrab = nil
        mounted.removeAll()
        popups.removeAll()
        popupAnchors.removeAll()
        result = nil
        paused = false
        phase = .placing
        boardVersion += 1
        sounds.stopAll()
    }

    // MARK: - The handles

    /// The corners, in the order of their handles: near left, near right, far right, far left.
    static let boardCorners: [SIMD2<Float>] = [SIMD2(-1, 1), SIMD2(1, 1), SIMD2(1, -1), SIMD2(-1, -1)]

    /// Half the board from its middle to the slab's outer edges, `halfWidth` wide (board units).
    private static func reach(_ halfWidth: Float) -> SIMD2<Float> {
        SIMD2<Float>(halfWidth + Slab.rim, Layout.halfDepth + Slab.rim)
    }

    /// Each handle at its place round the board, the size of your fingertips whatever the board's.
    func layoutHandles(held: Bool = false) {
        guard let handles else { return }
        let s = max(boardPose.scale, 0.01)
        let edge = Self.reach(Layout.halfWidth)
        for handle in handles.children {
            switch handle.name {
            case "handle-move": handle.position = SIMD3<Float>(0, 0.0005, edge.y + 0.02 / s)
            case "handle-turn": handle.position = SIMD3<Float>(0.085 / s, 0.0005, edge.y + 0.02 / s)
            default:
                guard let i = Int(handle.name.split(separator: "-").last ?? "") else { continue }
                let c = Self.boardCorners[i]
                handle.position = SIMD3<Float>(c.x * (edge.x + 0.008 / s), 0.0005, c.y * (edge.y + 0.008 / s))
            }
            handle.scale = SIMD3<Float>(repeating: (held ? 1.2 : 1) / s)
        }
    }

    /// A handle is being dragged (pinch it directly, or look at it and pinch). `world` is the drag
    /// point in your room (`inRoom`).
    func dragHandle(named name: String, to p: SIMD3<Float>) {
        guard let board else { return }
        // Mid-fight the board stays put: pinch-drags on it there are for cards and flicks. And once
        // both hands have had hold of it, one of them letting go doesn't leave it to the other.
        guard boardAdjustable, boardGrab == nil, !dragSpent else { return }
        if handleDrag == nil {
            let kind: HandleDrag.Kind
            switch name {
            case "handle-move", "handle-surface": kind = .move
            case "handle-turn": kind = .turn
            default:
                guard let i = Int(name.split(separator: "-").last ?? ""), Self.boardCorners.indices.contains(i) else { return }
                kind = .corner(i)
            }
            handleDrag = HandleDrag(kind: kind, startPoint: p, start: boardPose, halfWidth: Layout.halfWidth, deckY: board.position.y)
            boardMoved = true
            layoutHandles(held: true)
            play(.click, at: .zero)
        }
        guard let drag = handleDrag else { return }
        switch drag.kind {
        case .move:
            let by = p - drag.startPoint
            boardPose.position.x = drag.start.position.x + by.x
            boardPose.position.z = drag.start.position.z + by.z
            liftBoard(deckTo: drag.deckY + by.y)
        case .turn:
            let from = (drag.startPoint - drag.start.position).flat, to = (p - drag.start.position).flat
            guard simd_length(to) > 0.02 else { return }
            boardPose.yaw = squared(drag.start.yaw + atan2(to.x, to.z) - atan2(from.x, from.z))
        case .corner(let i):
            dragCorner(i, drag, by: p - drag.startPoint)
        }
        poseBoard()
    }

    /// The corner goes where your fingers go and the one across from it stays where it is. Before a
    /// fight the board changes shape with them; during one (paused) only its size.
    private func dragCorner(_ i: Int, _ drag: HandleDrag, by: SIMD3<Float>) {
        let c = Self.boardCorners[i]
        let turn = yawRotation(drag.start.yaw)
        func corner(_ sign: SIMD2<Float>, _ halfWidth: Float, _ scale: Float) -> SIMD3<Float> {
            let r = Self.reach(halfWidth) * scale * sign
            return turn.act(SIMD3<Float>(r.x, 0, r.y))
        }
        let across = drag.start.position + corner(-c, drag.halfWidth, drag.start.scale)
        let was = 2 * Self.reach(drag.halfWidth) * drag.start.scale
        let pulled = yawRotation(-drag.start.yaw).act(by.flat)
        let now = pointwiseMax(was + SIMD2<Float>(pulled.x, pulled.z) * c, SIMD2<Float>(repeating: 0.05))
        let range = Tuning.boardScaleRange
        var halfWidth = drag.halfWidth
        var scale: Float
        if phase == .ready {
            scale = now.y / (2 * Self.reach(0).y)
            scale = min(max(scale, range.lowerBound), range.upperBound)
            halfWidth = min(max(now.x / (2 * scale) - Slab.rim, Layout.widthRange.lowerBound), Layout.widthRange.upperBound)
        } else {
            scale = drag.start.scale * simd_dot(now, was) / simd_dot(was, was)
            scale = min(max(scale, range.lowerBound), range.upperBound)
        }
        boardPose.scale = scale
        let middle = across + corner(c, halfWidth, scale)
        boardPose.position.x = middle.x
        boardPose.position.z = middle.z
        stretch(to: halfWidth)
        layoutHandles(held: true)
    }

    /// The board wider or narrower while you drag: the slab stretches and the buildings keep to
    /// their lanes. Letting go builds it properly at that width.
    private func stretch(to halfWidth: Float) {
        guard let board, abs(halfWidth - Layout.halfWidth) > 1e-5 else { return }
        Layout.halfWidth = halfWidth
        let k = Self.reach(halfWidth).x / Self.reach(builtHalfWidth).x
        for part in board.children {
            switch part.name {
            case "slab", "bareEdge": part.scale.x = k
            // What the arena cuts into the deck can't stretch: it comes back at the width it was built for, or with the new board.
            case "depths", "gate": part.isEnabled = !isStretched
            default: break
            }
        }
        for c in combatants {
            if case .tower(let lane) = c.role { c.position = Layout.turretSpot(c.team, lane: lane) }
        }
    }

    /// The drag brings the deck to this height. Lying on a table it stays there until you mean it,
    /// then it floats; brought back down it lies on the table again.
    private func liftBoard(deckTo y: Float) {
        let lift = Self.floatHeight(boardPose.scale)
        let deck = deckLift * boardPose.scale
        // (Your hand may well go lower than the table; the board doesn't.)
        let over = SIMD3<Float>(boardPose.position.x, max(y, boardPose.position.y), boardPose.position.z)
        guard let table = table(under: over, reach: 1.2) else {
            boardPose.position.y = y - deck - (boardFloats ? lift : 0)
            return
        }
        let rest = table.center.y + Tuning.tableLift
        let up = y - deck - rest
        if boardFloats != (up > Tuning.floatPull) {
            boardFloats.toggle()
            play(.click, at: .zero)
        }
        boardPose.position.y = boardFloats ? max(rest, y - deck - lift) : rest
    }

    /// Nearly square to the table it's on: square to it.
    private func squared(_ yaw: Float) -> Float {
        guard let table = table(under: boardPose.position, reach: 0.7) else { return yaw }
        let off = (yaw - table.yaw).remainder(dividingBy: .pi / 2)
        return abs(off) < Tuning.squareSnap ? yaw - off : yaw
    }

    func endHandleDrag() {
        if boardGrab == nil { dragSpent = false }
        guard handleDrag != nil else { return }
        handleDrag = nil
        settleBoard()
    }

    /// Wider or narrower than the board in the scene was built.
    private var isStretched: Bool { abs(Layout.halfWidth - builtHalfWidth) > 5e-4 }

    /// You've let go of it: the size is kept, and a new width gets its own board.
    private func settleBoard() {
        // (Moving it with both hands changes its size by a hair.)
        if isStretched || abs(boardPose.scale / boardSize - 1) > 0.03 { keepSize() }
        boardSize = boardPose.scale
        layoutHandles()
        guard isStretched, phase == .ready else { return }
        buildBoard()
        prepareLevel(levelID)
    }

    /// The size you gave it is the one the next board comes at.
    private func keepSize() {
        boardSized = true
        boardWidth = Layout.halfWidth
    }

    /// Whatever your hands were doing to the board is done.
    func letGoOfBoard() {
        endHandleDrag()
        endTwoHandGrab()
        endPinchZoom()
    }

    // MARK: - Both hands

    func updateTwoHandGrab(dt: Float) {
        guard boardAdjustable, let board, let left = tracking.leftHand, let right = tracking.rightHand else {
            endTwoHandGrab()
            if tracking.leftHand == nil && tracking.rightHand == nil && handleDrag == nil { dragSpent = false }
            return
        }
        let limit = boardGrab == nil ? Tuning.grabPinch : Tuning.grabRelease
        let pinching = [left, right].map { $0.pinchDistance < limit || $0.isThreeFingerPinch }
        guard pinching[0], pinching[1] else {
            endTwoHandGrab()
            if !pinching[0] && !pinching[1] { dragSpent = false }
            return
        }
        let l = inRoom(left.pinchPoint), r = inRoom(right.pinchPoint)
        let distance = simd_distance(l, r)
        let mid = (l + r) * 0.5
        let angle = atan2(r.x - l.x, r.z - l.z)
        guard var grab = boardGrab else {
            guard distance > 0.05, isNearBoard(left.pinchPoint), isNearBoard(right.pinchPoint) else { return }
            // Whatever one hand had begun, both hands take over.
            handleDrag = nil
            dragSpent = true
            boardMoved = true
            let start = boardPose
            boardGrab = BoardGrab(distance: distance, angle: angle, start: start, deckY: board.position.y, midY: mid.y,
                                  spot: yawRotation(-start.yaw).act((mid - start.position).flat) / start.scale,
                                  hands: (distance, mid, 0))
            layoutHandles(held: true)
            play(.click, at: .zero)
            return
        }
        // Steadied: a hand's tremble is a lot of board.
        let k = 1 - exp(-dt / 0.045)
        let turn = (angle - grab.angle).remainder(dividingBy: 2 * .pi)
        grab.hands.distance += (distance - grab.hands.distance) * k
        grab.hands.mid += (mid - grab.hands.mid) * k
        grab.hands.turn += (turn - grab.hands.turn).remainder(dividingBy: 2 * .pi) * k
        boardGrab = grab
        let range = Tuning.boardScaleRange
        boardPose.scale = min(max(grab.start.scale * grab.hands.distance / grab.distance, range.lowerBound), range.upperBound)
        boardPose.yaw = squared(grab.start.yaw + grab.hands.turn)
        let middle = grab.hands.mid - yawRotation(boardPose.yaw).act(grab.spot * boardPose.scale)
        boardPose.position.x = middle.x
        boardPose.position.z = middle.z
        liftBoard(deckTo: grab.deckY + grab.hands.mid.y - grab.midY)
        poseBoard()
        layoutHandles(held: true)
    }

    /// Whether a real hand is at the board: over it or by its edge.
    private func isNearBoard(_ p: SIMD3<Float>) -> Bool {
        let q = fingertip(p).nearest(to: .zero) * boardScale
        let edge = Self.reach(Layout.halfWidth) * boardScale + Tuning.grabReach
        return abs(q.x) < edge.x && abs(q.z) < edge.y && q.y > -0.2 && q.y < 0.5
    }

    private func endTwoHandGrab() {
        guard boardGrab != nil else { return }
        boardGrab = nil
        settleBoard()
    }

    /// The system's two-hand pinch while looking at the board: only without hand tracking, which
    /// does it better (and both at once pulled the board two ways).
    func pinchZoom(_ magnification: Float) {
        guard boardAdjustable, !tracking.handTrackingAvailable else { return }
        if pinchStart == nil { pinchStart = boardPose.scale }
        handleDrag = nil
        dragSpent = true
        boardMoved = true
        boardPose.scale = min(max((pinchStart ?? 1) * magnification, Tuning.boardScaleRange.lowerBound), Tuning.boardScaleRange.upperBound)
        poseBoard()
        layoutHandles(held: true)
    }

    func endPinchZoom() {
        guard pinchStart != nil else { return }
        pinchStart = nil
        dragSpent = false
        settleBoard()
    }

    // MARK: - Buttons

    /// The size buttons and the slider: bigger or smaller round its middle.
    func setBoardSize(_ size: Float) {
        boardSize = min(max(size, Tuning.boardScaleRange.lowerBound), Tuning.boardScaleRange.upperBound)
        boardSized = true
        guard board != nil else { return }
        keepSize()
        boardMoved = true
        boardPose.scale = boardSize
        poseBoard()
        layoutHandles()
    }

    /// "Float" and "Set it down": off your table, or back onto it.
    func floatBoard(_ on: Bool) {
        guard boardAdjustable, boardFloats != on else { return }
        boardMoved = true
        boardFloats = on
        if !on, let table = table(under: boardPose.position, reach: 0.7) { boardPose.position.y = table.center.y + Tuning.tableLift }
        play(.whoosh, at: .zero)
    }

    /// The turn buttons.
    func turnBoard(by angle: Float) {
        guard boardAdjustable else { return }
        boardMoved = true
        boardPose.yaw = squared(boardPose.yaw + angle)
        poseBoard()
    }

    /// Board space from the room.
    func local(_ world: SIMD3<Float>) -> SIMD3<Float> {
        board?.convert(position: world, from: root) ?? world
    }
}
