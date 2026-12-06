import Foundation
import RealityKit
import UIKit
import simd

/// The market stall beside the board: miniature defenses standing on pallets. Pinch one, carry it
/// over the board and let go to build it there, or drop it on one of yours of the same kind to rank
/// it up. Looking at one and pinching selects it instead, for players without hand tracking.
@MainActor
final class Market {
    final class Slot {
        let item: ShopItem
        /// Stands on the pallet; lifts and turns while your hand is near.
        let holder: Entity
        let rest: SIMD3<Float>
        var tag: Entity?
        var tagKey = ""
        var spin: Float = 0

        init(item: ShopItem, holder: Entity, rest: SIMD3<Float>) {
            self.item = item
            self.holder = holder
            self.rest = rest
        }
    }

    var root: Entity?
    var slots: [Slot] = []
    var puppets: [Puppet] = []
    /// Gold ring under the selected defense.
    var halo: ModelEntity?
    /// The defense in your fingers: which hand, what, and the full-size ghost following the pinch.
    var carry: (hand: Int, item: ShopItem, ghost: Entity)?
    /// Where the carried defense would land: green when it can, red when it can't.
    var dropOK: ModelEntity?
    var dropBad: ModelEntity?
    var wasPinching = [false, false]
    /// Showcase only: keep holding the carried defense with no hand tracked.
    var demoHold = false
}

extension Tuning {
    /// Board-space spot and turn of the stall: off the board's right edge, angled toward the player.
    static let marketSpot = SIMD3<Float>(Arena.halfWidth + 0.115, 0, 0.11)
    static let marketYaw: Float = -0.6
    /// Pallet tops in stall space (tools/assets/import_kaykit.py MARKET_SLOTS, top 0.0107).
    static let marketSlots: [SIMD3<Float>] = [SIMD3(-0.066, 0.0107, 0.035), SIMD3(-0.022, 0.0107, 0.042),
                                              SIMD3(0.022, 0.0107, 0.042), SIMD3(0.066, 0.0107, 0.035)]
    /// How close a pinch must be to a miniature to pick it up.
    static let marketReach: Float = 0.035
    static let miniFootprint: Float = 0.04
    static let miniHeight: Float = 0.05
}

extension GameController {
    func updateMarket(dt: Float) {
        guard let board else { return }
        makeMarket(on: board)
        guard let root = market.root else { return }
        let open = phase == .building
        root.isEnabled = open
        guard open else {
            if market.carry != nil { dropCarry(place: false) }
            market.wasPinching = [false, false]
            return
        }
        for puppet in market.puppets {
            puppet.tick(dt: dt)
            puppet.loop(.idle)
        }
        refreshTags()

        let poses: [HandPose?] = [tracking.leftHand, tracking.rightHand]
        var near: ShopItem?
        for i in 0..<2 {
            let pinching = poses[i] != nil && hands[i].isPinching
            defer { market.wasPinching[i] = pinching }
            guard let pose = poses[i] else {
                if market.carry?.hand == i && !market.demoHold { dropCarry(place: false) }
                continue
            }
            let started = pinching && !market.wasPinching[i]
            let ended = !pinching && market.wasPinching[i]
            if market.carry == nil {
                let slot = nearestSlot(to: pose.pinchPoint)
                if let slot { near = slot.item }
                if started, let slot { pickUp(slot.item, hand: i) }
            } else if market.carry?.hand == i {
                if ended {
                    dropCarry(place: true)
                } else {
                    moveCarry(to: pose.pinchPoint, board: board)
                }
            }
        }

        // Miniatures lift and turn while a hand is near or they're selected.
        for slot in market.slots {
            let active = slot.item == near || slot.item == selectedItem || slot.item == market.carry?.item
            let lift: Float = active ? 0.007 : 0
            slot.holder.position.y += (slot.rest.y + lift - slot.holder.position.y) * min(1, dt * 12)
            if active { slot.spin += dt * 1.4 } else { slot.spin *= max(0, 1 - dt * 3) }
            slot.holder.orientation = yawRotation(slot.spin)
        }
        if let halo = market.halo {
            let slot = market.slots.first { $0.item == selectedItem }
            halo.isEnabled = slot != nil
            if let slot { halo.position = SIMD3<Float>(slot.rest.x, slot.rest.y + 0.0008, slot.rest.z) }
        }
    }

