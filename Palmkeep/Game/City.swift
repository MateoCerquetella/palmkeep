import Foundation
import RealityKit
import UIKit
import simd

/// Neon City: what's round you while the launcher is open. Two ways to see it (Settings >
/// City behind the menu):
/// - All round you (the default): the city replaces your room and you stand on a rooftop.
/// - Through your walls: you stay in your real room, and every wall the headset finds becomes
///   a framed window looking out on the city from high up a tower.
/// You can fight out on that rooftop too (GameController+City).
/// Either way it's the same city, rendered in Blender from where you stand (tools/assets/render_city.py): what's far off is a
/// picture all round you, the nearest towers are models wearing a picture of themselves, so they shift as you move, and hover
/// cars fly between the two (tools/assets/own_roof.py, like the roof), over and under a train (tools/assets/own_train.py).
@MainActor
final class City {
    let root = Entity()
    /// The city itself: the picture, the nearest towers and the traffic. Through the walls it's a portal world,
    /// seen only through the windows.
    let world = Entity()
    /// The rooftop you stand on when the city is all round you, with your robots on it.
    let roof = Entity()
    /// The windows in your walls.
    let windows = Entity()
    /// What the puddles on the roof mirror: the city, turned over in `below`.
    let upside = Entity(), below = Entity()
    /// The nearest towers. (Through the walls there are none: up close to a window you'd see that they have no foot.)
    private(set) var near = Entity()
    /// The rings of traffic: each turns about you, at its own speed (rad/s).
    private(set) var traffic: [(ring: Entity, speed: Float)] = []
    /// The sky-train that crosses in front of you now and then, and how long ago it last set off (s).
    private(set) var train: Entity?
    var ride: Float = 0
    /// Whether you want to hear it (Settings > Sound effects). The rain and the wind are the app's own (UISounds).
    var audible = true
    /// No cars and no train: the headset has enough to do.
    var sparing = false {
        didSet {
            guard sparing != oldValue else { return }
            for lane in traffic { lane.ring.isEnabled = !sparing }
            train?.isEnabled = !sparing
        }
    }
    /// The painted city's red lamps, in sets that flash in turn, and how strong each is now (`Sprites.step`).
    private(set) var lamps: [(set: ModelEntity, step: Int)] = []
    let tyrant = Tyrant()
    /// Your robots on the roof, and how long each still stands still (s).
    private(set) var squad: [(robot: Entity, puppet: Puppet, patience: Float)] = []
    /// The city's own light: what the metal on the roof mirrors. And the same with a photo studio's lamps hung in it, for a fight out
    /// there: at night there's next to nothing for a board to mirror, and robots you command have to be seen.
    private let light = Entity(), fightLight = Entity()
    /// What a board stands on out here: a foot on the deck, a post as long as it takes, four arms under the slab. (The model is a
    /// tenth of its size: tools/assets/own_props.py.)
    private var stand: (foot: Entity, post: Entity, head: Entity)?
    /// You've won a fight out here: your robots cheer.
    var cheering = false
    /// What the lamps at the ends of your roof throw on it. Only round the menu: every real light costs heat, and where there's a limit on
    /// them (the simulator) these two took the board's own away.
    private var lamplight: [Entity] = []
    /// You're fighting out here: the city turns its lights down, so that what shines is the board.
    var keepsBack = false
    /// How much of its light it has now, and in what step that's shown.
    private(set) var glare: Float = 1
    private var glareStep = glareSteps
    static let fightGlare: Float = 0.45
    private static let glareSteps = 16
    /// What shines out there, and in what: the pictures, the nearest towers, the train, the cars' lamps, and all that in the puddles.
    private var shining: [(part: Entity, looks: [any RealityKit.Material])] = []
    /// Rain falls (CityView), and leaves rings on the puddles.
    var raining = false {
        didSet {
            guard !raining else { return }
            for ripple in ripples where ripple.ring.isEnabled { ripple.ring.isEnabled = false }
        }
    }
    private(set) var ripples: [(ring: ModelEntity, age: Float, step: Int)] = []
    private(set) var built = false
    private(set) var throughWalls = false
    private var age: Float = 0
    var subscription: EventSubscription?

    /// How high your eyes were when the city was painted (m).
    static let eye: Float = 1.4
    /// How far off the picture hangs (m).
    static let far: Float = 300

    /// A window in one of your walls: its centre, the way it faces (into the room), its size (m).
    struct Window: Equatable {
        var center: SIMD3<Float>
        var facing: SIMD3<Float>
        var width: Float
        var height: Float
    }

    /// Before any wall is found (or without permission to look): one wide window ahead of you,
    /// a backdrop round the menu.
    static let fallbackWindow = Window(center: SIMD3<Float>(0, 1.6, -2.8), facing: SIMD3<Float>(0, 0, 1), width: 3.2, height: 1.8)
    /// At most this many windows, the nearest walls first.
    static let maxWindows = 6

    init() {
        root.name = "city"
        world.name = "cityWorld"
        roof.name = "cityRoof"
        windows.name = "cityWindows"
        upside.name = "cityUpside"
        for part in [world, roof, windows, upside] { root.addChild(part) }
    }

