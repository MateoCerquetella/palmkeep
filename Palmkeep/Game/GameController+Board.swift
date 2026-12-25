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

/// A corner or edge handle being dragged.
struct HandleDrag {
    enum Kind { case corner(Int), move }
    let kind: Kind
    let startPoint: SIMD3<Float>
    let startPosition: SIMD3<Float>
    let startScale: Float
    let startYaw: Float
}

extension Tuning {
    static let touchHoldTime: Float = 0.8
    static let touchStill: Float = 0.012
    static let fingerPad: Float = 0.007
}

extension GameController {
    var boardScale: Float { board?.scale.x ?? 1 }
    var boardYaw: Float {
        guard let board else { return 0 }
        let f = board.orientation.act(SIMD3<Float>(0, 0, 1))
        return atan2(f.x, f.z)
    }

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

    func placeInFront() {
        guard phase == .placing else { return }
        if let table = tableInFront() {
            placeOnTable(table, near: table.center)
            return
        }
        Layout.halfWidth = Layout.defaultHalfWidth
        var point = GameController.fallbackBoardPoint
        if let head = tracking.devicePose() {
            let position = head.translation
            var forward = -SIMD3<Float>(head.columns.2.x, 0, head.columns.2.z)
            if simd_length(forward) < 0.01 { forward = SIMD3<Float>(0, 0, -1) }
            forward = simd_normalize(forward)
            point = position + forward * (0.32 + Layout.halfDepth * boardSize)
            point.y = position.y - 0.55
        }
        placeBoard(at: point)
    }

    /// The yaw that turns a board at `point` to face you.
    func yawToward(head point: SIMD3<Float>) -> Float {
        guard let head = tracking.devicePose() else { return 0 }
        let toHead = head.translation - point
        return abs(toHead.x) + abs(toHead.z) > 0.01 ? atan2(toHead.x, toHead.z) : 0
    }

