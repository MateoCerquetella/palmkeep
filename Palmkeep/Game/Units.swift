import Foundation
import RealityKit
import simd

enum EnemyState: Equatable {
    case idle
    case walking
    case attackingKeep
    case attackingWall(UUID)
    case flying
    case hovering
    case grabbed
    case airborne
    /// A digger tunnelling under the board: only its mound shows.
    case burrowing
    case dead

    var isAttacking: Bool {
        switch self {
        case .attackingKeep, .attackingWall: return true
        default: return false
        }
    }
}

@MainActor
final class Enemy {
    let kind: EnemyKind
    /// Carries collision and physics. Its origin is at the feet.
    let entity: Entity
    /// Child that holds the meshes, so we can squash and wiggle without touching physics.
    let visual: Entity
    let stationary: Bool

    var hp: Float
    var maxHP: Float
    var state: EnemyState = .walking
    var target = SIMD3<Float>.zero
    var attackTimer: Float = 0
    var walkPhase = Float.random(in: 0...6)
    var spawnPop: Float = 0
    var hitFlash: Float = 0
    var lunge: Float = 0
    /// Only brutes carry a health bar.
    var healthFill: Entity?
    /// Limbs of the authored model; nil for procedural raiders.
    var rig: Rig?
    /// Clip player of the skinned model; when set, it animates instead of `rig`.
    var puppet: Puppet?
    /// Seconds left climbing out of the burrow (skinned raiders), before it starts walking.
    var emerging: Float = 0
    /// Held between your palms while you turn it: it stops and struggles.
    var spellbound = false
    var clock = Float.random(in: 0...10)
    /// Warlord only: time since its last rally, and the roar animation timer.
    var rallyTimer: Float = 0
    var roar: Float = 0
    /// Digger only: the moving dirt mound, and time until the next clod of dirt flies.
    var mound: Entity?
    var trailTimer: Float = 0
    /// Velocity saved while the game is paused.
    var heldMotion: (linear: SIMD3<Float>, angular: SIMD3<Float>)?

    // Throw tracking
    var grabOffset = SIMD3<Float>.zero
    var lastWorld = SIMD3<Float>.zero
    var lastVelocity = SIMD3<Float>.zero
    var airTime: Float = 0
    var restTime: Float = 0
    var sinceMove: Float = 0
    var bowled: Set<Entity.ID> = []
    /// Launched by a player's throw (not a slam or a bowling hit): Strike! needs one.
    var thrownByHand = false
    /// Thorn damage builds up here and lands in small bites.
    var thorns: Float = 0
    /// Walking (and tunnelling) pace multiplier, from the wave's twist.
    var speedScale: Float = 1

    init(kind: EnemyKind, entity: Entity, visual: Entity, stationary: Bool) {
        self.kind = kind
        self.entity = entity
        self.visual = visual
        self.stationary = stationary
        self.hp = stationary ? 1 : kind.maxHP
        self.maxHP = self.hp
    }

    var isAlive: Bool { state != .dead }

    /// Center of the body in world space, used for grabbing.
    var worldCenter: SIMD3<Float> {
        entity.position(relativeTo: nil) + SIMD3<Float>(0, 0.018 * kind.scale, 0)
    }

    func tickVisual(dt: Float) {
        spawnPop = min(1, spawnPop + dt * 5)
        hitFlash = max(0, hitFlash - dt)
        lunge = max(0, lunge - dt)
        let pop = spawnPop * (1 + hitFlash * 1.6)
        visual.scale = SIMD3<Float>(repeating: kind.scale * pop)
        visual.position.z = 0.007 * kind.scale * (lunge / 0.2)
        roar = max(0, roar - dt)
        clock += dt
        if puppet != nil {
            visual.position.z = 0
            animatePuppet(dt: dt)
        } else {
            animateRig()
        }
    }

    /// Picks the clip for the current state. Gait and attack clips run at the pace the game moves.
    private func animatePuppet(dt: Float) {
        guard let puppet else { return }
        puppet.tick(dt: dt)
        if spellbound {
            puppet.loop(.held, speed: 1.2, cutIn: true)
            return
        }
        switch state {
        case .walking:
            puppet.loop(.walk, speed: min(max(kind.walkSpeed * speedScale / kind.gaitSpeed, 0.6), 2.2))
        case .attackingKeep, .attackingWall:
            let length = puppet.length(of: .attack)
            puppet.loop(.attack, speed: max(0.8, length / max(kind.attackInterval, 0.1)))
        case .grabbed:
            puppet.loop(.held, speed: 1.8, cutIn: true)
        case .airborne:
            puppet.loop(.fly, speed: 1.4, cutIn: true)
        case .flying, .hovering:
            puppet.loop(.fly, speed: 0.6)
        case .idle:
            puppet.loop(.idle)
        case .dead, .burrowing:
            break
        }
    }

