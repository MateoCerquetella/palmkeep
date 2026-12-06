import Foundation
import RealityKit
import simd

/// The shop's defenses: placement, palisades, archer towers, wardens and arrows.
extension GameController {
    // MARK: - Placement

    func owned(_ item: ShopItem) -> Int {
        switch item {
        case .palisade: return walls.count
        case .archerTower: return towers.count
        case .warden: return wardens.count
        case .bramble: return brambles.count
        }
    }

    /// Each extra copy of a defense costs 60% more than the base price, rounded to 5.
    func price(of item: ShopItem) -> Int {
        let raw = Float(item.cost) * (1 + 0.6 * Float(owned(item)))
        return Int((raw / 5).rounded()) * 5
    }

    func isSoldOut(_ item: ShopItem) -> Bool { owned(item) >= Tuning.maxPerDefense }

    /// Why `item` can't be built at `spot` right now, or nil if it can.
    func placementProblem(_ item: ShopItem, at spot: SIMD3<Float>) -> String? {
        guard Arena.inBounds(spot, margin: -0.02) else { return "Too close to the edge." }
        guard simd_distance(spot, Arena.keepCenter) > Arena.keepRadius + 0.03 else { return "Too close to the core." }
        guard !isOccupied(spot, radius: 0.035) else { return "Something is already there." }
        guard !isSoldOut(item) else { return "The board can only hold \(Tuning.maxPerDefense) of those." }
        let cost = price(of: item)
        guard embers >= cost else { return "You need \(cost) credits." }
        return nil
    }

    /// The way a barrier faces: away from the core, square to `along` (the wall's direction).
    func wallFacing(along: SIMD3<Float>, at spot: SIMD3<Float>) -> SIMD3<Float> {
        var across = along.flat
        across = simd_length(across) > 1e-4 ? simd_normalize(across) : SIMD3<Float>(1, 0, 0)
        var radial = SIMD3<Float>(across.z, 0, -across.x)
        if simd_dot(radial, spot - Arena.keepCenter) < 0 { radial = -radial }
        return radial
    }

    /// `along`: for a barrier, the direction of the wall it's part of (nil: square to the core).
    func placeSelectedItem(at point: SIMD3<Float>, along: SIMD3<Float>? = nil) {
        guard phase == .building, let board else { return }
        let spot = SIMD3<Float>(point.x, 0, point.z)
        // Pinching one of your own defenses ranks it up (with nothing selected, or the same kind).
        if let target = defense(at: spot), selectedItem == nil || selectedItem == target.item {
            rankUp(target)
            return
        }
        guard let item = selectedItem else {
            refuse("Grab a defense from the market stall, or pinch one of yours to rank it up.")
            return
        }
        if let problem = placementProblem(item, at: spot) {
            refuse(problem)
            return
        }
        let cost = price(of: item)
        embers -= cost

        var placed: Entity?
        switch item {
        case .palisade:
            var radial = (spot - Arena.keepCenter).flat
            radial = simd_length(radial) > 1e-4 ? simd_normalize(radial) : SIMD3<Float>(0, 0, -1)
            if let along { radial = wallFacing(along: along, at: spot) }
            let across = SIMD3<Float>(-radial.z, 0, radial.x)
            let entity = Models.palisade()
            entity.position = spot
            entity.orientation = facing(radial)
            board.addChild(entity)
            placed = entity
            walls.append(Wall(entity: entity,
                              a: (spot - across * 0.06).xz,
                              b: (spot + across * 0.06).xz))

        case .archerTower:
            let entity = Models.archerTower()
            entity.position = spot
            entity.orientation = facing(spot - Arena.keepCenter)
            board.addChild(entity)
            placed = entity
            towers.append(Tower(entity: entity, position: spot))

        case .warden:
            let (entity, spear) = Models.warden()
            entity.position = spot
            entity.orientation = facing(spot - Arena.keepCenter)
            board.addChild(entity)
            placed = entity
            wardens.append(Warden(entity: entity, spear: spear, position: spot))

        case .bramble:
            let entity = Models.bramble()
            entity.position = spot
            entity.orientation = simd_quatf(angle: Float.random(in: 0..<(2 * .pi)), axis: SIMD3<Float>(0, 1, 0))
            board.addChild(entity)
            placed = entity
            brambles.append(Bramble(entity: entity, position: spot))
        }

        if let placed {
            let radius: Float = item == .palisade ? 0.05 : item == .archerTower ? 0.03 : item == .warden ? 0.018 : 0.035
            placed.addChild(Models.contactShadow(radius: radius))
            raise(placed)
        }
        effects.puff(at: spot + SIMD3<Float>(0, 0.01, 0), color: Models.gold, count: 6, size: 0.0025)
        play(.build, at: spot)
        if embers < price(of: item) || isSoldOut(item) { selectedItem = nil }
    }

