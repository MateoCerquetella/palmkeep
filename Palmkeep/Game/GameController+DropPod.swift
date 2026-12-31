import Foundation
import RealityKit
import UIKit
import simd

/// Drop pods through your ceiling: a glowing hatch opens overhead, a red target grows on the
/// board, and a pod slams down, hurting your troops under it. Bosses always arrive this way;
/// from the third district ordinary pods bring a pair of gunbots.
@MainActor
final class DropPod {
    let entity: Entity
    let hatch: Entity
    let marker: Entity
    let spot: SIMD3<Float>
    /// Who's in it, if it's a boss.
    let boss: Boss?
    var age: Float = 0
    var landed = false

    init(entity: Entity, hatch: Entity, marker: Entity, spot: SIMD3<Float>, boss: Boss?) {
        self.entity = entity
        self.hatch = hatch
        self.marker = marker
        self.spot = spot
        self.boss = boss
    }
}

extension Tuning {
    /// The hatch glows and the target grows this long before the pod drops.
    static let podWarning: Float = 1.0
    static let podFall: Float = 0.9
    /// The pod stays on the board this long after it lands, then sinks away.
    static let podLinger: Float = 2.5
    static let podRadius: Float = 0.055
    static let podDamage: Float = 90
    static let firstPod: Float = 60
    static let podEvery: Float = 48
    /// What an ordinary pod costs the Rogue AI (the boss's is free).
    static let podCost: Float = 4
}

extension GameController {
    /// Ordinary pod drops from the third district on.
    var podsOn: Bool { tutorialStep == nil && level.district >= 2 }

    func tickPods(dt: Float) {
        guard board != nil else { return }
        if podsOn, battleTime >= nextPod, !pods.contains(where: { $0.boss == nil && !$0.landed }) {
            guard aiAfford(Tuning.podCost) else {
                nextPod = battleTime + 3
                for pod in pods { tickPod(pod, dt: dt) }
                pods.removeAll { $0.entity.parent == nil }
                return
            }
            nextPod = battleTime + Tuning.podEvery + Float.random(in: -6...6)
            let lane = Int.random(in: 0...2)
            dropPod(at: SIMD3<Float>(Layout.lanes[lane] * 0.9, 0, Float.random(in: -0.2 ... -0.08)), boss: nil)
        }
        for pod in pods { tickPod(pod, dt: dt) }
        pods.removeAll { $0.entity.parent == nil }
    }

    /// How far round it a pod's landing hurts.
    private static func podReach(_ boss: Boss?) -> Float { Tuning.podRadius * (boss == nil ? 1 : 1.3) }

    /// Where a boss comes down: in the middle of its half, with nothing of its own behind it that you could take it for.
    var bossSpot: SIMD3<Float> { SIMD3<Float>((Bool.random() ? 1 : -1) * Layout.lanes[2] * 0.42, 0, -0.15) }

    /// Starts a pod's drop onto board point `spot`.
    func dropPod(at spot: SIMD3<Float>, boss: Boss?) {
        guard let board else { return }
        let s = max(boardScale, 0.01)
        let size: Float = boss == nil ? 1.6 : 2.4
        let pod = Entity()
        pod.name = "pod"
        if let art = Art.instance("PropPod") {
            Art.tint(art, to: Palette.red)
            art.scale = SIMD3<Float>(repeating: size)
            pod.addChild(art)
        } else {
            Models.add(pod, Models.cylinder(0.05 * size / 1.6, 0.016 * size / 1.6), Models.metal(Palette.steel), at: SIMD3<Float>(0, 0.025, 0))
        }
        // A trail of fire behind it, and its glowing nose.
        let flame = Models.beam(Palette.orange)
        flame.name = "podFlame"
        flame.scale = SIMD3<Float>(0.03 * size, 0.14, 0.03 * size)
        flame.position = SIMD3<Float>(0, 0.05 * size / 1.6, 0)
        pod.addChild(flame)
        pod.position = SIMD3<Float>(spot.x, room.ceilingY, spot.z)
        pod.isEnabled = false
        board.addChild(pod)

        // The hatch in your ceiling.
        let hatch = Models.ring(Palette.red, fill: 0.9)
        hatch.name = "podHatch"
        hatch.position = SIMD3<Float>(spot.x, room.ceilingY - 0.01 / s, spot.z)
        hatch.scale = SIMD3<Float>(repeating: 0.001)
        board.addChild(hatch)

        // The target on the board.
        let marker = Models.warning(), reach = Self.podReach(boss)
        marker.name = "podMarker"
        marker.position = SIMD3<Float>(spot.x, 0.001, spot.z)
        marker.scale = SIMD3<Float>(reach, 1, reach)
        board.addChild(marker)

        pods.append(DropPod(entity: pod, hatch: hatch, marker: marker, spot: spot, boss: boss))
        roomStats.pods += 1
        if boss == nil {
            popup("DROP POD", at: spot + SIMD3<Float>(0, 0.06, 0), style: .callout, tone: .red, detail: "GET CLEAR", life: 2)
        } else {
            popup("BOSS INCOMING", at: Boss.titleSpot, style: .banner, tone: .red, detail: "LOOK UP", life: 1.8)
        }
        play(.alarm, at: SIMD3<Float>(spot.x, room.ceilingY, spot.z))
        play(.orbitalCharge, at: spot)
    }

