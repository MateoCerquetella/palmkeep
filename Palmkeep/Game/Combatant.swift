import Foundation
import RealityKit
import simd

/// Anything on the board that fights: units, the turrets you deploy, and both bases' buildings.
@MainActor
final class Combatant {
    enum Role: Equatable {
        case unit
        /// A turret built from a card; it runs down over its lifetime.
        case building
        /// One of the two side turrets of a base (lane 0 or 2).
        case tower(lane: Int)
        case core
    }

    enum State: Equatable {
        case spawning
        case moving
        case attacking
        case stunned
        /// Flicked: flying in an arc under the game's own gravity.
        case airborne
        /// Off the edge, falling into your room.
        case falling
        /// Survived the fall (GameController+Scrapyard): crossing your floor and climbing back up.
        case climbing
        /// A crawler leaping at your hand, or on it (GameController+Crawlers).
        case latched
        /// In the Foreman's claw, or on its way there (GameController+Foreman).
        case gripped
        case dead
    }

    private static var nextID = 1

    let id: Int
    /// Whose side it fights for (a hacked robot switches until it reboots).
    var team: Team
    let role: Role
    let card: CardKind?
    var stats: UnitStats
    var hp: Float
    var maxHP: Float
    var state: State = .spawning
    /// Which lane it walks (units) or guards (towers).
    var lane: Int
    /// Holds the model; its origin is at the feet. A child of the board.
    let entity: Entity
    /// Child that carries the meshes, so it can squash and lunge without moving `entity`.
    let visual: Entity
    var puppet: Puppet?
    /// Turret heads that swivel to aim.
    var head: Entity?
    /// A gunship's lift fans.
    private lazy var fans = visual.children.filter { $0.name == "fan" }
    var healthBar: HealthBar?

