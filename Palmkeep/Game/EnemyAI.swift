import Foundation
import simd

/// The Rogue AI: same rules as you (energy, a hand of four, its own half), with a personality
/// per level. It defends pushes into its half, punishes clumps with spells and launches pushes
/// of its own when it has saved up.
@MainActor
final class EnemyAI {
    let profile: AIProfile
    var energy: Float = Tuning.startEnergy
    var hand: [CardKind] = []
    var queue: [CardKind] = []
    /// Off during the tutorial's first steps.
    var enabled = true
    private var think: Float = 1.5
    /// How long a threat has been in its half (it answers after `profile.reaction`).
    private var threatTime: Float = 0
    /// After a push it holds back a little before the next.
    private var pushCooldown: Float = 0
    private(set) var played: [CardKind] = []

    init(level: Level? = nil) {
        profile = level?.ai ?? AIProfile(style: .balanced, income: 1, reaction: 1.5, pushAt: 7)
        let deck = (level?.enemyDeck ?? [.scrappers, .troopers]).shuffled()
        var pool = deck
        while pool.count < 5 { pool += deck }
        hand = Array(pool.prefix(4))
        queue = Array(pool.dropFirst(4))
    }

    func tick(dt: Float, overtime: Bool, game: GameController) {
        guard enabled else { return }
        energy = min(Tuning.maxEnergy, energy + dt * profile.income * (overtime ? 2 : 1) / Tuning.energyInterval)
        pushCooldown = max(0, pushCooldown - dt)
        think -= dt
        guard think <= 0 else { return }
        think = 0.4
        decide(game)
    }

    private func decide(_ game: GameController) {
        let mine = game.combatants.filter { $0.team == .enemy && $0.isAlive && $0.role == .unit }
        let theirs = game.combatants.filter { $0.team == .player && $0.isAlive && $0.role == .unit }

        // 1. A spell on a clump, anywhere on the board.
        if let spell = hand.first(where: { $0.role == .spell && energy >= Float($0.cost) }),
           let (center, worth) = bestCluster(theirs.filter { spell != .buzzsaw || !$0.isFlying }, radius: spell.spell.radius * (spell == .buzzsaw ? 1.6 : 1)),
           worth >= (spell == .emp || spell == .buzzsaw ? 3 : 4) {
            // The saw starts a little short of the clump (on its own side of it) and rolls through.
            let at = spell == .buzzsaw ? center - SIMD3<Float>(0, 0, Team.enemy.forward * 0.04) : center
            play(spell, at: at, game)
            return
        }

        // 2. Defend: anything of yours past the midline.
        let threats = theirs.filter { $0.position.z < 0.03 }
        if !threats.isEmpty {
            threatTime += 0.4
            let weight = threats.reduce(Float(0)) { $0 + $1.hp }
            let defenders = mine.filter { $0.position.z < 0.05 }.reduce(Float(0)) { $0 + $1.hp }
            if threatTime >= profile.reaction && defenders < weight * 0.9 {
                let lead = threats.min { $0.position.z < $1.position.z }!
                if let card = counter(to: threats) {
                    let lane = Layout.nearestLane(lead.position.x)
                    var z = min(lead.position.z - 0.07, -0.06)
                    z = max(z, -Layout.deployBack)
                    let x = card.role == .building ? Layout.lanes[lane] * 0.55 : Layout.lanes[lane]
                    play(card, at: SIMD3<Float>(x + Float.random(in: -0.015...0.015), 0, card.role == .building ? max(z, -0.16) : z), game)
                    return
                }
            }
        } else {
            threatTime = 0
        }

        // 3. A supply crate on the table: send the cheapest runner for it (turtlers stay home).
        if let crate = game.supply, crate.landed, !crate.contested, profile.style != .turtler,
           let card = hand.filter({ $0.role == .unit && energy >= Float($0.cost) }).min(by: { $0.cost < $1.cost }) {
            crate.contested = true
            play(card, at: SIMD3<Float>(Layout.lanes[crate.lane], 0, -0.2), game)
            return
        }

        // 4. Push when it has saved up (or would waste energy).
        let wasting = energy >= Tuning.maxEnergy - 0.3
        guard (energy >= profile.pushAt && pushCooldown <= 0) || wasting else { return }
        guard let card = pushCard() else { return }
        let lane = pushLane(game)
        let behind = card.stats.speed < 0.03 || card.role == .building
        let z: Float = card.role == .building ? -0.12 : (behind ? -0.3 : -0.2)
        let x = card.role == .building ? Layout.lanes[lane] * 0.5 : Layout.lanes[lane]
        play(card, at: SIMD3<Float>(x + Float.random(in: -0.012...0.012), 0, z), game)
        pushCooldown = profile.style == .rusher ? 2 : 4
    }

