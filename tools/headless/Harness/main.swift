// Headless play-through of Palmkeep. Runs the real GameController at 90 Hz with a small
// physics integrator standing in for RealityKit, and a bot that plays using simulated hand
// poses (pinch-fling, Stone Fist, Ward) and look-and-pinch taps for the shop.
// Every scenario asserts on the outcome; the process exits non-zero on any failure.
import Foundation
import RealityKit

let dt: Float = 1.0 / 90.0
var failures: [String] = []

func check(_ condition: Bool, _ message: String) {
    if condition {
        print("  ✓ \(message)")
    } else {
        print("  ✗ \(message)")
        failures.append(message)
    }
}

// MARK: - Hand poses

extension HandPose {
    /// Open hand (gap ~6 cm) or pinching hand (gap 1 cm), with the pinch point at `p`.
    init(pinchAt p: SIMD3<Float>, pinched: Bool, gap pinchedGap: Float = 0.01) {
        let gap: Float = pinched ? pinchedGap : 0.06
        wrist = p + SIMD3(0, 0.04, 0.12)
        thumbTip = p + SIMD3(gap / 2, 0, 0)
        indexTip = p - SIMD3(gap / 2, 0, 0)
        indexKnuckle = indexTip + SIMD3(0, 0.02, 0.05)
        middleKnuckle = p + SIMD3(0.01, 0.03, 0.06)
        ringKnuckle = p + SIMD3(0.025, 0.03, 0.06)
        littleKnuckle = p + SIMD3(0.04, 0.03, 0.055)
        middleTip = middleKnuckle + SIMD3(0, -0.065, 0)
        ringTip = ringKnuckle + SIMD3(0, -0.065, 0)
        littleTip = littleKnuckle + SIMD3(0, -0.06, 0)
    }

    /// Open hand, fingers up, palm centred at `c` and facing `d` (horizontal).
    init(palmAt c: SIMD3<Float>, facing d: SIMD3<Float>) {
        let up = SIMD3<Float>(0, 1, 0)
        let side = simd_normalize(simd_cross(up, d))
        wrist = c - up * 0.04
        indexKnuckle = c + up * 0.02 + side * 0.02
        middleKnuckle = c + up * 0.022 + side * 0.007
        ringKnuckle = c + up * 0.021 - side * 0.007
        littleKnuckle = c + up * 0.02 - side * 0.02
        indexTip = indexKnuckle + up * 0.075
        middleTip = middleKnuckle + up * 0.078
        ringTip = ringKnuckle + up * 0.074
        littleTip = littleKnuckle + up * 0.065
        thumbTip = c + side * 0.06 + d * 0.02
    }

    /// A fist with the thumb sticking straight up (or down).
    init(thumbsAt f: SIMD3<Float>, up: Bool) {
        self.init(fistAt: f)
        thumbTip = indexKnuckle + SIMD3(0, up ? 0.06 : -0.06, 0)
    }

    /// Closed fist centred at `f`.
    init(fistAt f: SIMD3<Float>) {
        indexKnuckle = f + SIMD3(-0.03, 0, 0)
        middleKnuckle = f + SIMD3(-0.01, 0, 0)
        ringKnuckle = f + SIMD3(0.01, 0, 0)
        littleKnuckle = f + SIMD3(0.03, 0, 0)
        let curl = SIMD3<Float>(0, -0.02, 0.02)
        indexTip = indexKnuckle + curl
        middleTip = middleKnuckle + curl
        ringTip = ringKnuckle + curl
        littleTip = littleKnuckle + curl
        thumbTip = f + SIMD3(0, 0.01, 0.03)
        wrist = f + SIMD3(0, 0.02, 0.09)
    }

    /// One half of the Ward triangle: thumb tip toward the player, index tip away.
    init(triangleAround c: SIMD3<Float>, side: Float) {
        thumbTip = c + SIMD3(side * 0.004, 0, 0.03)
        indexTip = c + SIMD3(side * 0.004, 0, -0.03)
        wrist = c + SIMD3(side * 0.1, 0, 0.06)
        indexKnuckle = indexTip + SIMD3(side * 0.06, 0, 0.03)
        middleKnuckle = c + SIMD3(side * 0.07, 0, -0.01)
        ringKnuckle = c + SIMD3(side * 0.075, 0, 0)
        littleKnuckle = c + SIMD3(side * 0.08, 0, 0.01)
        middleTip = middleKnuckle + SIMD3(-side * 0.07, 0, -0.02)
        ringTip = ringKnuckle + SIMD3(-side * 0.065, 0, -0.02)
        littleTip = littleKnuckle + SIMD3(-side * 0.06, 0, -0.02)
    }
}

// MARK: - World

@MainActor
final class World {
    let tracking = TrackingService()
    let game: GameController
    var time: Double = 0
    var frames = 0
    var frameDir: URL?
    var frameIndex = 0
    var slamFlash: (SIMD3<Float>, Float)?
    /// Frames are only written while this is on (FRAMES=1 and wave 5 of the campaign).
    var recording = false

    init() {
        game = GameController(tracking: tracking)
        game.hud = Entity()
    }

    func enableFrames() {
        guard ProcessInfo.processInfo.environment["FRAMES"] == "1" else { return }
        frameDir = URL(fileURLWithPath: "/src/tools/headless/out/frames")
        try? FileManager.default.removeItem(at: frameDir!)
        try? FileManager.default.createDirectory(at: frameDir!, withIntermediateDirectories: true)
    }

    var board: Entity { game.board! }

    func world(_ local: SIMD3<Float>) -> SIMD3<Float> { board.convert(position: local, to: nil) }
    func local(_ world: SIMD3<Float>) -> SIMD3<Float> { board.convert(position: world, from: nil) }

    /// One 90 Hz frame: physics, contact events, then the game's own update.
    func step(left: HandPose? = nil, right: HandPose? = nil) {
        time += Double(dt)
        headlessMediaTime = time
        tracking.injectHands(left: left, right: right)
        if game.board != nil {
            integratePhysics()
            emitContacts()
        }
        game.update(dt: dt)
        frames += 1
        if let next = shotQueue.first, time >= next.at {
            shotQueue.removeFirst()
            Snapshot.take(next.name, self)
        }
        checkInvariants()
        if recording, frameDir != nil, game.board != nil, frames % 6 == 0 { writeFrame() }
    }

    func idle(_ seconds: Float) {
        for _ in 0..<Int(seconds / dt) { step() }
    }

    // A tiny rigid-body stand-in: gravity, the board slab and the keep's roof, bounce + friction.
    func integratePhysics() {
        for e in game.root.descendants() {
            guard let body = e.components[PhysicsBodyComponent.self], body.mode == .dynamic else { continue }
            var motion = e.components[PhysicsMotionComponent.self] ?? PhysicsMotionComponent()
            var v = motion.linearVelocity
            v.y -= 9.81 * dt
            var p = local(e.position(relativeTo: nil)) + board.convert(direction: v, to: nil) * 0 + v * dt
            let onBoard = Arena.inBounds(p)
            let keepOffset = (p - Arena.keepCenter).flat
            let overKeep = abs(keepOffset.x) < 0.05 && abs(keepOffset.z) < 0.05
            let floor: Float = overKeep ? 0.13 : 0
            if onBoard && p.y < floor && p.y > floor - 0.2 {
                p.y = floor
                v.y = abs(v.y) > 0.3 ? -v.y * 0.25 : 0
                v.x *= 0.82
                v.z *= 0.82
                if simd_length(SIMD2(v.x, v.z)) < 0.03 { v.x = 0; v.z = 0 }
            }
            e.setPosition(world(p), relativeTo: nil)
            motion.linearVelocity = v
            e.components.set(motion)
        }
    }

    /// RealityKit would raise CollisionEvents.Began for these overlaps.
    func emitContacts() {
        let raiders = game.enemies.values.filter { $0.isAlive }
        for a in raiders where a.state == .airborne {
            for b in raiders where b !== a && simd_distance(a.entity.position, b.entity.position) < 0.025 {
                game.collision(a.entity, b.entity)
            }
        }
    }

    func checkInvariants() {
        for e in game.enemies.values {
            let p = e.entity.position
            if p.x.isNaN || p.y.isNaN || p.z.isNaN { failures.append("NaN position at frame \(frames)") }
        }
        if game.keepHP < 0 || game.keepHP > game.keepMaxHP { failures.append("keep HP out of range: \(game.keepHP)") }
        if game.embers < 0 { failures.append("negative embers: \(game.embers)") }
    }

    // MARK: Bot actions

    /// Reach to a raider, pinch it, swing it outward and let go mid-swing.
    /// Where the bot's right hand currently is (for travel time).
    var handRest: SIMD3<Float>?
    /// Casual-player imperfection knobs.
    var handSpeed: Float = 0          // m/s of reach travel; 0 = instant
    var aimError: Float = 0           // radians of random throw direction error
    var throwSpeed: ClosedRange<Float> = 2.0...2.0
    var bossLog = ""
    /// Screenshots (SHOTS=1): taken when the clock passes `at`, or at the key moment of the next gesture.
    var shotQueue: [(at: Double, name: String)] = []
    /// Gesture ("fling", "slam", "ward") -> screenshot name, taken at that gesture's key moment.
    var gestureShot: [String: String] = [:]

    func shot(in seconds: Double, _ name: String) {
        guard Snapshot.enabled else { return }
        shotQueue.append((time + seconds, name))
        shotQueue.sort { $0.at < $1.at }
    }

    private func takeGestureShot(_ gesture: String) {
        if let name = gestureShot.removeValue(forKey: gesture) { Snapshot.take(name, self) }
    }

    @discardableResult
    func fling(_ enemy: Enemy) -> Bool {
        if handSpeed > 0, let rest = handRest {
            idle(simd_distance(rest, enemy.worldCenter) / handSpeed)
            guard enemy.isAlive else { return false }
        }
        let start = enemy.worldCenter
        for _ in 0..<6 { step(right: HandPose(pinchAt: start + SIMD3(0, 0.02, 0), pinched: false)) }
        let grabAt = enemy.isAlive ? enemy.worldCenter : start
        for _ in 0..<4 { step(right: HandPose(pinchAt: grabAt, pinched: true)) }
        guard enemy.state == .grabbed else {
            for _ in 0..<3 { step() }
            return false
        }
        var outward = (enemy.entity.position - Arena.keepCenter).flat
        outward = simd_length(outward) > 1e-3 ? simd_normalize(outward) : SIMD3(0, 0, -1)
        outward = rotateY(outward, by: Float.random(in: -aimError...aimError))
        let velocity = board.convert(direction: outward * Float.random(in: throwSpeed) + SIMD3(0, 0.7, 0), to: nil)
        var hand = grabAt
        for i in 0..<18 {
            hand += velocity * dt
            step(right: HandPose(pinchAt: hand, pinched: true))
            if i == 12 { takeGestureShot("fling") }
        }
        hand += velocity * dt
        step(right: HandPose(pinchAt: hand, pinched: false))
        handRest = hand
        for _ in 0..<4 { step() }
        return true
    }

    /// Raise a fist over `spot`, then bring it down hard onto the board.
    func slam(at spot: SIMD3<Float>) {
        let top = world(spot + SIMD3(0, 0.22, 0))
        for _ in 0..<12 { step(right: HandPose(fistAt: top)) }
        var f = top
        let down = board.convert(direction: SIMD3(0, -1.6, 0), to: nil)
        for _ in 0..<20 {
            f += down * dt
            step(right: HandPose(fistAt: f))
            if local(f).y < 0.03 { break }
        }
        slamFlash = (spot, 0.3)
        for i in 0..<8 {
            step(right: HandPose(fistAt: f))
            if i == 2 { takeGestureShot("slam") }
        }
        for _ in 0..<4 { step() }
    }

    /// Hold the thumb-and-index triangle over `spot` until the ward fires.
    func ward(at spot: SIMD3<Float>) {
        let c = world(spot + SIMD3(0, 0.12, 0))
        for i in 0..<Int(1.25 / dt) {
            step(left: HandPose(triangleAround: c, side: -1), right: HandPose(triangleAround: c, side: 1))
            if i == Int(0.8 / dt) { takeGestureShot("ward") }
        }
        for _ in 0..<4 { step() }
    }

    /// Look at the board and pinch (system tap).
    func tap(_ spot: SIMD3<Float>) {
        game.handleTap(on: board, worldPoint: world(spot))
        step()
    }

    // MARK: Bot strategy

