import Foundation
import RealityKit
import UIKit
import simd

/// What the slingshot throws: a little ball of a robot, all eye, between two armoured lids. It watches your hand come, opens
/// up as you charge it, and goes off in a burst of electricity where it lands.
@MainActor
final class Shockbot {
    enum Place: Equatable {
        /// Waiting its turn beside your core.
        case waiting(Int)
        /// In the pouch, or on its way into it.
        case pouch
        case air
        /// Spent.
        case gone
    }

    /// How charged it is, and so its colour: cool until you reach for it, warm while you aim, hot at full power.
    enum Heat: Int, CaseIterable {
        case cool, warm, hot

        @MainActor var color: UIColor {
            switch self {
            case .cool: return Palette.cyan
            case .warm: return Palette.gold
            case .hot: return Palette.magenta
            }
        }
    }

    let entity: Entity
    private(set) var place: Place
    /// Seconds in that place, and where it was when it got there.
    var time: Float = 10
    private(set) var from: SIMD3<Float>

    // In the air: what it's going for, where that is, and the seconds until it gets there.
    var mark: SlingMark?
    var goal = SIMD3<Float>.zero
    var velocity = SIMD3<Float>.zero
    var flight: Float = 0
    var full = false

    var heat = Heat.cool {
        didSet {
            guard heat != oldValue else { return }
            for (part, look) in zip(parts, looks[heat.rawValue]) {
                guard var model = part.components[ModelComponent.self] else { continue }
                model.materials = look
                part.components.set(model)
            }
        }
    }
    /// How far its lids are apart: 0 shut, 1 as far as they go.
    private(set) var open: Float = 0

    /// Its painted parts, and what each of them wears at each heat.
    private let parts: [Entity]
    private let looks: [[[any RealityKit.Material]]]
    private let lids: Rig?
    /// Seconds to its next blink (below 0 it's in one), and to its next look round, that far aside of you.
    private var blink = Float.random(in: 1...4)
    private var nextGlance = Float.random(in: 0.5...2)
    private var glance = SIMD2<Float>.zero

    private static let blinkLength: Float = 0.12
    /// How it sits: eye up, over the cradle in front of it (radians).
    private static let chin: Float = 0.7

    init(place: Place, at p: SIMD3<Float>) {
        let made = Models.shockbot()
        (entity, parts, looks) = (made.root, made.parts, made.looks)
        lids = Rig(made.root, joints: ["LidT", "LidB"])
        self.place = place
        from = p
        entity.position = p
        entity.orientation = Self.tilted(-Self.chin)
    }

    var position: SIMD3<Float> {
        get { entity.position }
        set { entity.position = newValue }
    }

    func move(to place: Place) {
        self.place = place
        time = 0
        from = position
        entity.scale = .one
        entity.isEnabled = place != .gone
        if place != .air { heat = .cool }
    }

    // MARK: - What it does with itself

    /// Nobody has it: it looks at `p`, or round about, and blinks. `keen` (0 to 1): your fingers are round it.
    /// `dozing`: it isn't its turn, so its lids are down to a slit and it keeps still.
    func wait(watching p: SIMD3<Float>, keen: Float, dozing: Bool = false, dt: Float) {
        if dozing {
            turn(to: yawRotation(atan2((p - position).x, (p - position).z)) * Self.tilted(-0.35), dt: dt * 0.4)
            part(0.1, dt: dt)
            return
        }
        nextGlance -= dt
        if nextGlance < 0 {
            nextGlance = .random(in: 1.2...3.6)
            glance = Bool.random() ? .zero : SIMD2<Float>(.random(in: -0.7...0.7), .random(in: -0.25...0.25))
        }
        let to = p - position, aside = glance * (1 - keen)
        let up = min(max(atan2(to.y, simd_length(to.flat)) + aside.y, 0.4), 1.2)
        turn(to: yawRotation(atan2(to.x, to.z) + aside.x) * Self.tilted(-up), dt: dt)
        let rest: Float = place == .pouch ? 0.55 : 0.35
        part(rest + (0.95 - rest) * keen, dt: dt)
    }