    private func play(_ card: CardKind, at p: SIMD3<Float>, _ game: GameController) {
        guard let i = hand.firstIndex(of: card), energy >= Float(card.cost), game.canDeploy(card, at: p, team: .enemy) else { return }
        energy -= Float(card.cost)
        hand.remove(at: i)
        queue.append(card)
        hand.append(queue.removeFirst())
        played.append(card)
        game.deploy(card, team: .enemy, at: p)
    }

    /// The best affordable answer to what's coming.
    private func counter(to threats: [Combatant]) -> CardKind? {
        let affordable = hand.filter { energy >= Float($0.cost) && $0.role != .spell }
        guard !affordable.isEmpty else { return nil }
        let flyers = threats.filter(\.isFlying).count
        let swarm = threats.count >= 3
        let tank = threats.contains { $0.stats.heavy }
        func score(_ card: CardKind) -> Float {
            let s = card.stats
            var v: Float = 0
            if flyers > 0 { v += s.targetsAir ? 3 : -2 }
            if swarm { v += (s.splash > 0 ? 3 : 0) + (s.count > 1 ? 1.5 : 0) }
            if tank { v += s.count > 1 ? 2.5 : 0; v += card == .turret ? 2 : 0 }
            v += card.role == .building ? 0.5 : 0
            return v - Float(card.cost) * 0.15
        }
        return affordable.max { score($0) < score($1) }
    }

    /// A tank leads; otherwise the priciest unit it can afford. Swarmers like numbers.
    private func pushCard() -> CardKind? {
        let affordable = hand.filter { energy >= Float($0.cost) && $0.role != .spell }
        guard !affordable.isEmpty else { return nil }
        switch profile.style {
        case .swarmer:
            return affordable.max { $0.stats.count < $1.stats.count }
        case .turtler:
            if let turret = affordable.first(where: { $0 == .turret }) { return turret }
            return affordable.max { $0.stats.hp < $1.stats.hp }
        case .rusher:
            return affordable.max { $0.stats.speed < $1.stats.speed }
        case .balanced:
            if let tank = affordable.first(where: { $0.stats.heavy && $0.role == .unit }) { return tank }
            return affordable.max { $0.cost < $1.cost }
        }
    }

    /// The lane where your defence is weakest.
    private func pushLane(_ game: GameController) -> Int {
        var best = 1
        var weakest = Float.infinity
        for lane in [0, 1, 2] {
            let guardHP: Float
            if lane == 1 {
                guardHP = game.combatants.first { $0.team == .player && $0.role == .core }?.hp ?? 0
            } else {
                guardHP = game.combatants.first { $0.team == .player && $0.role == .tower(lane: lane) && $0.isAlive }?.hp ?? 0
            }
            // The middle lane walks straight into the core's guns: weigh it heavier.
            let weight = guardHP * (lane == 1 ? 1.6 : 1) + Float.random(in: 0...300)
            if weight < weakest { weakest = weight; best = lane }
        }
        return best
    }

    /// Where a spell of this radius would hit the most of `units` (weighted by health).
    private func bestCluster(_ units: [Combatant], radius: Float) -> (SIMD3<Float>, Float)? {
        var best: (SIMD3<Float>, Float)?
        for u in units {
            let around = units.filter { simd_distance($0.flat, u.flat) <= radius * 0.9 }
            let worth = around.reduce(Float(0)) { $0 + 1 + $1.hp / 300 }
            if worth > (best?.1 ?? 0) {
                let c = around.reduce(SIMD3<Float>.zero) { $0 + $1.position } / Float(around.count)
                best = (SIMD3<Float>(c.x, 0, c.z), worth)
            }
        }
        return best
    }
}
