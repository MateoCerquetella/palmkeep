import Foundation
import RealityKit
import simd
import UIKit

/// The game's models, from `Resources/Models`: our own, made in Blender by the scripts in `tools/assets`.
/// Loaded once, then cloned per use. Every model has a procedural fallback in `Models`, so a
/// missing or broken file never stops the game.
@MainActor
enum Art {
    /// Every model the game knows. A missing file is skipped: the game asks `has(_:)` and falls back.
    static let names = ["Core", "EnemyCore", "Wreck", "GunTower", "EnemyTower", "Turret",
                        "Trooper", "Gunbot", "Gunner", "Scrapper", "Hazmat", "Drone", "Crusher", "Mech", "Crawler",
                        "Foreman", "Architect", "Overlord",
                        "ShipPlayer", "ShipEnemy"] + propNames
    /// Props the game uses: the gloves, the slingshot and its shockbots, supply crates, the buzzsaw and the climbers' hook, the board's
    /// handles and rim and what's cut into it, the sniper's uplink, drop pods, bombs, the Last Stand gate, Scrap Ball's, the results' stars; Neon City round
    /// the menu.
    static let propNames = ["Glove", "Shockbot", "Sling", "SlingPouch", "SupplyCrate", "Buzzsaw", "ClimbHook",
                            "HandleCorner", "HandleBar", "HandleTurn",
                            "BoardRim", "ArenaHeights", "CityBelow", "ArenaCore",
                            "PropAntenna", "PropPod", "BombPack", "GateFrame", "TrophyStar", "RankPlate", "Bumper", "Magnet", "BallGoal", "BallBoard", "BallSled",
                            "CityNear", "CityTraffic", "SkyTrain", "CityRoof", "CityStand", "PropHoverCar", "PropAirCon", "PropPipes", "PropStreetLamp"]

    /// Turn off to compare against the procedural models.
    static var enabled = true

    private static var templates: [String: Entity] = [:]
    private static var loading: Task<Void, Never>?

    static var loadedCount: Int { templates.count }
    /// Everything there is to load has loaded.
    private(set) static var ready = false
    static func has(_ name: String) -> Bool { enabled && templates[name] != nil }

    /// Tinted copies of templates, per team: built once, cloned after.
    private static var tinted: [String: Entity] = [:]
    /// Whether a team-tinted copy of a model is already built.
    static func isTinted(_ name: String, team: Team) -> Bool { tinted["\(name)|\(team.rawValue)"] != nil }

    /// Safe to call many times; every caller waits for the same load.
    static func preload() async {
        if loading == nil {
            loading = Task { @MainActor in
                Halo.registerComponent()
                for name in names where templates[name] == nil {
                    do {
                        keep(try await read(name), as: name)
                    } catch {
                        print("Palmkeep: \(name).usdz unavailable, using the procedural model (\(error))")
                    }
                }
                await Sprites.load()
                ready = true
                // Nobody has to wait for this: a robot that's wanted before its turn is made then.
                Task { await prepare() }
            }
        }
        await loading?.value
    }

    /// As compiled for the headset (project.yml, "Small textures"), or as it is in the repository.
    private static func read(_ name: String) async throws -> Entity {
        if let compiled = Bundle.main.url(forResource: name, withExtension: "reality") {
            do { return try await Entity(contentsOf: compiled) } catch { print("Palmkeep: \(name).reality doesn't load: \(error)") }
        }
        return try await Entity(named: name, in: Bundle.main)
    }

    private static func keep(_ template: Entity, as name: String) {
        Halo.give(to: template, of: name)
        templates[name] = template
    }

