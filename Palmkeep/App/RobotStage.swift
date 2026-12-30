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
    /// Turns slowly, to show every side of it.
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
            root.addChild(turner)
            root.addChild(lamp)
            root.addChild(rim)
            // The key light, high on the left; the side's colour from behind on the right.
            let key = Entity()
            key.components.set(DirectionalLightComponent(color: UIColor(red: 1, green: 0.95, blue: 0.9, alpha: 1), intensity: 2600))
            key.look(at: .zero, from: SIMD3<Float>(-0.7, 0.9, 0.9), relativeTo: nil)
            root.addChild(key)
            rim.look(at: .zero, from: SIMD3<Float>(0.8, 0.5, -0.9), relativeTo: nil)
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
            rim.components.set(DirectionalLightComponent(color: Art.paint(view.team.color), intensity: 9000))
            lit(unit.root)
            puppet?.once(.rise, blend: 0)
        }

        func tick(_ dt: Float) {
            age += dt
            visual?.scale = SIMD3<Float>(repeating: size * min(1, 0.02 + age / 0.12))
            turner.orientation = simd_quatf(angle: turns && !UIAccessibility.isReduceMotionEnabled ? yaw + age * 0.5 : yaw + 0.06 * sin(age * 0.5), axis: SIMD3<Float>(0, 1, 0))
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

        /// The hall it stands in, whatever your own room looks like: dark, with four soft lamps up high.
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
            return UIGraphicsImageRenderer(size: CGSize(width: 512, height: 256), format: format).image { picture in
                // Light grey overhead down to nearly black underfoot.
                for row in 0..<32 {
                    let t = CGFloat(row) / 31, dim = pow(1 - t, 1.6)
                    UIColor(red: 0.04 + 0.38 * dim, green: 0.035 + 0.415 * dim, blue: 0.08 + 0.48 * dim, alpha: 1).setFill()
                    picture.fill(CGRect(x: 0, y: CGFloat(row) * 8, width: 512, height: 8))
                }
                for k in 0..<4 {
                    UIColor(white: k % 2 == 0 ? 1 : 0.75, alpha: 1).setFill()
                    picture.fill(CGRect(x: 34 + CGFloat(k) * 128, y: 46, width: 60, height: 34))
                }
            }.cgImage
        }
    }
}
