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
    let figure: Entity
    let puppet: Puppet?
    var home: SIMD3<Float>
    /// Set while carried: where the card hovers (board space).
    var carried: SIMD3<Float>?
    var pop: Float = 0
    var dim: Float = 1

    init(kind: CardKind, root: Entity, face: Entity, figure: Entity, puppet: Puppet?, home: SIMD3<Float>) {
        self.kind = kind
        self.root = root
        self.face = face
        self.figure = figure
        self.puppet = puppet
        self.home = home
    }
}

/// The landing marker under a carried card.
@MainActor
final class Ghost {
    let root: Entity
    var ring: Entity
    var valid = true
    var radius: Float = 0.02
    /// A laser from the carried card straight down to where it will land.
    var beam: ModelEntity?
    /// The Buzzsaw's path, out ahead of the ring.
    var path: Entity?

    init(root: Entity, ring: Entity) {
        self.root = root
        self.ring = ring
    }
}

extension GameController {
    // MARK: - The hand

    func dealHand() {
        var pool = progress.activeDeck.shuffled()
        // The tutorial deals Troopers first, so the first drag is the simplest card.
        if level.tutorial && !progress.tutorialDone, let i = pool.firstIndex(of: .troopers) { pool.swapAt(0, i) }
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
        let made = Models.card(kind)
        made.root.name = "card-\(i)"
        let home = GameController.cardHome(i)
        made.root.position = home + SIMD3<Float>(0, -0.03, 0.04)
        made.root.orientation = GameController.cardTilt
        tray.addChild(made.root)
        let slot = CardSlot(kind: kind, root: made.root, face: made.face, figure: made.figure, puppet: made.puppet, home: home)
        slot.pop = 0
        cards[i] = slot
    }

    func rebuildNextCard() {
        nextCardEntity?.removeFromParent()
        nextCardEntity = nil
        guard let tray, let kind = nextCard else { return }
        let made = Models.card(kind)
        made.root.components.remove(InputTargetComponent.self)
        made.root.components.remove(CollisionComponent.self)
        made.root.name = "nextCard"
        made.root.position = SIMD3<Float>(2.5 * Layout.cardSpacing + 0.004, Layout.trayY - 0.012, Layout.trayZ + 0.012)
        made.root.orientation = GameController.cardTilt
        made.root.scale = SIMD3<Float>(repeating: 0.58)
        made.root.components.set(OpacityComponent(opacity: 0.75))
        tray.addChild(made.root)
        nextCardEntity = made.root
    }

    /// Cards lean back toward you.
    static let cardTilt = simd_quatf(angle: 0.75, axis: SIMD3<Float>(1, 0, 0))