    /// Looked at a glowing table and pinched: the table becomes the board, edge to edge, with
    /// your side nearest you.
    func placeOnTable(_ table: TableSurface, near point: SIMD3<Float>) {
        let fit = Layout.fit(table, viewer: tracking.devicePose()?.translation, scaleRange: Tuning.boardScaleRange)
        Layout.halfWidth = fit.halfWidth
        boardSize = fit.scale
        // The slab's underside on the table: its deck (y = 0) sits a slab's thickness up.
        placeBoard(at: fit.center + SIMD3<Float>(0, Tuning.tableLift + deckLift * fit.scale, 0), yaw: fit.yaw)
        say("Fitted to your table", for: 2)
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
            placeOnTable(found, near: tip)
            return
        }
        Layout.halfWidth = Layout.defaultHalfWidth
        let yaw = yawToward(head: tip)
        // Your edge sits at the fingertip; the rest of the board runs away from you.
        let away = yawRotation(yaw).act(SIMD3<Float>(0, 0, -1))
        let center = SIMD3<Float>(tip.x, surface, tip.z) + away * (Layout.halfDepth * boardSize + 0.02)
        placeBoard(at: center, yaw: yaw)
    }

    func table(under point: SIMD3<Float>) -> TableSurface? {
        for table in tracking.tables.values {
            let offset = point - table.center
            let local = yawRotation(-table.yaw).act(offset)
            if abs(local.x) <= table.width / 2 + 0.03, abs(local.z) <= table.depth / 2 + 0.03,
               offset.y > -0.03, offset.y < 0.05 {
                return table
            }
        }
        return nil
    }

    private func touchRing() -> Entity {
        if let ring = touch.ring, ring.parent === root { return ring }
        let ring = Models.ring(Palette.gold, fill: 0.3)
        ring.name = "touchRing"
        ring.isEnabled = false
        root.addChild(ring)
        touch.ring = ring
        return ring
    }

    // MARK: - The board

    /// How far the deck (y = 0) sits above the table: the slab's thickness, or nothing without it.
    var deckLift: Float { boardSlabOn ? Slab.thickness : 0 }

    /// Shows the parts of the board its look asks for, and (`lifting` ±1) raises or lowers the
    /// board by the slab's thickness so the robots stay standing on whatever is under them.
    func applyBoardLook(lifting: Float) {
        guard let board else { return }
        // A new slab, not one kept hidden: its textures don't last out of sight (Slab.loadTextures).
        board.findEntity(named: "slab")?.removeFromParent()
        if boardLook == .board { board.addChild(Models.slab()) }
        board.findEntity(named: "bareEdge")?.isEnabled = boardLook == .lanes
        if lifting != 0 {
            board.position.y += lifting * Slab.thickness * board.scale.y
        }
    }

    func placeBoard(at point: SIMD3<Float>, yaw fixedYaw: Float? = nil) {
        clearHighlights()
        touch.ring?.isEnabled = false
        board?.removeFromParent()
        let newBoard = Models.board()
        newBoard.position = point
        newBoard.orientation = yawRotation(fixedYaw ?? yawToward(head: point))
        newBoard.scale = SIMD3<Float>(repeating: boardSize)
        root.addChild(newBoard)
        board = newBoard
        applyBoardLook(lifting: 0)
        // On the left rim, where nothing ever stands in front of it.
        let keeper = Models.textureKeeper()
        keeper.position = SIMD3<Float>(-(Layout.halfWidth + Slab.rim / 2), Slab.rimHeight, 0)
        newBoard.addChild(keeper)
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
        let newTray = Entity()
        newTray.name = "tray"
        newBoard.addChild(newTray)
        tray = newTray
        mounted.removeAll()
        boardVersion += 1
        play(.build, at: .zero)
        effects.shockwave(at: .zero, radius: 0.35, color: Palette.cyan, life: 0.6)
        prepareLevel(levelID)
    }

    /// Back to picking a table ("Move the board" with a fresh spot).
    func resetToPlacement() {
        placingTime = 0
        clearBattlefield()
        board?.removeFromParent()
        board = nil
        handles = nil
        tray = nil
        mounted.removeAll()
        popups.removeAll()
        popupAnchors.removeAll()
        result = nil
        paused = false
        phase = .placing
        boardVersion += 1
        sounds.stopAll()
    }

    // MARK: - Resizing and moving

    /// A corner or the move bar is being dragged (pinch it directly, or look at it and pinch).
    /// `world` is the drag point in scene space.
    func dragHandle(named name: String, to world: SIMD3<Float>) {
        guard let board, let parent = board.parent else { return }
        // Mid-fight the board stays put: pinch-drags on it there are for cards and flicks.
        guard boardAdjustable else { return }
        let p = parent.convert(position: world, from: nil)
        if handleDrag == nil {
            let kind: HandleDrag.Kind
            if name == "handle-move" || name == "handle-surface" {
                kind = .move
            } else if let i = Int(name.split(separator: "-").last ?? "") {
                kind = .corner(i)
            } else {
                return
            }
            handleDrag = HandleDrag(kind: kind, startPoint: p, startPosition: board.position,
                                    startScale: boardScale, startYaw: boardYaw)
            highlightHandles(true)
            play(.click, at: .zero)
        }
        guard let drag = handleDrag else { return }
        switch drag.kind {
        case .move:
            let delta = p - drag.startPoint
            // Slide along the table; a little lift or drop is allowed to match its height.
            board.position = drag.startPosition + SIMD3<Float>(delta.x, delta.y * 0.6, delta.z)
        case .corner:
            let center = drag.startPosition
            let from = (drag.startPoint - center).flat
            let to = (p - center).flat
            let a = simd_length(from)
            let b = simd_length(to)
            guard a > 0.02, b > 0.01 else { return }
            let scale = min(max(drag.startScale * b / a, Tuning.boardScaleRange.lowerBound), Tuning.boardScaleRange.upperBound)
            let turn = atan2(to.x, to.z) - atan2(from.x, from.z)
            board.scale = SIMD3<Float>(repeating: scale)
            board.orientation = yawRotation(drag.startYaw + turn)
            let percent = Int((scale * 100).rounded())
            if toast != "Board \(percent)%" { say("Board \(percent)%", for: 0.8) }
        }
    }

    func endHandleDrag() {
        guard handleDrag != nil else { return }
        handleDrag = nil
        boardSize = boardScale
        highlightHandles(false)
    }

    private func highlightHandles(_ on: Bool) {
        guard let handles else { return }
        for handle in handles.children {
            handle.scale = SIMD3<Float>(repeating: on ? 1.25 : 1)
        }
    }

    /// Menu presets.
    func setBoardSize(_ size: Float) {
        boardSize = min(max(size, Tuning.boardScaleRange.lowerBound), Tuning.boardScaleRange.upperBound)
        board?.scale = SIMD3<Float>(repeating: boardSize)
        say("Board \(Int((boardSize * 100).rounded()))%", for: 1)
    }

    /// Board space from scene space.
    func local(_ world: SIMD3<Float>) -> SIMD3<Float> {
        board?.convert(position: world, from: nil) ?? world
    }
}