    /// Both sides' colours on every robot, its clips cut, and the cards effects are played on: a bit at a time, while the film
    /// plays. The first board used to stop for them.
    private static func prepare() async {
        for name in ArtClips.table.keys.sorted() {
            for team in [Team.player, .enemy] {
                guard let robot = instance(name, team: team, shadows: false) else { continue }
                if !Puppet.isBuilt(name) { _ = Puppet(robot, name: name) }
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
        for sprite in Sprite.allCases {
            _ = Sprites.card(sprite, frame: 0)
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    #if DEBUG
    /// Test hook: register a template without touching the bundle.
    static func install(_ template: Entity, as name: String) { keep(template, as: name) }
    static func removeAll() { templates.removeAll(); tinted.removeAll() }
    #endif

    /// A fresh copy of a model, or nil if it isn't loaded (callers fall back to primitives).
    static func instance(_ name: String, shadows: Bool = true) -> Entity? {
        guard enabled, let template = templates[name] else { return nil }
        let copy = template.clone(recursive: true)
        if shadows { castShadows(copy) }
        return copy
    }

    /// A copy whose saturated colours (the robots' orange panels, red eyes, the buildings'
    /// accents) take the team's colour and glow a little: cyan for yours, red for theirs.
    static func instance(_ name: String, team: Team, shadows: Bool = true) -> Entity? {
        let key = "\(name)|\(team.rawValue)"
        if let template = tinted[key] {
            let copy = template.clone(recursive: true)
            if shadows { castShadows(copy) }
            return copy
        }
        guard let base = instance(name, shadows: false) else { return nil }
        tint(base, to: team.color)
        if ArtClips.table[name] != nil || ["Turret", "BallGoal", "BallBoard", "BallSled"].contains(name) { armour(base, of: team) }
        if team == .player && ["Core", "GunTower"].contains(name) { armour(base, tint: yourSteel) }
        tinted[key] = base
        let copy = base.clone(recursive: true)
        if shadows { castShadows(copy) }
        return copy
    }

    /// The armour of their robots and turrets: gunmetal, like their towers. Yours is as white as the file has it.
    static let enemyArmour = UIColor(red: 0.56, green: 0.53, blue: 0.56, alpha: 1)

    /// Your core and your towers: a grey between your white robots and their gunmetal, so a robot stands out in front of them.
    static let yourSteel = UIColor(red: 0.62, green: 0.65, blue: 0.7, alpha: 1)

    /// The crates their sniper builds with: nearly black. In white and gold they're a drop of yours, something to collect.
    static let enemyCrate = UIColor(red: 0.15, green: 0.14, blue: 0.16, alpha: 1)

    /// Puts a robot in its side's armour. Their lamps alone, a few pixels from your seat, don't tell the two apart.
    static func armour(_ entity: Entity, of team: Team) { armour(entity, tint: team == .enemy ? enemyArmour : .white) }

    static func armour(_ entity: Entity, tint: UIColor) {
        if var model = entity.components[ModelComponent.self] {
            model.materials = model.materials.map { material in
                // (The armour is what has a picture of its own; the lamps and panels are coloured.)
                guard var pbr = material as? PhysicallyBasedMaterial, pbr.baseColor.texture != nil, !isAccent(material) else { return material }
                pbr.baseColor.tint = tint
                return pbr
            }
            entity.components.set(model)
        }
        for child in entity.children { armour(child, tint: tint) }
    }

    /// One plain colour instead of a model's paint, its lamps aside.
    static func respray(_ entity: Entity, _ paint: UIColor) {
        if var model = entity.components[ModelComponent.self] {
            model.materials = model.materials.map { material in
                guard var pbr = material as? PhysicallyBasedMaterial, pbr.emissiveColor.texture == nil else { return material }
                pbr.baseColor = .init(tint: paint)
                return pbr
            }
            entity.components.set(model)
        }
        for child in entity.children { respray(child, paint) }
    }

    /// What a model wears, part by part: for putting on again what's about to be painted over.
    typealias Look = [(entity: Entity, model: ModelComponent)]

    static func look(of entity: Entity) -> Look {
        (entity.components[ModelComponent.self].map { [(entity, $0)] } ?? []) + entity.children.flatMap { look(of: $0) }
    }

    static func putOn(_ look: Look) {
        for (entity, model) in look { entity.components.set(model) }
    }

    /// A robot the moment it's hit: white all over.
    static func bleach(_ look: Look) {
        putOn(look.map { entity, model in
            var white = model
            white.materials = model.materials.map { _ in Models.glow(.white) }
            return (entity, white)
        })
    }

    /// What a robot's rank is on (`wearRank`): it stays gold, whatever the robot's colours.
    static let rankName = "rank"

    static func tint(_ entity: Entity, to color: UIColor) {
        // Saturated accents (panels, eyes, stripes) take the team colour. A model with none, like a
        // textured grey robot, gets a wash of it instead so you can still tell the sides apart.
        if recolor(entity, to: color) == 0 { wash(entity, with: color) }
    }

    /// How bright a lamp is: its colour all over, and on top of that, with its picture (tools/assets/lamps.py), white heat in the
    /// middle. (RealityKit adds a glowing colour and a glowing picture. With the armour's in the lamps' colour, all of it glowed.)
    static let lampHeat: Float = 4
    /// The light they throw on the armour round them.
    private static let spill: Float = 1.2
    private static let panelGlow: Float = 0.5

    /// A colour as paint on a model: purer, every channel squared. The renderer washes a bright one out (their red came out pink).
    static func paint(_ color: UIColor) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return UIColor(red: r * r, green: g * g, blue: b * b, alpha: a)
    }

    /// In a dark colour a lamp is out: no heat in it, no light on the armour round it.
    private static func isLit(_ paint: UIColor) -> Bool {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        paint.getRed(&r, green: &g, blue: &b, alpha: &a)
        return max(r, g, b) > 0.2
    }

    /// A lamp in that colour: white-hot in the middle with its picture, or the same all over without one.
    static func lamp(_ color: UIColor, _ picture: TextureResource?) -> any RealityKit.Material {
        guard let picture else { return Models.glow(Self.paint(color)) }
        var made = PhysicallyBasedMaterial()
        made.roughness = 0.4
        made.metallic = 0.0
        let paint = Self.paint(color)
        light(&made, paint, isLit(paint) ? .init(picture) : nil)
        return made
    }

    private static func light(_ lamp: inout PhysicallyBasedMaterial, _ paint: UIColor, _ picture: MaterialParameters.Texture?) {
        lamp.baseColor = .init(tint: paint)
        lamp.emissiveColor = .init(color: paint.dimmed(0.64), texture: picture)
        lamp.emissiveIntensity = lampHeat
    }

    /// A model's lamps, eyes and painted panels: the saturated colours in its file.
    static func isAccent(_ material: any RealityKit.Material) -> Bool {
        guard let pbr = material as? PhysicallyBasedMaterial else { return false }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        pbr.baseColor.tint.getRed(&r, green: &g, blue: &b, alpha: &a)
        let hi = max(r, g, b), lo = min(r, g, b)
        return hi > 0.2 && (hi - lo) / hi > 0.6
    }

    @discardableResult
    private static func recolor(_ entity: Entity, to color: UIColor) -> Int {
        guard entity.name != rankName else { return 0 }
        var count = 0
        let paint = Self.paint(color), isLit = Self.isLit(paint)
        if var model = entity.components[ModelComponent.self] {
            let halo = entity.components[Halo.self], glow = isLit ? halo?.picture(in: paint) : nil
            model.materials = model.materials.map { material in
                guard var pbr = material as? PhysicallyBasedMaterial else { return material }
                guard isAccent(material) else {
                    guard halo != nil, pbr.baseColor.texture != nil else { return material }
                    // (Never a colour of its own: that's added all over it.)
                    pbr.emissiveColor = .init(texture: glow.map { .init($0) })
                    pbr.emissiveIntensity = spill
                    return pbr
                }
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                pbr.baseColor.tint.getRed(&r, green: &g, blue: &b, alpha: &a)
                // An eye (pure red in the file, or one that's been tinted before) glows hard; a panel is paint, with a little light in it.
                if g < 0.05 && b < 0.05 || pbr.emissiveIntensity == lampHeat {
                    light(&pbr, paint, isLit ? pbr.emissiveColor.texture : nil)
                } else {
                    // Its picture, the shade in its corners, is where a lamp's is in the file.
                    pbr.baseColor = .init(tint: paint, texture: pbr.emissiveColor.texture ?? pbr.baseColor.texture)
                    pbr.emissiveColor = .init(color: paint)
                    pbr.emissiveIntensity = panelGlow
                }
                count += 1
                return pbr
            }
            entity.components.set(model)
        }
        for child in entity.children { count += recolor(child, to: color) }
        return count
    }

    private static func wash(_ entity: Entity, with color: UIColor) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        let mix = UIColor(red: 0.45 + r * 0.55, green: 0.45 + g * 0.55, blue: 0.45 + b * 0.55, alpha: 1)
        if var model = entity.components[ModelComponent.self] {
            model.materials = model.materials.map { material in
                guard var pbr = material as? PhysicallyBasedMaterial else { return material }
                pbr.baseColor.tint = mix
                pbr.emissiveColor = .init(color: color)
                pbr.emissiveIntensity = 0.12
                return pbr
            }
            entity.components.set(model)
        }
        for child in entity.children { wash(child, with: color) }
    }

    /// Shows a model's paint as it is, with no light on it: the scenery under the board has its light painted in, and
    /// your room's doesn't reach it. `tint` darkens it. `asRendered`: exactly Blender's colours, like the pictures it stands in front of.
    static func unlit(_ entity: Entity, tint: UIColor? = nil, asRendered: Bool = false) {
        if var model = entity.components[ModelComponent.self] {
            model.materials = model.materials.map { material in
                guard let pbr = material as? PhysicallyBasedMaterial else { return material }
                var flat = UnlitMaterial(applyPostProcessToneMap: !asRendered)
                flat.color = .init(tint: tint ?? pbr.baseColor.tint, texture: pbr.baseColor.texture)
                return flat
            }
            entity.components.set(model)
        }
        for child in entity.children { unlit(child, tint: tint, asRendered: asRendered) }
    }

    /// Grounding shadows make small models read as standing on the real table.
    static func castShadows(_ entity: Entity) {
        if entity.components.has(ModelComponent.self) {
            entity.components.set(GroundingShadowComponent(castsShadow: true))
        }
        for child in entity.children { castShadows(child) }
    }
}

/// The light a model's lamps throw on its armour: a grey picture (tools/assets/lamps.py) that `Art.tint` lays on it in their colour.
struct Halo: Component {
    let model: String
    let grey: UIImage

    /// The coloured ones, by model and colour.
    @MainActor private(set) static var made: [String: TextureResource] = [:]

    /// Every part of a model carries it, wherever it's hung later.
    @MainActor static func give(to entity: Entity, of model: String) {
        guard let grey = UIImage(named: "spill_\(model).png") else { return }
        func give(_ entity: Entity) {
            if entity.components.has(ModelComponent.self) { entity.components.set(Halo(model: model, grey: grey)) }
            entity.children.forEach(give)
        }
        give(entity)
    }

    @MainActor func picture(in paint: UIColor) -> TextureResource? {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        paint.getRed(&r, green: &g, blue: &b, alpha: &a)
        let key = "\(model) \(r) \(g) \(b)"
        if let known = Self.made[key] { return known }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let all = CGRect(origin: .zero, size: grey.size)
        let coloured = UIGraphicsImageRenderer(size: grey.size, format: format).image { context in
            paint.setFill()
            context.fill(all)
            grey.draw(in: all, blendMode: .multiply, alpha: 1)
        }
        Self.made[key] = coloured.cgImage.flatMap { try? TextureResource(image: $0, withName: key, options: .init(semantic: .color)) }
        return Self.made[key]
    }
}

/// Plays the clips of a skinned character (tools/assets/own_robots.py).
/// Each USDZ carries every clip end to end on one timeline; `ArtClips` says where each one sits,
/// and the trimmed clips are built once per model and shared by every copy.
@MainActor
final class Puppet {
    enum Clip: String, CaseIterable {
        case idle, walk, attack, held, fly, hit, die, rise, taunt, cheer
        /// The Foreman grabs, holds up and throws; the Architect welds one turret, or two.
        case grab, hoist, hurl, weld, twin
        /// The Trooper holds its fist out to yours.
        case bump
        /// Faster than it can walk; and for a match, waiting for the ball and sending it on its way.
        case run, ready, kick

        /// Clips that cycle; the rest play once.
        var loops: Bool {
            switch self {
            case .idle, .walk, .attack, .held, .fly, .cheer, .hoist, .weld, .twin, .bump, .run, .ready: return true
            case .hit, .die, .rise, .taunt, .grab, .hurl, .kick: return false
            }
        }
    }

    private struct Built {
        let resource: AnimationResource
        let length: Float
    }

    private static var library: [String: [Clip: Built]] = [:]
    /// Whether a model's clips are already trimmed.
    static func isBuilt(_ name: String) -> Bool { library[name] != nil }
    #if DEBUG
    static func forgetAll() { library.removeAll() }
    #endif

    /// The model's.
    let name: String
    /// The entity that carries the animation (the model's root, or the first descendant with one).
    private let target: Entity
    private let clips: [Clip: Built]
    private var controller: AnimationPlaybackController?
    private(set) var current: Clip?
    /// Time left on a one-shot clip. State clips wait for it, except the ones that must cut in.
    private(set) var busy: Float = 0
    private var paused = false
    /// The clip's own speed, and how fast the world it's in runs: slow motion slows the robots down with everything else.
    private var speed: Float = 1
    var tempo: Float = 1 {
        didSet { if tempo != oldValue { setSpeed(speed) } }
    }
    /// The whole world runs slower for a camera that needs seconds for a picture (`-demo motion`).
    #if DEBUG
    static var pace: Float = 1
    #else
    static let pace: Float = 1
    #endif
    private var paced = Puppet.pace
    /// The walk's ground speed at 1x (m/s at export size), when the importer measured one.
    let gait: Float?
    /// The same for its run, if it has one.
    let sprint: Float?
    /// What one of its joints carries (`carry`): where the robot's mesh is from there, and the joints from its root to that one.
    private var load: (thing: Entity, body: ModelEntity, base: Transform, joints: [Int], at: SIMD3<Float>)?

    /// Nil when the model has no animation (procedural fallbacks, a failed load).
    init?(_ model: Entity, name: String) {
        gait = ArtClips.gait[name].map { Float($0) }
        sprint = ArtClips.sprint[name].map { Float($0) }
        guard let table = ArtClips.table[name], let target = Puppet.animated(in: model) else {
            if ArtClips.table[name] != nil { print("Palmkeep: \(name) has no animation, using the static model") }
            return nil
        }
        if Puppet.library[name] == nil, let source = target.availableAnimations.first {
            var built: [Clip: Built] = [:]
            for clip in Clip.allCases {
                guard let range = table[clip.rawValue] else { continue }
                let view = AnimationView(source: source.definition, name: clip.rawValue,
                                         repeatMode: clip.loops ? .repeat : .none,
                                         fillMode: clip.loops ? [] : .forwards,
                                         trimStart: range.start, trimEnd: range.end)
                if let resource = try? AnimationResource.generate(with: view) {
                    built[clip] = Built(resource: resource, length: Float(range.end - range.start))
                }
            }
            Puppet.library[name] = built
            print("Palmkeep: \(name) clips \(built.count)/\(table.count)")
        }
        guard let clips = Puppet.library[name], !clips.isEmpty else { return nil }
        self.name = name
        self.target = target
        self.clips = clips
    }

    private static func animated(in entity: Entity) -> Entity? {
        if !entity.availableAnimations.isEmpty { return entity }
        for child in entity.children {
            if let found = animated(in: child) { return found }
        }
        return nil
    }

    func length(of clip: Clip) -> Float { clips[clip]?.length ?? 0 }
    func has(_ clip: Clip) -> Bool { clips[clip] != nil }

    /// Keeps a looping clip going. `cutIn` interrupts a one-shot (a hit can't delay a grab).
    func loop(_ clip: Clip, speed: Float = 1, cutIn: Bool = false) {
        if busy > 0 && !cutIn { return }
        if current == clip {
            if speed != self.speed { setSpeed(speed) }
            return
        }
        start(clip, speed: speed, blend: 0.18)
    }

    /// Plays a clip once; `hold` keeps its last frame (a death).
    func once(_ clip: Clip, speed: Float = 1, blend: TimeInterval = 0.1) {
        guard let built = clips[clip] else { return }
        start(clip, speed: speed, blend: blend)
        busy = built.length / max(speed, 0.01)
    }

    /// Starts a loop over on the beat of a shot (its clip fires as it starts). Unlike `once` it holds nothing up.
    func beat(_ clip: Clip, speed: Float = 1) {
        if busy <= 0 { start(clip, speed: speed, blend: 0.06) }
    }

    /// Changes the pace of the clip that's playing, and how long it still holds up the next one.
    func pace(_ speed: Float, busy left: Float) {
        setSpeed(speed)
        busy = left
    }

    private func setSpeed(_ new: Float) {
        speed = new
        // (One that's run out holds its last frame: leave it be.)
        if let controller, !controller.isComplete { controller.speed = speed * tempo * Self.pace }
    }

    private func start(_ clip: Clip, speed: Float, blend: TimeInterval) {
        guard let built = clips[clip] else { return }
        busy = 0
        current = clip
        let playing = target.playAnimation(built.resource, transitionDuration: Self.pace == 1 ? blend : 0, startsPaused: paused)
        playing.speed = speed * tempo * Self.pace
        self.speed = speed
        controller = playing
    }

    func tick(dt: Float) {
        if !paused { busy = max(0, busy - dt) }
        if paced != Self.pace {
            paced = Self.pace
            setSpeed(speed)
        }
        moveLoad()
    }

    /// Fixes something beside the model to one of its joints, `at` from it on the robot's own axes (at the model's size): from now on it
    /// goes where that goes, through every clip and from one into the next.
    func carry(_ thing: Entity, on joint: String, at: SIMD3<Float>) {
        guard let body = Puppet.skinned(in: target), let parent = thing.parent,
              let path = body.jointNames.first(where: { $0.hasSuffix("/" + joint) }) else { return }
        // A joint's name is the way to it: "root/Hips/Chest".
        let steps = path.split(separator: "/")
        let joints = steps.indices.compactMap { i in body.jointNames.firstIndex(of: steps[...i].joined(separator: "/")) }
        load = (thing, body, Transform(rotation: body.orientation(relativeTo: parent), translation: body.position(relativeTo: parent)), joints, at)
        moveLoad()
    }

    private func moveLoad() {
        guard let load else { return }
        let pose = load.body.jointTransforms
        var turn = load.base.rotation, spot = load.base.translation
        for joint in load.joints where joint < pose.count {
            spot += turn.act(pose[joint].translation)
            turn = turn * pose[joint].rotation
        }
        load.thing.orientation = turn
        load.thing.position = spot + turn.act(load.at)
    }

    /// The mesh with the skeleton in it.
    private static func skinned(in entity: Entity) -> ModelEntity? {
        if let model = entity as? ModelEntity, !model.jointNames.isEmpty { return model }
        for child in entity.children {
            if let found = skinned(in: child) { return found }
        }
        return nil
    }

    func setPaused(_ pause: Bool) {
        guard pause != paused else { return }
        paused = pause
        if pause { controller?.pause() } else { controller?.resume() }
    }
}

/// Named joints inside a model, posed relative to their rest pose.
///
/// Joint frames inside a USDZ can follow any convention (Blender writes Z-up frames under a
/// rotated root), so callers give rotations about the *model's* axes: x = right, y = up,
/// z = forward (toward whatever the model faces). Each joint converts those axes into its
/// parent's frame once, up front.
@MainActor
final class Rig {
    private struct Joint {
        let entity: Entity
        let rest: simd_quatf
        let restPosition: SIMD3<Float>
        let x: SIMD3<Float>
        let y: SIMD3<Float>
        let z: SIMD3<Float>
    }

    private var joints: [String: Joint] = [:]

    /// Returns nil when the model has none of the joints (procedural models).
    init?(_ model: Entity, joints names: [String]) {
        for name in names {
            guard let entity = model.findEntity(named: name), let parent = entity.parent else { continue }
            func axis(_ v: SIMD3<Float>) -> SIMD3<Float> {
                let a = parent.convert(direction: v, from: model)
                let length = simd_length(a)
                return length > 1e-6 ? a / length : v
            }
            joints[name] = Joint(entity: entity, rest: entity.orientation, restPosition: entity.position,
                                 x: axis(SIMD3<Float>(1, 0, 0)), y: axis(SIMD3<Float>(0, 1, 0)),
                                 z: axis(SIMD3<Float>(0, 0, 1)))
        }
        if joints.isEmpty { return nil }
    }

    func has(_ name: String) -> Bool { joints[name] != nil }

    /// Rotation from rest, in radians about the model's x, then y, then z axis.
    func pose(_ name: String, x: Float = 0, y: Float = 0, z: Float = 0) {
        guard let joint = joints[name] else { return }
        var q = joint.rest
        if x != 0 { q = simd_quatf(angle: x, axis: joint.x) * q }
        if y != 0 { q = simd_quatf(angle: y, axis: joint.y) * q }
        if z != 0 { q = simd_quatf(angle: z, axis: joint.z) * q }
        joint.entity.orientation = q
    }

    /// Moves a joint from its rest position by an offset in model space (meters).
    func shift(_ name: String, by offset: SIMD3<Float>) {
        guard let joint = joints[name] else { return }
        joint.entity.position = joint.restPosition + joint.x * offset.x + joint.y * offset.y + joint.z * offset.z
    }

    func orientation(of name: String) -> simd_quatf? { joints[name]?.entity.orientation }
}