    weak var target: Combatant?
    var cooldown: Float = 0
    var stateTime: Float = 0
    var stun: Float = 0
    var velocity = SIMD3<Float>.zero
    /// How it tumbles, from the way it was turned when that was set (flicked again before it's up, or in mid-air, it goes on).
    var spin = SIMD3<Float>.zero { didSet { spunFrom = visual.orientation } }
    private var spunFrom = Combatant.upright
    var age: Float = 0
    /// Buildings only: seconds left before it powers down.
    var lifetime: Float?
    /// And how many it had: its card's, and more with an overclocked turret.
    var power: Float { (card?.lifetime ?? 0) + (modded && card == .turret ? Tuning.overclockTime : 0) }
    var hitFlash: Float = 0
    /// White all over, for what's `left` of the moment your finger hits it, and its `own` look.
    private var bleached: (left: Float, own: Art.Look)?
    /// A building whose power a boss is running on: what it wore before its lamps went down.
    private var powered: Art.Look?
    /// Seconds left of a landing squash.
    var squash: Float = 0
    static let squashTime: Float = 0.32
    /// A melee blow on its way: the swing has begun, and it lands when the fist does.
    var blow: (target: Combatant, left: Float)?
    /// Seconds a boss stands where it is after its trick, getting its hammer back up.
    var rooted: Float = 0
    var bowled: Set<Int> = []
    /// Knocked back: what's left of the push (GameController.slide). A saw's can take it into a hole.
    var knock = SIMD3<Float>.zero
    var sawn = false
    /// Set for a boss: which one.
    var boss: Boss?
    var isBoss: Bool { boss != nil }
    /// Boss fight state: time toward its next trick, what's left of the warning before it (a flick stops it), the ring that shows where,
    /// how many it has done, and whether it's in Overdrive.
    var bossClock: Float = 0
    var windup: Float?
    var telegraph: Entity?
    /// The label that says what it's up to.
    var cue: Int?
    var tricks = 0
    var enraged = false
    /// A clip of its own that a boss keeps up while it's at its trick.
    var act: Puppet.Clip?
    /// What the Foreman's claw is busy with, and what the Architect is putting up.
    var haul: Haul?
    var site: BuildingSite?
    /// Thrown by the Foreman: what it does to the building it hits. (0: it was only dropped.)
    var toss: Float?
    /// Flicked by the player's finger (feats, tutorial).
    var flicked = false
    /// A finger's wound up to flick it: which way on the board it leans to get away from that, and how far (radians).
    var flinch = SIMD3<Float>.zero
    /// How much of a lean there is now (0...1): it leans on its feet, but tumbles about its middle.
    private var leaning: Float = 0
    /// An energy shield that takes the first flick (later districts' robots).
    var shield = false
    var shieldBubble: Entity?
    /// Carries a bomb (GameController+Bombs): goes off on a turret it reaches, or where it's flicked to.
    var bomb = false
    /// The bomb on its back, the lamp on that, and the flashes it has made.
    var bombPack: Entity?
    var bombLamp: Entity?
    var bombClock: Float = 0
    /// A Gauntlet elite: tougher, gold, and worth a lot off the table.
    var elite = false
    /// The fight's over and its side won.
    var cheers = false
    /// You've won: where it's going at your edge, and it's the one that holds its fist out to you (GameController+Bump).
    var home: SIMD3<Float>?
    var offersFist = false
    /// Hacked (GameController+Hack): the side it really belongs to, and seconds left.
    var hackedFrom: Team?
    var hackTime: Float = 0
    /// The light it stands in (`GameController.light`).
    var underglow: Entity?
    /// In the air from a charged flick: stuns robots where it lands.
    var chargedFlight = false
    /// In the air off a Bumper it walked into, which is no flick: it lands on its feet.
    var thrown = false
    /// Bumpers it has come off since it was flicked.
    var bonks = 0
    /// A Bumper that has just thrown something: which way, and how long ago.
    var kick: (way: SIMD3<Float>, age: Float)?
    /// Which way a Magnet is dragging it, a unit long. (None: zero.)
    var pull = SIMD3<Float>.zero
    var walkPhase = Float.random(in: 0...6)
    /// Coming in from your room (a wall breach): flies or leaps from `from` to its spot on the board.
    /// Last Stand: at its post on the guard line, waiting (it idles instead of walking on the spot).
    var guarding = false
    /// Waiting its turn behind another big one (GameController.queues).
    var waiting = false
    /// What it does meanwhile.
    var rests = Puppet.Clip.idle
    var inbound: (from: SIMD3<Float>, to: SIMD3<Float>, time: Float, duration: Float, arc: Float)?
    /// A sniper on a perch in your room (GameController+Snipers): it never walks.
    var perched = false
    /// Rolled as it goes over the edge: lands on your floor alive and climbs back.
    var toughFall = false
    /// Already climbed back once: the next fall finishes it.
    var survivedFall = false
    /// Dropped down the arena's hole: there's no floor down there.
    var pitDrop = false
    /// Climbing back: the foot of the table edge it's heading for.
    var climbTo: SIMD3<Float>?
    /// Climbing back from the floor: its grappling hook, once thrown.
    var hook: ClimbHook?
    /// Seconds into its hop from the tabletop up onto the board.
    var hop: Float?
    /// Set for a crawler: it goes for your hands.
    var crawler: Crawler?
    /// Its card's level, and whether that's high enough for the card's mod (CardKind.mod).
    var cardLevel = 1
    var modded = false
    /// Attacks made so far (mods that fire every third one).
    var attacks = 0
    /// Buildings its Battering Ram has already hit.
    var rammed: Set<Int> = []
    /// Napalm: seconds left burning, and damage per second.
    var burn: Float = 0
    var burnDPS: Float = 0
    /// Rewire: how much harder a hacked robot hits while it's yours.
    var hackBoost: Float = 1

    init(team: Team, role: Role, card: CardKind?, stats: UnitStats, lane: Int, entity: Entity, visual: Entity) {
        id = Combatant.nextID
        Combatant.nextID += 1
        self.team = team
        self.role = role
        self.card = card
        self.stats = stats
        self.hp = stats.hp
        self.maxHP = stats.hp
        self.lane = lane
        self.entity = entity
        self.visual = visual
    }

