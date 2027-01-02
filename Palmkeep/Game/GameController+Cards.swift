import Foundation
import RealityKit
import UIKit
import simd

/// One card in your hand, on the tray.
@MainActor
final class CardSlot {
    let kind: CardKind
    let root: Entity
    let face: Entity
    var home: SIMD3<Float>
    /// Set while carried: where the card hovers (board space), and whether it came off your arm.
    var carried: SIMD3<Float>?
    var offArm = false
    var pop: Float = 0
    /// You had the energy for it last frame.
    var affordable = false

    init(kind: CardKind, home: SIMD3<Float>) {
        self.kind = kind
        self.home = home
        (root, face) = Models.card()
    }
}

/// Where a carried card will land: what it puts there, made of light, or a spell's reach. Red where it can't.
@MainActor
final class Ghost {
    let kind: CardKind
    let root = Entity()
    fileprivate(set) var robots: [Entity] = []
    fileprivate var puppets: [Puppet] = []
    fileprivate var ring: Entity?
    /// The Buzzsaw's path, out ahead of the ring.
    fileprivate var path: Entity?
    fileprivate(set) var valid = false

    init(_ kind: CardKind, count: Int) {
        self.kind = kind
        root.name = "ghost"
        switch kind.role {
        case .unit:
            for _ in 0..<count {
                let made = Models.unit(kind, team: .player)
                made.root.orientation = yawRotation(.pi)
                made.visual.scale = SIMD3<Float>(repeating: kind.stats.scale)
                if kind.stats.flying { made.visual.position.y = made.puppet == nil ? 0.05 * kind.stats.scale : Tuning.hover }
                // They look up as you lift them.
                made.puppet?.once(.taunt, blend: 0)
                if let puppet = made.puppet { puppets.append(puppet) }
                robots.append(made.root)
            }
        case .building:
            if kind == .bumper {
                robots.append(Models.bumper(.player).root)
            } else {
                let made = Models.turret(.player)
                made.head.orientation = yawRotation(.pi)
                robots.append(made.root)
            }
        case .spell:
            if kind == .magnet { robots.append(Models.magnet(.player).root) }
        }
        for robot in robots { root.addChild(robot) }
    }

    fileprivate func show(_ valid: Bool) {
        guard valid != self.valid || !painted else { return }
        self.valid = valid
        painted = true
        let color = valid ? Palette.cyan : Palette.red
        for robot in robots { Models.paint(robot, Models.hologram(color)) }
        ring?.removeFromParent()
        let made = Models.ring(color, fill: valid ? 0.6 : 0.3)
        root.addChild(made)
        ring = made
    }
    private var painted = false

    fileprivate func tick(_ dt: Float) {
        for puppet in puppets {
            puppet.tick(dt: dt)
            if puppet.busy <= 0 { puppet.loop(kind.stats.flying ? .fly : .idle) }
        }
    }
}

extension GameController {
    // MARK: - The hand

    func dealHand() {
        var pool = progress.activeDeck.shuffled()
        // The tutorial deals Troopers first, so the first drag is the simplest card.
        if lessonAhead, let i = pool.firstIndex(of: .troopers) { pool.swapAt(0, i) }
        hand = Array(pool.prefix(4)).map { Optional($0) }
        deck = Array(pool.dropFirst(4))
        nextCard = deck.first
        for i in 0..<4 { rebuildCard(i) }
        rebuildNextCard()
    }

    static func cardHome(_ slot: Int) -> SIMD3<Float> {
        SIMD3<Float>((Float(slot) - 1.5) * Layout.cardSpacing - 0.02, Layout.trayY, Layout.trayZ)
    }

    func rebuildCard(_ i: Int) {
        cards[i]?.root.removeFromParent()
        cards[i] = nil
        guard let tray, let kind = hand[i] else { return }
        let slot = CardSlot(kind: kind, home: GameController.cardHome(i))
        slot.root.name = "card-\(i)"
        slot.root.position = slot.home + SIMD3<Float>(0, -0.03, 0.04)
        slot.root.orientation = GameController.cardTilt
        tray.addChild(slot.root)
        cards[i] = slot
    }

