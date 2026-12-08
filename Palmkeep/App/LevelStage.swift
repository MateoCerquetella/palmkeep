import SwiftUI
import RealityKit
import UIKit

/// The launcher's centrepiece: the next level's headline robot standing on a lit pedestal in
/// front of the window, idling and turning a little, so the menu shows the game, not a list.
struct LevelStage: View {
    let card: CardKind
    @State private var motion = Motion()

    /// Keeps the frame subscription and the robot's clips alive with the view.
    @Observable final class Motion {
        @ObservationIgnored var subscription: EventSubscription?
        @ObservationIgnored var puppet: Puppet?
        @ObservationIgnored var age: Float = 0
        /// Debug showcase only: the frame it was fitted to, drawn on the card.
        var info = ""
    }

    var body: some View {
        GeometryReader3D { proxy in
            RealityView { content in
                await Art.preload()
                let (stage, puppet) = LevelStage.build(card)
                content.add(stage)
                let motion = self.motion
                motion.info = LevelStage.fit(stage, into: content.convert(proxy.frame(in: .local), from: .local, to: .scene))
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
            } update: { content in
                // The window can be resized: keep it inside its frame.
                if let stage = content.entities.first {
                    LevelStage.fit(stage, into: content.convert(proxy.frame(in: .local), from: .local, to: .scene))
                }
            }
        }
        #if DEBUG
        .overlay(alignment: .bottom) {
            if Demo.isShowcase { Text(motion.info).font(.caption2).foregroundStyle(.secondary) }
        }
        #endif
        .id(card)
        .accessibilityHidden(true)
    }

    /// The stage at scale 1: a plinth 10.4 cm across, the robot 9 cm tall on it.
    static let natural = SIMD2<Float>(0.11, 0.1)

    /// Scales the stage to the view's frame (in metres) and stands it on the frame's floor, just
    /// in front of the frame's middle depth (a window's depth can be unbounded). Returns what it
    /// measured, for the debug showcase.
    @MainActor @discardableResult
    static func fit(_ stage: Entity, into frame: BoundingBox) -> String {
        let size = frame.max - frame.min
        let info = String(format: "%.3f×%.3f×%.3f @ %.3f,%.3f", size.x, size.y, size.z, frame.min.x, frame.min.y)
        guard size.x.isFinite, size.y.isFinite, size.x > 0.001, size.y > 0.001 else { return "unfitted " + info }
        let s = min(max(min(size.x * 0.92 / natural.x, size.y * 0.88 / natural.y), 0.2), 3)
        stage.scale = SIMD3<Float>(repeating: s)
        let mid = (frame.min + frame.max) / 2
        let z = mid.z.isFinite ? mid.z : 0
        stage.position = SIMD3<Float>(mid.x, frame.min.y + size.y * 0.06 + 0.01 * s, z + 0.02 * s)
        return String(format: "s %.2f ", s) + info
    }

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