    let towerSpots: [SIMD3<Float>] = [[-0.11, 0, -0.07], [0.11, 0, -0.07], [0, 0, -0.12], [-0.2, 0, 0.05], [0.2, 0, 0.05]]
    let wardenSpots: [SIMD3<Float>] = [[-0.08, 0, 0.13], [0.08, 0, 0.13], [-0.13, 0, 0.0], [0.13, 0, 0.0]]
    let wallSpots: [SIMD3<Float>] = [[0, 0, -0.16], [-0.24, 0, -0.06], [0.24, 0, -0.06]]
    /// On the raiders' lanes from the burrows to the keep.
    let brambleSpots: [SIMD3<Float>] = [[-0.154, 0, -0.118], [0.154, 0, -0.118], [0, 0, -0.08], [-0.19, 0, 0.0], [0.19, 0, 0.0]]

    func buy(_ item: ShopItem, spots: [SIMD3<Float>]) -> Bool {
        guard game.embers >= game.price(of: item) else { return false }
        game.selectedItem = item
        for spot in spots where game.defense(at: spot) == nil {
            let before = game.embers
            tap(spot)
            if game.embers < before { return true }
        }
        return false
    }

    func shop() {
        if game.keepHP < game.keepMaxHP * 0.6 { game.mendKeep() }
        let plan: [ShopItem] = [.archerTower, .warden, .bramble, .archerTower, .palisade, .bramble, .warden, .archerTower, .palisade, .bramble]
        var owned: [ShopItem: Int] = [.archerTower: game.towers.count, .warden: game.wardens.count, .palisade: game.walls.count,
                                      .bramble: game.brambles.count]
        var wanted: [ShopItem: Int] = [:]
        for item in plan {
            wanted[item, default: 0] += 1
            if owned[item, default: 0] >= wanted[item]! { continue }
            let spots = item == .archerTower ? towerSpots : item == .warden ? wardenSpots : item == .bramble ? brambleSpots : wallSpots
            guard buy(item, spots: spots) else { break }
            owned[item, default: 0] += 1
        }
        game.selectedItem = nil
        // Spare embers go into ranks, towers first, keeping enough to mend the keep.
        let reserve = Tuning.mendCost * 2
        let ranked: [SIMD3<Float>] = game.towers.map(\.position) + game.wardens.map(\.position)
            + game.walls.map { $0.entity.position } + game.brambles.map(\.position)
        for spot in ranked + ranked {
            guard let target = game.defense(at: spot), let cost = game.rankCost(target),
                  game.embers - cost >= reserve else { continue }
            tap(spot)
        }
    }

    func cluster(radius: Float, min count: Int, maxHeight: Float, nearKeep: Float = .infinity) -> SIMD3<Float>? {
        let alive = game.enemies.values.filter {
            $0.isAlive && $0.state != .grabbed && $0.entity.position.y < maxHeight
                && simd_length(($0.entity.position - Arena.keepCenter).flat) < nearKeep
        }
        var best: (SIMD3<Float>, Int)?
        for e in alive {
            let c = e.entity.position.flat
            let n = alive.filter { simd_length(($0.entity.position - c).flat) < radius }.count
            if n >= count, n > (best?.1 ?? 0) { best = (c, n) }
        }
        return best?.0
    }

    /// A reasonably competent player: wards crowds, slams clusters, flings the most dangerous raider.
    func playWave(limit: Float = 420, reaction: Float = 0.25, wards: Bool = true, missChance: Float = 0) {
        let deadline = time + Double(limit)
        while game.phase == .wave && time < deadline {
            let boss = game.enemies.values.first { $0.kind.isBoss && $0.isAlive }
            if let boss {
                bossLog = String(format: "boss hp %.0f/%.0f state %@ at d=%.2f, keep %.0f, raiders %d, t=%.0fs",
                                 boss.hp, boss.maxHP, "\(boss.state)", simd_length((boss.entity.position - Arena.keepCenter).flat),
                                 game.keepHP, game.enemies.count, game.waveClock)
            }
            // Raiders already hitting the keep come first; the Warlord gets whatever power is left.
            let siege = cluster(radius: 0.07, min: 2, maxHeight: 0.05, nearKeep: 0.14)
            // A digger's mound closing on the keep: slam it before it surfaces.
            let mole = game.enemies.values.first {
                $0.state == .burrowing && simd_length(($0.entity.position - Arena.keepCenter).flat) < 0.16
            }
            if let mole, game.slamCharge >= 1, siege == nil {
                slam(at: mole.entity.position.flat)
            } else if let boss, wards, game.wardCharge >= 1, siege == nil || boss.hp < boss.maxHP * 0.3 {
                ward(at: boss.entity.position.flat)
            } else if let boss, game.slamCharge >= 1, siege == nil {
                slam(at: boss.entity.position.flat)
            } else if let siege, game.slamCharge >= 1 {
                slam(at: siege)
            } else if wards, game.wardCharge >= 1, let c = cluster(radius: 0.08, min: 3, maxHeight: 0.24) {
                ward(at: c)
            } else if game.slamCharge >= 1, let c = cluster(radius: 0.07, min: 2, maxHeight: 0.05) {
                slam(at: c)
            } else if Float.random(in: 0...1) < missChance {
                idle(0.6) // fumbled the grab
            } else if let target = game.enemies.values
                .filter({ $0.isAlive && !$0.kind.isBoss && $0.state != .airborne && $0.state != .grabbed && $0.state != .burrowing
                    && Arena.inBounds($0.entity.position, margin: 0.05) })
                .min(by: { danger($0) > danger($1) }) {
                fling(target)
            } else {
                idle(0.1)
            }
            idle(reaction)
        }
    }

    func danger(_ e: Enemy) -> Float {
        let d = simd_length((e.entity.position - Arena.keepCenter).flat)
        let attacking: Float = (e.state == .attackingKeep || e.state == .hovering) ? 1 : 0
        return attacking * 10 + (1 - d) + (e.kind == .brute ? 0.3 : 0)
    }

    // MARK: Top-down frames (1 px = 1 mm), for a quick video of the run

    func writeFrame() {
        guard let dir = frameDir else { return }
        let w = 740, h = 520, ox = 370, oz = 250
        var px = [UInt8](repeating: 30, count: w * h * 3)
        func put(_ x: Int, _ y: Int, _ c: (UInt8, UInt8, UInt8)) {
            guard x >= 0, y >= 0, x < w, y < h else { return }
            let i = (y * w + x) * 3
            px[i] = c.0; px[i + 1] = c.1; px[i + 2] = c.2
        }
        func rect(_ cx: Float, _ cz: Float, _ hw: Float, _ hd: Float, _ c: (UInt8, UInt8, UInt8)) {
            for y in Int((cz - hd) * 1000) + oz...Int((cz + hd) * 1000) + oz {
                for x in Int((cx - hw) * 1000) + ox...Int((cx + hw) * 1000) + ox { put(x, y, c) }
            }
        }
        func disc(_ cx: Float, _ cz: Float, _ r: Float, _ c: (UInt8, UInt8, UInt8), ring: Bool = false) {
            let R = Int(r * 1000)
            for dy in -R...R {
                for dx in -R...R {
                    let d2 = dx * dx + dy * dy
                    if d2 <= R * R && (!ring || d2 >= (R - 3) * (R - 3)) {
                        put(Int(cx * 1000) + ox + dx, Int(cz * 1000) + oz + dy, c)
                    }
                }
            }
        }
        rect(0, 0, Arena.halfWidth, Arena.halfDepth, (52, 86, 50))
        for b in Arena.burrows { disc(b.x, b.z, 0.018, (40, 28, 20)) }
        if game.keep?.isEnabled == true { rect(Arena.keepCenter.x, Arena.keepCenter.z, 0.045, 0.045, (165, 160, 150)) }
        for wall in game.walls {
            let a = wall.a, b = wall.b
            for i in 0...60 { let t = Float(i) / 60; let p = a + (b - a) * t; disc(p.x, p.y, 0.005, (120, 80, 45)) }
        }
        for t in game.towers { disc(t.position.x, t.position.z, 0.016, (70, 150, 90)) }
        for wd in game.wardens { disc(wd.position.x, wd.position.z, 0.01, (60, 110, 210)) }
        for e in game.enemies.values where e.isAlive {
            let p = e.entity.position
            let r: Float = 0.009 * e.kind.scale
            let lift = max(0, min(p.y, 0.3))
            if lift > 0.01 { disc(p.x, p.z, r, (15, 15, 15)) } // shadow
            let color: (UInt8, UInt8, UInt8) = e.kind == .kite ? (250, 150, 60) : e.kind == .brute ? (110, 80, 140) : (175, 140, 220)
            disc(p.x, p.z - lift * 0.4, r * (1 + lift * 2), e.state == .grabbed ? (255, 230, 120) : color)
        }
        if let (spot, life) = slamFlash, life > 0 {
            disc(spot.x, spot.z, 0.11 * (1.3 - life * 3), (245, 190, 80), ring: true)
            slamFlash = (spot, life - Float(dt) * 6)
        }
        if game.wardHold > 0 { disc(game.wardCenter.x, game.wardCenter.z, game.wardRadius, (90, 215, 255), ring: true) }
        // Keep HP bar + embers bar along the bottom
        let hp = Int(Float(w - 40) * game.keepHP / game.keepMaxHP)
        for y in h - 22..<h - 12 { for x in 20..<20 + max(0, hp) { put(x, y, (90, 200, 90)) } }
        let em = min(w - 40, game.embers)
        for y in h - 9..<h - 4 { for x in 20..<20 + em { put(x, y, (240, 150, 50)) } }
        var data = Data("P6\n\(w) \(h)\n255\n".utf8)
        data.append(contentsOf: px)
        try? data.write(to: dir.appendingPathComponent(String(format: "f%05d.ppm", frameIndex)))
        frameIndex += 1
    }
}

// MARK: - Scenarios

