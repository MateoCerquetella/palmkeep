import SwiftUI
import RealityKit
import UIKit

/// One robot, alive, standing in front of the launcher window: who a mission is about, or the card you're looking at.
/// Poke it and it reacts.
struct RobotStage: View {
    let card: CardKind
    let team: Team
    /// One of the bosses, instead of the card's own robot.
    var boss: Boss?
    /// How tall and how wide it may be, and how far under the middle of the view its feet are: in points.
    let tall: CGFloat
    let wide: CGFloat
    let floor: CGFloat
    /// How far out from the window its middle is, in points. Whatever swings back past the window's surface is hidden by it, and
    /// the system cuts off what's more than 650 points in front. The boss's hammer goes furthest back: 78% of how tall he is.
    let out: CGFloat
    /// Which way it looks, in radians from straight at you.
    var yaw: Float = -0.45
    /// Swings slowly to its left and right, to show itself off. Never its back.
    var turns = false

    @State private var stage = Stage()

    /// A window's points per metre at its default size.
    static let pointsPerMetre: Float = 1360

    /// Whether a card has a robot to put here (spells don't).
    static func has(_ card: CardKind, team: Team) -> Bool { !card.artName(for: team).isEmpty }

    var body: some View {
        RealityView { content in
            await Art.preload()
            content.add(stage.root)
            stage.show(self)
            // Held weakly: the stage holds the subscription, and both go with the view.
            stage.updates = content.subscribe(to: SceneEvents.Update.self) { [weak stage] event in
                let dt = Float(event.deltaTime)
                MainActor.assumeIsolated { stage?.tick(dt) }
            }
            // Making the light takes a while (it's filtered for every roughness): the robot doesn't wait for it.
            Task { await stage.light() }
        } update: { _ in
            stage.show(self)
        }
        .frame(depth: out * 2)
        .gesture(SpatialTapGesture().targetedToAnyEntity().onEnded { _ in stage.poke() })
        .accessibilityLabel(boss?.name ?? card.title(for: team))
    }

    @MainActor
    final class Stage {
        let root = Entity()
        var updates: EventSubscription?
        private let lamp = Entity()
        private let rim = Entity()
        private let turner = Entity()
        /// The floor under it: only its own light, and the dark where it stands.
        private var floor: Entity?
        private var puppet: Puppet?
        private var fans: [Entity] = []
        private var visual: Entity?
        private var shown: (card: CardKind, team: Team, boss: Boss?)?
        private var size: Float = 1
        private var yaw: Float = 0
        private var turns = false
        private var flies = false
        private var age: Float = 0
        private var restless: Float = 6
        private static var hall: EnvironmentResource?

        init() {
            // The key light, high on the left. From behind, the warm light every one of the pictures has, and on the right its side's colour.
            let key = Entity(), warm = Entity()
            key.components.set(DirectionalLightComponent(color: UIColor(red: 1, green: 0.95, blue: 0.9, alpha: 1), intensity: 2600))
            key.look(at: .zero, from: SIMD3<Float>(-0.7, 0.9, 0.9), relativeTo: nil)
            warm.components.set(DirectionalLightComponent(color: UIColor(red: 1, green: 0.6, blue: 0.32, alpha: 1), intensity: 12000))
            warm.look(at: .zero, from: SIMD3<Float>(-0.9, 0.5, -0.7), relativeTo: nil)
            rim.look(at: .zero, from: SIMD3<Float>(0.9, 0.5, -0.6), relativeTo: nil)
            for part in [turner, lamp, key, warm, rim] { root.addChild(part) }
        }

        func show(_ view: RobotStage) {
            yaw = view.yaw
            turns = view.turns
            guard shown?.card != view.card || shown?.team != view.team || shown?.boss != view.boss, Art.loadedCount > 0 else { return }
            shown = (view.card, view.team, view.boss)
            visual?.removeFromParent()
            let unit = Models.unit(view.card, team: view.team, art: view.boss?.artName)
            let ppm = RobotStage.pointsPerMetre
            let box = unit.root.visualBounds(relativeTo: unit.root)
            let extent = box.max - box.min
            // One that turns shows its length as well.
            let across = view.turns ? max(extent.x, extent.z) : extent.x
            size = min(Float(view.tall) / ppm / max(extent.y, 0.001), Float(view.wide) / ppm / max(across, 0.001))
            flies = view.card.stats.flying
            // One that flies hangs in the middle of where the others stand.
            let foot = -Float(view.floor) / ppm
            turner.position = SIMD3<Float>(0, foot + (flies ? (Float(view.tall) / ppm - extent.y * size) / 2 : 0) - box.min.y * size, 0)
            unit.root.scale = SIMD3<Float>(repeating: 0.001)
            turner.addChild(unit.root)
            Models.interactive(unit.root, size: extent, center: (box.max + box.min) / 2, hover: false)
            visual = unit.root
            puppet = unit.puppet
            fans = unit.visual.children.filter { $0.name == "fan" }
            age = 0
            restless = 4
            rim.components.set(DirectionalLightComponent(color: Art.paint(view.team.color), intensity: 16000))
            floor?.removeFromParent()
            floor = nil
            if !flies {
                let reach = 0.7 * max(extent.x, extent.z) * size, made = Models.stand(view.team.color, radius: reach)
                made.addChild(Models.pool(view.team.color, radius: reach * 1.2, strength: 0.7))
                made.position.y = foot
                root.addChild(made)
                floor = made
            }
            lit(unit.root)
            puppet?.once(.rise, blend: 0)
        }