    /// Round the menu: through your walls, or all round you.
    func show(throughWalls on: Bool) {
        throughWalls = on
        // As it was before anyone fought out here.
        root.transform = .identity
        root.components.remove(OpacityComponent.self)
        stand?.foot.removeFromParent()
        cheering = false
        tyrant.reset()
        for light in lamplight { light.isEnabled = true }
        if let rain = world.findEntity(named: "rain") {
            rain.isEnabled = true
            raining = true
        }
        if on {
            world.components.set(WorldComponent())
        } else {
            world.components.remove(WorldComponent.self)
        }
        roof.isEnabled = !on
        near.isEnabled = !on
        windows.isEnabled = on
        if on && windows.children.isEmpty { placeWindows([Self.fallbackWindow]) }
    }

    // MARK: A fight on the roof

    /// Round a fight: in `parent`, with your feet on the deck at `seat` and `yaw` ahead of you. It lights everything in there.
    func open(in parent: Entity, at seat: SIMD3<Float>, yaw: Float) {
        show(throughWalls: false)
        // (Rain would come down through the board.)
        world.findEntity(named: "rain")?.isEnabled = false
        raining = false
        for light in lamplight { light.isEnabled = false }
        root.transform = Transform(rotation: yawRotation(yaw), translation: seat)
        parent.addChild(root)
        if Self.studio != nil { parent.components.set(ImageBasedLightReceiverComponent(imageBasedLight: fightLight)) }
    }

    /// Stands `board` on the deck, its slab's underside `lift` under its own floor (board units). One that floats or tilts, or lies near
    /// the ground, needs no stand.
    func carry(_ board: Entity, lift: Float) {
        if stand == nil, let art = Art.instance("CityStand", team: .player, shadows: false),
           let post = Models.piece("StandPost", of: art), let head = Models.piece("StandHead", of: art) {
            for part in ["StandPost", "StandHead"] { art.findEntity(named: part)?.removeFromParent() }
            let foot = Entity()
            foot.name = "cityStand"
            for part in [art, post, head] { foot.addChild(part) }
            shine(foot)
            stand = (foot, post, head)
        }
        guard let stand else { return }
        let under = root.convert(position: SIMD3<Float>(0, -lift, 0), from: board)
        let up = root.convert(direction: SIMD3<Float>(0, 1, 0), from: board), ahead = root.convert(direction: SIMD3<Float>(0, 0, 1), from: board)
        // As big as the board is, and at least as high as its foot and its head together.
        let size = 10 * board.scale.x * min(1, Layout.halfWidth / Layout.defaultHalfWidth), high = under.y / size
        guard simd_normalize(up).y > 0.9999, high > 0.025 else {
            if stand.foot.parent != nil { stand.foot.removeFromParent() }
            return
        }
        let standing = Transform(scale: SIMD3<Float>(repeating: size), rotation: yawRotation(atan2(ahead.x, ahead.z)), translation: under.flat)
        if stand.foot.transform != standing { stand.foot.transform = standing }
        if stand.head.position.y != high {
            stand.head.position.y = high
            // From inside the foot's sleeve to inside the head's: the part is 10 mm of it.
            stand.post.position.y = 0.010
            stand.post.scale.y = (high - 0.019) / 0.010
        }
        if stand.foot.parent == nil { root.addChild(stand.foot) }
    }

    /// Where the windows go for these walls: one per wall big enough, centred on it at about eye
    /// height, framed in from its edges, facing you. None found: the window ahead of you.
    static func windowPlan(for walls: [WallSurface], from viewer: SIMD3<Float> = .zero) -> [Window] {
        func flat(_ v: SIMD3<Float>) -> SIMD3<Float> { SIMD3<Float>(v.x, 0, v.z) }
        var plan: [Window] = []
        for wall in walls.sorted(by: { simd_length(flat($0.center - viewer)) < simd_length(flat($1.center - viewer)) }) {
            let toYou = flat(viewer - wall.center)
            let distance = simd_length(toYou)
            guard distance > 0.4, distance < 12, simd_length(flat(wall.normal)) > 1e-3 else { continue }
            var facing = simd_normalize(flat(wall.normal))
            if simd_dot(facing, toYou) < 0 { facing = -facing }
            // A frame's width in from the wall's edges, no wider than a big picture window.
            let width = min(wall.width - 0.4, 3.2)
            let height = min(wall.height - 0.4, 1.7)
            guard width >= 0.6, height >= 0.6 else { continue }
            let bottom = wall.center.y - wall.height / 2 + 0.2 + height / 2
            let top = wall.center.y + wall.height / 2 - 0.2 - height / 2
            let y = min(max(1.45, bottom), top)
            let center = SIMD3<Float>(wall.center.x, y, wall.center.z) + facing * 0.01
            // The same wall found twice (or two pieces of one): one window.
            let overlaps = plan.contains { other in
                simd_dot(other.facing, facing) > 0.9 && abs(simd_dot(other.center - center, facing)) < 0.3
                    && simd_length(flat(other.center - center)) < (other.width + width) / 2
            }
            if overlaps { continue }
            plan.append(Window(center: center, facing: facing, width: width, height: height))
            if plan.count == maxWindows { break }
        }
        return plan.isEmpty ? [fallbackWindow] : plan
    }