    /// Hover, settle, dim what you can't afford, follow the hand while carried.
    func animateTray(dt: Float) {
        // On the arm, the cards are out only while it's raised; lowered, they fold into the wrist.
        let show = phase == .battle && result == nil && (!armDeckActive || armDeck.raised || activeSlot != nil)
        for (i, slot) in cards.enumerated() {
            guard let slot else { continue }
            slot.root.isEnabled = show || slot.carried != nil
            slot.puppet?.tick(dt: dt)
            slot.pop = min(1, slot.pop + dt * 4)
            let affordable = energy >= Float(slot.kind.cost) - 0.001
            // Dimmed, not ghosted: a see-through card at low energy turned the whole tray to mud.
            let targetDim: Float = affordable ? 1 : 0.62
            slot.dim += (targetDim - slot.dim) * min(1, dt * 8)
            // Only when it visibly changes, and none at all once fully lit: an opacity component
            // makes the card see-through, and setting one every frame re-dirties it.
            let shown = slot.face.components[OpacityComponent.self]?.opacity ?? 1
            if slot.dim > 0.995 {
                if shown < 1 { slot.face.components.remove(OpacityComponent.self) }
            } else if abs(shown - slot.dim) > 0.02 {
                slot.face.components.set(OpacityComponent(opacity: slot.dim))
            }
            slot.figure.orientation = yawRotation(sin(Float(clock) * 0.8 + Float(i)) * 0.5)
            if let carried = slot.carried {
                slot.root.position = lerp(slot.root.position, carried, min(1, dt * 25))
                aimGhostBeam(from: slot.root.position)
                slot.root.orientation = simd_slerp(slot.root.orientation, simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0)), min(1, dt * 12))
                slot.root.scale = SIMD3<Float>(repeating: 0.8)
            } else {
                let selected = activeSlot == i
                let arm = armSpot(i)
                if let arm { slot.home = arm.position } else { slot.home = GameController.cardHome(i) }
                let lift: Float = (selected ? 0.014 : 0) + (affordable ? 0.004 : 0)
                let bob = sin(Float(clock) * 2 + Float(i) * 1.3) * 0.0015
                let target = slot.home + SIMD3<Float>(0, (bob + lift) * (arm?.scale ?? 1), 0)
                // Following an arm needs a quicker step than settling on the tray.
                slot.root.position = lerp(slot.root.position, target, min(1, dt * (arm == nil ? 10 : 22)))
                slot.root.orientation = simd_slerp(slot.root.orientation, arm?.orientation ?? GameController.cardTilt, min(1, dt * 12))
                let s = (0.6 + 0.4 * easeOutBack(slot.pop)) * (selected ? 1.08 : 1) * (arm?.scale ?? 1)
                slot.root.scale = SIMD3<Float>(repeating: s)
            }
        }
        if let next = nextCardEntity {
            next.isEnabled = show
            if let spot = armNextSpot() {
                next.position = lerp(next.position, spot.position, min(1, dt * 22))
                next.orientation = spot.orientation
                next.scale = SIMD3<Float>(repeating: spot.scale)
            } else if armDeckActive == false && next.scale.x != 0.58 {
                next.position = SIMD3<Float>(2.5 * Layout.cardSpacing + 0.004, Layout.trayY - 0.012, Layout.trayZ + 0.012)
                next.orientation = GameController.cardTilt
                next.scale = SIMD3<Float>(repeating: 0.58)
            }
        }
    }

    // MARK: - Dragging a card

    /// The card is pinched and moving. `world` is the drag point in scene space.
    func dragCard(_ i: Int, to world: SIMD3<Float>) {
        guard phase == .battle, !paused, countdown == nil, endTimer == nil, let slot = cards[i] else { return }
        if activeSlot != i {
            if let other = activeSlot, other != i { cards[other]?.carried = nil }
            activeSlot = i
            play(.cardLift, at: slot.home)
            // The robot on the card reacts to being picked up.
            slot.puppet?.once(.taunt)
            showZones(true)
        }
        let p = local(world)
        slot.carried = SIMD3<Float>(p.x, max(p.y, 0.035), p.z)
        let drop = deployPoint(below: p)
        showGhost(for: slot.kind, at: drop, valid: canDeploy(slot.kind, at: drop, team: .player))
    }

    func dropCard(_ i: Int) {
        guard let slot = cards[i], slot.carried != nil else { return }
        let drop = deployPoint(below: slot.carried!)
        slot.carried = nil
        hideGhost()
        showZones(false)
        activeSlot = nil
        // A drop back on the tray just puts it back.
        guard drop.z < Layout.halfDepth else { return }
        tryDeploy(slot: i, at: drop)
    }

    /// Lets go of whatever is carried (a card, the slingshot) without playing it.
    func cancelDrag() {
        dropSling()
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
            showZones(true)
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
        let z = team == .player ? p.z : -p.z
        var ok = z >= Layout.deployFront && z <= Layout.deployBack
        if !ok && team == .player && z >= Layout.pushFront && z < Layout.deployFront {
            for lane in [0, 2] where isPushOpen(lane: lane) && abs(p.x - Layout.lanes[lane]) <= 0.06 { ok = true }
        }
        guard ok else { return false }
        return kind.role != .building || !solids.contains { simd_distance($0.at, p.xz) < $0.radius + 0.03 }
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
            // A robot could land there, so it's your side: the turret is too close to a building.
            let yours = canDeploy(.troopers, at: p, team: .player)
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

    private func showZones(_ on: Bool) {
        board?.findEntity(named: "deployZone")?.isEnabled = on
        for lane in [0, 2] {
            board?.findEntity(named: "pushZone\(lane)")?.isEnabled = on && isPushOpen(lane: lane)
        }
    }

    private func showGhost(for kind: CardKind, at p: SIMD3<Float>, valid: Bool) {
        guard let board else { return }
        let radius: Float
        switch kind.role {
        case .spell: radius = kind.spell.radius
        case .building: radius = 0.02
        case .unit: radius = kind.stats.radius + (kind.stats.count > 1 ? 0.018 : 0.006)
        }
        if ghost == nil || ghost?.root.parent == nil {
            let root = Entity()
            root.name = "ghost"
            let ring = Models.ring(Palette.white, fill: 0.15)
            root.addChild(ring)
            board.addChild(root)
            ghost = Ghost(root: root, ring: ring)
            ghost?.valid = !valid
        }
        guard let ghost else { return }
        if ghost.valid != valid {
            ghost.ring.removeFromParent()
            let color = valid ? (kind.role == .spell ? Palette.orange : Palette.cyan) : Palette.red
            ghost.ring = Models.ring(color, fill: valid ? 0.18 : 0.1)
            ghost.root.addChild(ghost.ring)
            ghost.beam?.removeFromParent()
            ghost.beam = Models.add(ghost.root, Models.cylinder(1, 0.0007), Models.glow(color), at: .zero)
            ghost.valid = valid
        }
        ghost.root.isEnabled = true
        ghost.root.position = SIMD3<Float>(p.x, 0.0015, p.z)
        if kind == .buzzsaw {
            if ghost.path == nil {
                let path = Models.add(ghost.root, Models.box(1, 0.0006, 1), Models.glow(Palette.orange, opacity: 0.22), at: .zero)
                ghost.path = path
            }
            let modded = progress.level(of: kind) >= CardKind.modLevel
            let width = 2 * kind.spell.radius * (modded ? Tuning.serratedWidth : 1)
            // As far as it rolls, or to the far edge.
            let reach = min(Tuning.sawRange * (modded ? Tuning.serratedRange : 1), p.z + Layout.halfDepth)
            ghost.path?.isEnabled = valid
            ghost.path?.scale = SIMD3<Float>(width, 1, max(reach, 0.001))
            ghost.path?.position = SIMD3<Float>(0, 0, Team.player.forward * reach / 2)
        } else {
            ghost.path?.isEnabled = false
        }
        let pulse = 1 + sin(Float(clock) * 8) * 0.04
        ghost.ring.scale = SIMD3<Float>(radius * pulse, 1, radius * pulse)
    }

    /// The laser from the card's underside (where it is now, following the hand) down to the ring.
    private func aimGhostBeam(from card: SIMD3<Float>) {
        guard let ghost, ghost.root.isEnabled, let beam = ghost.beam else { return }
        let base = ghost.root.position
        let height = max(0, card.y - 0.006 - base.y)
        beam.isEnabled = height > 0.004
        beam.position = SIMD3<Float>(card.x - base.x, height / 2, card.z - base.z)
        beam.scale = SIMD3<Float>(1, max(height, 0.001), 1)
    }

    private func hideGhost() {
        ghost?.root.isEnabled = false
    }
}

func easeOutBack(_ t: Float) -> Float {
    let c1: Float = 1.70158
    let c3 = c1 + 1
    let x = t - 1
    return 1 + c3 * x * x * x + c1 * x * x
}
