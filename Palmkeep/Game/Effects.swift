import Foundation
import RealityKit
import UIKit
import simd

/// Explosions, smoke, sparks, beams and scrap. Everything lives under `root`, which sits on the board, so positions are
/// board-local. Fire, smoke and light are pictures (`Sprites`) on cards; sparks and scrap are small solid pieces.
@MainActor
final class Effects {
    let root: Entity
    /// Your eyes, in the board's own space: what the cards turn to.
    var eye = SIMD3<Float>(0, 0.55, 0.8)

    /// How a card stands: turned to your eyes, on its foot and turning about it, lying on the deck, or stretched along a line
    /// and turned to your eyes about that.
    private enum Stance: Equatable { case facing, upright, flat, along(SIMD3<Float>) }

    /// What a card shows.
    private struct Picture {
        let sprite: Sprite
        let tint: UIColor
        let stance: Stance
        let roll: Float
        let frames: ClosedRange<Int>
        /// Frames a second, jumping about (electricity). At 0 they play through once.
        let flicker: Float
        /// How strong it is at first and at the end, 0 to 1.
        let strength: SIMD2<Float>
        /// What's on the card now.
        var frame: Int
        var step: Int
    }

    private struct Live {
        let entity: Entity
        var age: Float = 0
        let life: Float
        var velocity: SIMD3<Float>
        let gravity: Float
        let scaleFrom: SIMD3<Float>
        let scaleTo: SIMD3<Float>
        /// Goes see-through at the end. (Cards fade by themselves.)
        var fade = false
        /// The share of its life before it starts to fade, or to shrink.
        var hold: Float = 0
        var spin: Float = 0
        /// Bounces on what's under it (`ground`) instead of falling through. This is what's under where it started: the floor
        /// it's on is still there when it slides in under your table.
        var floor: Float?
        /// The opacity last written, so it's only set again when it visibly changes.
        var opacity: Float = 1
        var picture: Picture?
        /// A fallen robot's clip.
        var clip: Puppet?
        /// There however much else is going on.
        var isNeeded = false
    }

    private var live: [Live] = []
    /// Spent pieces, parked disabled under `root` and handed out again by mesh, and spent cards.
    private var pool: [ObjectIdentifier: [ModelEntity]] = [:]
    private var cards: [ModelEntity] = []
    private var pooled: Set<ObjectIdentifier> = []
    private var parked = 0
    /// Keeps the scene light when a lot happens at once. Trails only get two thirds of it: there's always room for a blast.
    var budget = Tuning.effectsAtOnce
    /// How high whatever is under a point is: the deck, unless you know better.
    var ground: (SIMD3<Float>) -> Float = { _ in 0 }
    /// The colour an explosion takes from the air you see it through.
    var air = UIColor.white
    /// Out on the rooftop smoke and dust have only the city to light them. (As grey as they are in your room, they were the brightest
    /// thing there.)
    var atNight = false
    private static let nightSmoke = UIColor(red: 0.30, green: 0.22, blue: 0.38, alpha: 1)

    /// What's to happen in a moment, in the effects' own time (slow motion slows it too).
    private var waiting: [(left: Float, act: @MainActor () -> Void)] = []

    /// The light a big blast throws on everything round it. One at a time: the last.
    let flare = Entity()
    private var flash: (left: Float, length: Float, power: Float, color: UIColor) = (0, 1, 0, .white)

    init() {
        root = Entity()
        root.name = "effects"
        flare.name = "flare"
        flare.isEnabled = false
        root.addChild(flare)
    }

    var count: Int { live.count }

    /// `tempo`: how much slower than the clock on the wall `dt` runs.
    func update(dt: Float, tempo: Float = 1) {
        if !waiting.isEmpty {
            for i in waiting.indices { waiting[i].left -= dt }
            let due = waiting.filter { $0.left <= 0 }
            waiting.removeAll { $0.left <= 0 }
            Profile.measure("what was due") { due.forEach { $0.act() } }
        }
        if flash.left > 0 {
            flash.left -= dt
            shine()
        }
        var i = live.count - 1
        while i >= 0 {
            live[i].age += dt
            let item = live[i]
            item.clip?.tempo = tempo
            item.clip?.tick(dt: dt)
            if item.age >= item.life {
                retire(item)
                live.remove(at: i)
            } else {
                live[i].velocity.y -= item.gravity * dt
                var p = item.entity.position + live[i].velocity * dt
                if let floor = item.floor {
                    let was = item.entity.position.y, here = ground(p)
                    let stop = was >= here ? here : floor
                    if p.y < stop + 0.001, was >= stop {
                        p.y = stop + 0.001
                        live[i].velocity = SIMD3<Float>(live[i].velocity.x * 0.4, -live[i].velocity.y * 0.25, live[i].velocity.z * 0.4)
                    }
                }
                item.entity.position = p
                let k = item.age / item.life
                if item.picture != nil {
                    // Everything here bursts: fast at first, then slower.
                    item.entity.scale = lerp(item.scaleFrom, item.scaleTo, 1 - (1 - k) * (1 - k))
                    play(i, k)
                } else {
                    // Solid bits hold their size, then shrink away.
                    let grow = !item.fade && item.hold > 0 ? max(0, (k - item.hold) / (1 - item.hold)) : k
                    item.entity.scale = lerp(item.scaleFrom, item.scaleTo, grow)
                }
                if item.spin != 0 {
                    item.entity.orientation = simd_quatf(angle: item.spin * item.age, axis: simd_normalize(SIMD3<Float>(1, 0.6, 0.3)))
                }
                if item.fade {
                    let opacity = max(0, k <= item.hold ? 1 : 1 - (k - item.hold) / (1 - item.hold))
                    if abs(opacity - item.opacity) > 0.04 || (opacity == 0 && item.opacity != 0) {
                        item.entity.components.set(OpacityComponent(opacity: opacity))
                        live[i].opacity = opacity
                    }
                }
            }
            i -= 1
        }
    }

