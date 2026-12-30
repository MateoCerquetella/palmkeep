import Foundation
import RealityKit
import simd

extension Tuning {
    /// The Architect: seconds between turrets, and before the first.
    static let buildEvery: Float = 8
    static let firstBuild: Float = 3
    /// From the first line of the drawing to a turret that shoots.
    static let buildTime: Float = 1.8
    /// How many turrets its side can have standing, and what its own are worth next to one from a card.
    static let buildCap = 3
    static let buildStrength: Float = 0.55
    /// It looks its work over.
    static let buildRest: Float = 1.2
}

/// A turret the Architect is putting up: a drawing in light that fills in from the ground.
@MainActor
final class Blueprint {
    let spot: SIMD3<Float>
    let entity = Entity()
    private let solid: Entity
    private let ring = Models.ring(Palette.red, fill: 0.9)

    init(at spot: SIMD3<Float>, team: Team) {
        self.spot = spot
        entity.name = "blueprint"
        entity.position = spot
        entity.orientation = yawRotation(team == .player ? .pi : 0)
        let drawing = Models.turret(team).root
        Models.paint(drawing, Models.glow(team.color, opacity: 0.3))
        solid = Models.turret(team).root
        for part in [drawing, solid, ring] { entity.addChild(part) }
        grow(0)
    }

    func grow(_ k: Float) {
        solid.scale = SIMD3<Float>(1, max(k, 0.01), 1)
        let r = 0.03 * (0.5 + 0.5 * k)
        ring.scale = SIMD3<Float>(r, 1, r)
    }
}

/// Where the Architect is at work: which way it stands to it, what it's putting up, and when the next spark flies.
struct BuildingSite {
    let way: simd_quatf
    let works: [Blueprint]
    var time: Float = 0
}

/// The Architect draws a turret on the deck and welds it together: flick it before it's done and there's nothing but the drawing.
/// In Overdrive it puts up two at a time, one with each torch.
extension GameController {
    func tickArchitect(_ boss: Combatant, dt: Float) {
        guard var site = boss.site, let left = boss.windup else {
            if isDue(boss, first: Tuning.firstBuild, every: Tuning.buildEvery) { draw(boss) }
            return
        }
        let before = site.time
        site.time += dt
        boss.site = site
        boss.windup = left - dt
        boss.entity.orientation = simd_slerp(boss.entity.orientation, site.way, min(1, 9 * dt))
        for work in site.works { work.grow(site.time / Tuning.buildTime) }
        // Ten sparks a second, first one torch and then the other.
        let beat = Int(site.time * 10)
        if beat != Int(before * 10), site.time > 0.15 {
            let label = (site.works.count > 1 ? "twin" : "weld") + (beat % 2 == 0 ? "L" : "R")
            let lap = boss.puppet?.length(of: boss.act ?? .weld) ?? 1
            let tip = boss.point(label, at: site.time.truncatingRemainder(dividingBy: max(lap, 0.1))) ?? site.works[beat % site.works.count].spot
            effects.sparks(at: tip, color: Palette.gold, count: 2, speed: 0.12)
            effects.trail(at: tip, color: Palette.orange)
        }
        if Int(site.time / 0.6) != Int(before / 0.6), left > 0.3 { play(.weld, at: site.works[0].spot) }
        if left - dt <= 0 { putUp(boss, site) }
    }

    private func draw(_ boss: Combatant) {
        let standing = combatants.filter { $0.role == .building && $0.team == boss.team && $0.isAlive }.count
        let count = boss.enraged ? 2 : 1
        guard standing + count <= Tuning.buildCap, let (way, spots) = ground(for: boss, count) else { return }
        let works = spots.map { Blueprint(at: $0, team: boss.team) }
        for work in works { board?.addChild(work.entity) }
        boss.site = BuildingSite(way: way, works: works)
        boss.windup = Tuning.buildTime
        boss.bossClock = 0
        boss.blow = nil
        boss.act = count > 1 ? .twin : .weld
        boss.puppet?.loop(boss.act!, cutIn: true)
        popup(count > 1 ? "TWO TURRETS!" : "BUILDING!", at: boss.aimPoint + SIMD3<Float>(0, 0.07, 0), style: .callout, tone: .red,
              detail: "FLICK THE ARCHITECT TO STOP IT", life: 1.5)
        play(.alarm, at: boss.position)
        play(.weld, at: spots[0])
    }

    /// Where it can build from where it stands: which way to turn, and the spots. As near as it can to facing your side. Nil on a bridge,
    /// or with things all round.
    private func ground(for boss: Combatant, _ count: Int) -> (way: simd_quatf, spots: [SIMD3<Float>])? {
        // In reach of its torches (robots_architect.py): in front of it, or one each side.
        let reach = count > 1 ? [SIMD3<Float>(0.026, 0, 0.014), SIMD3<Float>(-0.026, 0, 0.014)] : [SIMD3<Float>(0, 0, 0.034)]
        let ahead: Float = boss.team == .enemy ? 0 : .pi
        for turn: Float in [0, 0.5, -0.5, 1, -1, 1.6, -1.6, 2.3, -2.3, .pi] {
            let way = yawRotation(ahead + turn)
            let spots = reach.map { (boss.position + way.act($0 * boss.stats.scale)).flat }
            if spots.allSatisfy(isClear) { return (way, spots) }
        }
        return nil
    }

    /// Room for a turret, and for a boss to get by it.
    private func isClear(_ p: SIMD3<Float>) -> Bool {
        abs(p.x) < Layout.halfWidth - 0.025 && abs(p.z) < Layout.halfDepth - 0.03 && !inPit(p) && !shutsTheWay(p)
            && !solids.contains { simd_distance($0.at, p.xz) < $0.radius + CardKind.turret.stats.radius + 0.012 }
    }

    private func putUp(_ boss: Combatant, _ site: BuildingSite) {
        boss.site = nil
        finishTrick(boss, rest: Tuning.buildRest)
        for work in site.works {
            work.entity.removeFromParent()
            spawn(.turret, team: boss.team, at: work.spot, cardLevel: 1, toughness: level.toughness * Tuning.buildStrength)
        }
        boss.puppet?.once(.taunt, speed: 1.3, blend: 0.2)
    }

    /// The drawings fall apart.
    func dropWorks(_ boss: Combatant) {
        guard let site = boss.site else { return }
        boss.site = nil
        for work in site.works {
            work.entity.removeFromParent()
            effects.sparks(at: work.spot + SIMD3<Float>(0, 0.02, 0), color: boss.team.color, count: 12, speed: 0.16)
            effects.puff(at: work.spot + SIMD3<Float>(0, 0.01, 0), color: Palette.smoke, count: 4, size: 0.004, speed: 0.06)
        }
        play(.zap, at: site.works[0].spot)
    }
}