@MainActor
func playThrough() {
    UserDefaults.standard.removeObject(forKey: "recordWave")
    UserDefaults.standard.removeObject(forKey: "recordChain")
    UserDefaults.standard.removeObject(forKey: Prefs.feats)
    let w = World()
    w.enableFrames()
    let game = w.game

    print("\n▶ Setup")
    w.idle(0.2)
    check(game.phase == .placing, "starts in placement")
    game.placeInFront()
    w.idle(0.1)
    check(game.board != nil && game.keep != nil, "board and keep placed")
    check(game.phase == .tutorial && game.enemies.count == 1, "training starts with one practice raider")
    check(game.hud?.parent === game.board, "HUD attached behind the board")
    // A 600 pt tall panel (0.44 m): its lower edge rises above the keep, whatever its height.
    game.hud?.headlessSize = SIMD3(0.41, 0.44, 0)
    w.idle(0.05)
    if let h = game.hud { check(abs(h.position.y - 0.22 - Arena.hudFloor) < 0.003, "HUD lower edge sits above the keep") }
    game.hud?.headlessSize = SIMD3(0.41, 0.30, 0)
    w.idle(0.05)
    if let h = game.hud { check(abs(h.position.y - 0.15 - Arena.hudFloor) < 0.003, "HUD follows its height as the panel shrinks") }

    w.idle(0.1)
    let hint = game.tutorialHint
    let dummyAt = game.enemies.values.first?.entity.position ?? .zero
    check(hint?.root.isEnabled == true && simd_length((hint!.root.position - dummyAt).flat) < 0.001,
          "a gold arrow hovers over the practice raider")
    Snapshot.take("01-training-start", w)
    w.gestureShot["fling"] = "02-training-fling"

    print("\n▶ Training, played with hand gestures")
    if let dummy = game.enemies.values.first { w.fling(dummy) }
    w.idle(1.5)
    check(game.tutorialStep == 1, "step 1: pinch-and-fling the raider (step now \(game.tutorialStep))")
    check(game.tutorialHint?.ring.isEnabled == true, "step 2 shows a pulsing ring where to slam")
    w.slam(at: SIMD3(0.1, 0, -0.1))
    w.idle(0.3)
    check(game.tutorialStep == 2 && game.enemies.count == 3, "step 2: Stone Fist slam, three raiders appear for the ward")
    let dummies = game.enemies.values.map { $0.entity.position }
    let center = dummies.reduce(SIMD3<Float>.zero, +) / Float(max(dummies.count, 1))
    w.gestureShot["ward"] = "03-training-ward"
    w.ward(at: center)
    w.idle(0.3)
    check(game.phase == .building, "step 3: ward banishes them and training ends (phase \(game.phase))")
    check(game.tutorialHint?.root.isEnabled != true, "training cue disappears once training ends")
    check(game.feats.isEmpty, "no feats are earned in training")
    check(game.embers == Tuning.startingEmbers, "starts building with \(Tuning.startingEmbers) embers")

    print("\n▶ Shop validation")
    game.selectedItem = .archerTower
    let before = game.embers
    w.tap(Arena.keepCenter + SIMD3(0.03, 0, 0))
    check(game.embers == before && game.towers.isEmpty, "can't build on top of the keep")
    w.tap(SIMD3(0.4, 0, 0))
    check(game.embers == before, "can't build off the board")
    w.tap(Arena.burrows[1])
    check(game.embers == before, "can't build on a burrow")
    w.tap(SIMD3(-0.11, 0, -0.07))
    check(game.towers.count == 1 && game.embers == before - ShopItem.archerTower.cost, "tower placed and paid for")
    check(game.price(of: .archerTower) == 190, "second tower costs more (\(game.price(of: .archerTower)))")
    game.selectedItem = .warden
    w.tap(SIMD3(-0.11, 0, -0.07))
    check(game.towers.count == 1 && game.wardens.isEmpty && game.towers[0].rank == 1 && game.toast == "Something is already there.",
          "can't stack a different defense on top of one")
    check(game.price(of: .warden) == ShopItem.warden.cost && game.owned(.archerTower) == 1, "prices only rise for what you own")

    print("\n▶ Ranks")
    game.selectedItem = nil
    let poor = game.embers
    w.tap(SIMD3(-0.11, 0, -0.07))
    check(game.towers[0].rank == 1 && game.embers == poor && game.toast?.contains("costs 240") == true,
          "rank 2 needs 240 embers (toast: \(game.toast ?? "-"))")
    game.embers += 1000
    let rich = game.embers
    w.tap(SIMD3(-0.105, 0, -0.065))
    check(game.towers[0].rank == 2 && game.embers == rich - 240, "pinching your tower ranks it up to 2 for 240")
    check(game.towers[0].entity.findEntity(named: "rank") != nil, "a pennant marks the ranked tower")
    game.selectedItem = .archerTower
    w.tap(SIMD3(-0.11, 0, -0.07))
    check(game.towers[0].rank == 3 && game.embers == rich - 240 - 420 && game.towers.count == 1,
          "with the same defense selected, pinching it ranks it up instead of stacking (rank 3 for 420)")
    w.tap(SIMD3(-0.11, 0, -0.07))
    check(game.towers[0].rank == 3 && game.toast?.contains("full rank") == true, "rank 3 is the top")
    game.selectedItem = .palisade
    w.tap(SIMD3(0.12, 0, 0.1))
    game.selectedItem = nil
    if let wall = game.walls.first {
        w.tap(wall.entity.position)
        check(wall.rank == 2 && wall.hp == Tuning.wallHP[1], "a ranked palisade is sturdier (\(wall.hp) HP)")
        // Undo, so the campaign below starts as before.
        wall.entity.removeFromParent()
        game.walls.removeAll()
    } else {
        check(false, "palisade for the rank test")
    }
    game.towers[0].rank = 1
    Models.setRankBadge(on: game.towers[0].entity, rank: 1, item: .archerTower, board: game.board)
    check(game.towers[0].entity.findEntity(named: "rank") == nil, "rank 1 has no pennant")
    game.embers = poor
    game.selectedItem = nil

    print("\n▶ Campaign: waves 1–5")
    var audio = 0
    for n in 1...Arena.totalWaves {
        w.shop()
        if n == 3 {
            game.selectedItem = .warden
            Snapshot.take("04-build-phase", w)
            game.selectedItem = nil
        }
        let embersBefore = game.embers
        game.startWave()
        w.recording = n == Arena.totalWaves
        check(game.phase == .wave && game.wave == n, "wave \(n) starts")
        let killsBefore = game.totalKills
        if n == 2 { w.shot(in: 12, "05-wave2") }
        if n == 3 { w.gestureShot["slam"] = "07-wave3-slam"; w.gestureShot["fling"] = "07b-wave3-fling" }
        if n == 4 { w.shot(in: 20, "06-wave4-kites") }
        if n == 5 { w.shot(in: 30, "08-wave5-warlord"); w.shot(in: 45, "09-wave5-late") }
        w.playWave()
        let newSounds = headlessAudioLog.count - audio
        audio = headlessAudioLog.count
        print(String(format: "    wave %d → keep %3.0f/%3.0f, embers %4d (was %d), kills +%d, best chain x%d, defenses %d/%d/%d, sounds %d",
                     n, game.keepHP, game.keepMaxHP, game.embers, embersBefore, game.totalKills - killsBefore,
                     game.bestChain, game.towers.count, game.wardens.count, game.walls.count, newSounds))
        w.recording = false
        if game.phase == .defeat { break }
        check(n < Arena.totalWaves ? game.phase == .building : game.phase == .victory,
              n < Arena.totalWaves ? "wave \(n) cleared, back to building" : "wave 5 cleared: VICTORY")
    }
    check(game.phase == .victory, "campaign won by the bot")
    check(game.runStars == GameController.stars(keepLeft: game.keepHP / game.keepMaxHP) && game.runStars >= 1,
          "the win is rated \(game.runStars) star(s) for \(Int(game.keepHP / game.keepMaxHP * 100))% of the keep left")
    w.idle(0.3)
    Snapshot.take("10-victory", w)
    check(game.recordWave == Arena.totalWaves, "record wave saved (\(game.recordWave))")
    check(UserDefaults.standard.integer(forKey: "recordWave") == Arena.totalWaves, "record persisted to UserDefaults")
    print("    feats earned: \(Feat.allCases.filter { game.feats.contains($0) }.map(\.title).joined(separator: ", "))")
    check(game.feats.contains(.victory) && Feat.load().contains(.victory), "winning earns The Keep Stands, saved across launches")
    check(game.feats.contains(.warlord), "felling the Warlord earns its feat")
    check(game.runDifficulty == .hard || !game.feats.contains(.unbreakable), "Unbreakable only on Warlord difficulty")
    check(game.latestFeat != nil, "the HUD shows the newest feat")
    w.idle(5.5)
    check(game.latestFeat == nil, "the feat notice clears after a few seconds")
    let featCount = game.feats.count
    game.earn(.victory)
    check(game.feats.count == featCount && game.latestFeat == nil, "a feat is earned only once")
    let fresh = Feat.allCases.filter { !game.feats.contains($0) }.prefix(2)
    if fresh.count == 2 {
        fresh.forEach { game.earn($0) }
        check(game.latestFeat == fresh.first, "two feats at once: the first is announced")
        w.idle(5.2)
        check(game.latestFeat == fresh.last, "then the second gets its turn")
        w.idle(4.2)
        check(game.latestFeat == nil, "and the notice clears after the queue")
    }

    print("\n▶ Endless mode")
    game.continueEndless()
    check(game.phase == .building && game.endless, "endless mode continues from the victory screen")
    for _ in 0..<2 {
        w.shop()
        game.startWave()
        let queued = game.enemiesLeft
        w.playWave()
        print(String(format: "    %@ (%d raiders) → keep %3.0f, embers %d, phase %@",
                     game.waveTitle, queued, game.keepHP, game.embers, "\(game.phase)"))
        if game.phase == .defeat { break }
    }
    check(game.wave >= 6, "played into endless waves (reached wave \(game.wave))")
    if game.phase == .building {
        game.embers += 5000
        let spots: [SIMD3<Float>] = [[-0.25, 0, 0.15], [0.25, 0, 0.15], [-0.2, 0, -0.15], [0.2, 0, -0.15], [0, 0, 0.18], [-0.28, 0, 0.0]]
        game.selectedItem = .archerTower
        for spot in spots { game.selectedItem = .archerTower; w.tap(spot) }
        check(game.towers.count == Tuning.maxPerDefense, "defense cap holds even with 5000 spare embers (\(game.towers.count) towers)")
        game.embers -= 5000
        game.embers = max(game.embers, 0)
    }
    if game.phase == .building {
        // A Ward over a crowd: one chain label that adds up the embers, not a stack of them.
        game.startWave()
        w.idle(9)
        let labels = { game.effects.root.children.filter { $0.components.has(BillboardComponent.self) }.count }
        let crowd = game.enemies.values.filter { $0.isAlive && !$0.kind.isBoss && $0.state == .walking }.count
        // The biggest Ward a player can cast (0.13 m), over the thickest part of the crowd.
        let alive = game.enemies.values.filter { $0.isAlive && !$0.kind.isBoss && $0.state == .walking }.map { $0.entity.position.flat }
        let center = alive.max { a, b in alive.filter { simd_distance($0, a) < 0.13 }.count < alive.filter { simd_distance($0, b) < 0.13 }.count } ?? .zero
        let caught = alive.filter { simd_distance($0, center) <= 0.13 }.count
        let before = labels()
        game.wardCooldown = 0
        game.fireWard(at: center, radius: 0.13)
        check(crowd >= 4 && caught >= 3 && labels() - before <= 2,
              "a Ward routing \(caught) raiders at once shows one chain label (\(labels() - before) new labels)")
        w.playWave()
    }

    print("\n▶ Defeat and restart")
    if game.phase == .building {
        game.startWave()
        // Hands off: let the raiders win.
        w.shot(in: 14, "11-overrun")
        var waited: Float = 0
        while game.phase != .defeat && waited < 600 { w.idle(0.1); waited += 0.1 }
    }
    check(game.phase == .defeat, "keep falls when nobody defends it")
    w.shot(in: 0.8, "12-defeat-crumble")
    w.shot(in: 3.2, "13-defeat-ruins")
    w.idle(3.5)
    check(game.keep?.isEnabled == false, "keep crumbled into the table")
    check(game.enemies.isEmpty, "raiders cleared on defeat")
    check(game.ruins?.isEnabled == true && game.ruins?.scale.y == 1, "ruins rise where the keep stood")
    check(game.celebrants.count == 5 && game.celebrants.allSatisfy { $0.root.parent === game.board },
          "gnawlings dance on the rubble")
    check(game.celebrants.allSatisfy { $0.root.components[PhysicsBodyComponent.self] == nil },
          "the dancers are scenery: no physics, nothing to grab")
    game.restart()
    w.idle(0.2)
    check(game.phase == .building && game.wave == 0 && game.keepHP == game.keepMaxHP, "restart resets the run")
    check(game.keep?.isEnabled == true && game.towers.isEmpty, "keep restored, defenses cleared")
    check(game.ruins?.isEnabled == false && game.celebrants.isEmpty, "restart sweeps away the ruins and the dancers")

    print("\n▶ Impact damage: lift a raider high and drop it")
    game.startWave()
    w.idle(7)
    if let e = game.enemies.values.first(where: { $0.isAlive && $0.state == .walking }) {
        let smashesBefore = headlessAudioLog.filter { $0 == "smash.wav" }.count
        var hand = e.worldCenter
        for _ in 0..<5 { w.step(right: HandPose(pinchAt: hand, pinched: false)) }
        for _ in 0..<4 { w.step(right: HandPose(pinchAt: hand, pinched: true)) }
        check(e.state == .grabbed, "raider grabbed")
        let up = w.board.convert(direction: SIMD3(0, 0.5, 0), to: nil)
        for _ in 0..<45 { hand += up * dt; w.step(right: HandPose(pinchAt: hand, pinched: true)) }
        for _ in 0..<20 { w.step(right: HandPose(pinchAt: hand, pinched: true)) }
        check(e.entity.position.y > 0.2, String(format: "lifted to %.2f m above the table", e.entity.position.y))
        w.step(right: HandPose(pinchAt: hand, pinched: false))
        w.idle(1.2)
        let smashes = headlessAudioLog.filter { $0 == "smash.wav" }.count - smashesBefore
        check(smashes > 0 && (!e.isAlive || e.hp < e.maxHP), "dropped raider hits the table and takes SMASH damage (hp \(Int(e.hp)), alive \(e.isAlive))")
    }
    // The raider farthest from the keep, so it is still walking (not at the walls) a second later.
    if let e = game.enemies.values.filter({ $0.isAlive && $0.state == .walking })
        .max(by: { simd_length($0.entity.position - Arena.keepCenter) < simd_length($1.entity.position - Arena.keepCenter) }) {
        let thudsBefore = headlessAudioLog.filter { $0 == "thud.wav" }.count
        let hand = e.worldCenter + w.board.convert(direction: SIMD3(0, 0.03, 0), to: nil)
        for _ in 0..<5 { w.step(right: HandPose(pinchAt: e.worldCenter, pinched: false)) }
        for _ in 0..<4 { w.step(right: HandPose(pinchAt: e.worldCenter, pinched: true)) }
        for _ in 0..<20 { w.step(right: HandPose(pinchAt: hand, pinched: true)) }
        w.step(right: HandPose(pinchAt: hand, pinched: false))
        w.idle(1)
        let thuds = headlessAudioLog.filter { $0 == "thud.wav" }.count - thudsBefore
        check(thuds > 0 && e.isAlive && e.state == .walking, "a gentle 3 cm drop lands unhurt and the raider walks on (state \(e.state))")
    }

    print("\n▶ Fallback controls (simulator, no hand tracking)")
    if let e = game.enemies.values.first(where: { $0.isAlive }) {
        let hp = e.hp
        game.handleTap(on: e.entity, worldPoint: e.worldCenter)
        w.step()
        check(e.hp < hp || !e.isAlive, "look-and-pinch on a raider flicks it")
    }
    let slamBefore = game.slamCharge
    w.tap(SIMD3(0, 0, -0.1))
    w.idle(0.1)
    check(game.slamCharge < slamBefore, "look-and-pinch on the board slams")
    w.tap(SIMD3(0, 0, -0.1))
    w.idle(0.1)
    check(game.wardCharge < 1, "second board tap wards while slam recharges")

    print("\n▶ Leave and come back")
    game.resetToPlacement()
    w.idle(0.2)
    check(game.phase == .placing && game.board == nil
          && game.root.children.allSatisfy { ["handGlow", "touchRing"].contains($0.name) },
          "leaving clears the scene (only the hand outline and the touch ring stay)")
    game.placeInFront()
    w.idle(0.2)
    check(game.phase == .tutorial, "placing again restarts training")
    game.skipTutorial()
    check(game.phase == .building, "training can be skipped")

    print(String(format: "\nSimulated %.0f s of play in %d frames.", w.time, w.frames))
}