    private func tickPod(_ pod: DropPod, dt: Float) {
        pod.age += dt
        let s = max(boardScale, 0.01)
        if !pod.landed {
            let warn = min(1, pod.age / Tuning.podWarning)
            pod.hatch.scale = SIMD3<Float>(repeating: (0.1 / s) * (0.3 + 0.7 * warn))
            Models.fill(pod.marker, pod.age / (Tuning.podWarning + Tuning.podFall))
            guard pod.age >= Tuning.podWarning else { return }
            pod.entity.isEnabled = true
            let k = min(1, (pod.age - Tuning.podWarning) / Tuning.podFall)
            // Accelerating all the way down.
            pod.entity.position.y = room.ceilingY * (1 - k * k)
            if beats(Effects.streaksPerSecond, pod.age, dt) {
                effects.streak(at: pod.entity.position + SIMD3<Float>(0, 0.06, 0), velocity: SIMD3<Float>(0, -2 * k * room.ceilingY / Tuning.podFall, 0),
                               color: Palette.orange, width: 0.08)
            }
            if k >= 1 { land(pod, radius: Self.podReach(pod.boss)) }
            return
        }
        // Landed: the hatch closes, the pod lingers, then sinks into the board.
        let since = pod.age - Tuning.podWarning - Tuning.podFall
        pod.hatch.scale = SIMD3<Float>(repeating: max(0.001, (0.1 / s) * (1 - since * 2)))
        if since > Tuning.podLinger {
            pod.entity.position.y = -(since - Tuning.podLinger) * 0.05
            if since > Tuning.podLinger + 1 {
                pod.entity.removeFromParent()
                pod.hatch.removeFromParent()
            }
        }
    }

    private func land(_ pod: DropPod, radius r: Float) {
        pod.landed = true
        pod.entity.position.y = 0
        pod.entity.findEntity(named: "podFlame")?.isEnabled = false
        pod.marker.removeFromParent()
        let at = pod.spot
        effects.explosion(at: at + SIMD3<Float>(0, 0.01, 0), size: pod.boss == nil ? 0.03 : 0.045, color: Palette.orange)
        if pod.boss != nil {
            // It bursts, and there it stands in the fire: a boss is too big to share the spot with what it came in.
            pod.entity.isEnabled = false
            effects.debris(at: at + SIMD3<Float>(0, 0.04, 0), color: Palette.red, count: 14, size: 0.007)
        }
        effects.shockwave(at: SIMD3<Float>(at.x, 0.002, at.z), radius: r, color: Palette.red, life: 0.45)
        effects.puff(at: at, color: Palette.smoke, count: 10, size: 0.006, speed: 0.1)
        effects.scorch(at: at, radius: r * 0.7)
        rattle(pod.boss == nil ? 0.6 : 1)
        play(.bigExplode, at: at)
        // Everything of yours under it is hurt, knocked back and stunned.
        for u in combatants where u.team == .player && u.role == .unit && u.isTargetable && !u.inRoom && !u.isFlying {
            let away = (u.position - at).flat
            let d = simd_length(away)
            guard d <= r + u.stats.radius else { continue }
            let dir = d > 1e-4 ? away / d : SIMD3<Float>(0, 0, 1)
            shove(u, by: dir * 0.02)
            damage(u, Tuning.podDamage * level.toughness, from: nil, team: .enemy)
            if u.isAlive {
                u.stun = max(u.stun, 0.8)
                setState(u, .stunned)
            }
        }
        if let who = pod.boss {
            stepOut(who, at: at)
            if slowMo.left <= 0 { slowMo = (0.5, 0.3) }
        } else {
            // Out in front of it, clear of its shell.
            spawn(.troopers, team: .enemy, at: at + SIMD3<Float>(0, 0, 0.034), cardLevel: 1, toughness: level.toughness, count: 2)
            if slowMo.left <= 0 { slowMo = (0.2, 0.5) }
        }
    }

    /// A boss gets up out of its pod, and lets you know what you're in for.
    private func stepOut(_ who: Boss, at p: SIMD3<Float>) {
        guard let boss = spawnBoss(who, at: p) else { return }
        popup(who.name, at: Boss.titleSpot, style: .banner, tone: .red, detail: who.warning, life: 3)
        effects.later(0.75) { [weak boss] in
            guard let boss, boss.isAlive, let puppet = boss.puppet else { return }
            puppet.once(.taunt, blend: 0.2)
            boss.rooted = puppet.length(of: .taunt)
        }
    }

    func clearPods() {
        for pod in pods {
            pod.entity.removeFromParent()
            pod.hatch.removeFromParent()
            pod.marker.removeFromParent()
        }
        pods.removeAll()
    }
}