    // MARK: - Ranks

    struct DefenseRef {
        let item: ShopItem
        let entity: Entity
        let rank: Int
        let setRank: (Int) -> Void
    }

    /// The defense you'd be pinching at `spot`, if any.
    func defense(at spot: SIMD3<Float>) -> DefenseRef? {
        if let t = towers.min(by: { simd_distance($0.position, spot) < simd_distance($1.position, spot) }),
           simd_distance(t.position, spot) < 0.035 {
            return DefenseRef(item: .archerTower, entity: t.entity, rank: t.rank) { t.rank = $0 }
        }
        if let w = wardens.min(by: { simd_distance($0.position, spot) < simd_distance($1.position, spot) }),
           simd_distance(w.position, spot) < 0.03 {
            return DefenseRef(item: .warden, entity: w.entity, rank: w.rank) { w.rank = $0 }
        }
        if let b = brambles.min(by: { simd_distance($0.position, spot) < simd_distance($1.position, spot) }),
           simd_distance(b.position, spot) < 0.03 {
            return DefenseRef(item: .bramble, entity: b.entity, rank: b.rank) { rank in
                b.rank = rank
                b.entity.scale = SIMD3<Float>(repeating: Tuning.brambleRadius[rank - 1] / Tuning.brambleRadius[0])
            }
        }
        if let wall = walls.first(where: { distanceToSegment(spot.xz, $0.a, $0.b) < 0.022 }) {
            return DefenseRef(item: .palisade, entity: wall.entity, rank: wall.rank) { rank in
                wall.rank = rank
                wall.hp = Tuning.wallHP[rank - 1]
            }
        }
        return nil
    }

    func rankCost(_ target: DefenseRef) -> Int? {
        target.rank < Tuning.maxRank ? target.item.upgradeCost(from: target.rank) : nil
    }

    private func rankUp(_ target: DefenseRef) {
        guard let cost = rankCost(target) else {
            refuse("That \(target.item.title.lowercased()) is already at full rank.")
            return
        }
        guard embers >= cost else {
            refuse("Rank \(target.rank + 1) costs \(cost) credits.")
            return
        }
        embers -= cost
        let rank = target.rank + 1
        target.setRank(rank)
        Models.setRankBadge(on: target.entity, rank: rank, item: target.item, board: board)
        let p = target.entity.position
        effects.puff(at: p + SIMD3<Float>(0, 0.02, 0), color: Models.gold, count: 10, size: 0.003)
        effects.floatText("RANK \(rank)", at: p + SIMD3<Float>(0, 0.07, 0), color: Models.gold, size: 0.012)
        play(.build, at: p)
        play(.chain, at: p)
        say("\(target.item.title) rank \(rank): \(target.item.perk(rank: rank)).")
        if rank == Tuning.maxRank { earn(.master) }
    }

