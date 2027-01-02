import Foundation
import RealityKit
import UIKit
import simd

/// Last Stand: a wave-defence mode on its own map. There's no enemy base: their robots pour out
/// of a portal gate at the far end of the board, eight waves of them, with a boss on the fourth
/// and the last. Your turrets and core are all that stand between the gate and you. Lose the core
/// and it's over; hold all eight and you win, a star for each turret still standing (and the core).
struct SiegeRun: Equatable {
    /// It's Boss Rush (BossRush.swift): three warlords against the clock, each of them a wave.
    var rush = false
    /// The wave under way (or coming next, during a break), 1...waves.
    var wave = 1
    /// Waves beaten so far.
    var cleared = 0
    /// Your best before this run.
    var best = 0

    var waves: Int { rush ? Siege.warlords.count : Siege.waves }
    /// Who comes with the wave under way, if anyone does.
    var boss: Boss? { rush ? Siege.warlords[wave - 1] : Siege.boss(wave) }
    var name: String { rush ? "Boss Rush" : "Last Stand" }
}

/// The wave clock: what's still to come out of the gate, and when. Not observed (it changes every
/// frame); the scoreboard reads `GameController.siegeLine`.
struct SiegeClock {
    /// Groups still to come this wave, in order.
    var queue: [(card: CardKind, count: Int?)] = []
    /// Seconds to the next group (or, between waves, to the next wave).
    var timer: Float = Siege.firstWave
    /// Between waves (the queue is empty and the last wave is beaten).
    var resting = true
    /// The robots this wave brought through the gate (room robots don't hold a wave up). In Boss Rush, the warlord alone.
    var alive: Set<Int> = []
    /// Boss Rush: how many lots of robots have come along with this warlord.
    var escorts = 0
    var boss = false
    /// How fast the storm in the gate turns, and how far it has.
    var spin: Float = 0.6
    var turned: Float = 0
}

enum Siege {
    static let waves = 8
    /// Beat this campaign level to open Last Stand.
    static let unlockLevel = 2
    /// Its level id, clear of the campaign's and the Gauntlet's.
    static let levelID = 2000
    static let firstWave: Float = 3
    /// The break between waves.
    static let rest: Float = 7
    /// Energy for beating a wave.
    static let waveBonus: Float = 2
    /// Your robots with nothing to fight hold this line (board z), on your side of the shaft.
    static let guardZ: Float = 0.08
    /// The gate: centre of its opening (board units), and its radius.
    static var gateSpot: SIMD3<Float> { SIMD3<Float>(0, gateRadius * 1.05, -Layout.halfDepth + 0.012) }
    static let gateRadius: Float = 0.055

    static let level = Level(id: levelID, name: "The Gate", district: 1,
                             enemyDeck: [.scrappers, .troopers, .drones, .crusher],
                             ai: AIProfile(style: .balanced, income: 1, reaction: 1.5, pushAt: 7),
                             toughness: 1, brief: "Eight waves come through the gate. Keep your core standing.")

    /// Wave `n`: the groups that come through the gate, in order. More and heavier each wave;
    /// a boss (a `.titan`) follows the fourth and the eighth.
    static func wave(_ n: Int) -> [(card: CardKind, count: Int?)] {
        switch n {
        case 1: return [(.scrappers, nil), (.scrappers, nil), (.troopers, nil)]
        case 2: return [(.scrappers, nil), (.troopers, nil), (.scrappers, nil), (.troopers, nil)]
        case 3: return [(.troopers, nil), (.drones, nil), (.scrappers, nil), (.drones, nil), (.troopers, nil)]
        case 4: return [(.scrappers, nil), (.troopers, nil), (.drones, nil), (.scrappers, nil), (.titan, 1)]
        case 5: return [(.crusher, nil), (.troopers, nil), (.drones, nil), (.scrappers, nil), (.troopers, nil), (.drones, nil)]
        case 6: return [(.crusher, nil), (.drones, nil), (.troopers, nil), (.crusher, nil), (.drones, nil), (.scrappers, nil), (.troopers, nil)]
        case 7: return [(.scrappers, nil), (.crusher, nil), (.troopers, nil), (.drones, nil), (.crusher, nil), (.troopers, nil),
                        (.scrappers, nil), (.drones, nil)]
        default: return [(.crusher, nil), (.troopers, nil), (.drones, nil), (.scrappers, nil), (.crusher, nil), (.troopers, nil),
                         (.drones, nil), (.titan, 1)]
        }
    }

    /// Who comes with wave `n`.
    static func boss(_ n: Int) -> Boss? { n == 4 ? .foreman : n == waves ? .overlord : nil }

    /// Their robots' health and damage on wave `n` (on top of the difficulty's).
    static func toughness(_ n: Int) -> Float { 0.95 + 0.1 * Float(n - 1) }
    /// Seconds between groups on wave `n`.
    static func spacing(_ n: Int) -> Float { max(1.2, 2.1 - 0.12 * Float(n - 1)) }
    /// Their grip on wave `n`: one even step a wave, like the campaign's.
    static func grip(_ n: Int) -> Float { min(1.5, 1 + 0.06 * Float(n - 1)) }
    /// Scrap for a run that beat `cleared` waves.
    static func scrap(cleared: Int, won: Bool) -> Int { 10 + 15 * cleared + (won ? 80 : 0) }
}

