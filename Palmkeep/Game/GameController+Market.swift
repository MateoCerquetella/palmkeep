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
    /// Dragging a wall: where a carried barrier first touched the desk, and the preview pads.
    var wallStart: SIMD3<Float>?
    var wallMarks: [ModelEntity] = []
    /// Where the barrier rests on the desk, and for how long, before it anchors a wall.
    var wallRest: (spot: SIMD3<Float>, time: Float)?
    /// Where the carried defense would land: green when it can, red when it can't.
    var dropOK: ModelEntity?
    var dropBad: ModelEntity?
    /// A thin line from the carried defense down to where it would land.
    var dropLine: ModelEntity?
    var wasPinching = [false, false]
    /// Showcase only: keep holding the carried defense with no hand tracked.
    var demoHold = false
}

extension Tuning {
    /// Board-space spot and turn of the stall: off the board's right edge, angled toward the player.
    static let marketSpot = SIMD3<Float>(Arena.halfWidth + 0.115, 0, 0.11)
    /// A carried barrier this low (board m) has touched the desk and starts a wall...
    static let wallTouch: Float = 0.035
    /// ...lifted this high it's a single barrier again.
    static let wallLift: Float = 0.09
    /// Drag at least this far for a wall; one barrier per `wallSegment` of wall.
    static let wallMinDrag: Float = 0.07
    static let wallSegment: Float = 0.12
    /// How long a barrier rests on the desk before it anchors a wall (s).
    static let wallHold: Float = 0.25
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
                    moveCarry(to: pose.pinchPoint, board: board, dt: dt)
                }
            }
        }

        // Miniatures lift and turn while a hand is near or they're selected.
        for slot in market.slots where slot.item != market.carry?.item {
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
        let line = ModelEntity(mesh: Models.cylinder(1, 0.0007), materials: [Models.glow(.white, opacity: 0.6)])
        line.isEnabled = false
        board.addChild(line)
        market.dropLine = line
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
        var bestDistance = Tuning.marketReach * boardScale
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
        if embers < price(of: item) { say("\(item.title): \(price(of: item)) credits to build.") }
        // The miniature itself leaves the shelf and grows to full size in your fingers.
        guard let slot = market.slots.first(where: { $0.item == item }) else { return }
        let ghost = slot.holder
        board.addChild(ghost)
        let mini = ghost.children.first
        ghost.scale = SIMD3<Float>(repeating: 1 / max(mini?.scale.x ?? 1, 0.01))
        mini?.orientation = yawRotation(0)
        market.carry = (hand, item, ghost)
        selectedItem = item
        play(.grab, at: Tuning.marketSpot)
    }

    private func moveCarry(to pinch: SIMD3<Float>, board: Entity, dt: Float = 0) {
        guard let carry = market.carry else { return }
        let local = board.convert(position: pinch, from: nil)
        // The defense hangs from your fingers.
        carry.ghost.position = local - SIMD3<Float>(0, 0.012, 0)
        let spot = SIMD3<Float>(local.x, 0, local.z)
        carry.ghost.orientation = carry.item == .palisade
            ? facing((spot - Arena.keepCenter).flat)
            : facing(spot - Arena.keepCenter)
        let over = Arena.inBounds(spot) && local.y < 0.3
        if carry.item == .palisade { trackWall(spot: spot, height: local.y, ghost: carry.ghost, dt: dt) }
        let ok = over && canDrop(carry.item, at: spot)
        market.dropOK?.isEnabled = over && ok
        market.dropBad?.isEnabled = over && !ok
        if let line = market.dropLine {
            let top = max(local.y - 0.012, 0.004)
            line.isEnabled = over
            line.position = SIMD3<Float>(spot.x, top / 2, spot.z)
            line.scale = SIMD3<Float>(1, top, 1)
        }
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
        market.dropLine?.isEnabled = false
        let wallStart = market.wallStart
        market.wallStart = nil
        market.wallRest = nil
        market.wallMarks.forEach { $0.isEnabled = false }
        let local = carry.ghost.position + SIMD3<Float>(0, 0.012, 0)
        shelve(carry.item)
        let spot = SIMD3<Float>(local.x, 0, local.z)
        guard place, Arena.inBounds(spot), local.y < 0.3 else {
            // Let go off the board: it goes back on the shelf.
            play(.whoosh, at: Tuning.marketSpot)
            return
        }
        selectedItem = carry.item
        if carry.item == .palisade, let start = wallStart, simd_distance(start, spot) > Tuning.wallMinDrag {
            buildWall(from: start, to: spot)
            return
        }
        placeSelectedItem(at: spot)
    }

    // MARK: - Drag a wall

    /// Carrying a barrier: touch it down on the desk and drag, and a wall runs from there to
    /// where you let go, one barrier per 12 cm (as many as you can still build and afford).
    private func trackWall(spot: SIMD3<Float>, height: Float, ghost: Entity, dt: Float) {
        guard let board else { return }
        if market.wallStart == nil {
            // Set it down on the desk and hold it still a moment: that's where the wall starts.
            if height < Tuning.wallTouch, Arena.inBounds(spot) {
                if let rest = market.wallRest, simd_distance(rest.spot, spot) < 0.012 {
                    market.wallRest = (rest.spot, rest.time + dt)
                    if rest.time + dt >= Tuning.wallHold {
                        market.wallStart = rest.spot
                        market.wallRest = nil
                        play(.build, at: rest.spot)
                    }
                } else {
                    market.wallRest = (spot, 0)
                }
            } else {
                market.wallRest = nil
            }
        } else if height > Tuning.wallLift {
            market.wallStart = nil  // lifted off the desk: back to a single barrier
        }
        let plan = market.wallStart.map { wallPlan(from: $0, to: spot) } ?? []
        while market.wallMarks.count < Tuning.maxPerDefense {
            let mark = Models.marker(color: Models.wardBlue, opacity: 0.55)
            mark.isEnabled = false
            board.addChild(mark)
            market.wallMarks.append(mark)
        }
        for (k, mark) in market.wallMarks.enumerated() {
            mark.isEnabled = k < plan.count
            guard k < plan.count else { continue }
            mark.position = SIMD3<Float>(plan[k].x, 0.0012, plan[k].z)
            mark.scale = SIMD3<Float>(0.03, 1, 0.03)
        }
        if let start = market.wallStart, simd_distance(start, spot) > Tuning.wallMinDrag {
            ghost.orientation = facing(wallFacing(along: spot - start, at: spot))
        }
    }

    /// Where the barriers of a wall from `a` to `b` go.
    func wallPlan(from a: SIMD3<Float>, to b: SIMD3<Float>) -> [SIMD3<Float>] {
        let length = simd_distance(a, b)
        let room = max(0, Tuning.maxPerDefense - owned(.palisade))
        // Each barrier costs more than the last: count how many the credits cover.
        var affordable = 0
        var left = embers
        while affordable < room {
            let raw = Float(ShopItem.palisade.cost) * (1 + 0.6 * Float(owned(.palisade) + affordable))
            let cost = Int((raw / 5).rounded()) * 5
            guard left >= cost else { break }
            left -= cost
            affordable += 1
        }
        let n = min(max(1, Int((length / Tuning.wallSegment).rounded(.up))), affordable)
        guard n > 0 else { return [] }
        return (0..<n).map { k in a + (b - a) * ((Float(k) + 0.5) / Float(n)) }
    }

    func buildWall(from a: SIMD3<Float>, to b: SIMD3<Float>) {
        var built = 0
        for spot in wallPlan(from: a, to: b) {
            guard placementProblem(.palisade, at: spot) == nil else { continue }
            selectedItem = .palisade
            placeSelectedItem(at: spot, along: b - a)
            built += 1
        }
        if built == 0 {
            refuse(placementProblem(.palisade, at: b) ?? "No room for a wall there.")
        } else if built > 1 {
            say("A wall of \(built) barriers.", for: 2)
        }
    }

    /// Puts a carried miniature back on its pallet.
    private func shelve(_ item: ShopItem) {
        guard let slot = market.slots.first(where: { $0.item == item }), let root = market.root else { return }
        root.addChild(slot.holder)
        slot.holder.scale = .one
        slot.holder.position = slot.rest
        slot.holder.children.first?.orientation = item == .palisade ? yawRotation(0) : yawRotation(0.3)
    }

    /// Gaze-and-pinch on a miniature selects it; then look at the board and pinch to build it.
    func tapMarket(_ entity: Entity) -> Bool {
        guard phase == .building else { return false }
        for slot in market.slots where isEntity(entity, inside: slot.holder) {
            selectedItem = slot.item
            if let item = selectedItem, embers < price(of: item) {
                say("\(item.title): \(price(of: item)) credits.")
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
        if let ghost = market.carry?.ghost {
            print("Palmkeep demo: carrying \(item.rawValue) at \(ghost.position), enabled \(ghost.isEnabledInHierarchy)")
        }
    }
    #endif
}