    var isAlive: Bool { state != .dead && state != .falling }
    var isStructure: Bool { role != .unit }
    var isBaseBuilding: Bool {
        switch role {
        case .tower, .core: return true
        default: return false
        }
    }
    var isFlying: Bool { stats.flying }
    /// A robot that flies. (Gunships are modelled round their middle, and have no clips.)
    private var isDrone: Bool { stats.flying && puppet != nil }
    /// Can't be targeted: in the air after a flick, falling off the table, on your hand, or in a claw.
    var isTargetable: Bool { isAlive && state != .airborne && state != .spawning && state != .latched && state != .gripped }
    /// Off the board, out in your room (or on your hand), right now.
    var inRoom: Bool { perched || inbound != nil || climbTo != nil || state == .climbing || state == .latched }
    var position: SIMD3<Float> {
        get { entity.position }
        set { entity.position = newValue }
    }
    var flat: SIMD2<Float> { SIMD2<Float>(entity.position.x, entity.position.z) }
    /// Where shots aim: the middle of the body (or the top of a building).
    var aimPoint: SIMD3<Float> {
        let height: Float
        switch role {
        case .core: height = 0.06
        case .tower: height = 0.07
        case .building: height = card == .bumper ? 0.018 : 0.05
        case .unit: height = crawler != nil ? 0.007 : isDrone ? Tuning.hover + 0.026 * stats.scale : (stats.flying ? 0.05 : 0.022) * stats.scale
        }
        return entity.position + SIMD3<Float>(0, height, 0)
    }
    /// How tall each robot stands and how far its arms hang out to each side, at its model's own size: measured on its clips.
    static let builds: [String: (tall: Float, half: Float)] = [
        "Trooper": (0.05, 0.015), "Scrapper": (0.04, 0.02), "Hazmat": (0.048, 0.017), "Drone": (0.052, 0.016), "Gunner": (0.048, 0.017),
        "Crusher": (0.051, 0.028), "Mech": (0.066, 0.025), "Gunbot": (0.044, 0.012), "Overlord": (0.051, 0.026),
        "Foreman": (0.054, 0.036), "Architect": (0.07, 0.024),
    ]
    private var build: (tall: Float, half: Float)? { puppet.flatMap { Self.builds[$0.name] } }
    /// From the deck to the top of its head.
    var height: Float { (build?.tall ?? 0.07) * stats.scale + (isDrone ? Tuning.hover : 0) }
    /// How high off the deck it begins: two that don't share any height don't touch.
    var clearance: Float { isDrone ? Tuning.hover : isFlying ? 0.03 * stats.scale : 0 }
    var halfWidth: Float { max((build?.half ?? 0) * stats.scale, stats.radius) }
    /// How high it reaches: its health bar, or a boss's arm at the top of its swing.
    var crown: Float {
        guard role == .unit, crawler == nil else { return aimPoint.y - entity.position.y }
        return (boss?.reach).map { $0 * stats.scale + 0.005 } ?? height + 0.009
    }
    /// Where its next shot leaves it.
    var muzzle: SIMD3<Float> {
        // A robot's own gun (it's on `head` if it stands on a tower), or its two in turn.
        let gun = puppet.flatMap { Combatant.muzzles[$0.name] }.map { $0[attacks % $0.count] }
        switch role {
        case .core: return entity.position + SIMD3<Float>(0, 0.1, 0)
        case .tower:
            guard let gun, let head else { return entity.position + SIMD3<Float>(0, 0.085, 0) }
            return entity.position + head.position + head.orientation.act(gun)
        case .building: return entity.position + SIMD3<Float>(0, 0.06, 0)
        case .unit:
            guard let gun else { return aimPoint + SIMD3<Float>(0, 0.004, 0) }
            return entity.position + entity.orientation.act(visual.position + gun * stats.scale)
        }
    }
    /// Where the shots leave each robot's gun as they're fired: metres on its own axes at the model's size.
    static let muzzles: [String: [SIMD3<Float>]] = [
        "Trooper": [SIMD3<Float>(-0.0034, 0.0318, 0.0296)],
        "Gunbot": [SIMD3<Float>(-0.0077, 0.0184, 0.0186)],
        "Gunner": [SIMD3<Float>(-0.0061, 0.0158, 0.0386)],
        "Hazmat": [SIMD3<Float>(-0.0048, 0.0227, 0.0270)],
        "Mech": [SIMD3<Float>(0.0172, 0.0470, 0.0202)],
        "Drone": [SIMD3<Float>(0.0039, 0.0277, 0.0075), SIMD3<Float>(-0.0041, 0.0299, 0.0072)],
    ]

    /// The moment each brawler's attack lands: seconds into the clip, and where (as `muzzles`). The big ones hit the
    /// floor in front of them.
    static let blows: [String: (time: Float, at: SIMD3<Float>)] = [
        "Scrapper": (0.27, SIMD3<Float>(0, 0.018, 0.022)),
        "Crusher": (0.30, SIMD3<Float>(0, 0, 0.0236)),
        "Overlord": (0.30, SIMD3<Float>(-0.0119, 0, 0.0229)),
        "Architect": (0.30, SIMD3<Float>(0, 0, 0.0270)),
        "Foreman": (0.30, SIMD3<Float>(-0.0066, 0, 0.0345)),
    ]
    /// Where its blow lands, on the board.
    var blowPoint: SIMD3<Float>? {
        puppet.flatMap { Combatant.blows[$0.name] }.map { entity.position + entity.orientation.act($0.at * stats.scale) }
    }

    func distance(to other: Combatant) -> Float {
        max(0, simd_distance(flat, other.flat) - stats.radius - other.stats.radius)
    }