        func tick(_ dt: Float) {
            age += dt
            visual?.scale = SIMD3<Float>(repeating: size * min(1, 0.02 + age / 0.12))
            turner.orientation = simd_quatf(angle: turns && !UIAccessibility.isReduceMotionEnabled ? yaw + 0.7 * sin(age * 0.55) : yaw + 0.06 * sin(age * 0.5), axis: SIMD3<Float>(0, 1, 0))
            for (i, fan) in fans.enumerated() { fan.orientation = simd_quatf(angle: age * (i == 0 ? 24 : -24), axis: SIMD3<Float>(0, 1, 0)) }
            if puppet == nil, flies {
                // A ship has no clips: it hangs there and rolls a little.
                visual?.position.y = 0.008 * sin(age * 1.6)
                visual?.orientation = simd_quatf(angle: 0.1 * sin(age * 0.9), axis: SIMD3<Float>(0, 0, 1))
            }
            guard let puppet else { return }
            puppet.tick(dt: dt)
            guard puppet.busy <= 0 else { return }
            restless -= dt
            if restless <= 0 {
                restless = Float.random(in: 7...12)
                puppet.once(.taunt, blend: 0.25)
            } else {
                puppet.loop(.idle)
            }
        }

        func poke() {
            guard let puppet, puppet.current != .rise || puppet.busy <= 0 else { return }
            UISounds.play(.hit, volume: 0.5)
            puppet.once(puppet.current == .hit ? .taunt : .hit, blend: 0.08)
            restless = 5
        }

        /// The hall it stands in, whatever your own room looks like: dark, with four soft lamps up high and the city's light low on
        /// either side.
        func light() async {
            if Stage.hall == nil, let image = Stage.hallImage() {
                Stage.hall = try? await EnvironmentResource(equirectangular: image, withName: "menuHall")
            }
            guard let hall = Stage.hall else { return }
            lamp.components.set(ImageBasedLightComponent(source: .single(hall), intensityExponent: 0.4))
            if let visual { lit(visual) }
        }

        private func lit(_ entity: Entity) {
            guard Stage.hall != nil else { return }
            if entity.components.has(ModelComponent.self) { entity.components.set(ImageBasedLightReceiverComponent(imageBasedLight: lamp)) }
            for child in entity.children { lit(child) }
        }

        private static func hallImage() -> CGImage? {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            // Metal shows it as it is: nothing in it has a hard edge.
            func light(_ u: CGFloat, _ v: CGFloat, at x: CGFloat, _ y: CGFloat, _ wide: CGFloat, _ high: CGFloat) -> CGFloat {
                exp(-pow((u - x) / wide, 2) - pow((v - y) / high, 2))
            }
            return UIGraphicsImageRenderer(size: CGSize(width: 512, height: 256), format: format).image { picture in
                for row in 0..<64 {
                    for column in 0..<128 {
                        let u = (CGFloat(column) + 0.5) / 128, v = (CGFloat(row) + 0.5) / 64
                        // Light grey overhead down to nearly black underfoot.
                        let sky = pow(1 - v, 1.6)
                        var lamps: CGFloat = 0
                        for k in 0..<4 { lamps += light(u, v, at: 0.125 + 0.25 * CGFloat(k), 0.25, 0.06, 0.08) * (k % 2 == 0 ? 1 : 0.7) }
                        let warm = light(u, v, at: 0.25, 0.54, 0.13, 0.06), cool = light(u, v, at: 0.75, 0.54, 0.13, 0.06)
                        let red = 0.04 + 0.34 * sky + lamps + 0.8 * warm + 0.1 * cool
                        let green = 0.035 + 0.37 * sky + lamps + 0.4 * warm + 0.5 * cool
                        let blue = 0.08 + 0.42 * sky + lamps + 0.2 * warm + 0.8 * cool
                        UIColor(red: min(red, 1), green: min(green, 1), blue: min(blue, 1), alpha: 1).setFill()
                        picture.fill(CGRect(x: column * 4, y: row * 4, width: 4, height: 4))
                    }
                }
            }.cgImage
        }
    }
}