    /// The windows, as planned: each a portal onto the city in a dark steel frame.
    func placeWindows(_ plan: [Window]) {
        while windows.children.count > plan.count { windows.children[windows.children.count - 1].removeFromParent() }
        while windows.children.count < plan.count { windows.addChild(makeWindow()) }
        for (frame, window) in zip(windows.children, plan) {
            frame.position = window.center
            frame.orientation = yawRotation(atan2(window.facing.x, window.facing.z))
            let w = window.width, h = window.height
            frame.findEntity(named: "pane")?.scale = SIMD3<Float>(w, h, 1)
            for (name, size, at) in [("top", SIMD2<Float>(w + 0.16, 0.08), SIMD2<Float>(0, h / 2 + 0.04)),
                                     ("bottom", SIMD2<Float>(w + 0.16, 0.08), SIMD2<Float>(0, -h / 2 - 0.04)),
                                     ("left", SIMD2<Float>(0.08, h), SIMD2<Float>(-w / 2 - 0.04, 0)),
                                     ("right", SIMD2<Float>(0.08, h), SIMD2<Float>(w / 2 + 0.04, 0))] {
                frame.findEntity(named: "frame-" + name)?.scale = SIMD3<Float>(size.x, size.y, 0.05)
                frame.findEntity(named: "frame-" + name)?.position = SIMD3<Float>(at.x, at.y, 0.02)
            }
        }
    }

    /// About twice a second (at 90 frames a second): new or moved walls get their windows.
    func follow(_ room: RoomWalls) {
        wallCheckIn -= 1
        guard wallCheckIn <= 0 else { return }
        wallCheckIn = 45
        guard room.version != wallsSeen else { return }
        wallsSeen = room.version
        placeWindows(Self.windowPlan(for: Array(room.walls.values)))
    }
    private var wallsSeen = -1
    private var wallCheckIn = 0

    /// The current windows (for the checks).
    var windowFrames: [Entity] { windows.children.map { $0 } }

    private func makeWindow() -> Entity {
        let frame = Entity()
        frame.name = "cityWindow"
        let pane = ModelEntity(mesh: .generatePlane(width: 1, height: 1), materials: [PortalMaterial()])
        pane.name = "pane"
        var portal = PortalComponent(target: world)
        // Nothing of the city pokes into your room.
        portal.clippingMode = .plane(.positiveZ)
        pane.components.set(portal)
        frame.addChild(pane)
        let steel = Models.metal(UIColor(red: 0.06, green: 0.065, blue: 0.08, alpha: 1), roughness: 0.4, metallic: 0.8)
        for name in ["top", "bottom", "left", "right"] {
            Models.add(frame, Models.box(1, 1, 1), steel, at: .zero).name = "frame-" + name
        }
        return frame
    }

    // MARK: Building it

    /// The picture all round you hangs on a box. Its walls reach this far up and down for each metre they're away, and every
    /// side is a hundredth bigger than it need be: they cross at the edges, so no gap shows.
    private static let up: Float = 0.92, down: Float = 0.62, spare: Float = 0.01
    /// The box's sides, a metre away: each one's picture, and its corners from the picture's bottom left, the way round.
    static let sides: [(picture: String, corners: [SIMD3<Float>])] = {
        let m = 1 + spare
        let walls = [("city-front", SIMD3<Float>(0, 0, -1)), ("city-right", SIMD3<Float>(1, 0, 0)),
                     ("city-back", SIMD3<Float>(0, 0, 1)), ("city-left", SIMD3<Float>(-1, 0, 0))].map { name, ahead in
            let right = simd_cross(ahead, SIMD3<Float>(0, 1, 0))
            func corner(_ x: Float, _ y: Float) -> SIMD3<Float> { ahead + right * x + SIMD3<Float>(0, y, 0) }
            return (name, [corner(-m, -down - spare), corner(m, -down - spare), corner(m, up + spare), corner(-m, up + spare)])
        }
        // Overhead, the foot of the picture meets the wall ahead; underfoot, its top does.
        return walls + [("city-up", [SIMD3(-m, up, -m), SIMD3(m, up, -m), SIMD3(m, up, m), SIMD3(-m, up, m)]),
                        ("city-down", [SIMD3(-m, -down, m), SIMD3(m, -down, m), SIMD3(m, -down, -m), SIMD3(-m, -down, -m)])]
    }()

    private(set) static var pictures: [String: TextureResource] = [:]
    private static var air: EnvironmentResource?, studio: EnvironmentResource?
    /// The train going by, from end to end: how loud it is where is in the file (tools/make_sounds.py), so it isn't quieter for being far off.
    static var rush: AudioFileResource?
    private static var loading: Task<Void, Never>?