    /// Procedural animation on the authored joints. Angles are about the model's axes:
    /// +x swings a hanging limb backward, -x forward; +x on the body leans it forward.
    private func animateRig() {
        guard let rig else { return }
        var legL: Float = 0, legR: Float = 0, armL: Float = 0, armR: Float = 0
        var body: Float = 0, headYaw: Float = 0, headTilt: Float = 0
        var earL: Float = 0, earR: Float = 0, kiteRoll: Float = 0, kitePitch: Float = 0
        let stride = sin(walkPhase)

        switch state {
        case .walking:
            legL = stride * 0.75
            legR = -stride * 0.75
            armL = -stride * 0.55
            armR = stride * 0.35
            body = 0.08
            headYaw = sin(walkPhase * 0.5) * 0.12
            earL = abs(cos(walkPhase)) * 0.3
            earR = abs(sin(walkPhase)) * 0.3
        case .attackingKeep, .attackingWall:
            // Wind up over the second half of the attack cycle, then smash on the hit.
            let p = attackTimer / max(kind.attackInterval, 0.01)
            let windup = smoothstep(0.4, 0.95, p)
            let strike = lunge / 0.2
            armR = 2.5 * windup - 1.0 * strike
            armL = 0.6 * windup - 0.4 * strike
            body = -0.18 * windup + 0.35 * strike
            headTilt = -0.15 * windup
            earL = 0.5 * strike
            earR = 0.5 * strike
            legL = -0.15
            legR = 0.15
        case .grabbed:
            let f = clock * 24
            legL = sin(f) * 0.9
            legR = -sin(f) * 0.9
            armL = -2.6 + sin(f * 1.1) * 0.5
            armR = -2.6 - sin(f * 1.1) * 0.5
            headYaw = sin(clock * 9) * 0.35
            earL = sin(f * 1.3) * 0.5
            earR = -sin(f * 1.3) * 0.5
            kiteRoll = sin(clock * 11) * 0.3
        case .airborne:
            legL = -0.5 + sin(clock * 18) * 0.3
            legR = 0.5 - sin(clock * 18) * 0.3
            armL = -2.8
            armR = -2.8
            headTilt = -0.25
            earL = -0.6
            earR = -0.6
        case .flying, .hovering:
            legL = sin(clock * 2.1) * 0.35
            legR = sin(clock * 2.1 + 1.4) * 0.35
            kiteRoll = sin(clock * 1.3) * 0.14
            kitePitch = sin(clock * 1.9) * 0.06
            headYaw = sin(clock * 0.8) * 0.3
            earL = sin(clock * 6) * 0.2
            earR = sin(clock * 6 + 1) * 0.2
        case .idle:
            body = sin(clock * 2) * 0.04
            headYaw = sin(clock * 0.7) * 0.25
            earL = max(0, sin(clock * 3.1)) * 0.25
            earR = max(0, sin(clock * 2.3 + 1)) * 0.25
        case .dead, .burrowing:
            return
        }
        if roar > 0 {
            // Rally: arms thrown wide and up, head back, ears flat.
            let k = min(1, roar / 0.3) * min(1, (1.2 - roar) / 0.2 + 0.001)
            let shake = sin(clock * 40) * 0.08 * k
            armL = -2.4 * k + shake
            armR = -2.4 * k - shake
            headTilt = -0.45 * k
            body = -0.2 * k
            earL = -0.7 * k
            earR = -0.7 * k
        }

        rig.pose("Leg_L", x: legL)
        rig.pose("Leg_R", x: legR)
        rig.pose("Arm_L", x: armL)
        rig.pose("Arm_R", x: armR)
        rig.pose("Body", x: body)
        rig.pose("Head", x: headTilt, y: headYaw)
        rig.pose("Ear_L", x: earL)
        rig.pose("Ear_R", x: earR)
        rig.pose("Kite", x: kitePitch, z: kiteRoll)
    }
}

func smoothstep(_ a: Float, _ b: Float, _ x: Float) -> Float {
    let t = min(max((x - a) / (b - a), 0), 1)
    return t * t * (3 - 2 * t)
}

@MainActor
final class Wall {
    let id = UUID()
    let entity: Entity
    let a: SIMD2<Float>
    let b: SIMD2<Float>
    var hp: Float = Tuning.wallHP[0]
    var rank = 1
    var shake: Float = 0
    let basePosition: SIMD3<Float>