/// Run last, after every section has had its chance to make noise.
@MainActor
func soundChecks() {
    let counts = Dictionary(grouping: headlessAudioLog, by: { $0 }).mapValues(\.count)
    print("\n▶ Sounds played: " + counts.sorted { $0.key < $1.key }.map { "\($0.key.replacingOccurrences(of: ".wav", with: "")) \($0.value)" }.joined(separator: ", "))
    let missing = Sound.allCases.map { "\($0.rawValue).wav" }.filter { counts[$0] == nil }
    check(missing.isEmpty, "every sound effect fired at least once" + (missing.isEmpty ? "" : " (missing: \(missing))"))
    for sound in Sound.allCases {
        let file = "/src/Palmkeep/Resources/Sounds/\(sound.rawValue).wav"
        if !FileManager.default.fileExists(atPath: file) { failures.append("missing \(file)") }
    }
}

/// The Warlord, pause, difficulty and audio settings.
@MainActor
func featureChecks() {
    print("\n▶ Wave preview")
    do {
        for n in [1, 3, 5, 9, 10] {
            let made = Waves.make(n, crowd: 1.3)
            let preview = Waves.preview(n, crowd: 1.3)
            let matches = preview.allSatisfy { entry in made.filter { $0.kind == entry.kind }.count == entry.count }
                && preview.map(\.count).reduce(0, +) == made.count
            check(matches, "wave \(n) preview counts match what spawns (\(preview.map { "\($0.count) \($0.kind)" }))")
        }
        let w = World()
        let game = w.game
        game.placeInFront()
        game.skipTutorial()
        game.wave = 2
        let p3 = game.nextWavePreview
        check(p3.first { $0.kind == .digger }?.isNew == true && p3.first { $0.kind == .gnawling }?.isNew == false,
              "the wave 3 preview tags Diggers as NEW")
        game.wave = 4
        check(game.nextWavePreview.contains { $0.kind == .warlord && $0.isNew }, "the wave 5 preview warns of the Warlord")
        check(game.nextWaveTwist == nil && (1...Arena.totalWaves).allSatisfy { Waves.twist(for: $0) == nil }, "campaign waves have no twist")
        let twists = (6...10).compactMap { Waves.twist(for: $0) }
        check(Set(twists.map { "\($0)" }).count == WaveTwist.allCases.count, "endless waves 6 to 10 bring every twist once (\(twists.map(\.title)))")
        let swarm = (6...12).first { Waves.twist(for: $0) == .swarm }!
        let plain = Waves.baseGnawlings(swarm), swarmed = Waves.preview(swarm, crowd: 1).first { $0.kind == .gnawling }!.count
        check(Float(swarmed) >= Float(plain) * 1.4, "a Swarm wave sends half again as many gnawlings (\(plain) → \(swarmed))")
        // Swift and Armored change the raiders themselves.
        let w2 = World()
        let g2 = w2.game
        g2.placeInFront()
        g2.skipTutorial()
        g2.endless = true
        g2.wave = (6...12).first { Waves.twist(for: $0) == .swift }! - 1
        g2.startWave()
        check(g2.toast?.contains(WaveTwist.swift.title) == true, "the twist is called out when the wave starts")
        let quick = g2.spawnEnemy(.gnawling, at: Arena.burrows[1])
        check(quick?.speedScale == WaveTwist.swift.speedScale, "Swift raiders walk faster")
        g2.clearBattlefield()
    }

    print("\n▶ Review fixes")
    do {
        let w = World()
        let game = w.game
        game.placeInFront()
        // Training step 3 with the practice raiders slammed away: they come back.
        if let dummy = game.enemies.values.first { w.fling(dummy) }
        w.idle(1.5)
        w.slam(at: SIMD3(0.1, 0, -0.1))
        w.idle(0.3)
        check(game.tutorialStep == 2, "reached the ward step")
        game.slamCooldown = 0
        w.slam(at: SIMD3(-0.15, 0, -0.12))
        w.idle(2)
        let back = game.enemies.values.filter { $0.isAlive && $0.stationary }.count
        check(back == 3, "practice raiders come back if you slam them instead of warding (\(back))")
        game.skipTutorial()
        // Chains don't carry into the next wave.
        game.chain = 7
        game.lastKillTime = game.clock
        game.startWave()
        check(game.chain == 0, "kill chains reset when a wave starts")
        // Abandoning a run mid-wave keeps the record of finished waves.
        game.wave = 3
        game.bestChain = 999
        game.resetToPlacement()
        check(game.recordChain >= 999 && game.recordWave >= 2, "moving the board mid-run keeps the best chain and finished waves")
        game.resetRecords()
    }

    print("\n▶ The Digger")
    do {
        check(Waves.make(3).contains { $0.kind == .digger } && !Waves.make(2).contains { $0.kind == .digger },
              "diggers first tunnel in on wave 3")
        let w = World()
        let game = w.game
        game.placeInFront()
        game.skipTutorial()
        game.selectedItem = .palisade
        w.tap(SIMD3(0, 0, -0.16))
        // And a tight one right where a digger from the north will surface: it comes up past it.
        game.embers += 500
        game.selectedItem = .palisade
        w.tap(SIMD3(0, 0, -0.05))
        game.selectedItem = nil
        check(game.walls.count == 2, "a palisade close to the keep (\(game.toast ?? ""))")
        game.startWave()
        game.spawnQueue.removeAll()
        guard let digger = game.spawnEnemy(.digger, at: Arena.burrows[0]) else { return check(false, "spawn digger") }
        check(digger.state == .burrowing && digger.visual.isEnabled == false && digger.mound != nil,
              "a digger travels underground: only its mound shows")
        check(game.toast?.contains("Driller") == true, "the first digger of a run explains itself")
        check(digger.entity.components[CollisionComponent.self]?.mode == .trigger,
              "nothing bounces off the empty air above a mound (trigger collision while underground)")
        w.idle(1)
        check(!w.fling(digger) && digger.state == .burrowing, "you can't pinch a digger out of the ground")
        w.idle(2.5)
        Snapshot.take("14-digger-mound", w)
        game.slamCooldown = 0
        w.slam(at: digger.entity.position.flat)
        w.idle(0.12)
        Snapshot.take("15-digger-unearthed", w)
        check(digger.state != .burrowing && digger.visual.isEnabled && digger.mound == nil,
              "a Stone Fist on the mound digs it out (state \(digger.state))")
        check(digger.entity.components[CollisionComponent.self]?.mode == .default, "a surfaced digger is solid again")
        // A second digger left alone surfaces by the keep, under any palisade.
        guard let lone = game.spawnEnemy(.digger, at: SIMD3(0, 0, -0.21)) else { return check(false, "spawn digger 2") }
        var t: Float = 0
        while lone.state == .burrowing && t < 30 { w.idle(0.1); t += 0.1 }
        let d = simd_length((lone.entity.position - Arena.keepCenter).flat)
        check(lone.state != .burrowing && d < Arena.keepRadius + 0.04 && !game.walls.isEmpty,
              "left alone it tunnels under the palisade and bursts out by the keep (\(t) s, \(d) m)")
        var chewedWall = false
        for _ in 0..<30 {
            w.idle(0.1)
            if case .attackingWall = lone.state { chewedWall = true }
        }
        check(!chewedWall && lone.state == .attackingKeep,
              "it doesn't turn back to chew the palisade it tunnelled under (state \(lone.state))")
    }

    print("\n▶ Hand feel")
    do {
        UserDefaults.standard.removeObject(forKey: Prefs.handFeel)
        let w = World()
        let game = w.game
        check(game.feel == HandFeel(), "hand feel starts at the defaults")
        game.placeInFront()
        game.skipTutorial()
        game.startWave()
        game.spawnQueue.removeAll()
        guard let raider = game.spawnEnemy(.gnawling, at: SIMD3(0.2, 0, 0.1)) else { return check(false, "spawn raider") }
        raider.spawnPop = 0
        w.idle(0.2)
        // A loose 2.4 cm pinch: too loose by default, a grab once the pinch is set to Light.
        let spot = raider.worldCenter
        let loose = { (on: Bool) in HandPose(pinchAt: spot, pinched: on, gap: 0.024) }
        for _ in 0..<5 { w.step(right: loose(false)) }
        for _ in 0..<4 { w.step(right: loose(true)) }
        check(raider.state != .grabbed, "a loose pinch doesn't grab at the default setting")
        for _ in 0..<3 { w.step(right: loose(false)) }
        game.feel.pinchClose = 0.028
        for _ in 0..<4 { w.step(right: loose(true)) }
        check(raider.state == .grabbed, "the same pinch grabs once Pinch is set toward Light")
        w.step(right: HandPose(pinchAt: spot, pinched: false))
        check(HandFeel.load().pinchClose == 0.028, "hand feel is saved")
        game.feel.hudFloor = 0.3
        game.hud?.headlessSize = SIMD3(0.41, 0.4, 0)
        w.idle(0.05)
        if let h = game.hud { check(abs(h.position.y - 0.2 - 0.3) < 0.003, "Panel height moves the HUD") }
        game.feel = HandFeel()
        check(HandFeel.load() == HandFeel(), "reset restores the defaults")
    }

    print("\n▶ Bramble Patch")
    do {
        let w = World()
        let game = w.game
        game.placeInFront()
        game.skipTutorial()
        let spot = SIMD3<Float>(0, 0, -0.1)
        game.selectedItem = .bramble
        let before = game.embers
        w.tap(spot)
        game.selectedItem = nil
        check(game.brambles.count == 1 && game.embers == before - ShopItem.bramble.cost, "a bramble patch is planted for \(ShopItem.bramble.cost) embers")
        let planted = game.brambles[0].entity
        check(planted.scale.y < 0.1, "a new defense starts flat on the table")
        w.idle(0.7)
        check(abs(planted.scale.y - 1) < 1e-3 && game.rising.isEmpty, "and rises to full height")
        check(game.brambles.first?.entity.components[CollisionComponent.self] == nil, "brambles have no collision: raiders wade in and land in them")
        game.startWave()
        game.spawnQueue.removeAll()
        // One raider walks the lane through the patch; time a step outside and a step inside.
        guard let raider = game.spawnEnemy(.gnawling, at: SIMD3(0, 0, -0.2)) else { return check(false, "spawn raider") }
        raider.spawnPop = 0
        raider.emerging = 0
        var p0 = raider.entity.position
        w.idle(0.5)
        let outside = simd_length((raider.entity.position - p0).flat) / 0.5
        while raider.isAlive && game.bramble(at: raider.entity.position) == nil && raider.entity.position.z < 0 { w.idle(0.05) }
        let hpIn = raider.hp
        p0 = raider.entity.position
        w.idle(0.5)
        let inside = simd_length((raider.entity.position - p0).flat) / 0.5
        check(inside < outside * 0.6, String(format: "raiders wade through at half pace (%.3f vs %.3f m/s)", inside, outside))
        w.idle(0.8)
        check(raider.hp < hpIn || !raider.isAlive, "the thorns bite while they push through (hp \(Int(hpIn)) → \(Int(raider.hp)))")
        // Thrown into the thorns: a bigger bite on landing.
        guard let tossed = game.spawnEnemy(.brute, at: SIMD3(0.12, 0, -0.1)) else { return check(false, "spawn brute") }
        tossed.spawnPop = 0
        w.idle(0.1)
        game.launch(tossed, worldVelocity: w.board.convert(direction: SIMD3(-0.55, 0.6, 0), to: nil))
        var t: Float = 0
        while tossed.state == .airborne && t < 4 { w.idle(0.05); t += 0.05 }
        let landedIn = game.bramble(at: tossed.entity.position) != nil
        check(!landedIn || tossed.hp <= tossed.maxHP - Tuning.brambleLanding + 0.01 || !tossed.isAlive,
              "a raider thrown into the thorns takes extra damage (landed in: \(landedIn), hp \(Int(tossed.hp))/\(Int(tossed.maxHP)))")
        // Ranks grow the patch.
        let patch = game.brambles[0]
        let r1 = patch.radius
        game.embers += 1000
        game.phase = .building
        w.tap(spot)
        check(patch.rank == 2 && patch.radius > r1 && patch.entity.scale.x > 1, "ranking a bramble widens it (radius \(patch.radius))")
        game.clearBattlefield()
        check(game.brambles.isEmpty, "brambles are cleared with the battlefield")
    }

    print("\n▶ Floating text")
    do {
        let fx = Effects()
        let spot = SIMD3<Float>(0.1, 0.05, 0.1)
        for label in ["BANISHED +14", "DOUBLE x2 +18", "TRIPLE x3 +20"] { fx.floatText(label, at: spot) }
        let heights = fx.root.children.map(\.position.y)
        check(heights.count == 3 && zip(heights, heights.dropFirst()).allSatisfy { $1 - $0 >= 0.012 },
              "a burst of kill labels stacks instead of overlapping (\(heights.map { ($0 * 1000).rounded() }) mm)")
        fx.update(dt: 0.6)
        fx.floatText("LATER", at: spot)
        check(fx.root.children.last?.position.y == spot.y, "labels start at the kill spot once the column has cleared")
        fx.clear()
        fx.title("WAVE CLEARED", at: spot, color: .white)
        fx.update(dt: 0.5)
        fx.title("THE KEEP HAS FALLEN", at: spot, color: .white)
        check(fx.root.children.count == 1, "a new title replaces the one still on screen")
        fx.update(dt: 1.7)
        let title = fx.root.children.first?.components[OpacityComponent.self]?.opacity ?? 0
        check(title == 1, "banners stay fully readable for their first ~1.8 s (opacity \(title) at 1.7 s)")
    }
    print("\n▶ The Warlord")
    check(Waves.make(5).filter { $0.kind.isBoss }.count == 1, "wave 5 brings exactly one Warlord, whatever the crowd size")
    check(Waves.make(4).allSatisfy { !$0.kind.isBoss } && Waves.make(6).allSatisfy { !$0.kind.isBoss },
          "no Warlord on waves 4 and 6")
    check(Waves.make(10).filter { $0.kind.isBoss }.count == 1, "endless wave 10 brings a Warlord")
    let w = World()
    let game = w.game
    game.placeInFront()
    game.skipTutorial()
    game.startWave()
    let bossSpot = SIMD3<Float>(0, 0, -0.15)
    guard let boss = game.spawnEnemy(.warlord, at: bossSpot) else { return check(false, "spawn Warlord") }
    w.step()
    check(game.bossHealth == 1 && boss.healthFill != nil && (boss.puppet != nil || Art.loadedCount == 0), "Warlord has a HUD bar, a health bar and an animated model")
    // Try to pinch it.
    for _ in 0..<5 { w.step(right: HandPose(pinchAt: boss.worldCenter, pinched: false)) }
    for _ in 0..<4 { w.step(right: HandPose(pinchAt: boss.worldCenter, pinched: true)) }
    check(boss.state != .grabbed && (game.toast ?? "").contains("mighty"), "the Warlord can't be lifted (toast: \(game.toast ?? "-"))")
    for _ in 0..<4 { w.step() }
    let before = game.enemies.count
    let roars = headlessAudioLog.filter { $0 == "roar.wav" }.count
    w.idle(Tuning.bossRallyEvery + 0.3 + max(boss.emerging, 0))
    check(game.enemies.count >= before + Tuning.bossRallySize && headlessAudioLog.filter { $0 == "roar.wav" }.count > roars,
          "it roars and rallies \(Tuning.bossRallySize) gnawlings (\(before) → \(game.enemies.count) raiders)")
    let hp = boss.hp
    w.ward(at: boss.entity.position.flat)
    check(boss.isAlive && abs((hp - boss.hp) - boss.maxHP * Tuning.bossWardShare) < 1,
          String(format: "a Ward burns %.0f%% of its health instead of banishing it", (hp - boss.hp) / boss.maxHP * 100))
    w.idle(Tuning.slamCooldown)
    let hp2 = boss.hp
    w.slam(at: boss.entity.position.flat)
    check(boss.isAlive && boss.hp < hp2 && boss.state != .airborne, "Stone Fist hurts it but can't knock it over")
    let victories = headlessAudioLog.filter { $0 == "victory.wav" }.count
    game.damage(boss, boss.hp + 1, reason: "TEST")
    check(!boss.isAlive && game.bossHealth == nil && headlessAudioLog.filter { $0 == "victory.wav" }.count > victories,
          "defeating it clears the boss bar with a fanfare")

    print("\n▶ Pause")
    let thrown = game.enemies.values.first { $0.isAlive && $0.state == .walking }!
    game.launch(thrown, worldVelocity: w.board.convert(direction: SIMD3(0.3, 1.2, 0), to: nil))
    w.idle(0.1)
    game.pause()
    let frozenAt = thrown.entity.position
    let queue = game.spawnQueue.count
    let wallClock = game.waveClock
    w.idle(2)
    check(game.paused && simd_distance(thrown.entity.position, frozenAt) < 1e-4 && game.waveClock == wallClock && game.spawnQueue.count == queue,
          "pause freezes thrown raiders mid-air, spawns and the wave clock")
    game.resume()
    w.idle(0.2)
    check(!game.paused && simd_distance(thrown.entity.position, frozenAt) > 0.01, "resume picks the throw back up")

    print("\n▶ Difficulty and audio settings")
    let oldDifficulty = game.difficulty
    game.difficulty = .easy
    game.resetToPlacement()
    game.placeInFront()
    game.skipTutorial()
    check(game.keepMaxHP == Difficulty.easy.keepHP && game.embers == Difficulty.easy.startingEmbers,
          "Squire: sturdier keep (\(Int(game.keepMaxHP))) and more embers (\(game.embers))")
    game.startWave()
    let easyCount = game.enemiesLeft
    game.difficulty = .hard
    game.restart()
    game.startWave()
    check(game.enemiesLeft > easyCount && game.keepMaxHP < Tuning.keepHP, "Warlord difficulty: bigger hordes (\(easyCount) → \(game.enemiesLeft)) and a weaker keep")
    check(UserDefaults.standard.string(forKey: Prefs.difficulty) == "hard", "difficulty is remembered")
    let battle = headlessAudioLog.filter { $0 == "music_battle.wav" }.count
    let calm = headlessAudioLog.filter { $0 == "music_calm.wav" }.count
    check(battle > 0 && calm > 0, "calm music while building, battle music during waves (\(calm)/\(battle))")
    game.musicOn = false
    game.soundEffectsOn = false
    let logged = headlessAudioLog.count
    w.idle(3)
    game.restart()
    w.idle(0.5)
    check(headlessAudioLog.count == logged, "music and sound toggles silence everything")
    game.musicOn = true
    game.soundEffectsOn = true
    game.difficulty = oldDifficulty
    game.resetRecords()
    check(game.recordWave == 0 && UserDefaults.standard.object(forKey: Prefs.recordWave) == nil, "records can be reset")
    check(game.feats.isEmpty && Feat.load().isEmpty, "resetting records clears feats too")
}