    /// Reads the city's pictures, once. Safe to call many times; every caller waits for the same load.
    static func load() async {
        if loading == nil {
            loading = Task { @MainActor in
                await Art.preload()
                @MainActor func image(_ file: String) -> CGImage? {
                    let found = UIImage(named: file)?.cgImage
                    if found == nil { print("Palmkeep: \(file) missing") }
                    return found
                }
                @MainActor func read(_ name: String, _ file: String, _ semantic: TextureResource.Semantic) async {
                    guard let image = image(file) else { return }
                    pictures[name] = try? await TextureResource(image: image, withName: name, options: .init(semantic: semantic))
                }
                for side in sides { await read(side.picture, side.picture + ".jpg", .color) }
                await read("albedo", "roof_albedo.jpg", .color)
                await read("normal", "roof_normal.jpg", .normal)
                await read("rough", "roof_rough.jpg", .raw)
                for name in ["water", "damp", "ripple"] { await read(name, "roof_\(name).png", .raw) }
                await read("city-wet", "city-wet.jpg", .color)
                await read("beaten", "city-beaten.jpg", .color)
                await read("beaten-mask", "city-beaten-mask.png", .raw)
                @MainActor func sky(_ file: String) async -> EnvironmentResource? {
                    guard let image = image(file) else { return nil }
                    do { return try await EnvironmentResource(equirectangular: image, withName: file) } catch {
                        print("Palmkeep: \(file) lights nothing: \(error)")
                        return nil
                    }
                }
                air = await sky("city-light.jpg")
                studio = await sky("city-studio.jpg") ?? air
                rush = try? AudioFileResource.load(named: "trainPass.wav")
            }
        }
        await loading?.value
    }

    /// Puts the city together from what `load` has read (once).
    func build() {
        guard !built else { return }
        built = true
        for (lamp, air, exponent) in [(light, Self.air, Float(1.5)), (fightLight, Self.studio, 2.7)] {
            guard let air else { continue }
            var sky = ImageBasedLightComponent(source: .single(air), intensityExponent: exponent)
            sky.inheritsRotation = true
            lamp.components.set(sky)
            world.addChild(lamp)
        }
        for side in Self.sides { Self.hang(side, on: world) }
        if let towers = Art.instance("CityNear", shadows: false) {
            Art.unlit(towers, asRendered: true)
            towers.position.y = Self.eye
            near = towers
            world.addChild(near)
        }
        buildLights()
        tyrant.build(Self.pictures["beaten"], mask: Self.pictures["beaten-mask"])
        world.addChild(tyrant.root)
        buildTraffic()
        buildTrain()
        buildRoof()
        for part in [world, below] { gather(part) }
    }

    /// Everything that shines by itself, but for what has a rhythm of its own (their tyrant, the red lamps) and the lamps on your roof.
    private func gather(_ entity: Entity) {
        guard entity !== tyrant.root, !entity.name.contains("PropStreetLamp"), !lamps.contains(where: { $0.set === entity }) else { return }
        if let model = entity.components[ModelComponent.self], model.materials.contains(where: { $0 is UnlitMaterial }) {
            shining.append((entity, model.materials))
        }
        for child in entity.children { gather(child) }
    }

    /// Two seconds down, or back up.
    private func dim(dt: Float) {
        let goal = keepsBack ? Self.fightGlare : 1
        guard glare != goal else { return }
        glare = goal < glare ? max(goal, glare - 0.3 * dt) : min(goal, glare + 0.3 * dt)
        let step = Int((glare * Float(Self.glareSteps)).rounded())
        guard step != glareStep else { return }
        glareStep = step
        // (A picture's numbers aren't light: half of that is 0.73 of them.)
        let share = CGFloat(pow(Float(step) / Float(Self.glareSteps), 1 / 2.2))
        for (part, looks) in shining {
            part.components[ModelComponent.self]?.materials = looks.map { look in
                guard var paint = look as? UnlitMaterial else { return look }
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                paint.color.tint.getRed(&r, green: &g, blue: &b, alpha: &a)
                paint.color.tint = UIColor(red: r * share, green: g * share, blue: b * share, alpha: a)
                return paint
            }
        }
    }

    /// One side of the picture, as far off as it hangs.
    private static func hang(_ side: (picture: String, corners: [SIMD3<Float>]), on parent: Entity) {
        // Before its picture (or without it): the colour of the haze.
        var paint = UnlitMaterial(applyPostProcessToneMap: false)
        paint.color = .init(tint: UIColor(red: 0.12, green: 0.05, blue: 0.2, alpha: 1))
        if let picture = pictures[side.picture] { paint.color = .init(tint: .white, texture: .init(picture)) }
        Models.add(parent, sheet(side.corners), paint, at: SIMD3<Float>(0, eye, 0), scale: SIMD3<Float>(repeating: far)).name = side.picture
    }

    /// Where things are in the pictures: degrees to the right of straight ahead, and up. The lamps on the masts, as
    /// tools/assets/own_roof.py finds them.
    static let lampSpots: [SIMD2<Float>] = [
        SIMD2(-168.5, 27.3), SIMD2(-159.7, 31.8), SIMD2(-128.6, 18.6), SIMD2(-119.1, 28.8), SIMD2(-110.9, 25.7), SIMD2(-90.2, 25.5),
        SIMD2(-85.1, 26.9), SIMD2(-76.4, 24.4), SIMD2(-54.7, 22.1), SIMD2(-51.1, 18.4), SIMD2(-41.8, 9.2), SIMD2(-16.8, 10.5),
        SIMD2(-13.1, 15.5), SIMD2(-4.5, 14.9), SIMD2(-2.9, 12.7), SIMD2(11.7, 12.6), SIMD2(17.9, 8.3), SIMD2(73.2, 23.6),
        SIMD2(80.5, 24.2), SIMD2(87.9, 20.3), SIMD2(91.7, 23.5), SIMD2(103.8, 22.2), SIMD2(108.0, 26.8), SIMD2(118.1, 23.8),
        SIMD2(162.5, 21.4),
    ]
    /// The tips of his horns and of the spikes on his shoulders. He's taller than any mast: he has lamps too, all at once.
    static let hornSpots: [SIMD2<Float>] = [SIMD2(22.8, 17.4), SIMD2(25.7, 18.9), SIMD2(30.7, 18.7), SIMD2(34.9, 21.0), SIMD2(37.8, 20.6), SIMD2(47.9, 17.3)]
    static let ruby = UIColor(red: 1, green: 0.15, blue: 0.09, alpha: 1)
    /// Seconds from one flash of a lamp to the next.
    private static let flash: Float = 2.7