    func canTarget(_ other: Combatant) -> Bool {
        guard other.team != team, other.isTargetable else { return false }
        // Crawlers are too small and quick for your robots and guns: they're yours to deal with.
        if other.crawler != nil && other.team == .enemy { return false }
        if other.isFlying && !stats.targetsAir { return false }
        // One that only wants buildings still has it out with another of its kind that blocks its way (on a bridge
        // they'd stand nose to nose for good).
        if stats.buildingsOnly && !other.isStructure { return other.stats.buildingsOnly && distance(to: other) < stats.range * 1.5 }
        return true
    }

    // MARK: - Look

    static let upright = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))

    /// Your finger hits it: white for that beat and a few frames more.
    func bleach() {
        unbleach()
        let own = Art.look(of: visual)
        Art.bleach(own)
        bleached = (0.04, own)
    }

    /// Its own colours again.
    func unbleach() {
        if let bleached { Art.putOn(bleached.own) }
        bleached = nil
    }

    var isDrained: Bool { powered != nil }

    /// A building's lamps down to embers (whoever mans it keeps theirs), or back up.
    func drain(_ down: Bool) {
        guard down != isDrained else { return }
        if let powered {
            Art.putOn(powered)
            self.powered = nil
        } else {
            let walls = entity.children.filter { $0.name != "towerHead" }
            powered = walls.flatMap { Art.look(of: $0) }
            walls.forEach { Art.tint($0, to: team.color.dimmed(0.5)) }
        }
    }

    func tickVisual(dt: Float) {
        if let left = bleached?.left {
            bleached?.left = left - dt
            if left <= dt { unbleach() }
        }
        hitFlash = max(0, hitFlash - dt)
        squash = max(0, squash - dt)
        let base = stats.scale
        // Squash and stretch, volume kept: wide and low on a hit or a landing, then back.
        var wide: Float = 1, tall: Float = 1
        if hitFlash > 0 {
            let k = hitFlash / 0.12
            wide += 0.22 * k
            tall -= 0.18 * k
        }
        if squash > 0 {
            // A landing: flattened, then a little spring up past normal before settling.
            let t = 1 - squash / Combatant.squashTime
            let bounce = t < 0.45 ? -(1 - t / 0.45) : sin((t - 0.45) / 0.55 * .pi) * 0.35
            wide -= 0.3 * bounce
            tall += 0.35 * bounce
        }
        var s = base
        if state == .spawning, puppet != nil, inbound == nil {
            // It lands with the beam and gets up by itself (`rise`).
            s *= min(1, 0.2 + stateTime / 0.09)
        } else if state == .spawning {
            // Pops in: overshoots, then settles (an ease-out-back).
            let t = min(1, stateTime / 0.35)
            let c: Float = 2.2
            s *= max(0.05, 1 + (c + 1) * pow(t - 1, 3) + c * pow(t - 1, 2))
            tall *= 1 + 0.25 * (1 - t) * (1 - t)
        }
        // Written only when they change: every write marks the entity for the renderer, and most
        // robots and all the buildings stand still most frames.
        let scale = SIMD3<Float>(s * wide, s * tall, s * wide)
        if visual.scale != scale { visual.scale = scale }
        if role == .unit { balance(dt: dt) }
        animate(dt: dt)
    }

    /// Which way up a robot is, and how high it hovers.
    private func balance(dt: Float) {
        let middle = SIMD3<Float>(0, aimPoint.y - position.y, 0)
        // Ships (no clips) are modelled round their middle: that flies where shots aim.
        let hover = SIMD3<Float>(0, isFlying ? (isDrone ? Tuning.hover : middle.y) + sin(age * 3 + walkPhase) * 0.003 : 0, 0)
        let isShip = isFlying && puppet == nil
        if isShip && state != .stunned {
            for (i, fan) in fans.enumerated() { fan.orientation = yawRotation(age * (i == 0 ? 24 : -24)) }
        }
        // On the rope it leans as it pulls (GameController.updateHook).
        if let phase = hook?.phase, [.tug, .zip, .mantle].contains(phase) { return }
        var way = Combatant.upright
        if state == .airborne || state == .falling {
            // It tumbles.
            let rate = simd_length(spin)
            way = simd_quatf(angle: rate * age, axis: rate > 0 ? spin / rate : SIMD3<Float>(1, 0, 0)) * spunFrom
        } else {
            // A ship banks and pitches a little as it flies.
            if isShip {
                way = simd_quatf(angle: sin(age * 1.7 + walkPhase) * 0.12, axis: SIMD3<Float>(0, 0, 1))
                    * simd_quatf(angle: state == .moving ? 0.1 : 0.03 * sin(age * 2.3), axis: SIMD3<Float>(1, 0, 0))
            }
            // Away from the finger, or over toward a magnet, shaking.
            let tilt = flinch == .zero ? pull * 0.42 : flinch, lean = simd_length(tilt)
            if lean > 0 {
                let away = entity.orientation.inverse.act(tilt / lean)
                way = simd_quatf(angle: lean + 0.08 * sin(age * 45), axis: simd_cross(SIMD3<Float>(0, 1, 0), away)) * way
            }
            // Not at once: a robot that lands rolls back onto its feet.
            let left = simd_slerp(visual.orientation, way, 1 - exp(-20 * dt))
            if abs((left.inverse * way).real) < 0.99999 { way = left }
        }
        let leans = flinch != .zero || pull != .zero
        leaning += ((leans ? 1 : 0) - leaning) * (1 - exp(-20 * dt))
        if !leans && leaning < 0.01 { leaning = 0 }
        // It turns about its middle, not its feet. (Most stand still most of the time: nothing to write.)
        let pivot = middle * (1 - leaning)
        let at = pivot - way.act(pivot - hover)
        if visual.orientation.vector != way.vector { visual.orientation = way }
        if visual.position != at { visual.position = at }
    }

    private func animate(dt: Float) {
        guard let puppet else { return }
        puppet.tick(dt: dt)
        if let act, state == .moving || state == .attacking {
            puppet.loop(act)
            return
        }
        switch state {
        case .spawning, .stunned:
            puppet.loop(inbound != nil ? (isFlying ? .fly : .walk) : pull != .zero ? .held : offersFist ? .bump : cheers ? .cheer : .idle)
        case .climbing:
            switch hook?.phase {
            case .aim?, .flight?: puppet.loop(.attack, speed: 1.3)
            case .tug?, .zip?: puppet.loop(.held)
            case .mantle?: puppet.loop(.walk, speed: 2.2)
            case nil: puppet.loop(.walk, speed: 1.4)
            }
        case .latched:
            if crawler?.isOn != true {
                puppet.loop(.fly, speed: 1.6, cutIn: true)
            } else if crawler!.bite > 0 {
                puppet.loop(crawler!.onFinger ? .held : .attack)
            } else {
                puppet.loop(.walk)
            }
        case .moving where guarding || waiting:
            puppet.loop(rests)
        case .moving:
            // At the pace the feet actually cover, so they don't slide: a walk, or a run past what a walk can keep up with.
            let pace = puppet.gait.map { stats.speed / ($0 * stats.scale) } ?? stats.speed / 0.03
            if pace > 1.7, let sprint = puppet.sprint {
                puppet.loop(.run, speed: min(max(stats.speed / (sprint * stats.scale), 0.6), 1.8))
            } else {
                puppet.loop(isFlying ? .fly : .walk, speed: min(max(pace, 0.1), 2.5))
            }
        case .attacking where isStructure && target == nil:
            puppet.loop(.idle)
        case .attacking:
            puppet.loop(.attack, speed: attackPace)
        case .airborne, .falling:
            puppet.loop(.fly, speed: 1.6, cutIn: true)
        case .gripped:
            puppet.loop(.held, cutIn: true)
        case .dead:
            break
        }
    }

    /// Once through the attack clip per shot.
    var attackPace: Float { max(0.8, (puppet?.length(of: .attack) ?? 0) / max(stats.interval, 0.1)) }
}

/// A shot in flight. Damage lands when it arrives.
@MainActor
final class Projectile {
    enum Kind { case bolt, shell, beam }
    let kind: Kind
    let team: Team
    let entity: Entity
    var from: SIMD3<Float>
    var to: SIMD3<Float>
    weak var target: Combatant?
    let damage: Float
    let splash: Float
    let targetsAir: Bool
    var age: Float = 0
    let duration: Float
    let source: CardKind?
    /// A shell's tail (`Models.shell`).
    let tail: Entity?

    init(kind: Kind, team: Team, entity: Entity, from: SIMD3<Float>, to: SIMD3<Float>, target: Combatant?,
         damage: Float, splash: Float, targetsAir: Bool, speed: Float, source: CardKind?) {
        self.kind = kind
        self.team = team
        self.entity = entity
        self.from = from
        self.to = to
        self.target = target
        self.damage = damage
        self.splash = splash
        self.targetsAir = targetsAir
        self.duration = max(0.04, simd_distance(from, to) / speed)
        self.source = source
        tail = entity.findEntity(named: "tail")
    }
}