/// The gauntlet ring, javelins, turning a raider, and the thumbs on the end screen.
@MainActor
func gauntletChecks() {
    print("\n▶ Gauntlet: weapon ring, javelins, turning raiders, thumbs")
    let w = World()
    let game = w.game
    game.placeInFront()
    w.idle(0.1)
    game.skipTutorial()
    game.startWave()
    game.spawnQueue.removeAll()
    func stand(_ kind: EnemyKind, _ at: SIMD3<Float>) -> Enemy {
        let e = game.spawnEnemy(kind, at: at)!
        e.state = .idle
        e.emerging = 0
        e.spawnPop = 1
        return e
    }
    let anchor = stand(.brute, SIMD3(-0.3, 0, 0.19))
    anchor.hp = 10_000

    // The ring rides on the back of the left hand; touching it with the right index switches weapons.
    let leftSpot = SIMD3<Float>(-0.15, 0.15, 0.2)
    let left = HandPose(pinchAt: w.world(leftSpot), pinched: false)
    w.step(left: left)
    let ring = game.gauntlet.ring
    check(ring?.isEnabled == true && game.gauntlet.weapon == .hands, "the gauntlet ring shows on the back of the left hand")
    let back = GameController.backOfHand(left, left: true)
    check(simd_dot(back.normal, left.wrist - left.pinchPoint) != 0, "back-of-hand frame is defined")
    var touch = HandPose(pinchAt: w.world(SIMD3(0.15, 0.15, 0.2)), pinched: false)
    touch.indexTip = back.center
    w.step(left: left, right: touch)
    check(game.gauntlet.weapon == .javelin, "touching the ring switches to javelins")
    w.step(left: left, right: touch)
    check(game.gauntlet.weapon == .javelin, "holding the touch doesn't flip it back")
    for _ in 0..<60 { w.step(left: left) }
    w.step(left: left, right: touch)
    check(game.gauntlet.weapon == .hands, "touching it again switches back")
    for _ in 0..<60 { w.step(left: left) }
    w.step(left: left, right: touch)
    check(game.gauntlet.weapon == .javelin, "and again to javelins")

    // Javelin: pinch the air to conjure one, throw it at a raider.
    let victim = stand(.gnawling, SIMD3(0.05, 0, -0.05))
    let start = SIMD3<Float>(0.05, 0.06, 0.18)
    let aim = simd_normalize(victim.entity.position + SIMD3(0, 0.024, 0) - start)
    for _ in 0..<3 { w.step(right: HandPose(pinchAt: w.world(start), pinched: false)) }
    w.step(right: HandPose(pinchAt: w.world(start), pinched: true))
    check(game.gauntlet.javelins[1] != nil, "pinching the air conjures a javelin")
    for k in 1...8 { w.step(right: HandPose(pinchAt: w.world(start + aim * 0.022 * Float(k)), pinched: true)) }
    w.step(right: HandPose(pinchAt: w.world(start + aim * 0.022 * 9), pinched: false))
    check(game.gauntlet.javelins[1] == nil && !game.longbow.shots.isEmpty, "a flick throws it")
    w.idle(0.4)
    check(!victim.isAlive, "the javelin takes the raider down")
    // A gentle release just drops it.
    w.idle(0.5)
    w.step(right: HandPose(pinchAt: w.world(start), pinched: true))
    let shotsBefore = game.longbow.shots.filter { $0.stuck == nil }.count
    for _ in 0..<5 { w.step(right: HandPose(pinchAt: w.world(start), pinched: true)) }
    w.step(right: HandPose(pinchAt: w.world(start), pinched: false))
    check(game.gauntlet.javelins[1] == nil && game.longbow.shots.filter { $0.stuck == nil }.count == shotsBefore,
          "letting go without a throw drops the javelin")

    // Cup a raider between your open palms and hold: it turns to your side.
    game.gauntlet.weapon = .hands
    let mark = stand(.gnawling, SIMD3(0.12, 0, 0.0))
    let c = w.world(mark.entity.position + SIMD3(0, 0.022, 0))
    let x = w.board.convert(direction: SIMD3(1, 0, 0), to: nil)
    let cupL = HandPose(palmAt: c - x * 0.05, facing: x)
    let cupR = HandPose(palmAt: c + x * 0.05, facing: -x)
    w.step(left: cupL, right: cupR)
    check(mark.spellbound && game.gauntlet.captureRing?.isEnabled == true, "cupping a raider holds it, with a filling ring")
    let killsBefore = game.totalKills
    for _ in 0..<90 { w.step(left: cupL, right: cupR) }
    check(game.gauntlet.turned.count == 1 && game.enemies[mark.entity.id] == nil && game.feats.contains(.turncoat)
          && game.totalKills == killsBefore, "held long enough, it turns to your side (Turncoat)")
    let foe = stand(.gnawling, SIMD3(0.2, 0, 0.0))
    let hp = foe.hp
    w.idle(3)
    check(!foe.isAlive || foe.hp < hp, "the turned raider fights its old horde")
    check(game.gauntlet.captureCooldown > 0, "turning has a cooldown")
    // Brutes and the Warlord can't be turned.
    let big = stand(.brute, SIMD3(-0.12, 0, 0.0))
    check(!game.canTurn(big), "brutes are too strong-willed to turn")
    w.idle(Tuning.turnedLife)
    check(game.gauntlet.turned.isEmpty, "turned raiders crumble when their time is up")

    // End screen: thumbs up plays again, thumbs down goes back to choosing a table.
    game.phase = .defeat
    let hand = w.world(SIMD3(0, 0.2, 0.25))
    for _ in 0..<3 { w.step(right: HandPose(thumbsAt: hand, up: true)) }
    check(game.thumbsProgress > 0, "a thumbs up starts filling")
    for _ in 0..<70 { w.step(right: HandPose(thumbsAt: hand, up: true)) }
    check(game.phase == .building && game.wave == 0, "thumbs up plays again")
    game.phase = .victory
    for _ in 0..<70 { w.step(right: HandPose(thumbsAt: hand, up: false)) }
    check(game.phase == .placing && game.board == nil, "thumbs down goes back to choosing a table")
    check(GameController.thumbs(HandPose(fistAt: hand)) == 0 && GameController.thumbs(HandPose(pinchAt: hand, pinched: false)) == 0,
          "a plain fist or an open hand isn't a thumbs vote")
}