    func rebuildNextCard() {
        nextCardEntity?.removeFromParent()
        nextCardEntity = nil
        guard let tray, nextCard != nil else { return }
        let next = Models.card().root
        next.components.remove(InputTargetComponent.self)
        next.components.remove(CollisionComponent.self)
        next.name = "nextCard"
        let pose = nextCardPose
        next.position = pose.position
        next.orientation = pose.orientation
        next.scale = SIMD3<Float>(repeating: pose.scale)
        tray.addChild(next)
        nextCardEntity = next
    }

    /// Cards lean back toward you.
    static let cardTilt = simd_quatf(angle: 0.75, axis: SIMD3<Float>(1, 0, 0))

    /// Hover, settle, hop once you can pay for one, follow the hand while carried.
    func animateTray(dt: Float) {
        let show = phase == .battle && result == nil
        // Following an arm needs a quicker step than settling on the tray.
        let quick = min(1, dt * (armDeck.raised ? 22 : 10))
        if let ghost, ghost.root.isEnabled { ghost.tick(dt) }
        for (i, slot) in cards.enumerated() {
            guard let slot else { continue }
            slot.root.isEnabled = show || slot.carried != nil
            let affordable = energy >= Float(slot.kind.cost) - 0.001
            if affordable && !slot.affordable { slot.pop = min(slot.pop, 0.45) }
            slot.affordable = affordable
            slot.pop = min(1, slot.pop + dt * 4)
            if let carried = slot.carried {
                slot.root.position = lerp(slot.root.position, carried, min(1, dt * 25))
                slot.root.orientation = simd_slerp(slot.root.orientation, cardFacing(from: carried, eye: local(viewer().eye)), min(1, dt * 12))
                // Over the board it's the robots that count: the card shrinks out of their way. (On your arm its size is its own, not the board's.)
                let size = (isOut(slot, at: carried) ? 0.5 : 0.85) * (slot.offArm ? Tuning.armCardScale * realMetre : 1)
                slot.root.scale += (SIMD3<Float>(repeating: size) - slot.root.scale) * min(1, dt * 12)
            } else {
                let selected = activeSlot == i || armDeck.near == i
                let pose = cardPose(i)
                slot.home = pose.position
                let lift: Float = (selected ? 0.014 : 0) + (affordable ? 0.005 : 0)
                let bob = armDeck.raised ? 0 : sin(Float(clock) * 2 + Float(i) * 1.3) * 0.0015
                let target = slot.home + SIMD3<Float>(0, (bob + lift) * pose.scale, 0)
                slot.root.position = lerp(slot.root.position, target, quick)
                slot.root.orientation = simd_slerp(slot.root.orientation, pose.orientation, min(1, dt * 12))
                let s = (0.6 + 0.4 * easeOutBack(slot.pop)) * (selected ? 1.08 : 1) * pose.scale
                slot.root.scale = SIMD3<Float>(repeating: s)
            }
        }
        if let next = nextCardEntity {
            next.isEnabled = show
            let pose = nextCardPose
            next.position = lerp(next.position, pose.position, quick)
            next.orientation = simd_slerp(next.orientation, pose.orientation, min(1, dt * 12))
            next.scale = SIMD3<Float>(repeating: pose.scale)
        }
    }

    // MARK: - Dragging a card

    /// The card is pinched and moving. `world` is the drag point in your room.
    func dragCard(_ i: Int, to world: SIMD3<Float>) {
        guard phase == .battle, !paused, countdown == nil, endTimer == nil, let slot = cards[i] else { return }
        if activeSlot != i {
            if let other = activeSlot, other != i { cards[other]?.carried = nil }
            activeSlot = i
            noteCarryingHand()
            play(.cardLift, at: slot.home)
            showZones()
        }
        if slot.carried == nil { slot.offArm = armDeck.raised }
        let p = local(world)
        let at = SIMD3<Float>(p.x, max(p.y, 0.035), p.z)
        slot.carried = at
        let drop = deployPoint(below: p)
        showGhost(for: slot.kind, at: drop, valid: canDeploy(slot.kind, at: drop, team: .player), shown: isOut(slot, at: at))
    }