    /// Turns a card to you and puts on it what it shows at `k` (0 to 1) of its life.
    private func play(_ i: Int, _ k: Float) {
        guard let picture = live[i].picture, let card = live[i].entity as? ModelEntity else { return }
        if picture.stance != .flat {
            var stance = picture.stance
            // What flies points the way it's going now.
            if case .along = stance, live[i].velocity != .zero { stance = .along(simd_normalize(live[i].velocity)) }
            card.orientation = turn(stance, at: card.position, roll: picture.roll)
        }
        let count = picture.frames.count
        // 7 shares no factor with a sheet's 16 or 64: the frames jump about without repeating at once.
        let at = picture.flicker > 0 ? (Int(live[i].age * picture.flicker) * 7) % count : min(Int(k * Float(count)), count - 1)
        let frame = picture.frames.lowerBound + at
        if frame != picture.frame {
            card.model?.mesh = Sprites.card(picture.sprite, frame: frame)
            live[i].picture?.frame = frame
        }
        let step = Sprites.step(live[i].hold >= k ? picture.strength.x
                                : picture.strength.x + (picture.strength.y - picture.strength.x) * (k - live[i].hold) / (1 - live[i].hold))
        if step != picture.step, let material = Sprites.material(picture.sprite, tint: picture.tint, step: step) {
            card.model?.materials = [material]
            live[i].picture?.step = step
        }
    }