/// The in-world shop, touching the table to set the board, the hand outline and the movable panel.
@MainActor
func tableChecks() {
    print("\n▶ Market stall, touch the table, hand outline, movable panel")
    // Touch two desk corners: point, hold the fingertip still on the front-left corner, then on
    // the back-right one, and the board fills the desk between them.
    let w = World()
    let game = w.game
    let spot = SIMD3<Float>(0.2, 0.74, -0.5)
    func pointing(at p: SIMD3<Float>) -> HandPose {
        var pose = HandPose(pinchAt: p, pinched: false)
        pose.indexTip = p + SIMD3(0, 0.007, 0)
        pose.indexKnuckle = pose.indexTip + SIMD3(0, 0.03, 0.065)
        pose.middleTip = pose.middleKnuckle + SIMD3(0, -0.03, 0)
        pose.ringTip = pose.ringKnuckle + SIMD3(0, -0.03, 0)
        pose.littleTip = pose.littleKnuckle + SIMD3(0, -0.03, 0)
        return pose
    }
    let point = pointing(at: spot)
    check(point.isPointing && !HandPose(pinchAt: spot, pinched: false).isPointing, "a pointing finger is told apart from an open hand")
    for _ in 0..<30 { w.step(right: point) }
    check(game.phase == .placing && game.touch.ring?.isEnabled == true, "holding a fingertip on the table fills a ring")
    for _ in 0..<60 { w.step(right: point) }
    check(game.board == nil && game.touch.firstCorner != nil && game.touch.cornerMark != nil,
          "the first corner held is marked, and the game asks for the opposite corner")
    for _ in 0..<90 { w.step(right: point) }
    check(game.board == nil, "holding the same corner again doesn't count as the second one")
    // A 1.0 m by 0.6 m desk: back-right is to the right and away from you.
    let back = spot + SIMD3<Float>(1.0, 0, -0.6)
    for _ in 0..<90 { w.step(right: pointing(at: back)) }
    check(game.board != nil && game.touch.firstCorner == nil && game.touch.cornerMark == nil,
          "holding the back-right corner sets the board")
    if let board = game.board {
        check(abs(board.position.y - spot.y) < 0.003, "the board sits flush with the desk top")
        // Every corner of the play area and the market stall lies on the desk.
        let lo = SIMD2<Float>(min(spot.x, back.x), min(spot.z, back.z))
        let hi = SIMD2<Float>(max(spot.x, back.x), max(spot.z, back.z))
        var inside = true
        for x in [-Arena.halfWidth, Arena.halfWidth, Tuning.marketSpot.x + 0.1] {
            for z in [-Arena.halfDepth, Arena.halfDepth] {
                let p = board.convert(position: SIMD3(x, 0, z), to: nil)
                if p.x < lo.x - 0.005 || p.x > hi.x + 0.005 || p.z < lo.y - 0.005 || p.z > hi.y + 0.005 { inside = false }
            }
        }
        check(inside, "the board and its market fit on the desk")
        check(board.scale.x > 0.95, "on a desk this big the board grows to fill it (\(board.scale.x))")
    }
    // The core starts flat with a ring on top: pinch it and lift to raise the core.
    check(game.isRaisingCore && game.enemies.isEmpty && (game.keep?.scale.y ?? 1) < 0.2,
          "on your desk the core starts flat, waiting to be raised")
    if let handle = game.coreRaise?.handle {
        let ring = handle.position(relativeTo: nil)
        for _ in 0..<3 { w.step(right: HandPose(pinchAt: ring, pinched: false)) }
        w.step(right: HandPose(pinchAt: ring, pinched: true))
        check(game.coreRaise?.grab != nil, "pinching the ring takes hold of it")
        for k in 1...20 {
            w.step(right: HandPose(pinchAt: ring + SIMD3(0, 0.04 * Float(k) / 20, 0), pinched: true))
        }
        let part = game.keep?.scale.y ?? 0
        check(part > 0.4 && part < 1 && game.isRaisingCore, "lifting raises the core part way (\(part))")
        for k in 1...20 {
            w.step(right: HandPose(pinchAt: ring + SIMD3(0, 0.04 + 0.06 * Float(k) / 20, 0), pinched: true))
        }
        check(!game.isRaisingCore && game.keep?.scale == .one && game.coreRaise == nil,
              "lifted all the way, the core stands and the ring goes")
        check(game.enemies.count == 1, "then the training raider appears")
        w.step(right: HandPose(pinchAt: ring, pinched: false))
    } else {
        check(false, "the flat core has a ring to pinch")
    }
    // A moving finger doesn't place anything.
    let w2 = World()
    for k in 0..<120 {
        var moving = point
        moving.indexTip += SIMD3(Float(k) * 0.002, 0, 0)
        w2.step(right: moving)
    }
    check(w2.game.board == nil, "a finger sliding around doesn't set the board")

    // The hand outline follows tracked joints and switches off when asked.
    var traced = HandPose(pinchAt: w.world(SIMD3(0, 0.15, 0.2)), pinched: false)
    traced.outline = [[traced.wrist, traced.indexKnuckle, traced.indexTip], [traced.wrist, traced.thumbTip],
                      [traced.middleKnuckle, traced.middleTip], [traced.ringKnuckle, traced.ringTip],
                      [traced.wrist, traced.littleKnuckle, traced.littleTip],
                      [traced.indexKnuckle, traced.middleKnuckle, traced.ringKnuckle, traced.littleKnuckle]]
    w.step(right: traced)
    let lit = game.glow.bones[1].filter(\.isEnabled)
    check(lit.count == 10 && game.glow.tips[1].filter(\.isEnabled).count == 5, "the outline traces every bone, with a dot on each fingertip")
    if let bone = lit.first {
        let mid = (traced.wrist + traced.indexKnuckle) / 2
        check(simd_distance(bone.position(relativeTo: nil), mid) < 0.002, "outline bones sit on the joints")
    }
    game.handGlowOn = false
    w.step(right: traced)
    check(game.glow.bones[1].allSatisfy { !$0.isEnabled }, "the outline can be turned off")
    game.handGlowOn = true

    // The panel's grab bar drags it around and it stays put. (Give the stand-in panel a size.)
    game.hud?.headlessSize = SIMD3<Float>(0.3, 0.2, 0.01)
    w.step()
    guard let handle = game.hudHandle, let hud = game.hud else {
        check(false, "the panel has a grab bar")
        return
    }
    check(handle.parent === game.board, "the panel has a grab bar")
    let before = hud.position
    let grabAt = w.world(handle.position)
    game.dragHUD(entity: handle, to: grabAt)
    game.dragHUD(entity: handle, to: w.world(handle.position + SIMD3(0.3, 0.05, 0.1)))
    game.endHUDDrag()
    w.step()
    check(abs(hud.position.x - before.x - 0.3) < 0.01 && abs(hud.position.z - before.z - 0.1) < 0.01
          && abs(hud.position.y - before.y - 0.05) < 0.01, "dragging the grab bar moves the panel")
    check(simd_distance(handle.position, hud.position - SIMD3(0, 0.1 + 0.02, 0)) < 0.001,
          "the grab bar follows the panel, just under it")
    game.dragHUD(entity: game.board!, to: grabAt)
    check(game.hudDrag == nil, "dragging anything else doesn't move the panel")

    // Market stall: pinch a miniature, carry it over the board, let go.
    game.skipTutorial()
    w.step()
    check(game.phase == .building && game.market.root?.isEnabled == true && game.market.slots.count == 4,
          "the market stall opens in the build phase with four defenses")
    game.embers = 500
    w.step()
    let towerSlot = game.market.slots.first { $0.item == .archerTower }!
    let pick = towerSlot.holder.position(relativeTo: nil) + SIMD3(0, 0.018, 0)
    check(towerSlot.tag != nil, "each miniature has a price tag")
    for _ in 0..<3 { w.step(right: HandPose(pinchAt: pick, pinched: false)) }
    w.step(right: HandPose(pinchAt: pick, pinched: true))
    check(game.market.carry?.item == .archerTower, "pinching a miniature picks it up")
    let target = SIMD3<Float>(0.15, 0, -0.08)
    for k in 1...20 {
        let p = pick + (w.world(target + SIMD3(0, 0.05, 0)) - pick) * Float(k) / 20
        w.step(right: HandPose(pinchAt: p, pinched: true))
    }
    check(game.market.dropOK?.isEnabled == true && game.market.dropLine?.isEnabled == true,
          "over a free spot, a green marker and a line down to it show where it lands")
    if let ghost = game.market.carry?.ghost {
        check(ghost.parent === game.board && simd_distance(ghost.position, target + SIMD3(0, 0.038, 0)) < 0.002,
              "the carried defense hangs from your fingers")
    }
    let towersBefore = game.towers.count
    let embersBefore = game.embers
    w.step(right: HandPose(pinchAt: w.world(target + SIMD3(0, 0.05, 0)), pinched: false))
    check(game.towers.count == towersBefore + 1 && game.embers < embersBefore, "letting go over the board builds it there")
    if let t = game.towers.last { check(simd_distance(t.position, target) < 0.01, "right under your fingers") }
    check(game.market.carry == nil, "the hand is empty again")
    // Carry another tower onto the first: rank up.
    for _ in 0..<3 { w.step(right: HandPose(pinchAt: pick, pinched: false)) }
    w.step(right: HandPose(pinchAt: pick, pinched: true))
    for _ in 0..<5 { w.step(right: HandPose(pinchAt: w.world(target + SIMD3(0, 0.05, 0)), pinched: true)) }
    w.step(right: HandPose(pinchAt: w.world(target + SIMD3(0, 0.05, 0)), pinched: false))
    check(game.towers.last?.rank == 2 && game.towers.count == towersBefore + 1, "dropping one on its twin ranks it up")
    // Let go off the board: back on the shelf, nothing spent.
    let e = game.embers
    w.step(right: HandPose(pinchAt: pick, pinched: false))
    w.step(right: HandPose(pinchAt: pick, pinched: true))
    for _ in 0..<5 { w.step(right: HandPose(pinchAt: pick + SIMD3(0, 0.15, 0.1), pinched: true)) }
    w.step(right: HandPose(pinchAt: pick + SIMD3(0, 0.15, 0.1), pinched: false))
    check(game.embers == e && game.market.carry == nil, "letting go off the board puts it back for free")
    check(game.market.slots.allSatisfy { $0.holder.parent === game.market.root && $0.holder.scale == .one },
          "every miniature is back on its pallet at stall size")
    // Drag a wall: touch a carried barrier down on the desk, drag, let go.
    let wallSlot = game.market.slots.first { $0.item == .palisade }!
    let wallPick = wallSlot.holder.position(relativeTo: nil) + SIMD3(0, 0.018, 0)
    let wallsBefore = game.walls.count
    game.embers = 500
    w.step(right: HandPose(pinchAt: wallPick, pinched: false))
    w.step(right: HandPose(pinchAt: wallPick, pinched: true))
    let wallA = SIMD3<Float>(-0.25, 0.02, 0.12)
    let wallB = SIMD3<Float>(-0.03, 0.02, 0.17)
    for k in 1...10 {
        w.step(right: HandPose(pinchAt: wallPick + (w.world(wallA + SIMD3(0, 0.05, 0)) - wallPick) * Float(k) / 10, pinched: true))
    }
    check(game.market.wallStart == nil, "a barrier carried high is still a single barrier")
    for _ in 0..<12 { w.step(right: HandPose(pinchAt: w.world(wallA), pinched: true)) }
    check(game.market.wallStart == nil, "just touching down isn't a wall yet")
    for _ in 0..<20 { w.step(right: HandPose(pinchAt: w.world(wallA), pinched: true)) }
    check(game.market.wallStart != nil, "setting a carried barrier down on the desk and holding it still starts a wall")
    for k in 1...12 { w.step(right: HandPose(pinchAt: w.world(wallA + (wallB - wallA) * Float(k) / 12), pinched: true)) }
    check(game.market.wallMarks.filter(\.isEnabled).count == 2, "dragging along the desk previews the barriers")
    w.step(right: HandPose(pinchAt: w.world(wallB), pinched: false))
    check(game.walls.count == wallsBefore + 2, "letting go builds a wall of barriers along the drag")
    if let last = game.walls.last {
        let run = simd_normalize(SIMD3<Float>(last.b.x - last.a.x, 0, last.b.y - last.a.y))
        let dragged = simd_normalize(SIMD3<Float>(wallB.x - wallA.x, 0, wallB.z - wallA.z))
        check(abs(simd_dot(run, dragged)) > 0.98, "the barriers line up with the drag")
    }
    check(game.market.wallMarks.allSatisfy { !$0.isEnabled }, "the preview clears")
    check(GameController.stars(keepLeft: 1) == 3 && GameController.stars(keepLeft: 0.6) == 2
          && GameController.stars(keepLeft: 0.2) == 1, "stars: 3 at 85% of the keep, 2 at half, 1 for any win")
    // Gaze and pinch on a miniature selects it.
    check(game.tapMarket(game.market.slots[0].holder) && game.selectedItem == game.market.slots[0].item,
          "looking at a miniature and pinching selects it")
    game.startWave()
    w.step()
    check(game.market.root?.isEnabled == false, "the stall closes when the wave starts")
}