    /// Over the board, and not still by the place on your arm it was taken from.
    private func isOut(_ slot: CardSlot, at p: SIMD3<Float>) -> Bool {
        p.z < Layout.halfDepth && !(slot.offArm && simd_distance(p, slot.home) * boardScale < Tuning.armReturn)
    }

    func dropCard(_ i: Int) {
        guard let slot = cards[i], let at = slot.carried else { return }
        slot.carried = nil
        carryingHand = nil
        hideGhost()
        showZones(false)
        activeSlot = nil
        // A drop back on the tray, or on your arm, just puts it back.
        guard isOut(slot, at: at) else { return }
        tryDeploy(slot: i, at: deployPoint(below: at))
    }

    /// Lets go of whatever is carried (a card, the slingshot) without playing it.
    func cancelDrag() {
        dropSling()
        carry = nil
        carryingHand = nil
        for slot in cards { slot?.carried = nil }
        activeSlot = nil
        hideGhost()
        showZones(false)
    }

    /// Look-and-pinch without a drag: tap a card to pick it, tap the board to play it.
    func tapCard(_ i: Int) {
        guard phase == .battle, !paused, countdown == nil, cards[i] != nil else { return }
        if activeSlot == i {
            activeSlot = nil
            showZones(false)
        } else {
            activeSlot = i
            showZones()
            play(.cardLift, at: GameController.cardHome(i))
        }
    }

    func tapBoard(at world: SIMD3<Float>) {
        guard let i = activeSlot, cards[i] != nil else { return }
        let p = deployPoint(below: local(world))
        tryDeploy(slot: i, at: p)
        activeSlot = nil
        showZones(false)
    }

    /// Straight down onto the table, kept on the board.
    func deployPoint(below p: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3<Float>(min(max(p.x, -Layout.halfWidth + 0.01), Layout.halfWidth - 0.01), 0, p.z)
    }

    func canDeploy(_ kind: CardKind, at p: SIMD3<Float>, team: Team) -> Bool {
        guard Layout.inBounds(p, margin: 0.001) else { return false }
        if kind.role == .spell { return true }
        let room = kind.role != .building || !shutsTheWay(p) && !solids.contains { simd_distance($0.at, p.xz) < $0.radius + 0.03 }
        if kind.goesAnywhere { return room }
        let z = team == .player ? p.z : -p.z
        var ok = z >= Layout.deployFront && z <= Layout.deployBack
        if !ok && team == .player && z >= Layout.pushFront && z < Layout.deployFront {
            for lane in [0, 2] where isPushOpen(lane: lane) && abs(p.x - Layout.lanes[lane]) <= Layout.pushWidth / 2 { ok = true }
        }
        return ok && room
    }

    private func tryDeploy(slot i: Int, at p: SIMD3<Float>) {
        guard let slot = cards[i] else { return }
        let kind = slot.kind
        guard energy >= Float(kind.cost) else {
            popup("NOT ENOUGH ENERGY", at: SIMD3<Float>(p.x, 0.05, p.z), style: .callout, tone: .magenta)
            play(.nope, at: p)
            return
        }
        guard canDeploy(kind, at: p, team: .player) else {
            // A robot could land there, so it's your side: a building is too close to another, or in the way across.
            let yours = kind.goesAnywhere || canDeploy(.troopers, at: p, team: .player)
            popup(yours ? "NO ROOM HERE" : "YOUR SIDE ONLY", at: SIMD3<Float>(p.x, 0.05, p.z), style: .callout, tone: .red)
            play(.nope, at: p)
            return
        }
        energy -= Float(kind.cost)
        energyShown = Double(energy)
        play(.cardDrop, at: p)
        deploy(kind, team: .player, at: p)
        stats.deployed += 1
        // The next card slides into the empty slot.
        hand[i] = nextCard
        deck.removeFirst()
        deck.append(kind)
        nextCard = deck.first
        rebuildCard(i)
        rebuildNextCard()
    }