    private func isOccupied(_ spot: SIMD3<Float>, radius: Float) -> Bool {
        if towers.contains(where: { simd_distance($0.position, spot) < radius }) { return true }
        if wardens.contains(where: { simd_distance($0.position, spot) < radius }) { return true }
        if walls.contains(where: { distanceToSegment(spot.xz, $0.a, $0.b) < radius * 0.6 }) { return true }
        if brambles.contains(where: { simd_distance($0.position, spot) < radius }) { return true }
        if Arena.burrows.contains(where: { simd_distance($0, spot) < 0.03 }) { return true }
        return false
    }

    /// The bramble patch a point on the ground is in, if any.
    func bramble(at p: SIMD3<Float>) -> Bramble? {
        brambles.first { $0.contains(p) }
    }

    func blockingWall(near p: SIMD3<Float>, radius: Float) -> Wall? {
        walls.first { distanceToSegment(p.xz, $0.a, $0.b) < radius }
    }

    func destroyWall(_ wall: Wall) {
        effects.puff(at: wall.entity.position + SIMD3<Float>(0, 0.02, 0), color: Models.wood, count: 12, size: 0.0035)
        play(.crack, at: wall.entity.position)
        wall.entity.removeFromParent()
        walls.removeAll { $0 === wall }
        for enemy in enemies.values {
            if case .attackingWall(let id) = enemy.state, id == wall.id {
                enemy.state = .walking
            }
        }
    }

    // MARK: - Per-frame

    /// A new defense grows up out of the table with a little overshoot, shedding dust.
    func raise(_ entity: Entity) {
        rising.append((entity, 0, entity.scale))
        entity.scale = entity.scale * SIMD3<Float>(1, 0.02, 1)
    }

    private func tickRising(dt: Float) {
        let duration: Float = 0.5
        var i = rising.count - 1
        while i >= 0 {
            rising[i].age += dt
            // Ranked up mid-rise (a bramble grows): grow toward the new size instead.
            if abs(rising[i].entity.scale.x - rising[i].base.x) > 1e-4 {
                rising[i].base = rising[i].entity.scale.x * SIMD3<Float>(repeating: 1)
            }
            let (entity, age, base) = rising[i]
            let t = min(age / duration, 1)
            // Ease out with a small bounce past full height.
            let k = 1 + 2.2 * pow(t - 1, 3) + 1.2 * pow(t - 1, 2)
            entity.scale = base * SIMD3<Float>(1, max(0.02, k), 1)
            if Float.random(in: 0...1) < dt * 30 && t < 0.8 {
                let a = Float.random(in: 0..<(2 * .pi))
                effects.puff(at: entity.position + SIMD3<Float>(cos(a) * 0.025, 0.003, sin(a) * 0.025),
                             color: Models.dirt, count: 1, size: 0.003)
            }
            if t >= 1 {
                entity.scale = base
                rising.remove(at: i)
            }
            i -= 1
        }
    }