    /// You have it: it faces the way it's pulled, chin up to see you, and opens as far as it's charged. No blinking now.
    func charge(facing way: simd_quatf, power: Float, dt: Float) {
        turn(to: way * Self.tilted(-Self.chin), dt: dt)
        blink = max(blink, 0.5)
        part(0.5 + 0.5 * power, dt: dt)
    }

    /// Jumping up into the pouch, `k` of the way there: a roll forward, shut.
    func hop(_ k: Float, dt: Float) {
        entity.orientation = Self.tilted(2 * .pi * (k - 1) - Self.chin)
        part(0, dt: dt)
    }

    /// In the air: shut tight, end over end.
    func tumble(dt: Float) {
        entity.orientation = simd_quatf(angle: 14 * dt, axis: simd_normalize(SIMD3<Float>(velocity.z, 0.3, -velocity.x))) * entity.orientation
        part(0, dt: dt)
    }

    /// A step along the deck (Scrap Ball), or over it: end over end the way it goes, its lids nearly shut.
    func roll(by step: SIMD3<Float>, radius: Float, dt: Float) {
        let way = step.flat, far = simd_length(way)
        if far > 1e-6 {
            entity.orientation = (simd_quatf(angle: far / radius, axis: SIMD3<Float>(way.z, 0, -way.x) / far) * entity.orientation).normalized
        }
        part(0.25, dt: dt)
    }

    private func turn(to goal: simd_quatf, dt: Float) {
        entity.orientation = simd_slerp(entity.orientation, goal, 1 - exp(-dt * 12))
    }

    /// Moves its lids toward `wide`, unless it's blinking.
    private func part(_ wide: Float, dt: Float) {
        blink -= dt
        if blink < -Self.blinkLength { blink = .random(in: 2...6) }
        open += ((blink < 0 ? 0 : wide) - open) * (1 - exp(-dt * (blink < 0 ? 60 : 18)))
        lids?.pose("LidT", x: -1.05 * open)
        lids?.pose("LidB", x: 0.77 * open)
    }

    /// Turned about the axle its lids are on: below 0 its eye goes up.
    private static func tilted(_ angle: Float) -> simd_quatf { simd_quatf(angle: angle, axis: SIMD3<Float>(1, 0, 0)) }
}

extension Models {
    /// A shockbot, its eye toward +z, with its painted parts and what they wear at each heat (our own model,
    /// tools/assets/own_models.py). Without the model, a ball with an eye.
    static func shockbot() -> (root: Entity, parts: [Entity], looks: [[[any RealityKit.Material]]]) {
        let root = Entity()
        root.name = "shockbot"
        guard let art = Art.instance("Shockbot") else {
            add(root, sphere(Tuning.shockbotRadius), matte(Palette.steel), at: .zero)
            let eye = add(root, sphere(Tuning.shockbotRadius * 0.5), glow(Palette.cyan), at: SIMD3<Float>(0, 0, Tuning.shockbotRadius * 0.7))
            return (root, [eye], Shockbot.Heat.allCases.map { [[glow($0.color)]] })
        }
        root.addChild(art)
        /// Everything in it that has a material, in the same order for every copy.
        func painted(_ entity: Entity) -> [Entity] {
            (entity.components.has(ModelComponent.self) ? [entity] : []) + entity.children.flatMap { painted($0) }
        }
        let looks = Shockbot.Heat.allCases.map { heat -> [[any RealityKit.Material]] in
            guard let copy = Art.instance("Shockbot", shadows: false) else { return [] }
            Art.tint(copy, to: heat.color)
            return painted(copy).map { $0.components[ModelComponent.self]?.materials ?? [] }
        }
        Art.tint(art, to: Shockbot.Heat.cool.color)
        return (root, painted(art), looks)
    }
}