    private func makeMarket(on board: Entity) {
        guard market.root == nil || market.root?.parent !== board else { return }
        market.root?.removeFromParent()
        market = Market()
        let root = Entity()
        root.name = "market"
        root.position = Tuning.marketSpot
        root.orientation = yawRotation(Tuning.marketYaw)
        if let art = Art.instance("Market") {
            root.addChild(art)
        } else {
            Models.add(root, Models.box(0.19, 0.0107, 0.07), Models.matte(Models.wood),
                       at: SIMD3<Float>(0, 0.0053, 0.038))
            Models.add(root, Models.box(0.12, 0.05, 0.04), Models.matte(Models.darkWood),
                       at: SIMD3<Float>(0, 0.025, -0.035))
        }
        for (k, item) in ShopItem.allCases.enumerated() where k < Tuning.marketSlots.count {
            let rest = Tuning.marketSlots[k]
            let holder = Entity()
            holder.name = "market.\(item.rawValue)"
            holder.position = rest
            let mini = miniature(item)
            holder.addChild(mini)
            // Gaze-and-pinch target, a little taller than the miniature.
            let box = ShapeResource.generateBox(size: SIMD3<Float>(0.04, 0.05, 0.04))
                .offsetBy(translation: SIMD3<Float>(0, 0.025, 0))
            holder.components.set(CollisionComponent(shapes: [box]))
            holder.components.set(InputTargetComponent())
            holder.components.set(HoverEffectComponent())
            root.addChild(holder)
            market.slots.append(Market.Slot(item: item, holder: holder, rest: rest))
        }
        let halo = Models.marker(color: Models.gold, opacity: 0.75)
        halo.scale = SIMD3<Float>(0.022, 1, 0.022)
        root.addChild(halo)
        market.halo = halo
        let ok = Models.marker(color: UIColor(red: 0.45, green: 0.95, blue: 0.5, alpha: 1), opacity: 0.45)
        let bad = Models.marker(color: UIColor(red: 1, green: 0.3, blue: 0.25, alpha: 1), opacity: 0.45)
        board.addChild(ok)
        board.addChild(bad)
        market.dropOK = ok
        market.dropBad = bad
        board.addChild(root)
        market.root = root
    }

    /// The real model of a defense with its physics stripped, for the stall or for carrying.
    private func display(_ item: ShopItem) -> Entity {
        let entity: Entity
        switch item {
        case .palisade: entity = Models.palisade()
        case .archerTower: entity = Models.archerTower()
        case .warden: entity = Models.warden().root
        case .bramble: entity = Models.bramble()
        }
        strip(entity)
        if let archer = entity.findEntity(named: "Archer")?.children.first, let puppet = Puppet(archer, name: "Archer") {
            market.puppets.append(puppet)
        }
        if item == .warden, let knight = entity.children.first, let puppet = Puppet(knight, name: "Warden") {
            market.puppets.append(puppet)
        }
        return entity
    }

    private func strip(_ entity: Entity) {
        entity.components.remove(PhysicsBodyComponent.self)
        entity.components.remove(CollisionComponent.self)
        for child in entity.children { strip(child) }
    }

    /// A defense shrunk to stand on a pallet.
    private func miniature(_ item: ShopItem) -> Entity {
        let model = display(item)
        let bounds = model.visualBounds(relativeTo: model)
        let footprint = max(bounds.extents.x, bounds.extents.z)
        var s: Float = 0.4
        if footprint > 1e-4 { s = Tuning.miniFootprint / footprint }
        if bounds.extents.y * s > Tuning.miniHeight { s = Tuning.miniHeight / bounds.extents.y }
        model.scale = SIMD3<Float>(repeating: min(s, 1))
        // Face the player (+z of the stall); palisades show their long side.
        model.orientation = item == .palisade ? yawRotation(0) : yawRotation(0.3)
        return model
    }

    private func nearestSlot(to world: SIMD3<Float>) -> Market.Slot? {
        var best: Market.Slot?
        var bestDistance = Tuning.marketReach
        for slot in market.slots {
            let center = slot.holder.position(relativeTo: nil) + SIMD3<Float>(0, 0.018, 0)
            let d = simd_distance(center, world)
            if d < bestDistance {
                bestDistance = d
                best = slot
            }
        }
        return best
    }

    func pickUp(_ item: ShopItem, hand: Int) {
        guard let board else { return }
        if isSoldOut(item) {
            refuse("The board can only hold \(Tuning.maxPerDefense) of those.")
            return
        }
        // Picking it up is free; it's paid for when it lands. Short of embers, you can still
        // carry it onto one of yours to rank that up, so only warn here.
        if embers < price(of: item) { say("\(item.title): \(price(of: item)) embers to build.") }
        let ghost = display(item)
        ghost.name = "carried"
        board.addChild(ghost)
        market.carry = (hand, item, ghost)
        selectedItem = item
        play(.grab, at: Tuning.marketSpot)
    }

    private func moveCarry(to pinch: SIMD3<Float>, board: Entity) {
        guard let carry = market.carry else { return }
        let local = board.convert(position: pinch, from: nil)
        // The defense hangs from your fingers.
        carry.ghost.position = local - SIMD3<Float>(0, 0.012, 0)
        let spot = SIMD3<Float>(local.x, 0, local.z)
        carry.ghost.orientation = carry.item == .palisade
            ? facing((spot - Arena.keepCenter).flat)
            : facing(spot - Arena.keepCenter)
        let over = Arena.inBounds(spot) && local.y < 0.3
        let ok = over && canDrop(carry.item, at: spot)
        market.dropOK?.isEnabled = over && ok
        market.dropBad?.isEnabled = over && !ok
        for marker in [market.dropOK, market.dropBad] {
            marker?.position = SIMD3<Float>(spot.x, 0.0015, spot.z)
            marker?.scale = SIMD3<Float>(0.024, 1, 0.024)
        }
    }