    func updateDefenses(dt: Float) {
        tickRising(dt: dt)
        for wall in walls where wall.shake > 0 {
            wall.shake = max(0, wall.shake - dt)
            let jitter = wall.shake > 0
                ? SIMD3<Float>(Float.random(in: -1...1), 0, Float.random(in: -1...1)) * 0.001
                : .zero
            wall.entity.position = wall.basePosition + jitter
        }

        for bramble in brambles where bramble.rustle > 0 {
            bramble.rustle = max(0, bramble.rustle - dt)
            let sway = sin(bramble.rustle * 40) * 0.08 * (bramble.rustle / 0.3)
            bramble.entity.children.first?.orientation = simd_quatf(angle: sway, axis: SIMD3<Float>(0, 0, 1))
        }

        guard combatEnabled else { return }

        for tower in towers {
            tower.tick(dt: dt)
            tower.cooldown -= dt
            guard tower.cooldown <= 0 else { continue }
            let r = tower.rank - 1
            if tower === command.tower {
                // Under your command: fast, hard shots at what you point to, at any range.
                if let target = commandTarget() {
                    tower.aim(along: target.entity.position - tower.position)
                    tower.shoot()
                    fireArrow(from: tower.top, at: target,
                              damage: Tuning.towerDamage * Tuning.towerRankDamage[r] * Tuning.commandDamage)
                    tower.cooldown = Tuning.commandInterval
                }
                continue
            }
            if let target = nearestEnemy(to: tower.top, within: Tuning.towerRange * Tuning.towerRankRange[r], includeFlying: true) {
                tower.aim(along: target.entity.position - tower.position)
                tower.shoot()
                fireArrow(from: tower.top, at: target, damage: Tuning.towerDamage * Tuning.towerRankDamage[r])
                tower.cooldown = Tuning.towerInterval * Tuning.towerRankInterval[r]
            }
        }

        for warden in wardens {
            warden.puppet?.tick(dt: dt)
            warden.puppet?.loop(.idle)
            warden.cooldown -= dt
            warden.thrust = max(0, warden.thrust - dt)
            warden.spear.position = warden.spearRest + warden.thrustAxis * (0.01 * (warden.thrust / 0.15))
            let r = warden.rank - 1
            guard warden.cooldown <= 0,
                  let target = nearestEnemy(to: warden.position, within: Tuning.wardenRankReach[r], includeFlying: false)
            else { continue }
            warden.entity.orientation = facing(target.entity.position - warden.position)
            warden.cooldown = Tuning.wardenInterval * Tuning.wardenRankInterval[r]
            warden.thrust = 0.15
            warden.puppet?.once(.attack, speed: 1.8)
            play(.stab, at: warden.position)
            damage(target, Tuning.wardenDamage * Tuning.wardenRankDamage[r], reason: "SPEARED")
        }
    }

    private func nearestEnemy(to p: SIMD3<Float>, within range: Float, includeFlying: Bool) -> Enemy? {
        var best: Enemy?
        var bestDistance = range
        for enemy in enemies.values where enemy.isAlive && !enemy.stationary {
            switch enemy.state {
            case .grabbed, .dead, .burrowing:
                continue
            case .flying, .hovering:
                if !includeFlying { continue }
            default:
                break
            }
            let d = simd_distance(enemy.entity.position, p)
            if d < bestDistance {
                best = enemy
                bestDistance = d
            }
        }
        return best
    }

    private func fireArrow(from start: SIMD3<Float>, at target: Enemy, damage: Float) {
        guard let board else { return }
        let destination = target.entity.position + SIMD3<Float>(0, 0.018 * target.kind.scale, 0)
        let entity = Models.arrow()
        entity.position = start
        board.addChild(entity)
        play(.arrow, at: start)
        let arrow = Arrow(entity: entity, start: start, destination: destination, targetID: target.entity.id)
        arrow.damage = damage
        arrows.append(arrow)
    }

    func updateArrows(dt: Float) {
        guard let board else { return }
        var finished: [Arrow] = []
        for arrow in arrows {
            if let target = enemies[arrow.targetID], target.isAlive {
                arrow.destination = target.entity.position + SIMD3<Float>(0, 0.018 * target.kind.scale, 0)
            }
            arrow.t += dt / arrow.duration
            let p = arrow.point(at: arrow.t)
            let ahead = arrow.point(at: arrow.t + 0.05)
            if simd_distance(ahead, p) > 1e-5 {
                let direction = simd_normalize(ahead - p)
                let up: SIMD3<Float> = abs(direction.y) > 0.99 ? SIMD3<Float>(0, 0, 1) : SIMD3<Float>(0, 1, 0)
                arrow.entity.look(at: ahead, from: p, upVector: up, relativeTo: board)
            } else {
                arrow.entity.position = p
            }
            if arrow.t >= 1 {
                if let target = enemies[arrow.targetID], target.isAlive {
                    damage(target, arrow.damage, reason: "SHOT")
                }
                finished.append(arrow)
            }
        }
        for arrow in finished {
            arrow.entity.removeFromParent()
            arrows.removeAll { $0 === arrow }
        }
    }
}