func waves(_ n: Int) -> String { n == 1 ? "1 wave" : "\(n) waves" }

extension GameController {
    /// Starts a fresh Last Stand, or Boss Rush.
    func startSiege(rush: Bool = false) {
        guard rush ? progress.rushOpen : progress.siegeOpen else { return }
        lab = false
        gauntlet = nil
        ball = nil
        siege = SiegeRun(rush: rush)
        if board != nil && phase != .battle { prepareLevel(levelID) }
    }

    /// Sets the mode's board up (from prepareLevel): the gate, a clean clock, the AI off.
    func setUpSiege() {
        guard let rush = siege?.rush else { return }
        siege = SiegeRun(rush: rush, best: rush ? progress.rushBeaten : progress.siegeBest)
        siegeClock = SiegeClock()
        ai.enabled = false
        if rush {
            nextEvent = .infinity
            UserDefaults.standard.set(true, forKey: Prefs.usedRush)
        }
        buildGate()
        updateSiegeLine()
    }

    /// The scoreboard's line under the wave number.
    func updateSiegeLine() {
        guard let run = siege else { return }
        let line: String
        if run.rush {
            let who = run.boss?.name ?? ""
            line = siegeClock.resting ? "\(who) in \(max(1, Int(siegeClock.timer.rounded(.up))))" : "\(who), \(run.wave) of \(run.waves)"
            // Its clock counts up.
            if Int(battleTime) != secondsLeft { secondsLeft = Int(battleTime) }
        } else if siegeClock.resting {
            let left = max(1, Int(siegeClock.timer.rounded(.up)))
            line = run.cleared == 0 ? "First wave in \(left)" : "Next wave in \(left)"
        } else {
            let left = siegeClock.alive.count + siegeClock.queue.reduce(0) { $0 + ($1.count ?? max($1.card.stats.count, 1)) }
            line = siegeClock.boss ? "\(run.boss?.name ?? "Boss") at the gate" : (left == 1 ? "1 robot left" : "\(left) robots left")
        }
        if line != siegeLine { siegeLine = line }
    }

    /// Runs the waves: a break, then a group out of the gate every second or two, then the next.
    func tickSiege(dt: Float) {
        guard var run = siege else { return }
        spinGate(dt: dt)
        siegeClock.alive = siegeClock.alive.filter { id in combatants.contains { $0.id == id && $0.isAlive } }
        if siegeClock.resting {
            siegeClock.timer -= dt
            if siegeClock.timer <= 0 {
                siegeClock.resting = false
                siegeClock.queue = run.rush ? [(.titan, 1)] : Siege.wave(run.wave)
                siegeClock.timer = 0.6
                siegeClock.boss = false
                siegeClock.escorts = 0
                let last = run.wave == run.waves
                if run.rush {
                    headline(last ? "THE LAST ONE" : "WARLORD \(run.wave) OF \(run.waves)", tone: last ? .red : .gold, life: 1.6)
                } else {
                    headline(last ? "FINAL WAVE" : "WAVE \(run.wave)", tone: last ? .red : .gold, detail: run.boss.map { "\($0.name) incoming" }, life: 2)
                }
                play(.horn, at: Siege.gateSpot)
            }
        } else if !siegeClock.queue.isEmpty {
            siegeClock.timer -= dt
            if siegeClock.timer <= 0 {
                let group = siegeClock.queue.removeFirst()
                siegeClock.timer = run.rush ? Siege.escortFirst : Siege.spacing(run.wave)
                for c in throughGate(group.card, count: group.count, wave: run.wave) { siegeClock.alive.insert(c.id) }
            }
        } else if siegeClock.alive.isEmpty {
            // Wave beaten: that's yours, even if you leave now.
            run.cleared = run.wave
            if run.cleared > (run.rush ? progress.rushBeaten : progress.siegeBest) {
                if run.rush { progress.rushBeaten = run.cleared } else { progress.siegeBest = run.cleared }
                if GameController.persistsProgress { progress.save() }
            }
            if run.wave >= run.waves {
                siege = run
                playerStars = max(1, 3 - enemyStars)
                finish(won: true)
                return
            }
            run.wave += 1
            siege = run
            siegeClock.resting = true
            siegeClock.timer = run.rush ? Siege.rushRest : Siege.rest
            // (A warlord gives up its own power as it goes: all you can hold.)
            if !run.rush {
                headline("WAVE \(run.cleared) HELD", tone: .lime, detail: "+\(Int(Siege.waveBonus)) energy", life: 2)
                winEnergy(Siege.waveBonus, from: Siege.gateSpot)
            }
            play(.star, at: .zero)
        } else if run.rush {
            siegeClock.timer -= dt
            if siegeClock.timer <= 0 {
                siegeClock.timer = Siege.escortEvery
                let kinds = Siege.escort(run.wave), kind = kinds[siegeClock.escorts % kinds.count]
                let about = combatants.filter { $0.team == .enemy && $0.role == .unit && $0.isAlive }.count
                if about + Self.squad(kind, modded: false) <= Siege.escortMost {
                    siegeClock.escorts += 1
                    throughGate(kind, count: nil, wave: run.wave)
                }
            }
        }
        if run != siege { siege = run }
        updateSiegeLine()
    }