    /// What moves in the painted city: the lamps on the masts flash, a third of them at a time, then the ones on their tyrant.
    private func buildLights() {
        guard let out = Sprites.material(.glow, tint: Self.ruby, step: 0) else { return }
        // Just this side of the picture.
        let off = Self.far * 0.97
        let thirds = (0..<3).map { third in stride(from: third, to: Self.lampSpots.count, by: 3).map { Self.lampSpots[$0] } }
        for spots in thirds + [Self.hornSpots] {
            var d = MeshDescriptor(name: "cityLamps")
            var corners: [SIMD3<Float>] = [], across: [SIMD2<Float>] = [], faces: [UInt32] = []
            for spot in spots {
                let ahead = Self.toward(spot.x, up: spot.y), side = simd_normalize(simd_cross(ahead, SIMD3<Float>(0, 1, 0)))
                let up = simd_cross(side, ahead), first = UInt32(corners.count)
                for (x, y) in [(Float(0), Float(0)), (1, 0), (1, 1), (0, 1)] {
                    corners.append((ahead + (side * (x - 0.5) + up * (y - 0.5)) * 0.03) * off)
                    across.append(SIMD2(x, y))
                }
                faces += [0, 1, 2, 0, 2, 3].map { first + $0 }
            }
            d.positions = MeshBuffers.Positions(corners)
            d.textureCoordinates = MeshBuffers.TextureCoordinates(across)
            d.primitives = .triangles(faces)
            guard let mesh = try? MeshResource.generate(from: [d]) else { continue }
            lamps.append((Models.add(world, mesh, out, at: SIMD3<Float>(0, Self.eye, 0)), 0))
        }
    }