    private func turn(_ stance: Stance, at p: SIMD3<Float>, roll: Float) -> simd_quatf {
        let up = SIMD3<Float>(0, 1, 0)
        let to = eye - p
        switch stance {
        case .flat: return simd_quatf(angle: roll, axis: up) * simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0))
        case .upright: return facing(to)
        case .along(let way):
            let across = simd_cross(way, to)
            guard simd_length(across) > 1e-4 else { return facing(to) }
            let x = simd_normalize(across)
            return basisRotation(x: x, y: way, z: simd_cross(x, way))
        case .facing:
            guard simd_length(to.flat) > 1e-4 else { return turn(.flat, at: p, roll: roll) }
            let z = simd_normalize(to)
            let x = simd_normalize(simd_cross(up, z))
            return basisRotation(x: x, y: simd_cross(z, x), z: z) * simd_quatf(angle: roll, axis: SIMD3<Float>(0, 0, 1))
        }
    }

    func clear() {
        live.forEach(retire)
        live.removeAll()
        waiting.removeAll()
        flash.left = 0
        shine()
    }

    /// Does something `wait` seconds from now.
    func later(_ wait: Float, _ act: @escaping @MainActor () -> Void) {
        waiting.append((wait, act))
    }

    // MARK: - Pieces and cards

    /// Fills the pool before a fight, parked and hidden: the first big explosion used to make a
    /// few dozen entities in one frame (an 18 ms frame in the simulator).
    func stock(cards wantedCards: Int, _ wanted: [(mesh: MeshResource, count: Int)]) {
        let material = Models.glow(.white)
        @MainActor func made(_ mesh: MeshResource) -> ModelEntity {
            let piece = ModelEntity(mesh: mesh, materials: [material])
            pooled.insert(ObjectIdentifier(piece))
            piece.isEnabled = false
            root.addChild(piece)
            parked += 1
            return piece
        }
        for (mesh, count) in wanted {
            let have = pool[ObjectIdentifier(mesh)]?.count ?? 0
            for _ in 0..<max(0, count - have) where parked < budget { pool[ObjectIdentifier(mesh), default: []].append(made(mesh)) }
        }
        for _ in 0..<max(0, wantedCards - cards.count) where parked < budget { cards.append(made(Sprites.card(.glow, frame: 0))) }
    }

    /// One from the pool, or a new one. Making entities is what effects cost most.
    private func particle(_ mesh: MeshResource, _ material: any RealityKit.Material, card: Bool = false) -> ModelEntity {
        if let reused = card ? cards.popLast() : pool[ObjectIdentifier(mesh)]?.popLast() {
            parked -= 1
            reused.model = ModelComponent(mesh: mesh, materials: [material])
            reused.orientation = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
            reused.isEnabled = true
            return reused
        }
        let made = ModelEntity(mesh: mesh, materials: [material])
        pooled.insert(ObjectIdentifier(made))
        return made
    }

    private func retire(_ item: Live) {
        guard pooled.contains(ObjectIdentifier(item.entity)), let model = item.entity as? ModelEntity, let mesh = model.model?.mesh,
              model.parent === root, parked < budget else {
            pooled.remove(ObjectIdentifier(item.entity))
            item.entity.removeFromParent()
            return
        }
        parked += 1
        model.isEnabled = false
        if item.picture != nil { cards.append(model) } else { pool[ObjectIdentifier(mesh), default: []].append(model) }
    }

    private func add(_ item: Live, at position: SIMD3<Float>) {
        guard live.count < budget || item.isNeeded else { return retire(item) }
        item.entity.position = position
        item.entity.scale = item.scaleFrom
        if item.entity.parent !== root { root.addChild(item.entity) }
        live.append(item)
    }

    /// Puts a picture up, `from` metres wide and high growing to `to`. `nearer` moves it that far toward you, in front of
    /// whatever else is at `p`.
    private func show(_ sprite: Sprite, _ tint: UIColor = .white, at p: SIMD3<Float>, _ stance: Stance = .facing,
                      from: SIMD2<Float>, to: SIMD2<Float>, life: Float, strength: SIMD2<Float> = SIMD2(1, 0), hold: Float = 0,
                      frames: ClosedRange<Int>? = nil, flicker: Float = 0, roll: Float = .random(in: 0...(2 * .pi)), nearer: Float = 0,
                      velocity: SIMD3<Float> = .zero, gravity: Float = 0, isNeeded: Bool = false) {
        let dim = atNight && sprite == .smoke && (tint == Palette.smoke || tint == Palette.stone)
        let tint = dim ? Self.nightSmoke : tint, strength = dim ? strength * 0.5 : strength
        let step = Sprites.step(strength.x)
        guard live.count < budget || isNeeded, let material = Sprites.material(sprite, tint: tint, step: step) else { return }
        let sheet = 0...(sprite.frames - 1), one = Int.random(in: sheet)
        // A sheet that isn't a film shows any one of its pictures.
        let frames = frames ?? (sprite.plays || flicker > 0 ? sheet : one...one)
        let card = particle(Sprites.card(sprite, frame: frames.lowerBound), material, card: true)
        let position = nearer == 0 ? p : p + simd_normalize(eye - p) * nearer
        card.orientation = turn(stance, at: position, roll: roll)
        add(Live(entity: card, life: life, velocity: velocity, gravity: gravity,
                 scaleFrom: SIMD3<Float>(from.x, from.y, 1), scaleTo: SIMD3<Float>(to.x, to.y, 1), hold: hold,
                 picture: Picture(sprite: sprite, tint: tint, stance: stance, roll: roll, frames: frames, flicker: flicker,
                                  strength: strength, frame: frames.lowerBound, step: step), isNeeded: isNeeded),
            at: position)
    }

    /// The same, square.
    private func show(_ sprite: Sprite, _ tint: UIColor = .white, at p: SIMD3<Float>, _ stance: Stance = .facing,
                      from: Float, to: Float, life: Float, strength: SIMD2<Float> = SIMD2(1, 0), hold: Float = 0,
                      frames: ClosedRange<Int>? = nil, flicker: Float = 0, roll: Float = .random(in: 0...(2 * .pi)), nearer: Float = 0,
                      velocity: SIMD3<Float> = .zero, gravity: Float = 0, isNeeded: Bool = false) {
        show(sprite, tint, at: p, stance, from: SIMD2(repeating: from), to: SIMD2(repeating: to), life: life, strength: strength, hold: hold,
             frames: frames, flicker: flicker, roll: roll, nearer: nearer, velocity: velocity, gravity: gravity, isNeeded: isNeeded)
    }

    /// Lights up what's round `p` for a moment, like a blast `size` metres in radius.
    private func light(at p: SIMD3<Float>, size: Float, _ color: UIColor, length: Float = 0.28) {
        flare.position = p + SIMD3<Float>(0, size, 0)
        flash = (length, length, 600 * min(size / 0.03, 4), color)
        shine()
    }

    private func shine() {
        flare.isEnabled = flash.left > 0
        guard flare.isEnabled else { return }
        let k = flash.left / flash.length
        flare.components.set(PointLightComponent(color: flash.color, intensity: flash.power * k * k, attenuationRadius: 0.4))
    }

    // MARK: - Library

    /// A robot that's down: its death plays out where it stood (`length` seconds), it lies there a moment, then fades.
    /// `height` is what it has to fall for that. With `blast` it goes when the clip is over, behind the blast you put there.
    func corpse(_ body: Entity, _ clip: Puppet, at position: SIMD3<Float>, falling height: Float, for length: Float, blast: Bool = false) {
        body.components.remove(CollisionComponent.self)
        let life = length + (blast ? 0.08 : 1)
        add(Live(entity: body, life: life, velocity: .zero, gravity: 2 * height / (0.55 * 0.55), scaleFrom: .one, scaleTo: .one,
                 fade: !blast, hold: (length + 0.45) / life, floor: height > 0 ? ground(position) : nil, clip: clip, isNeeded: true), at: position)
    }

    /// How big the big ones are (their fireballs' radius): the more it means, the bigger.
    static let bomb: Float = 0.035, tower: Float = 0.05, boss: Float = 0.075, core: Float = 0.1

    /// Glowing bits that burst out and fall: all round, or more the way of `along` the longer that is.
    func sparks(at p: SIMD3<Float>, color: UIColor, count: Int = 6, speed: Float = 0.16, size: Float = 0.0016, along: SIMD3<Float> = .zero) {
        for _ in 0..<count where live.count < budget {
            // One shared mesh scaled to size: a new size would be a new mesh to build mid-fight.
            let bit = particle(Models.box(1, 1, 3), Models.glow(color))
            let dir = simd_normalize(SIMD3<Float>(Float.random(in: -1...1), Float.random(in: 0.2...1.2), Float.random(in: -1...1)) + along)
            bit.orientation = rotation(from: SIMD3<Float>(0, 0, 1), to: dir)
            add(Live(entity: bit, life: Float.random(in: 0.22...0.4), velocity: dir * speed * Float.random(in: 0.6...1.2), gravity: 0.9,
                     scaleFrom: SIMD3<Float>(repeating: size), scaleTo: SIMD3<Float>(repeating: size * 0.05)), at: p)
        }
    }

    /// Smoke or dust drifting off: a big soft card for every three of `count`, `size` the radius of a small puff.
    func puff(at p: SIMD3<Float>, color: UIColor, count: Int = 6, size: Float = 0.004, speed: Float = 0.08, life: Float = 0.6) {
        for _ in 0..<(count + 2) / 3 {
            let v = SIMD3<Float>(Float.random(in: -1...1), Float.random(in: 0.3...1), Float.random(in: -1...1)) * speed * 0.6
            show(.smoke, color, at: p, from: size * 5, to: size * 9, life: life * Float.random(in: 0.9...1.5), strength: SIMD2(0.75, 0.75),
                 velocity: v, gravity: -0.02)
        }
    }

    /// Chunks of a broken robot: tumbling metal and team-coloured panels that bounce on whatever is under them. `along`: what
    /// threw them (m/s).
    func debris(at p: SIMD3<Float>, color: UIColor, count: Int = 7, size: Float = 0.004, along: SIMD3<Float> = .zero) {
        let metal = Models.metal(Palette.smoke, roughness: 0.4)
        let panel = Models.metal(Art.paint(color), roughness: 0.4)
        let floor = ground(p)
        for i in 0..<count where live.count < budget {
            // Three shared meshes, scaled: each distinct size would be a new mesh to build.
            let s = size * [0.9, 1.3, 1.7][i % 3]
            let chunk = particle(Models.scrap(i), i % 3 == 0 ? panel : metal)
            let v = SIMD3<Float>(Float.random(in: -0.12...0.12), Float.random(in: 0.12...0.3), Float.random(in: -0.12...0.12)) + along
            add(Live(entity: chunk, life: Float.random(in: 0.9...1.4), velocity: v, gravity: 1.2,
                     scaleFrom: SIMD3<Float>(repeating: s), scaleTo: SIMD3<Float>(repeating: s * 0.05), hold: 0.6,
                     spin: Float.random(in: 8...18), floor: floor), at: p)
        }
    }

    /// Fire that rolls up and turns to smoke, with a flash, sparks, dust along the deck and its light on what's round it.
    /// `size` is the fireball's radius. Fire looks like fire: `color`, whose it was, is in the glow and the sparks. Without its
    /// `wave` when there's one already.
    func explosion(at p: SIMD3<Float>, size: Float, color: UIColor = Palette.orange, wave: Bool = true) {
        let side = size * 3.8
        // The fire starts a little below the middle of its frames.
        show(.blast, air, at: p + SIMD3<Float>(0, side * 0.116, 0), from: side * 0.9, to: side * 1.1, life: min(0.6 + size * 14, 1.3),
             strength: SIMD2(1, 1), roll: Float.random(in: -0.3...0.3), isNeeded: live.count < budget + Tuning.extraFire)
        show(.glow, color, at: p, from: size * 4, to: size * 6.5, life: 0.3, nearer: size)
        show(.flash, at: p, from: size * 2, to: size * 3.4, life: 0.09, strength: SIMD2(1, 0.5), nearer: size * 1.2)
        sparks(at: p, color: Palette.gold, count: 4, speed: size * 9)
        sparks(at: p, color: color, count: 3, speed: size * 7)
        if wave, abs(p.y) < size * 2, Layout.inBounds(p, margin: 0.02) {
            shockwave(at: SIMD3<Float>(p.x, 0.001, p.z), radius: size * 2.4, color: Palette.stone)
        }
        if size >= 0.012 { light(at: p, size: size, Palette.orange) }
    }

    /// A wave racing outward along the deck.
    func shockwave(at p: SIMD3<Float>, radius: Float, color: UIColor, life: Float = 0.35) {
        // The ring's crest is at nine tenths of its picture.
        let side = radius * 2 / 0.9
        show(.ring, color, at: p + SIMD3<Float>(0, 0.002, 0), .flat, from: side * 0.15, to: side, life: life * 1.4,
             strength: SIMD2(0.85, 0), hold: 0.2)
    }

    func muzzle(at p: SIMD3<Float>, color: UIColor) {
        show(.flash, color, at: p, from: 0.013, to: 0.019, life: 0.07, strength: SIMD2(1, 0.6))
    }

    /// Small impact: sparks in the shooter's colour.
    func impact(at p: SIMD3<Float>, color: UIColor) {
        show(.flash, color, at: p, from: 0.01, to: 0.017, life: 0.08, strength: SIMD2(1, 0.4), nearer: 0.006)
        sparks(at: p, color: color, count: 3, speed: 0.1, size: 0.0012)
    }

    /// Your finger hits a robot of `side`'s: a burst of white light in a glow of `color`, and bits of its armour go the way it does.
    func wallop(at p: SIMD3<Float>, along way: SIMD3<Float>, color: UIColor, side: UIColor, strong: Bool) {
        show(.flash, at: p, from: 0.036, to: strong ? 0.08 : 0.06, life: 0.1, strength: SIMD2(1, 0.5), nearer: 0.024)
        show(.glow, color, at: p, from: 0.07, to: strong ? 0.18 : 0.13, life: 0.3, nearer: 0.016)
        sparks(at: p, color: color, count: strong ? 14 : 9, speed: 0.3, along: way * 1.4)
        debris(at: p, color: side, count: strong ? 6 : 4, size: 0.0042, along: way * 0.28)
        light(at: p, size: strong ? 0.03 : 0.018, color, length: 0.2)
    }

    /// A robot comes off a Bumper: a flash on the rubber, and sparks after it.
    func bonk(at p: SIMD3<Float>, along way: SIMD3<Float>, color: UIColor) {
        show(.flash, color, at: p, from: 0.022, to: 0.04, life: 0.1, strength: SIMD2(1, 0.4), nearer: 0.01)
        sparks(at: p, color: color, count: 5, speed: 0.2, along: way * 1.2)
    }

    /// A Magnet's pull: a ring closes in on it over the deck, and light slides in from all round.
    func pull(to p: SIMD3<Float>, reach: Float, color: UIColor) {
        let side = reach * 2 / 0.9, life: Float = 0.4
        show(.ring, color, at: p + SIMD3<Float>(0, 0.002, 0), .flat, from: side, to: side * 0.24, life: 0.62, strength: SIMD2(0.7, 0), hold: 0.5)
        for _ in 0..<7 {
            let a = Float.random(in: 0..<2 * .pi), out = SIMD3<Float>(cos(a), 0, sin(a)), far = reach * Float.random(in: 0.7...1)
            show(.streak, color, at: p + out * far + SIMD3<Float>(0, 0.006, 0), .along(-out), from: SIMD2(0.006, 0.02), to: SIMD2(0.006, 0.05),
                 life: life, hold: 0.6, velocity: -out * (far - 0.03) / life)
        }
    }

    /// A jet of fire: small blasts, one after the other, thrown from `a` to `b`.
    func flame(from a: SIMD3<Float>, to b: SIMD3<Float>) {
        for k in 0..<4 {
            let start = lerp(a, b, Float(k) / 8)
            show(.blast, at: start, from: 0.01, to: 0.036, life: 0.32, strength: SIMD2(1, 1), frames: 4...30,
                 velocity: (b - start) / 0.32 + SIMD3<Float>(0, 0.02, 0))
        }
    }

    /// The teleport-in column for a deploy.
    func beamIn(at p: SIMD3<Float>, color: UIColor, radius: Float = 0.014, height: Float = 0.12) {
        // (It melts into the air, wider and fainter: a thin one is a scratch on the picture.)
        show(.beam, color, at: p, .upright, from: SIMD2(radius * 2, height), to: SIMD2(radius * 4.5, height * 1.15), life: 0.45)
        show(.glow, color, at: p + SIMD3<Float>(0, 0.002, 0), .flat, from: radius * 5, to: radius * 3, life: 0.4)
        // (No ring: one on the floor is a blow that's about to land.)
        sparks(at: p + SIMD3<Float>(0, 0.01, 0), color: color, count: 5, speed: 0.12, size: 0.0014)
    }

    /// The orbital strike's warning: a target closes in on the spot, and a thin beam finds it. Then (call `orbitalHit`) the real
    /// one. `color` is its side's.
    func orbitalWarning(at p: SIMD3<Float>, radius: Float, delay: Float, color: UIColor) {
        let deck = p + SIMD3<Float>(0, 0.002, 0)
        show(.glow, color, at: deck, .flat, from: radius * 1.4, to: radius * 2.4, life: delay, strength: SIMD2(0.15, 0.7))
        show(.mark, color, at: deck, .flat, from: radius * 3, to: radius * 2 / 0.9, life: delay, strength: SIMD2(0.5, 1))
        show(.beam, color, at: p, .upright, from: SIMD2(0.014, 0.6), to: SIMD2(0.024, 0.6), life: delay, strength: SIMD2(0.4, 1))
    }

    func orbitalHit(at p: SIMD3<Float>, radius: Float, color: UIColor) {
        // Wide and white-hot for an instant, then it pinches out.
        show(.beam, color, at: p, .upright, from: SIMD2(radius * 2.6, 0.7), to: SIMD2(radius, 0.7), life: 0.5, hold: 0.35)
        show(.beam, at: p, .upright, from: SIMD2(radius * 1.1, 0.7), to: SIMD2(radius * 0.45, 0.7), life: 0.45, hold: 0.4, nearer: 0.002)
        // It lights the deck well past what it hits, and everything standing there.
        show(.glow, color, at: p + SIMD3<Float>(0, 0.003, 0), .flat, from: radius * 5, to: radius * 7, life: 0.7, hold: 0.3)
        shockwave(at: p, radius: radius * 1.4, color: color, life: 0.45)
        explosion(at: p + SIMD3<Float>(0, 0.01, 0), size: radius * 0.45, color: color, wave: false)
        light(at: p, size: 0.1, color, length: 0.6)
        scorch(at: p, radius: radius * 0.8)
    }

    /// Electricity jumping about over `radius`, in the air and along the deck.
    func empBurst(at p: SIMD3<Float>, radius: Float, color: UIColor) {
        let middle = p + SIMD3<Float>(0, radius * 0.35, 0)
        show(.glow, color, at: middle, from: radius * 1.2, to: radius * 2.8, life: 0.3)
        show(.arcs, color, at: middle, from: radius, to: radius * 1.9, life: 0.5, hold: 0.3, flicker: 24, nearer: radius * 0.2)
        show(.arcs, color, at: p + SIMD3<Float>(0, 0.003, 0), .flat, from: radius, to: radius * 2.2, life: 0.6, hold: 0.4, flicker: 20)
        shockwave(at: p, radius: radius * 1.1, color: color, life: 0.5)
        sparks(at: p + SIMD3<Float>(0, 0.01, 0), color: .white, count: 8, speed: 0.25, size: 0.0012)
        light(at: p, size: 0.03, color)
    }

    /// Your fist and a robot's.
    func bump(at p: SIMD3<Float>) {
        show(.flash, at: p, from: 0.03, to: 0.055, life: 0.1, strength: SIMD2(1, 0.4), nearer: 0.012)
        show(.ring, Palette.gold, at: p, from: 0.01, to: 0.15, life: 0.45, hold: 0.25, nearer: 0.01)
        show(.glow, Palette.gold, at: p, from: 0.12, to: 0.2, life: 0.5, nearer: 0.005)
        sparks(at: p, color: Palette.gold, count: 18, speed: 0.34, size: 0.0019)
        sparks(at: p, color: .white, count: 8, speed: 0.24, size: 0.0014)
        light(at: p, size: 0.05, Palette.gold, length: 0.4)
    }

    /// Something's coming up out of the wreck: a shaft of gold light, and the sparks it takes with it.
    func dawn(at p: SIMD3<Float>) {
        show(.beam, Palette.gold, at: p, .upright, from: SIMD2(0.05, 0.34), to: SIMD2(0.16, 0.4), life: 1.5, hold: 0.35, isNeeded: true)
        show(.glow, Palette.gold, at: p + SIMD3<Float>(0, 0.006, 0), .flat, from: 0.2, to: 0.42, life: 1.6, hold: 0.35)
        sparks(at: p, color: Palette.gold, count: 16, speed: 0.3, size: 0.002, along: SIMD3<Float>(0, 0.25, 0))
        light(at: p, size: 0.06, Palette.gold, length: 0.9)
    }

    /// And there it is, facing you: a flash behind it.
    func reveal(at p: SIMD3<Float>) {
        show(.glow, Palette.gold, at: p, from: 0.3, to: 0.5, life: 0.9, hold: 0.2, nearer: -0.02)
        show(.ring, Palette.gold, at: p, from: 0.08, to: 0.34, life: 0.5, hold: 0.2, nearer: -0.015)
        sparks(at: p, color: Palette.gold, count: 16, speed: 0.3, size: 0.002)
        light(at: p, size: 0.04, Palette.gold, length: 0.5)
    }

    /// How far the wave from your fist runs (board metres), and for how long.
    private static let slamWave: Float = 0.9, slamTime: Float = 0.75

    /// When it gets that far: like every picture here it's fast at first, then slower.
    static func slamReaches(_ far: Float) -> Float { slamTime * (1 - (1 - min(far / slamWave, 1)).squareRoot()) }

    /// Your fist comes down: what's under it cracks, with light in the cracks, and a wave runs out over the board and your table.
    func slam(at p: SIMD3<Float>) {
        let color = Palette.gold, side = Self.slamWave * 2 / 0.9
        show(.flash, at: p + SIMD3<Float>(0, 0.01, 0), from: 0.08, to: 0.2, life: 0.12, strength: SIMD2(1, 0.4), nearer: 0.03)
        show(.glow, color, at: p + SIMD3<Float>(0, 0.004, 0), .flat, from: 0.3, to: 0.7, life: 0.6, hold: 0.2)
        show(.crack, color, at: p + SIMD3<Float>(0, 0.0015, 0), .flat, from: 0.3, to: 0.36, life: 2.2, hold: 0.4, isNeeded: true)
        show(.ring, color, at: SIMD3<Float>(p.x, 0.004, p.z), .flat, from: 0, to: side, life: Self.slamTime, hold: 0.35, isNeeded: true)
        show(.ring, .white, at: SIMD3<Float>(p.x, 0.005, p.z), .flat, from: 0, to: side * 0.55, life: Self.slamTime * 0.6, strength: SIMD2(0.7, 0), hold: 0.2)
        sparks(at: p + SIMD3<Float>(0, 0.01, 0), color: color, count: 14, speed: 0.4, size: 0.002)
        debris(at: p + SIMD3<Float>(0, 0.01, 0), color: Palette.steel, count: 6, size: 0.003)
        light(at: p, size: 0.1, color, length: 0.5)
        // What lies on the deck jumps as it passes.
        for _ in 0..<22 {
            let spot = SIMD3<Float>(.random(in: -Layout.halfWidth...Layout.halfWidth), 0.003, .random(in: -Layout.halfDepth...Layout.halfDepth))
            later(Self.slamReaches(simd_distance(spot.xz, p.xz))) { [weak self] in
                self?.puff(at: spot, color: Palette.stone, count: 3, size: 0.0035, speed: 0.07, life: 0.45)
                if Bool.random() { self?.sparks(at: spot, color: color, count: 1, speed: 0.2, size: 0.0012) }
            }
        }
    }

    /// A shockbot leaves the slingshot: a crack of light, and what was on the bands jumps off.
    func launch(at p: SIMD3<Float>, color: UIColor, strong: Bool) {
        show(.flash, color, at: p, from: 0.02, to: strong ? 0.05 : 0.034, life: 0.09, strength: SIMD2(1, 0.4), nearer: 0.01)
        show(.arcs, color, at: p, from: 0.03, to: strong ? 0.07 : 0.045, life: 0.22, hold: 0.2, flicker: 26, nearer: 0.008)
        sparks(at: p, color: color, count: strong ? 10 : 5, speed: 0.14)
    }

    /// A shockbot goes off: a crack of light, electricity over `radius`, and a bolt across to each of `targets`. A few bits of
    /// its shell are left, and static that dies out along the deck.
    func shock(at p: SIMD3<Float>, radius: Float, color: UIColor, to targets: [SIMD3<Float>]) {
        show(.flash, at: p, from: radius * 0.8, to: radius * 1.4, life: 0.1, strength: SIMD2(1, 0.4), nearer: 0.012)
        show(.glow, color, at: p, from: radius * 1.6, to: radius * 3.4, life: 0.36, nearer: 0.006)
        show(.arcs, color, at: p, from: radius * 0.9, to: radius * 2, life: 0.5, hold: 0.35, flicker: 26, nearer: 0.014)
        sparks(at: p, color: .white, count: 8, speed: 0.26, size: 0.0013)
        debris(at: p, color: Palette.white, count: 6, size: 0.003)
        light(at: p, size: 0.035, color)
        for target in targets.prefix(5) {
            bolt(from: p, to: target, color: color)
            stunSparks(at: target, color: color)
        }
        guard abs(p.y) < radius, Layout.inBounds(p, margin: 0.02) else { return }
        let deck = SIMD3<Float>(p.x, 0.003, p.z)
        show(.arcs, color, at: deck, .flat, from: radius, to: radius * 2.3, life: 0.6, hold: 0.4, flicker: 20)
        shockwave(at: SIMD3<Float>(p.x, 0.001, p.z), radius: radius, color: color)
        scorch(at: p, radius: radius * 0.45)
        for k in 0..<5 {
            let way = Float.random(in: 0...(2 * .pi)), off = radius * .random(in: 0.35...1)
            let spot = deck + SIMD3<Float>(cos(way), 0, sin(way)) * off
            if k < 3 { bolt(from: p, to: spot, color: color) }
            later(0.25 + Float(k) * 0.14) { [weak self] in self?.show(.arcs, color, at: spot, .flat, from: 0.02, to: 0.03, life: 0.14, flicker: 24) }
        }
    }

    /// Lightning from `a` to `b`: white-hot in a glow of `color`, and it finds another way across a few times before it's gone.
    func bolt(from a: SIMD3<Float>, to b: SIMD3<Float>, color: UIColor, strikes: Int = 4) {
        let way = b - a, length = simd_length(way)
        guard length > 0.012 else { return }
        let side = simd_normalize(simd_cross(way, abs(way.y) < 0.9 * length ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)))
        let up = simd_cross(side, way / length)
        let n = min(max(Int(length / 0.011), 3), 7)
        var from = a
        for i in 1...n {
            var to = a + way * (Float(i) / Float(n))
            if i < n {
                let aside = side * Float.random(in: -1...1), above = up * Float.random(in: -0.4...1)
                to += (aside + above) * (length * 0.1)
            }
            tracer(from: from, to: to, color: color, width: strikes == 4 ? 1.5 : 1, life: 0.06)
            from = to
        }
        if strikes > 1 { later(0.05) { [weak self] in self?.bolt(from: a, to: b, color: color, strikes: strikes - 1) } }
    }

    /// Stunned: a spark jumps across it.
    func stunSparks(at p: SIMD3<Float>, color: UIColor = Palette.cyan) {
        show(.arcs, color, at: p, from: 0.02, to: 0.026, life: 0.16, flicker: 24, nearer: 0.012)
        sparks(at: p, color: color, count: 1, speed: 0.04, size: 0.001)
    }

    /// A burn mark that fades over a few seconds.
    func scorch(at p: SIMD3<Float>, radius: Float) {
        show(.scorch, UIColor(white: 0.03, alpha: 1), at: SIMD3<Float>(p.x, 0.0015, p.z), .flat, from: radius * 2, to: radius * 2.2, life: 6,
             strength: SIMD2(0.9, 0), hold: 0.6)
    }

    func smoke(at p: SIMD3<Float>) {
        let drift = SIMD3<Float>(Float.random(in: -0.006...0.006), Float.random(in: 0.02...0.035), Float.random(in: -0.006...0.006))
        show(.smoke, Palette.smoke, at: p, from: 0.022, to: 0.05, life: 2.2, strength: SIMD2(0.75, 0.75), velocity: drift)
    }

    /// Smoke pouring off something huge, `size` across once it has risen for `life` seconds. (The smoke's first frames are a tight
    /// ball, right for a puff and wrong for this.)
    func billow(at p: SIMD3<Float>, color: UIColor, size: Float, rising: Float, life: Float) {
        show(.smoke, color, at: p, from: size * 0.3, to: size, life: life, strength: SIMD2(0.75, 0.75), frames: 5...14,
             velocity: SIMD3<Float>(-rising * Float.random(in: 0.15...0.35), rising, 0))
    }

    /// Flames without the smoke they would turn into, and their light: for something that goes on burning.
    func burn(at p: SIMD3<Float>, size: Float) {
        show(.glow, Palette.orange, at: p, from: size * 2.4, to: size * 3, life: 0.35, strength: SIMD2(0.5, 0))
        show(.blast, at: p, from: size * 0.8, to: size, life: 0.35, strength: SIMD2(1, 0.4), frames: 2...15, velocity: SIMD3<Float>(0, size * 0.6, 0))
    }

    /// A lick of fire on something that's burning.
    func fire(at p: SIMD3<Float>) {
        show(.blast, at: p, from: 0.018, to: 0.03, life: 0.6, strength: SIMD2(1, 1), frames: 4...44, velocity: SIMD3<Float>(0, 0.025, 0))
    }

    /// The light behind something that flies: one stretch of it, to be laid `streaksPerSecond` times a second. It runs into
    /// the ones before it, and thins out.
    func streak(at p: SIMD3<Float>, velocity: SIMD3<Float>, color: UIColor, width: Float = 0.034) {
        let speed = simd_length(velocity)
        guard live.count < budget * 2 / 3, speed > 1e-3 else { return }
        let way = velocity / speed, step = speed / Self.streaksPerSecond
        // Its middle half a step back, or it would show in front.
        show(.streak, color, at: p - way * step / 2, .along(way), from: SIMD2(width, 2 * step), to: SIMD2(width / 6, 2 * step), life: 0.4,
             strength: SIMD2(0.85, 0))
    }
    static let streaksPerSecond: Float = 45

    /// A glow left where something hot has just been.
    func glow(at p: SIMD3<Float>, color: UIColor) {
        show(.glow, color, at: p, from: 0.016, to: 0.004, life: 0.3)
    }

    /// A hair of light from `a` to `b`, white-hot in a glow of `color`: a shot, or a piece of lightning.
    func tracer(from a: SIMD3<Float>, to b: SIMD3<Float>, color: UIColor, width: Float = 1, life: Float = 0.08) {
        let length = simd_distance(a, b)
        guard length > 1e-4 else { return }
        let line = particle(Models.box(0.0008, 0.0008, 1), Models.glow(.white))
        line.orientation = rotation(from: SIMD3<Float>(0, 0, 1), to: (b - a) / length)
        add(Live(entity: line, life: life, velocity: .zero, gravity: 0, scaleFrom: SIMD3<Float>(width, width, length),
                 scaleTo: SIMD3<Float>(0.1, 0.1, length)), at: (a + b) / 2)
        // (With a lot going on, the glow is what goes.)
        guard live.count < budget / 2 else { return }
        show(.line, color, at: (a + b) / 2, .along((b - a) / length), from: SIMD2(0.018, length), to: SIMD2(0.012, length), life: life)
    }

    /// Darts of light that arc over from one place to another, one after the other, and go in with a flash.
    func darts(_ count: Int, from a: SIMD3<Float>, to b: SIMD3<Float>, color: UIColor) {
        let fall: Float = 2.4
        for k in 0..<count {
            let start = a + SIMD3<Float>(Float.random(in: -0.02...0.02), Float.random(in: 0.02...0.05), Float.random(in: -0.02...0.02))
            let time = 0.5 + 0.1 * Float(k)
            let velocity = (b - start) / time + SIMD3<Float>(0, fall * time / 2, 0)
            show(.streak, color, at: start, .along(simd_normalize(velocity)), from: SIMD2(0.014, 0.04), to: SIMD2(0.014, 0.08), life: time,
                 hold: 1, velocity: velocity, gravity: fall)
            show(.glow, color, at: start, from: 0.024, to: 0.024, life: time, hold: 1, velocity: velocity, gravity: fall)
            later(time) { [weak self] in self?.show(.glow, color, at: b, from: 0.03, to: 0.07, life: 0.25) }
        }
    }
}

/// Rotation turning unit vector `a` onto unit vector `b`.
func rotation(from a: SIMD3<Float>, to b: SIMD3<Float>) -> simd_quatf {
    let d = simd_dot(a, b)
    if d > 0.9999 { return simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0)) }
    if d < -0.9999 {
        var axis = simd_cross(SIMD3<Float>(1, 0, 0), a)
        if simd_length(axis) < 1e-4 { axis = simd_cross(SIMD3<Float>(0, 1, 0), a) }
        return simd_quatf(angle: .pi, axis: simd_normalize(axis))
    }
    let axis = simd_normalize(simd_cross(a, b))
    return simd_quatf(angle: acos(min(max(d, -1), 1)), axis: axis)
}