    /// One group out of the gate: they step through and drop to the board in front of it.
    @discardableResult
    func throughGate(_ card: CardKind, count: Int?, wave: Int) -> [Combatant] {
        let gate = Siege.gateSpot
        let x = Float.random(in: -0.05...0.05)
        let landing = SIMD3<Float>(x, 0, gate.z + 0.05)
        let made: [Combatant]
        if card == .titan {
            let who = siege?.boss ?? .overlord
            guard let boss = spawnBoss(who, at: landing) else { return [] }
            made = [boss]
            siegeClock.boss = true
            popup(who.name, at: gate + SIMD3<Float>(0, Siege.gateRadius + 0.03, 0), style: .callout, tone: .red, detail: who.warning, life: 2.6)
        } else {
            made = spawn(card, team: .enemy, at: landing, cardLevel: 1, toughness: level.toughness * Siege.toughness(wave), count: count)
        }
        for (k, c) in made.enumerated() {
            let from = gate + SIMD3<Float>(Float(k) * 0.01 - 0.005, -Siege.gateRadius * 0.4, -0.004)
            let to = c.position
            c.inbound = (from: from, to: to, time: 0, duration: 0.55 + Float(k) * 0.1, arc: c.isFlying ? 0.01 : 0.035)
            c.position = from
            face(c, toward: to + SIMD3<Float>(0, 0, 1))
        }
        effects.sparks(at: gate, color: Palette.magenta, count: 6, speed: 0.25)
        play(.zap, at: gate)
        return made
    }

    /// Where your robots wait with nothing in sight: on the guard line, in their own lane.
    func guardPost(for c: Combatant) -> SIMD3<Float> {
        let edge = Layout.halfWidth - 0.03
        return SIMD3<Float>(min(max(c.position.x, -edge), edge), 0, Siege.guardZ)
    }

    // MARK: - The gate

    /// The portal at the far end: a hole like a breach's in a gate of theirs, all red, stood up on the board's edge and held
    /// open, with a pool of light where it meets the deck.
    func buildGate() {
        guard let board else { return }
        board.findEntity(named: "gate")?.removeFromParent()
        let r = Siege.gateRadius
        let gate = Models.breachPortal(radius: r, storm: Palette.red, edge: UIColor(red: 1, green: 0.56, blue: 0.5, alpha: 1))
        gate.name = "gate"
        gate.position = Siege.gateSpot
        // It's free-standing, not in a wall: no scorch or cracks behind it.
        gate.findEntity(named: "portalScorch")?.isEnabled = false
        gate.findEntity(named: "portalCracks")?.isEnabled = false
        for name in ["portalRim", "portalHeat"] { gate.findEntity(named: name)?.scale = .one }
        gate.findEntity(named: "portalMouth")?.scale = SIMD3<Float>(1, 1, 1)
        if let frame = Art.instance("GateFrame", team: .enemy) {
            frame.position.y = -Siege.gateSpot.y
            gate.addChild(frame)
            // The storm's light comes from behind it: in the middle of it, it would lie over the back half of every piece.
            gate.findEntity(named: "portalRim")?.position.z = -0.0155
        }
        // From your seat you look down onto the floor of the tunnel, which is black: their light turns just inside, in front of it.
        let whirl = Models.whirl(Palette.red, across: r * 3.2)
        whirl.name = "gateWhirl"
        whirl.position.z = -r * 0.3
        gate.findEntity(named: "portalWorld")?.addChild(whirl)
        // Light spilling onto the deck in front of it.
        let spill = Entity()
        spill.name = "gateSpill"
        let light = Models.pool(Palette.red, radius: 1)
        light.scale = SIMD3<Float>(r * 2.2, 1, r * 1.6)
        light.position.z = r * 0.35
        spill.addChild(light)
        spill.position = SIMD3<Float>(0, -Siege.gateSpot.y, 0)
        gate.addChild(spill)
        board.addChild(gate)
        siegeGate = gate
    }

    private func spinGate(dt: Float) {
        guard let gate = siegeGate else { return }
        // Spins up while a wave is coming through.
        siegeClock.spin += ((siegeClock.resting ? 0.6 : 1.6) - siegeClock.spin) * min(1, dt * 2)
        siegeClock.turned += dt * siegeClock.spin
        spinVortex(gate, pull: (Siege.gateRadius, siegeClock.turned), age: battleTime, dt: dt, rate: siegeClock.spin)
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        gate.findEntity(named: "gateWhirl")?.orientation = simd_quatf(angle: -siegeClock.turned * 1.3, axis: SIMD3<Float>(0, 0, 1))
    }
}

extension Progress {
    var siegeOpen: Bool { (stars[Siege.unlockLevel] ?? 0) > 0 }
}