/// Take command of a tower: touch its archer, point at raiders.
@MainActor
func commandChecks() {
    print("\n▶ Commanding a tower")
    let w = World()
    let game = w.game
    game.placeInFront()
    w.idle(0.1)
    game.skipTutorial()
    game.embers = 500
    game.selectedItem = .archerTower
    game.placeSelectedItem(at: SIMD3(-0.2, 0, -0.05))
    game.selectedItem = nil
    game.startWave()
    game.spawnQueue.removeAll()
    func stand(_ kind: EnemyKind, _ at: SIMD3<Float>) -> Enemy {
        let e = game.spawnEnemy(kind, at: at)!
        e.state = .idle
        e.emerging = 0
        e.spawnPop = 1
        e.hp = 10_000
        return e
    }
    let anchor = stand(.brute, SIMD3(-0.3, 0, 0.19))
    let far = stand(.gnawling, SIMD3(0.25, 0, -0.1))   // well out of the tower's own range
    guard let tower = game.towers.first else {
        check(false, "a tower to command")
        return
    }
    w.idle(0.6)  // let it rise
    var touch = HandPose(pinchAt: w.world(tower.top + SIMD3(0, 0.05, 0.05)), pinched: false)
    touch.indexTip = w.world(tower.top)
    w.step(right: touch)
    check(game.command.tower === tower, "touching the archer takes command of the tower")
    // Point at the far raider: knuckle above and behind, fingertip toward it.
    let goal = far.entity.position + SIMD3(0, 0.02, 0)
    let knuckle = goal + SIMD3(0, 0.25, 0.25)
    var point = HandPose(pinchAt: w.world(knuckle), pinched: false)
    point.indexKnuckle = w.world(knuckle)
    point.indexTip = w.world(knuckle + simd_normalize(goal - knuckle) * 0.07)
    point.middleTip = point.middleKnuckle + SIMD3(0, -0.03, 0)
    point.ringTip = point.ringKnuckle + SIMD3(0, -0.03, 0)
    point.littleTip = point.littleKnuckle + SIMD3(0, -0.03, 0)
    let hp = far.hp
    for _ in 0..<120 { w.step(right: point) }
    check(game.command.aim.map { simd_length(($0 - far.entity.position).flat) < 0.03 } == true
          && game.command.reticle?.isEnabled == true, "pointing puts a reticle where you point")
    check(far.hp < hp, "the commanded tower shoots the raider you point at, out of its normal range")
    check(anchor.hp == 10_000 || anchor.hp > 9_000, "and not the one beside it")
    for _ in 0..<Int(Tuning.commandTime * 90) { w.step(right: point) }
    check(game.command.tower == nil && game.command.cooldown > 0, "command runs out and has a cooldown")
    w.step(right: touch)
    w.step(right: touch)
    check(game.command.tower == nil, "it can't be taken again during the cooldown")
}


/// The table is the board: no ground of its own, a two-handed grip to size it, contact shadows,
/// and the finger flick.
@MainActor
/// Neon claws: a fist in a wave pushes blades out of the knuckles; a swipe through a raider slashes it.
func clawChecks() {
    print("\n▶ Neon claws")
    let w = World()
    let game = w.game
    game.placeInFront()
    w.idle(0.1)
    game.skipTutorial()
    w.step()
    game.startWave()
    guard let raider = game.spawnEnemy(.brute, at: SIMD3(0.1, 0, 0.05)) else { return check(false, "spawn raider") }
    let c = raider.worldCenter
    let probe = HandPose(fistAt: .zero)
    let forward = simd_normalize(probe.middleKnuckle - probe.wrist)
    // Fist placed so the middle blade's midpoint would sit on the raider.
    let f = c - forward * 0.04 + SIMD3(0.01, 0, 0)
    let side = SIMD3<Float>(0.08, 0, 0)
    for _ in 0..<20 { w.step(right: HandPose(fistAt: f + side)) }
    let blades = game.claws.blades[1]
    check(blades.count == 3 && blades.allSatisfy(\.isEnabled), "a fist pushes three blades out of the knuckles")
    check(raider.hp == raider.maxHP, "held still, the claws don't cut")
    for k in 0...16 {
        w.step(right: HandPose(fistAt: f + side - SIMD3(0.01, 0, 0) * Float(k)))
    }
    check(!raider.isAlive || raider.hp < raider.maxHP, "swiping the blades through a raider slashes it")
    w.step(right: HandPose(pinchAt: f, pinched: false))
    for _ in 0..<20 { w.step(right: HandPose(pinchAt: f, pinched: false)) }
    check(blades.allSatisfy { !$0.isEnabled }, "opening the hand sheathes the claws")
}

@MainActor
func boardChecks() {
    print("\n▶ Table board, two-handed sizing, contact shadows, finger flick")
    let w = World()
    let game = w.game
    game.boardSize = 1
    game.placeInFront()
    w.idle(0.1)
    check(game.board?.findEntity(named: "outline") != nil, "the play area is marked on the table with corner brackets")
    game.skipTutorial()
    w.step()

    // Three fingers on each hand: spread to grow, push together to shrink.
    func grip(_ p: SIMD3<Float>) -> HandPose {
        var pose = HandPose(pinchAt: p, pinched: true)
        pose.middleTip = pose.thumbTip + SIMD3(0, 0.012, 0)
        return pose
    }
    let center = w.world(SIMD3(0, 0.15, 0.1))
    let x = w.board.convert(direction: SIMD3(1, 0, 0), to: nil)
    check(grip(center).isThreeFingerPinch && !HandPose(pinchAt: center, pinched: true).isThreeFingerPinch,
          "a three-finger pinch is told apart from a normal pinch")
    for k in 0...30 {
        let half = 0.1 + 0.1 * Float(k) / 30
        w.step(left: grip(center - x * half), right: grip(center + x * half))
    }
    check(abs(game.boardScale - 2) < 0.08, "spreading both hands to twice the distance doubles the board (\(game.boardScale))")
    check(abs((game.hud?.scale.x ?? 0) * game.boardScale - 1) < 0.01, "the game panel keeps its size in the room")
    for k in 0...30 {
        let half = 0.2 - 0.17 * Float(k) / 30
        w.step(left: grip(center - x * half), right: grip(center + x * half))
    }
    check(game.boardScale == Tuning.boardScaleRange.lowerBound, "pushing them together shrinks it, down to the smallest size")
    w.step()
    check(abs(game.boardSize - game.boardScale) < 1e-4, "letting go keeps the size for next time")
    game.boardSize = 1
    game.applyBoardSize()
    check(game.boardScale == 1, "the launcher slider sets the size too")

    // Contact shadows follow the raiders.
    game.startWave()
    game.spawnQueue.removeAll()
    let raider = game.spawnEnemy(.gnawling, at: SIMD3(0.05, 0, -0.05))!
    raider.state = .idle
    raider.emerging = 0
    raider.spawnPop = 1
    let anchor = game.spawnEnemy(.brute, at: SIMD3(-0.3, 0, 0.19))!
    anchor.state = .idle
    anchor.hp = 10_000
    w.step()
    check(game.unitShadows[raider.entity.id] != nil && game.unitShadows.count == game.enemies.count,
          "every raider has a soft shadow on the table")

    // Flick: middle finger held by the thumb next to the raider, then snapped out.
    let tipStart = raider.worldCenter + x * 0.015
    var loaded = HandPose(pinchAt: tipStart + SIMD3(0, 0.02, 0.03), pinched: false)
    loaded.middleTip = tipStart
    loaded.thumbTip = tipStart + SIMD3(0, 0.008, 0.012)
    check(loaded.middleThumb < 0.022 && loaded.pinchDistance > 0.03, "holding the middle finger with the thumb loads a flick")
    for _ in 0..<5 { w.step(right: loaded) }
    let hp = raider.hp
    let away = -x
    for k in 1...4 {
        var snap = loaded
        snap.middleTip = tipStart + away * 0.018 * Float(k)
        w.step(right: snap)
    }
    check(raider.hp < hp && (raider.state == .airborne || !raider.isAlive), "snapping it out flicks the raider")
    w.idle(2.5)
    check(!raider.isAlive, "flicked off the table, it's gone")
    check(game.unitShadows[raider.entity.id] == nil, "its shadow goes with it")
    // A slow uncurl isn't a flick.
    let other = game.spawnEnemy(.gnawling, at: SIMD3(0.1, 0, 0))!
    other.state = .idle
    other.emerging = 0
    other.spawnPop = 1
    let otherTip = other.worldCenter + x * 0.015
    var slow = HandPose(pinchAt: otherTip + SIMD3(0, 0.02, 0.03), pinched: false)
    slow.middleTip = otherTip
    slow.thumbTip = otherTip + SIMD3(0, 0.008, 0.012)
    for _ in 0..<5 { w.step(right: slow) }
    let otherHP = other.hp
    for k in 1...30 {
        var open = slow
        open.middleTip = otherTip + away * 0.002 * Float(k)
        w.step(right: open)
    }
    check(other.hp == otherHP, "slowly opening the fingers doesn't flick")
}