    init(entity: Entity, a: SIMD2<Float>, b: SIMD2<Float>) {
        self.entity = entity
        self.a = a
        self.b = b
        self.basePosition = entity.position
    }
}

@MainActor
final class Bramble {
    let entity: Entity
    let position: SIMD3<Float>
    var rank = 1
    /// Rustles when something pushes through.
    var rustle: Float = 0

    init(entity: Entity, position: SIMD3<Float>) {
        self.entity = entity
        self.position = position
    }

    var radius: Float { Tuning.brambleRadius[rank - 1] }

    func contains(_ p: SIMD3<Float>) -> Bool { simd_length((p - position).flat) < radius }
}

@MainActor
final class Tower {
    let entity: Entity
    let position: SIMD3<Float>
    var cooldown: Float = 0.5
    var rank = 1
    var top: SIMD3<Float> { position + SIMD3<Float>(0, 0.1, 0) }
    /// Turns the archer on the platform toward its target.
    let rig: Rig?
    var aimYaw: Float = 0
    var targetYaw: Float = 0

    /// The archer's clip player, when the tower has the skinned archer.
    let puppet: Puppet?

    init(entity: Entity, position: SIMD3<Float>) {
        self.entity = entity
        self.position = position
        self.rig = Rig(entity, joints: ["Archer"])
        self.puppet = entity.findEntity(named: "Archer")?.children.first.flatMap { Puppet($0, name: "Archer") }
    }

    func shoot() {
        puppet?.once(.attack, speed: 1.5)
    }

    /// `direction` is in board space; the tower itself may be rotated on the board.
    func aim(along direction: SIMD3<Float>) {
        let local = entity.orientation.conjugate.act(direction)
        guard abs(local.x) + abs(local.z) > 1e-5 else { return }
        targetYaw = atan2(local.x, local.z)
    }

    func tick(dt: Float) {
        var delta = targetYaw - aimYaw
        while delta > .pi { delta -= 2 * .pi }
        while delta < -.pi { delta += 2 * .pi }
        aimYaw += delta * min(1, dt * 12)
        rig?.pose("Archer", y: aimYaw)
        puppet?.tick(dt: dt)
        puppet?.loop(.idle)
    }
}

@MainActor
final class Warden {
    let entity: Entity
    let spear: Entity
    let position: SIMD3<Float>
    let spearRest: SIMD3<Float>
    /// The warden's forward direction expressed in the spear's parent frame.
    let thrustAxis: SIMD3<Float>
    var cooldown: Float = 0
    var thrust: Float = 0
    var rank = 1
    /// The knight's clip player, when the warden has the skinned model.
    let puppet: Puppet?

    init(entity: Entity, spear: Entity, position: SIMD3<Float>) {
        self.entity = entity
        self.spear = spear
        self.puppet = entity.children.first.flatMap { Puppet($0, name: "Warden") }
        self.position = position
        self.spearRest = spear.position
        let axis = spear.parent?.convert(direction: SIMD3<Float>(0, 0, 1), from: entity) ?? SIMD3<Float>(0, 0, 1)
        self.thrustAxis = simd_length(axis) > 1e-6 ? simd_normalize(axis) : SIMD3<Float>(0, 0, 1)
    }
}

@MainActor
final class Arrow {
    let entity: Entity
    let start: SIMD3<Float>
    var destination: SIMD3<Float>
    let targetID: Entity.ID
    var t: Float = 0
    let duration: Float
    var damage: Float = Tuning.towerDamage

    init(entity: Entity, start: SIMD3<Float>, destination: SIMD3<Float>, targetID: Entity.ID) {
        self.entity = entity
        self.start = start
        self.destination = destination
        self.targetID = targetID
        self.duration = max(0.18, simd_distance(start, destination) / 0.9)
    }

    func point(at t: Float) -> SIMD3<Float> {
        lerp(start, destination, t) + SIMD3<Float>(0, sin(Float.pi * min(max(t, 0), 1)) * 0.03, 0)
    }
}

struct HandRuntime {
    var isPinching = false
    var isFist = false
    var grabbed: Entity.ID?
    var pinch = MotionSampler()
    var fist = MotionSampler()
    /// The middle fingertip, for flicks.
    var middle = MotionSampler()
    /// Seconds since the middle finger left the thumb, while a flick may still fire.
    var flickWindow: Float?
    var flickLoaded = false
    /// Thumb, index and middle together: half of the two-handed board grip.
    var isGripping = false
}