    /// A picture stretched between four corners.
    static func sheet(_ corners: [SIMD3<Float>]) -> MeshResource {
        var d = MeshDescriptor(name: "citySide")
        d.positions = MeshBuffers.Positions(corners)
        d.textureCoordinates = MeshBuffers.TextureCoordinates([SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)])
        d.primitives = .triangles([0, 1, 2, 0, 2, 3])
        return (try? MeshResource.generate(from: [d])) ?? .generatePlane(width: 1, height: 1)
    }

    /// Four rings of hover cars: one just under your roof's edge, the others between the nearest towers and the picture.
    /// They follow the way their cars face: 1 to your right, seen from the middle.
    private func buildTraffic() {
        guard let all = Art.instance("CityTraffic", shadows: false) else { return }
        for (name, height, way, pace) in [("Close", Float(-6.5), Float(1), Float(0.085)), ("Low", -14, 1, 0.07), ("High", -3.5, -1, 0.06), ("Top", 8, 1, 0.05)] {
            let ring = Entity()
            ring.name = "traffic" + name
            ring.position.y = Self.eye + height
            for part in ["", "Heads", "Tails"] {
                guard let piece = Models.piece(name + part, of: all) else { continue }
                if part.isEmpty {
                    shine(piece)
                } else if let glow = Sprites.material(.glow, tint: part == "Heads" ? UIColor(red: 1, green: 0.93, blue: 0.82, alpha: 1) : UIColor(red: 1, green: 0.13, blue: 0.1, alpha: 1), step: Sprites.step(1)) {
                    Self.each(piece) { $0.materials = $0.materials.map { _ in glow } }
                } else {
                    continue
                }
                ring.addChild(piece)
            }
            ring.orientation = yawRotation(Float(traffic.count) * 1.1)
            world.addChild(ring)
            traffic.append((ring, -way * pace))
        }
    }

    /// Where the train runs (m): how far ahead of you and how far under your eyes the top of its viaduct is (tools/assets/own_train.py has
    /// them too), and from where to where along it: behind the tall tower on your left, and behind the red one on your right.
    static let rail = (ahead: Float(62), under: Float(9)), run = (from: Float(-105), to: Float(113))
    /// How fast it goes (m/s), and how often one comes by (s).
    static let trainPace: Float = 17, trainEvery: Float = 42

    /// The viaduct stands with the nearest towers, and like them it's nothing to look out on through a wall.
    private func buildTrain() {
        guard let all = Art.instance("SkyTrain", shadows: false) else { return }
        Art.unlit(all, asRendered: true)
        if let track = Models.piece("Track", of: all) { near.addChild(track) }
        guard let cars = Models.piece("Train", of: all) else { return }
        cars.components.set(SpatialAudioComponent(gain: -8, distanceAttenuation: .rolloff(factor: 0)))
        // What its lamps do to the air: white ahead, red behind.
        for (x, tint, size) in [(Float(33), UIColor(red: 1, green: 0.88, blue: 0.7, alpha: 1), Float(5)), (-33, Self.ruby, 4)] {
            guard let glow = Sprites.material(.glow, tint: tint, step: Sprites.step(0.8)) else { continue }
            Models.add(cars, .generatePlane(width: size, height: size), glow, at: SIMD3<Float>(x, 1.05, 1.3))
        }
        near.addChild(cars)
        train = cars
        // The first one comes soon after you do.
        ride = Self.trainEvery - 5
        moveTrain(dt: 0, still: false)
    }

    /// Off it goes, and once it's out of sight it's back where it came from: the next one.
    private func moveTrain(dt: Float, still: Bool) {
        guard let train else { return }
        ride += dt
        if ride >= Self.trainEvery {
            ride -= Self.trainEvery
            if audible, !sparing, let rush = Self.rush { train.playAudio(rush) }
        }
        let x = Self.run.from + ride * Self.trainPace
        // (With Reduce Motion it stands there, waiting for the light.)
        let place = SIMD3<Float>(still ? 20 : x < Self.run.to ? x : Self.run.from, -Self.rail.under, -Self.rail.ahead)
        if train.position != place { train.position = place }
    }

    /// Your rooftop: a steel landing deck with last night's rain on it, what stands at the back of it, and three of your robots.
    private func buildRoof() {
        if let deck = Art.instance("CityRoof", shadows: false) {
            roof.addChild(deck)
            if let sheet = deck.findEntity(named: "RoofWater") {
                if let water = Self.pictures["water"] { flood(sheet, water) } else { sheet.removeFromParent() }
            }
            if let sheet = deck.findEntity(named: "RoofDamp") {
                if let damp = Self.pictures["damp"] {
                    let paint = Self.film(.black, 0.55, damp)
                    Self.each(sheet) { $0.materials = [paint] }
                } else {
                    sheet.removeFromParent()
                }
            }
            Self.each(deck) { model in model.materials = model.materials.map(Self.steel) }
            shine(deck)
        } else {
            Models.add(roof, Models.box(1, 1, 1), Models.metal(Palette.deck, roughness: 0.4, metallic: 0.8), at: SIMD3<Float>(0, -0.15, 0), scale: SIMD3<Float>(18, 0.3, 8))
        }
        // The moon, low on your left: it shines across the deck.
        let moon = Entity()
        moon.components.set(DirectionalLightComponent(color: UIColor(red: 1, green: 0.7, blue: 0.48, alpha: 1), intensity: 1400))
        moon.look(at: .zero, from: Self.toward(-33, up: 17), relativeTo: nil)
        roof.addChild(moon)
        // The city's own glow on what stands with its back to the moon.
        let glow = Entity()
        glow.components.set(DirectionalLightComponent(color: UIColor(red: 0.62, green: 0.5, blue: 1, alpha: 1), intensity: 450))
        glow.look(at: .zero, from: Self.toward(140, up: 38), relativeTo: nil)
        roof.addChild(glow)

        // You face -Z: x to your right, z behind you.
        for (name, x, z, size, wide, turn) in [("PropAirCon", Float(1.5), Float(3.2), Float(1.0), false, Float(0.1)), ("PropAirCon", 2.9, 3.3, 0.9, false, -0.15),
                                               ("PropPipes", -1.6, 3.5, 2.4, true, 0), ("PropAntenna", -3.6, 3.0, 2.8, false, 0.6),
                                               ("PropStreetLamp", 7.4, 0.4, 2.7, false, 1.45), ("PropStreetLamp", -7.8, 1.0, 2.7, false, -1.45)] {
            guard let prop = Art.instance(name, shadows: false) else { continue }
            if wide { fit(prop, width: size) } else { fit(prop, height: size) }
            prop.position = SIMD3<Float>(x, 0, z)
            prop.orientation = yawRotation(.pi + turn)
            shine(prop)
            roof.addChild(prop)
            if name == "PropStreetLamp" { turnOn(prop) }
        }
        // As big as life, off to the sides of the menu, looking out over the edge or at you.
        for (card, x, y, z, size, turn) in [(CardKind.troopers, Float(-3.0), Float(0), Float(-2.9), Float(1.85), Float(0.75)),
                                            (.mech, 5.3, 0, -1.9, 3.3, -0.85), (.drones, -5.6, 2.1, -0.6, 0.75, 1.2)] {
            let unit = Models.unit(card, team: .player)
            guard let puppet = unit.puppet else { continue }
            fit(unit.root, height: size)
            unit.root.position = SIMD3<Float>(x, y, z)
            unit.root.orientation = yawRotation(turn)
            shine(unit.root)
            roof.addChild(unit.root)
            squad.append((unit.root, puppet, 4 + Float(squad.count) * 5))
        }
    }

    /// A lamp at an end of the deck, and what it does: its light falls where it looks, it glows in the wet air, and the puddles mirror it.
    private func turnOn(_ post: Entity) {
        let warm = UIColor(red: 1, green: 0.74, blue: 0.42, alpha: 1), ahead = post.orientation.act(SIMD3<Float>(0, 0, 1))
        // (As high as its head is, and as steep as that looks down: tools/assets/own_city.py.)
        let head = post.position + ahead * 0.52 + SIMD3<Float>(0, 2.4, 0)
        let light = Entity()
        light.components.set(SpotLightComponent(color: warm, intensity: 30_000, innerAngleInDegrees: 25, outerAngleInDegrees: 58, attenuationRadius: 8))
        light.look(at: post.position + ahead * 3.2, from: head, relativeTo: nil)
        roof.addChild(light)
        lamplight.append(light)
        // Clear of the front of its hood: a picture that turns to you would cut through it.
        let haze = Models.facing(.glow, warm, across: 2.6, strength: 0.6)
        haze.position = head + ahead * 0.36
        roof.addChild(haze)

        let twin = post.clone(recursive: true)
        // There's no light down there: it has its own painted on.
        Self.each(twin) { model in
            model.materials = model.materials.map { material in
                guard let pbr = material as? PhysicallyBasedMaterial else { return material }
                var paint = UnlitMaterial(applyPostProcessToneMap: false)
                let picture = pbr.emissiveColor.texture
                paint.color = .init(tint: picture == nil ? pbr.emissiveColor.color : .white, texture: picture)
                paint.faceCulling = .none
                return paint
            }
        }
        below.addChild(twin)
    }

    /// A colour as thick as a picture says.
    private static func film(_ color: UIColor, _ most: Float, _ picture: TextureResource) -> UnlitMaterial {
        var paint = UnlitMaterial(applyPostProcessToneMap: false)
        paint.color = .init(tint: color)
        paint.blending = .transparent(opacity: .init(scale: most, texture: .init(picture)))
        return paint
    }

    /// Makes the sheet of water mirror the city: it's a hole in the deck, cut to the outline of the puddles, with the city upside down
    /// under it. (A metal that mirrors would show your own room out here: the city has no light it could give it.)
    private func flood(_ sheet: Entity, _ water: TextureResource) {
        // The water itself, `water` thick: at its shore nothing shows through. It hangs in there with the city, a hair under the hole. Out
        // here the headset couldn't tell the two apart from where you stand, and one would come through the other in stripes.
        let film = sheet.clone(recursive: true)
        film.name = "RoofFilm"
        let paint = Self.film(UIColor(red: 0.09, green: 0.085, blue: 0.11, alpha: 1), 1, water)
        Self.each(film) { $0.materials = $0.materials.map { _ in paint } }
        sheet.parent?.addChild(film)
        upside.addChild(film, preservingWorldTransform: true)
        film.setPosition(film.position(relativeTo: root) - SIMD3<Float>(0, 0.001, 0), relativeTo: root)

        upside.components.set(WorldComponent())
        below.scale = SIMD3<Float>(1, -1, 1)
        upside.addChild(below)
        for side in Self.sides where side.picture != "city-down" {
            // Straight ahead you'd see nothing in them but the sky over the towers. There the lights are drawn out toward you, as on any wet road.
            Self.hang(side.picture == "city-front" && Self.pictures["city-wet"] != nil ? ("city-wet", side.corners) : side, on: below)
        }
        if let towers = Art.instance("CityNear", shadows: false) {
            Art.unlit(towers, asRendered: true)
            towers.position.y = Self.eye
            below.addChild(towers)
        }
        if let dark = tyrant.twin() { below.addChild(dark) }
        // Turned over, what was the front of a face is its back.
        Self.each(below) { model in
            model.materials = model.materials.map { material in
                guard var paint = material as? UnlitMaterial else { return material }
                paint.faceCulling = .none
                return paint
            }
        }
        func open(_ entity: Entity) {
            if entity.components.has(ModelComponent.self) {
                entity.components[ModelComponent.self]?.materials = [PortalMaterial()]
                entity.components.set(PortalComponent(target: upside))
            }
            for child in entity.children { open(child) }
        }
        open(sheet)

        guard let rings = Self.pictures["ripple"] else { return }
        Self.rippleLooks = (0...5).map { Self.film(UIColor(red: 0.8, green: 0.76, blue: 1, alpha: 1), 0.09 * Float($0), rings) }
        for k in 0..<5 {
            let ring = Models.add(roof, Self.ripple, Self.rippleLooks[5], at: .zero)
            ring.name = "ripple"
            ring.isEnabled = false
            ripples.append((ring, -0.2 * Float(k), 0))
        }
    }

    /// A drop's rings, a metre from their middle, and the look of them as they fade.
    private static let ripple = sheet([SIMD3(-1, 0, 1), SIMD3(1, 0, 1), SIMD3(1, 0, -1), SIMD3(-1, 0, -1)])
    private static var rippleLooks: [UnlitMaterial] = []
    /// Where there's water all round a drop (right, back), on the side you face.
    static let drops: [SIMD2<Float>] = [
        SIMD2(3.73, -3.49), SIMD2(4.38, -3.28), SIMD2(3.96, -3.25), SIMD2(1.74, -3.21), SIMD2(2.11, -3.20), SIMD2(0.34, -3.20), SIMD2(-0.04, -3.14),
        SIMD2(3.75, -2.98), SIMD2(0.71, -2.96), SIMD2(4.10, -2.90), SIMD2(-0.30, -2.88), SIMD2(1.62, -2.88), SIMD2(0.04, -2.76), SIMD2(1.97, -2.75),
        SIMD2(4.40, -2.73), SIMD2(-2.77, -2.73), SIMD2(1.04, -2.68), SIMD2(0.38, -2.61), SIMD2(1.40, -2.61), SIMD2(0.72, -2.54), SIMD2(-1.73, -2.51),
        SIMD2(1.71, -2.49), SIMD2(2.57, -2.43), SIMD2(-2.55, -2.43), SIMD2(0.10, -2.43), SIMD2(-2.19, -2.35), SIMD2(3.32, -2.34), SIMD2(2.89, -2.31),
        SIMD2(1.96, -2.19), SIMD2(0.78, -2.19), SIMD2(1.54, -2.16), SIMD2(0.34, -2.16), SIMD2(2.34, -2.12), SIMD2(1.21, -2.07),
    ]

    /// Each ring widens, thins out, and is the next drop's.
    private func rain(dt: Float) {
        for i in ripples.indices {
            ripples[i].age += dt
            let ring = ripples[i].ring
            guard ripples[i].age >= 0 else { continue }
            let k = ripples[i].age / 0.7
            guard k < 1 else {
                ring.isEnabled = false
                ripples[i].age = -Float.random(in: 0...0.6)
                continue
            }
            if !ring.isEnabled {
                let spot = Self.drops.randomElement() ?? .zero
                ring.position = SIMD3<Float>(spot.x + Float.random(in: -0.03...0.03), 0.009, spot.y + Float.random(in: -0.03...0.03))
                ring.isEnabled = true
            }
            ring.scale = SIMD3<Float>(repeating: 0.012 + 0.088 * k.squareRoot())
            let step = Int((5 * (1 - k)).rounded(.up))
            if step != ripples[i].step {
                ripples[i].step = step
                ring.model?.materials = [Self.rippleLooks[step]]
            }
        }
    }

    /// Somewhere a metre off: degrees to the right of straight ahead, and up.
    static func toward(_ right: Float, up: Float) -> SIMD3<Float> {
        let a = right * .pi / 180, e = up * .pi / 180
        return SIMD3<Float>(sin(a) * cos(e), sin(e), -cos(a) * cos(e))
    }

    /// The deck's metals come from the file with a colour and a shine of their own; the steel they're all cut from is laid over that.
    /// (0.46: how rough that steel is on average, tools/assets/own_roof.py.) The lamps, the painted stripes and the water stay as they are.
    private static func steel(_ material: any RealityKit.Material) -> any RealityKit.Material {
        guard var pbr = material as? PhysicallyBasedMaterial, !Art.isAccent(material), case .opaque = pbr.blending,
              let albedo = pictures["albedo"], let normal = pictures["normal"], let rough = pictures["rough"] else { return material }
        pbr.baseColor = .init(tint: pbr.baseColor.tint, texture: .init(albedo))
        pbr.normal = .init(texture: .init(normal))
        pbr.roughness = .init(scale: pbr.roughness.scale / 0.46, texture: .init(rough))
        return pbr
    }

    /// Lit by the city instead of your room.
    private func shine(_ entity: Entity) {
        guard Self.air != nil else { return }
        if entity.components.has(ModelComponent.self) { entity.components.set(ImageBasedLightReceiverComponent(imageBasedLight: light)) }
        for child in entity.children { shine(child) }
    }

    private static func each(_ entity: Entity, _ change: (inout ModelComponent) -> Void) {
        if var model = entity.components[ModelComponent.self] {
            change(&model)
            entity.components.set(model)
        }
        for child in entity.children { each(child, change) }
    }

    /// The cars fly, your robots shift their weight.
    func update(dt: Float) {
        age += dt
        let still = UIAccessibility.isReduceMotionEnabled
        if !still {
            for lane in traffic { lane.ring.orientation = yawRotation(lane.speed * dt) * lane.ring.orientation }
        }
        moveTrain(dt: still ? 0 : dt, still: still)
        dim(dt: dt)
        if raining, !still { rain(dt: dt) }
        tyrant.update(dt: dt, still: still)
        for k in lamps.indices {
            // On at once, then it dies away.
            let t = (age / Self.flash + Float(k) / Float(lamps.count)).truncatingRemainder(dividingBy: 1)
            let step = Sprites.step(still ? 0.4 : t < 0.03 ? t / 0.03 : max(0, 1 - (t - 0.03) / 0.2))
            guard step != lamps[k].step, let look = Sprites.material(.glow, tint: Self.ruby, step: step) else { continue }
            lamps[k].step = step
            lamps[k].set.model?.materials = [look]
        }
        guard !throughWalls else { return }
        for i in squad.indices {
            let puppet = squad[i].puppet
            puppet.tick(dt: dt)
            guard puppet.busy <= 0 else { continue }
            if cheering {
                puppet.loop(.cheer)
                continue
            }
            squad[i].patience -= dt
            if squad[i].patience <= 0 {
                squad[i].patience = Float.random(in: 11...20)
                puppet.once(.taunt, blend: 0.3)
            } else {
                puppet.loop(.idle)
            }
        }
    }

    /// Scales a model so its height (or width) is `height` (or `width`) metres.
    private func fit(_ entity: Entity, height: Float? = nil, width: Float? = nil) {
        let b = entity.visualBounds(relativeTo: nil)
        let size = b.max - b.min
        if let height, size.y > 1e-4 { entity.scale *= height / size.y }
        if let width, max(size.x, size.z) > 1e-4 { entity.scale *= width / max(size.x, size.z) }
    }
}