    /// Whether letting go here would build (or rank up) the carried defense.
    func canDrop(_ item: ShopItem, at spot: SIMD3<Float>) -> Bool {
        if let target = defense(at: spot), target.item == item {
            return rankCost(target).map { embers >= $0 } ?? false
        }
        return placementProblem(item, at: spot) == nil
    }

    func dropCarry(place: Bool) {
        guard let carry = market.carry, board != nil else {
            market.carry = nil
            return
        }
        market.carry = nil
        market.dropOK?.isEnabled = false
        market.dropBad?.isEnabled = false
        let local = carry.ghost.position + SIMD3<Float>(0, 0.012, 0)
        carry.ghost.removeFromParent()
        let spot = SIMD3<Float>(local.x, 0, local.z)
        guard place, Arena.inBounds(spot), local.y < 0.3 else {
            // Let go off the board: it goes back on the shelf.
            play(.whoosh, at: Tuning.marketSpot)
            return
        }
        selectedItem = carry.item
        placeSelectedItem(at: spot)
    }

    /// Gaze-and-pinch on a miniature selects it; then look at the board and pinch to build it.
    func tapMarket(_ entity: Entity) -> Bool {
        guard phase == .building else { return false }
        for slot in market.slots where isEntity(entity, inside: slot.holder) {
            selectedItem = slot.item
            if let item = selectedItem, embers < price(of: item) {
                say("\(item.title): \(price(of: item)) embers.")
            }
            return true
        }
        return false
    }

    /// Price tags over each miniature: gold when you can afford it, red when you can't.
    private func refreshTags() {
        for slot in market.slots {
            let cost = price(of: slot.item)
            let soldOut = isSoldOut(slot.item)
            let affordable = embers >= cost && !soldOut
            let key = "\(cost)|\(affordable)|\(soldOut)"
            guard key != slot.tagKey, let root = market.root else { continue }
            slot.tagKey = key
            slot.tag?.removeFromParent()
            let text = soldOut ? "FULL" : "\(cost)"
            let color = affordable ? Models.gold : UIColor(red: 1, green: 0.4, blue: 0.35, alpha: 1)
            let tag = Models.label(text, size: 0.011, color: color)
            let title = Models.label(slot.item.title, size: 0.0055, color: .white)
            title.position = SIMD3<Float>(0, -0.009, 0)
            tag.addChild(title)
            tag.position = slot.rest + SIMD3<Float>(0, 0.062, 0.004)
            root.addChild(tag)
            slot.tag = tag
            slot.holder.components.set(OpacityComponent(opacity: affordable ? 1 : 0.55))
        }
    }

    #if DEBUG
    /// Showcase: a defense held over the board, as if carried from the stall.
    func demoCarry(_ item: ShopItem, over spot: SIMD3<Float>) {
        guard let board else { return }
        updateMarket(dt: 0)
        market.demoHold = true
        pickUp(item, hand: 1)
        moveCarry(to: board.convert(position: spot + SIMD3<Float>(0, 0.07, 0), to: nil), board: board)
        // Diagnostics, left to right at the back of the board:
        // V1 stripped tower wrapped in a holder, V2 only the physics body removed,
        // V3 stripped without a puppet, V4 stripped with a puppet (like the carried one).
        for (k, x) in [Float(-0.2), -0.1, 0.0, 0.1].enumerated() {
            let t = Models.archerTower()
            switch k {
            case 0: strip(t)
            case 1: t.components.remove(PhysicsBodyComponent.self)
            default: strip(t)
            }
            if k == 3, let archer = t.findEntity(named: "Archer")?.children.first, let p = Puppet(archer, name: "Archer") {
                market.puppets.append(p)
            }
            var node: Entity = t
            if k == 0 {
                let holder = Entity()
                holder.addChild(t)
                node = holder
            }
            node.position = SIMD3<Float>(x, 0.04, -0.1)
            board.addChild(node)
        }
        // V5 display() as built for carrying, V6 the same turned like the carried one.
        let v5 = display(.archerTower)
        v5.position = SIMD3<Float>(0.2, 0.04, -0.1)
        board.addChild(v5)
        let v6 = display(.archerTower)
        v6.position = SIMD3<Float>(0.3, 0.04, -0.1)
        v6.orientation = facing(SIMD3<Float>(0.2, 0, -0.04))
        board.addChild(v6)
        if let ghost = market.carry?.ghost {
            print("Palmkeep demo: children \(ghost.children.map(\.name))")
            print("Palmkeep demo: carrying \(ghost.parent?.name ?? "-")  \(item.rawValue) at \(ghost.position(relativeTo: nil)), enabled \(ghost.isEnabledInHierarchy), bounds \(ghost.visualBounds(relativeTo: nil).extents)")
        }
    }
    #endif
}
