import SwiftUI
import RealityKit
import UIKit

/// The launcher's centrepiece: the next level's headline robot standing on a lit pedestal in
/// front of the window, idling and turning a little, so the menu shows the game, not a list.
struct LevelStage: View {
    let card: CardKind
    /// The view's width and height, in points.
    var side: CGFloat = 150
    @State private var motion = Motion()

    /// Keeps the frame subscription and the robot's clips alive with the view.
    final class Motion {
        var subscription: EventSubscription?
        var puppet: Puppet?
        var age: Float = 0
    }

    /// A window's points per metre at its default size.
    static let pointsPerMetre: Float = 1360

    var body: some View {
        let metres = Float(side) / LevelStage.pointsPerMetre
        RealityView { content in
            await Art.preload()
            let (stage, puppet) = LevelStage.build(card)
            // The origin is the view's middle: fit the stage to the square and stand it on its floor.
            let s = min(metres * 0.92 / LevelStage.natural.x, metres * 0.86 / LevelStage.natural.y)
            stage.scale = SIMD3<Float>(repeating: s)
            stage.position = SIMD3<Float>(0, -metres / 2 + 0.012 * s, 0.01)
            content.add(stage)
            let motion = self.motion
            motion.puppet = puppet
            puppet?.loop(.idle)
            motion.subscription = content.subscribe(to: SceneEvents.Update.self) { event in
                let dt = Float(event.deltaTime)
                MainActor.assumeIsolated {
                    motion.age += dt
                    // Faces you three-quarters on and sways, so you see its shape, never its back.
                    let yaw = 0.35 + 0.4 * sin(motion.age * 0.45)
                    stage.findEntity(named: "stageModel")?.orientation = simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0))
                    stage.findEntity(named: "stageRing")?.orientation = simd_quatf(angle: motion.age * 0.6, axis: SIMD3<Float>(0, 1, 0))
                }
            }
        }
        .frame(width: side, height: side)
        // Shallow on purpose: left to itself a RealityView in a window is deep and draws its
        // content far out in front of the glass (twice too big and off to one side).
        .frame(depth: side * 0.4)
        .id(card)
        .accessibilityHidden(true)
    }

    /// The stage at scale 1: a plinth 10.4 cm across, the robot 9 cm tall on it.
    static let natural = SIMD2<Float>(0.11, 0.1)

    /// The robot a level is about: its boss, or the biggest robot in their deck.
    @MainActor static func headline(of level: Level) -> CardKind {
        if level.isBoss { return .titan }
        return level.enemyDeck.filter { !$0.artName(for: .enemy).isEmpty }.max { $0.cost < $1.cost } ?? .scrappers
    }

    /// Model sizes are a few centimetres (board scale): stand it about 9 cm tall, feet on the plinth.
    @MainActor static func build(_ card: CardKind) -> (Entity, Puppet?) {
        let root = Entity()
        let plinth = ModelEntity(mesh: Models.cylinder(0.01, 0.052),
                                 materials: [Models.metal(UIColor(red: 0.1, green: 0.11, blue: 0.14, alpha: 1), roughness: 0.4, metallic: 0.8)])
        plinth.position.y = -0.005
        root.addChild(plinth)
        let ring = Entity()
        ring.name = "stageRing"
        ring.addChild(ModelEntity(mesh: Models.annulus(inner: 0.047, outer: 0.052, name: "stageRim"), materials: [Models.glow(Palette.red)]))
        // Three short bright arcs that turn round the rim.
        for k in 0..<3 {
            let dash = ModelEntity(mesh: Models.box(0.012, 0.0015, 0.003), materials: [Models.glow(.white)])
            let a = Float(k) / 3 * 2 * .pi
            dash.position = SIMD3<Float>(sin(a) * 0.0495, 0.0002, cos(a) * 0.0495)
            dash.orientation = simd_quatf(angle: a + .pi / 2, axis: SIMD3<Float>(0, 1, 0))
            ring.addChild(dash)
        }
        ring.position.y = 0.0004
        root.addChild(ring)
        let glow = ModelEntity(mesh: Models.annulus(inner: 0.052, outer: 0.075, name: "stageGlow"), materials: [Models.glow(Palette.red, opacity: 0.18)])
        glow.position.y = -0.009
        root.addChild(glow)

        let unit = Models.unit(card, team: .enemy)
        unit.root.name = "stageModel"
        let box = unit.root.visualBounds(relativeTo: unit.root)
        let height = box.max.y - box.min.y
        if height > 0.001 { unit.root.scale = SIMD3<Float>(repeating: 0.09 / height) }
        root.addChild(unit.root)
        return (root, unit.puppet)
    }
}