/// The longbow: nock with both hands, draw, loose; arrows fly an arc, pierce and stick.
@MainActor
func bowChecks() {
    print("\n▶ Longbow")
    let w = World()
    let game = w.game
    game.placeInFront()
    w.idle(0.1)
    game.skipTutorial()
    game.startWave()
    game.spawnQueue.removeAll()
    func stand(_ kind: EnemyKind, _ at: SIMD3<Float>) -> Enemy {
        let e = game.spawnEnemy(kind, at: at)!
        e.state = .idle
        e.emerging = 0
        e.spawnPop = 1
        return e
    }
    let keepsWaveGoing = stand(.brute, SIMD3(-0.3, 0, 0.19))
    keepsWaveGoing.hp = 10_000
    let near = stand(.gnawling, SIMD3(0, 0, -0.08))
    let far = stand(.gnawling, SIMD3(0, 0, -0.125))
    let target = near.entity.position + SIMD3(0, 0.024, 0)
    // The bow hand hovers in front of the board, the draw hand pulls back toward the player.
    let front = SIMD3<Float>(0, 0.045, 0.2)
    let aim = simd_normalize(target - front)
    let rear = front - aim * 0.3
    for _ in 0..<4 { w.step(left: HandPose(pinchAt: w.world(front), pinched: true),
                           right: HandPose(pinchAt: w.world(front + SIMD3(0.01, 0, 0)), pinched: true)) }
    check(game.longbow.nocked && !game.longbow.drawn, "pinching both hands together nocks an arrow")
    for k in 1...20 {
        let t = Float(k) / 20
        w.step(left: HandPose(pinchAt: w.world(front), pinched: true),
               right: HandPose(pinchAt: w.world(front + (rear - front) * t + SIMD3(0.01, 0, 0) * (1 - t)), pinched: true))
    }
    check(game.longbow.drawn && game.longbow.front == 0 && game.longbow.bow?.isEnabled == true,
          "pulling one hand back draws: the bow sits in the other hand")
    check((game.longbow.aim?.power ?? 0) > 0.9 && game.longbow.dots.contains { $0.isEnabled },
          "a long draw is full power, and the arc shows where it will fly")
    check(game.wardRing?.isEnabled != true, "a drawn bow is never mistaken for a Ward")
    let killsBefore = game.totalKills
    w.step(left: HandPose(pinchAt: w.world(front), pinched: true),
           right: HandPose(pinchAt: w.world(rear), pinched: false))
    check(game.longbow.shots.count == 1 && game.longbow.bow?.isEnabled == false, "opening the drawing hand looses the arrow")
    w.idle(0.6)
    check(!near.isAlive && !far.isAlive && game.totalKills == killsBefore + 2,
          "a full-power arrow pierces one raider and takes the one behind it")
    check(game.longbow.shots.allSatisfy { $0.stuck != nil } || game.longbow.shots.isEmpty, "then sticks in the board or flies off the table")

    // A short twitch doesn't fire; a kite raider can be shot out of the sky.
    w.idle(0.6)
    let kite = game.spawnEnemy(.kite, at: SIMD3(0.1, 0.17, -0.05))!
    kite.state = .hovering
    let kiteCenter = kite.entity.position + SIMD3(0, 0.022 * kite.kind.scale, 0)
    let up = SIMD3<Float>(0.1, 0.12, 0.2)
    let skyAim = simd_normalize(kiteCenter - up)
    for _ in 0..<4 { w.step(left: HandPose(pinchAt: w.world(up), pinched: true),
                           right: HandPose(pinchAt: w.world(up + SIMD3(0.01, 0, 0)), pinched: true)) }
    for _ in 0..<3 { w.step(left: HandPose(pinchAt: w.world(up), pinched: true),
                           right: HandPose(pinchAt: w.world(up - skyAim * 0.05), pinched: true)) }
    w.step(left: HandPose(pinchAt: w.world(up), pinched: true), right: HandPose(pinchAt: w.world(up - skyAim * 0.05), pinched: false))
    check(game.longbow.shots.allSatisfy { $0.stuck != nil } && !game.longbow.nocked, "a short draw just lowers the bow")
    w.idle(0.5)
    for _ in 0..<4 { w.step(left: HandPose(pinchAt: w.world(up), pinched: true),
                           right: HandPose(pinchAt: w.world(up + SIMD3(0.01, 0, 0)), pinched: true)) }
    for k in 1...15 {
        w.step(left: HandPose(pinchAt: w.world(up), pinched: true),
               right: HandPose(pinchAt: w.world(up - skyAim * 0.3 * Float(k) / 15), pinched: true))
    }

    w.step(left: HandPose(pinchAt: w.world(up), pinched: true), right: HandPose(pinchAt: w.world(up - skyAim * 0.3), pinched: false))
    w.idle(0.4)
    check(!kite.isAlive && game.feats.contains(.skyShot), "a kite raider can be shot out of the sky (Out of the Sky)")
    game.resetToPlacement()
    check(game.longbow.shots.isEmpty && game.longbow.bow == nil, "leaving the board puts the bow away")
}

/// The authored-model path: joints found, posed about the right axes, and the fallback.
@MainActor
func artChecks() {
    print("\n▶ Authored models (USDZ stand-ins: skinned characters with clip timelines)")
    let w = World()
    let game = w.game
    game.placeInFront()
    w.idle(0.1)
    game.skipTutorial()
    check(Art.loadedCount == Art.names.count, "all \(Art.names.count) models registered (\(Art.loadedCount))")
    check(game.board?.findEntity(named: "Board") != nil && game.keep?.findEntity(named: "Keep") != nil,
          "board and keep use the authored models")
    let shadowed = game.keep?.descendants().filter { $0.components.has(GroundingShadowComponent.self) }.count ?? 0
    check(shadowed > 0, "authored keep casts grounding shadows (\(shadowed) meshes)")
    w.idle(0.4)

    // Build first (only allowed between waves), then fight.
    game.embers += 1000
    game.selectedItem = .archerTower
    w.tap(SIMD3(-0.2, 0, 0.1))
    game.selectedItem = .warden
    w.tap(SIMD3(0.2, 0, -0.05))
    game.selectedItem = nil

    // Skinned raiders: climb out of the burrow, then march with the walk clip at a matching pace.
    game.startWave()
    guard let raider = game.spawnEnemy(.gnawling, at: SIMD3(0.25, 0, 0.15)) else { return check(false, "spawn raider") }
    check(raider.puppet != nil && raider.rig == nil, "raider gets a clip player for its skinned model")
    check(raider.puppet?.current == .rise && raider.emerging > 0, "a new raider climbs out of its burrow first")
    let startSpot = raider.entity.position
    w.idle(0.3)
    check(simd_distance(raider.entity.position, startSpot) < 1e-4, "it doesn't walk while still climbing out")
    w.idle(1.4)
    check(raider.state == .walking && raider.puppet?.current == .walk && simd_distance(raider.entity.position, startSpot) > 0.005,
          "then it marches with the walk clip")
    // Every clip of every character resolves to a real, non-empty range on its timeline.
    var clipsOK = true
    for name in ["Gnawling", "Brute", "Warlord", "Digger", "KiteRaider", "Warden", "Archer"] {
        guard let table = ArtClips.table[name] else { clipsOK = false; continue }
        for clip in Puppet.Clip.allCases {
            guard let r = table[clip.rawValue], r.end > r.start else { clipsOK = false; continue }
        }
    }
    check(clipsOK, "every character has every clip")
    // A hit flinches; a kill leaves a body that plays its death and then sinks away.
    game.damage(raider, 1, reason: "TEST")
    check(raider.puppet?.current == .hit, "a hit plays the flinch")
    let effectsBefore = game.effects.root.children.count
    let body = raider.visual
    game.kill(raider, reason: "TEST")
    check(body.parent === game.effects.root && raider.puppet?.current == .die
          && game.effects.root.children.count > effectsBefore, "a killed raider collapses where it stood")
    w.idle(2.5)
    check(body.parent == nil, "and the body is cleared away")

    // Archer aims along the model's forward axis toward a raider beside the tower, and shoots.
    guard let tower = game.towers.last else { return check(false, "tower placed for aim test") }
    check(tower.rig != nil && tower.puppet != nil, "tower has its archer, animated")
    game.spawnQueue.removeAll()
    for other in Array(game.enemies.values) { game.removeEnemy(other) }
    let dummy = game.spawnEnemy(.brute, at: SIMD3(-0.2, 0, 0.0))!  // a real target, held in place
    dummy.state = .idle; dummy.hp = 10_000; dummy.maxHP = 10_000
    var shot = false
    for _ in 0..<150 {
        w.step()
        if tower.puppet?.current == .attack { shot = true }
    }
    let archer = tower.entity.findEntity(named: "Archer")!
    let facing = archer.convert(direction: SIMD3(0, 0, 1), to: w.board).flat
    let toDummy = (dummy.entity.position - tower.position).flat
    let aimDot = simd_dot(simd_normalize(facing), simd_normalize(toDummy))
    check(aimDot > 0.95, String(format: "archer turns to face its target (cos %.2f)", aimDot))
    check(shot, "archer plays its shot")

    // Warden turns to a raider in reach and strikes.
    guard let warden = game.wardens.last else { return check(false, "warden placed for strike test") }
    let poked = game.spawnEnemy(.brute, at: SIMD3(0.2, 0, -0.1))!
    poked.state = .idle; poked.hp = 10_000; poked.maxHP = 10_000
    var struck = false
    for _ in 0..<120 {
        w.step()
        if warden.puppet?.current == .attack { struck = true }
    }
    let wardenForward = warden.entity.convert(direction: SIMD3(0, 0, 1), to: w.board).flat
    let toPoked = simd_normalize((poked.entity.position - warden.position).flat)
    check(struck && poked.hp < 10_000 && simd_dot(simd_normalize(wardenForward), toPoked) > 0.95,
          "warden faces a raider in reach and strikes it")

    // Pausing freezes the clips too.
    game.pause()
    check(warden.puppet != nil && game.paused, "pause")
    game.resume()

    // Fallback: with no models loaded everything still builds from primitives.
    Art.removeAll()
    let plain = game.spawnEnemy(.kite, at: SIMD3(0, 0.1, -0.2))
    check(plain != nil && plain?.rig == nil && plain?.visual.children.isEmpty == false, "missing models fall back to primitives")
    w.idle(0.5)
    FakeArt.install()
    game.resetToPlacement()
}

enum Style: String {
    case handsOff = "defenses only, no hands"
    case casual = "casual: hand travel 0.6 m/s, 1.2 s reactions, fumbles 30%, ±57° aim, weak throws, no Ward"
    case skilled = "skilled bot"
}

@MainActor
func run(_ style: Style) -> (won: Bool, wave: Int, hpByWave: [Int]) {
    let w = World()
    let game = w.game
    game.difficulty = Difficulty(rawValue: ProcessInfo.processInfo.environment["DIFFICULTY"] ?? "") ?? .normal
    game.placeInFront()
    game.skipTutorial()
    var hp: [Int] = []
    for _ in 1...Arena.totalWaves {
        w.shop()
        game.startWave()
        switch style {
        case .handsOff: w.idle(400); while game.phase == .wave { w.idle(10) }
        case .casual:
            w.handSpeed = 0.6
            w.aimError = 1.0
            w.throwSpeed = 0.8...1.8
            w.playWave(reaction: 1.2, wards: false, missChance: 0.3)
        case .skilled: w.playWave()
        }
        hp.append(Int(game.keepHP))
        if ProcessInfo.processInfo.environment["ECON_LOG"] == "1" {
            print("      wave \(game.wave): embers \(game.embers), owned P\(game.walls.count) A\(game.towers.count) W\(game.wardens.count), best chain x\(game.bestChain)")
        }
        if game.phase != .building { break }
    }
    if game.phase != .victory, ProcessInfo.processInfo.environment["BOSS_LOG"] == "1" { print("      last: \(w.bossLog)") }
    return (game.phase == .victory, game.wave, hp)
}

@MainActor
func balanceReport(runs: Int) -> [Style: Int] {
    var wins: [Style: Int] = [:]
    for style in [Style.handsOff, .casual, .skilled] {
        print("\n▶ Balance: \(style.rawValue), \(runs) runs")
        for i in 0..<runs {
            let r = run(style)
            wins[style, default: 0] += r.won ? 1 : 0
            print("    run \(i + 1): \(r.won ? "won " : "lost at wave \(r.wave)"), keep HP after each wave \(r.hpByWave)")
        }
    }
    return wins
}

/// TUNE="crowd=1.4,slamCooldown=4" overrides Tuning knobs for balance sweeps.
func applyTuning(_ spec: String) {
    for pair in spec.split(separator: ",") {
        let kv = pair.split(separator: "=")
        guard kv.count == 2, let v = Float(kv[1]) else { continue }
        switch kv[0] {
        case "crowd": Tuning.crowd = v
        case "slamCooldown": Tuning.slamCooldown = v
        case "wardCooldown": Tuning.wardCooldown = v
        case "slamBase": Tuning.slamBaseDamage = v
        case "slamCenter": Tuning.slamCenterDamage = v
        case "hpGrowth": Tuning.hpGrowthPerWave = v
        case "towerDamage": Tuning.towerDamage = v
        case "towerInterval": Tuning.towerInterval = v
        case "wardenDamage": Tuning.wardenDamage = v
        case "bossHP": Tuning.bossHP = v
        case "bossRallyEvery": Tuning.bossRallyEvery = v
        case "bossWardShare": Tuning.bossWardShare = v
        default: print("unknown knob \(kv[0])")
        }
    }
    if !spec.isEmpty { print("Tuning overrides: \(spec)") }
}

MainActor.assumeIsolated {
    let env = ProcessInfo.processInfo.environment
    applyTuning(env["TUNE"] ?? "")
    if env["NO_ART"] != "1" { FakeArt.install() }
    if env["BALANCE_ONLY"] != "1" {
        playThrough()
        if env["NO_ART"] != "1" { artChecks() }
        featureChecks()
        bowChecks()
        gauntletChecks()
        tableChecks()
        commandChecks()
        boardChecks()
        clawChecks()
        soundChecks()
    }
    let runs = Int(env["RUNS"] ?? "") ?? 6
    let wins = balanceReport(runs: runs)
    check(wins[.handsOff, default: 0] == 0, "defenses alone can't win: the hands are needed (\(wins[.handsOff, default: 0])/\(runs))")
    check(wins[.casual, default: 0] >= 1, "a casual player can win (\(wins[.casual, default: 0])/\(runs))")
    check(wins[.skilled, default: 0] == runs, "a skilled player wins every run (\(wins[.skilled, default: 0])/\(runs))")
}
if failures.isEmpty {
    print("ALL CHECKS PASSED")
} else {
    print("FAILED (\(failures.count)):")
    failures.prefix(20).forEach { print("  - \($0)") }
    exit(1)
}