    /// Plays a card for either side (no cost check).
    func deploy(_ kind: CardKind, team: Team, at p: SIMD3<Float>) {
        let cardLevel = team == .player ? progress.level(of: kind) : 1
        let toughness = team == .enemy ? level.toughness : playerToughness
        if kind.role == .spell {
            cast(kind, team: team, at: p, cardLevel: cardLevel)
        } else {
            spawn(kind, team: team, at: p, cardLevel: cardLevel, toughness: toughness)
        }
    }

    // MARK: - Markers

    /// Your side of the board, while you hold a card that only goes there.
    func showZones() { showZones(activeSlot.flatMap { cards[$0] }.map { !$0.kind.goesAnywhere } ?? false) }

    func showZones(_ on: Bool) {
        board?.findEntity(named: "deployZone")?.isEnabled = on
        for lane in [0, 2] {
            board?.findEntity(named: "pushZone\(lane)")?.isEnabled = on && isPushOpen(lane: lane)
            board?.findEntity(named: "frontLine\(lane)")?.isEnabled = !isPushOpen(lane: lane)
        }
    }

    func showGhost(for kind: CardKind, at p: SIMD3<Float>, valid: Bool, shown: Bool) {
        guard let board else { return }
        let modded = progress.level(of: kind) >= CardKind.modLevel
        if ghost?.kind != kind || ghost?.root.parent !== board {
            ghost?.root.removeFromParent()
            ghost = Ghost(kind, count: Self.squad(kind, modded: modded))
            board.addChild(ghost!.root)
        }
        guard let ghost else { return }
        // Not while the card is still over the tray, or by your arm.
        ghost.root.isEnabled = shown
        ghost.root.position = p.flat
        ghost.show(valid)
        for (k, robot) in ghost.robots.enumerated() {
            robot.position = landing(kind.stats, k, of: ghost.robots.count, at: p) - p.flat
        }
        guard let ring = ghost.ring else { return }
        let squad = ghost.robots.count
        // A spell's reach, or the ground its robots take.
        let radius = kind.role == .spell ? Self.reach(of: kind, level: progress.level(of: kind)) * (1 + sin(Float(clock) * 8) * 0.04)
            : kind.stats.radius + 0.01 + (squad > 1 ? 0.008 + 0.004 * Float(squad) : 0)
        // (Round the Magnet, which stands clear of buildings and holes.)
        ring.position = (kind == .magnet ? ghost.robots.first?.position ?? .zero : .zero) + SIMD3<Float>(0, 0.0015, 0)
        ring.scale = SIMD3<Float>(radius, 1, radius)
        guard kind == .buzzsaw else { return }
        if ghost.path == nil {
            ghost.path = Models.add(ghost.root, Models.box(1, 0.0006, 1), Models.glow(Palette.cyan, opacity: 0.22), at: .zero)
        }
        // As far as it rolls, or to the far edge.
        let reach = max(0.001, min(Tuning.sawRange * (modded ? Tuning.serratedRange : 1), p.z + Layout.halfDepth))
        ghost.path?.isEnabled = valid
        ghost.path?.scale = SIMD3<Float>(2 * kind.spell.radius * (modded ? Tuning.serratedWidth : 1), 1, reach)
        ghost.path?.position = SIMD3<Float>(0, 0.0015, Team.player.forward * reach / 2)
    }

    func hideGhost() {
        ghost?.root.isEnabled = false
    }
}

func easeOutBack(_ t: Float) -> Float {
    let c1: Float = 1.70158
    let c3 = c1 + 1
    let x = t - 1
    return 1 + c3 * x * x * x + c1 * x * x
}
