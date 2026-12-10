import Foundation
import RealityKit
import UIKit
import simd

/// Writes what the player would see at this moment (every visible entity under the board, the
/// authored models with their joint poses, both hands, the HUD's state) to
/// tools/headless/out/shots/<name>.json. tools/screenshots/render_shot.py turns it into a picture
/// with the real USDZ models. Enabled with SHOTS=1.
@MainActor
enum Snapshot {
    static let enabled = ProcessInfo.processInfo.environment["SHOTS"] == "1"
    static let dir = URL(fileURLWithPath: "/src/tools/headless/out/shots")
    /// Where the harness puts the player's eyes: "Place it in front of me" drops the board 0.6 m
    /// ahead and 0.5 m below the head, facing it.
    static var eye = SIMD3<Float>(0, 0.5, 0.6)
    /// Where the camera looks (board space); a shot can move both.
    static var target = SIMD3<Float>(0, 0.05, -0.1)

    private static var pending: [(name: String, at: Double)] = []

    /// Takes a shot `after` seconds from now (on a later `tick`).
    static func queue(_ name: String, _ w: World, after: Double) {
        guard enabled, !pending.contains(where: { $0.name == name }) else { return }
        pending.append((name, w.time + after))
    }

    static func tick(_ w: World) {
        guard enabled else { return }
        for p in pending where w.time >= p.at { take(p.name, w) }
        pending.removeAll { w.time >= $0.at }
    }

    /// The design-review set: brief, a skilled battle with a flick, and the results.
    static func staged() {
        let w = World()
        w.setUp(level: 8)
        take("01-brief", w)
        _ = play(level: 8, style: .skilled, shots: true)
    }

    /// The room features, staged in the renderer's stand-in room (a side wall 1.7 m left, a back
    /// wall 1.6 m behind the far edge, the floor 0.775 m down). SHOTS=1 SHOT_SET=room.
    static func room() {
        let w = World()
        w.setUp(level: 6)
        let g = w.game
        let origin = w.world(.zero)
        w.tracking.injectRoom(
            walls: [WallSurface(center: origin + SIMD3(-1.675, 0.7, 1), normal: SIMD3(1, 0, 0), width: 6, height: 3),
                    WallSurface(center: origin + SIMD3(0, 0.7, -1.575), normal: SIMD3(0, 0, 1), width: 6, height: 3)],
            floor: origin.y - 0.775)
        // The renderer's wooden table: 1.5 m by 0.95 m, its centre 5 cm toward the far edge.
        w.tracking.injectTable(TableSurface(center: origin + SIMD3(0, 0, -0.05), yaw: 0, width: 1.5, depth: 0.95))
        g.prepareLevel(6)
        w.step()
        g.ai.enabled = false
        w.fight()
        for c in g.combatants where c.isStructure { c.stun = 1000; g.setState(c, .stunned) }
        func clear() {
            for c in g.combatants where c.role == .unit { c.entity.removeFromParent() }
            g.combatants.removeAll { $0.role == .unit }
            g.closeBreach(sealed: false)
            g.clearNest()
            g.clearPods()
            for p in g.popups { g.removePopup(p.id) }
        }
        func troops(_ at: [SIMD3<Float>]) -> [Combatant] {
            at.flatMap { g.spawn(.troopers, team: .player, at: $0, cardLevel: 1, count: 1) }.map { c in
                c.stats.speed = 0
                c.stats.damage = 0
                c.hp = 5000
                c.maxHP = 5000
                return c
            }
        }

        // 1. A breach in the side wall, robots crossing the room.
        _ = troops([SIMD3(-0.1, 0, 0.18), SIMD3(0.05, 0, 0.22)])
        g.room.walls = g.room.walls.filter { $0.normal.x > 0.5 }  // the side wall
        g.ai.energy = 10
        g.openBreach()
        w.idle(Tuning.breachWarning + 0.55)
        eye = SIMD3(0.3, 0.5, 0.7)
        target = SIMD3(-0.75, 0.18, -0.15)
        take("r1-breach", w, note: "wall breach")

        // 2. A sniper on its hover perch, laser on one of your troops.
        clear()
        _ = troops([SIMD3(-0.08, 0, 0.12), SIMD3(0.08, 0, 0.16), SIMD3(0, 0, 0.24)])
        g.placeNest()
        for _ in 0..<Int(6 / dt) {
            w.step()
            if g.nest?.aim.map({ $0 < Tuning.sniperAim * 0.5 }) ?? false { break }
        }
        let perch = g.nest?.sniper.position ?? .zero
        eye = SIMD3(-perch.x * 0.15, 0.3, 0.42)
        target = SIMD3(perch.x * 0.7, 0.04, -0.1)
        take("r2-sniper", w, note: "sniper nest")

        // 3. The boss's pod coming through the ceiling.
        clear()
        _ = troops([SIMD3(-0.06, 0, -0.2), SIMD3(0.07, 0, -0.18), SIMD3(0, 0, 0.1)])
        g.dropPod(at: SIMD3(0, 0, -0.22), boss: true)
        w.idle(Tuning.podWarning + Tuning.podFall * 0.55)
        eye = SIMD3(0.1, 0.25, 0.6)
        target = SIMD3(0, 0.85, -0.22)
        take("r3-pod", w, note: "boss drop pod")
        w.idle(Tuning.podFall * 0.45 + 0.35)
        eye = SIMD3(0.12, 0.3, 0.2)
        target = SIMD3(0, 0.04, -0.24)
        take("r4-boss-lands", w, note: "the pod lands, the boss steps out")

        // 4. A tough robot climbing back up the side of the table.
        clear()
        let tough = g.spawn(.troopers, team: .enemy, at: SIMD3(Layout.halfWidth - 0.02, 0, -0.05), cardLevel: 1, count: 1).first!
        tough.elite = true
        g.addElite(tough)
        w.idle(0.7)
        g.breakShield(tough)
        tough.bomb = false
        g.launch(tough, along: SIMD3(1, 0, 0.1), power: 2.4)
        // Carried past the table's edge in flight, so it comes down on the floor.
        tough.position = SIMD3(0.85, 0.05, -0.05)
        tough.velocity = SIMD3(0.1, 0, 0)
        for _ in 0..<Int(20 / dt) {
            w.step()
            // Halfway up its cable.
            if let hook = tough.hook, hook.phase == .zip, hook.time > hook.zipTime * 0.5 { break }
        }
        print("    r5-climber: \(tough.state) \(tough.hook.map { "\($0.phase)" } ?? "no hook") at \(tough.position), floor \(g.room.floorY)")
        let at = tough.position
        eye = SIMD3(at.x + 0.42, at.y + 0.32, at.z + 0.42)
        target = SIMD3(at.x - 0.05, at.y + 0.08, at.z)
        take("r5-climber", w, note: "climbing back up the table")

        eye = SIMD3(0, 0.5, 0.6)
        target = SIMD3(0, 0.05, -0.1)
    }

    static func take(_ name: String, _ w: World, note: String = "") {
        guard enabled, let board = w.game.board else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var assets: [[String: Any]] = []
        var prims: [[String: Any]] = []
        for child in board.children {
            walk(child, board: board, parentMatrix: identity, parentScale: .one, opacity: 1, assets: &assets, prims: &prims)
        }
        let game = w.game
        var hands: [[String: Any]] = []
        for pose in [w.tracking.leftHand, w.tracking.rightHand].compactMap({ $0 }) {
            let pts: [String: SIMD3<Float>] = [
                "wrist": pose.wrist, "thumbTip": pose.thumbTip, "indexTip": pose.indexTip, "middleTip": pose.middleTip,
                "ringTip": pose.ringTip, "littleTip": pose.littleTip, "indexKnuckle": pose.indexKnuckle,
                "middleKnuckle": pose.middleKnuckle, "ringKnuckle": pose.ringKnuckle, "littleKnuckle": pose.littleKnuckle,
            ]
            hands.append(pts.mapValues { arr(board.convert(position: $0, from: nil)) })
        }
        let popups: [[String: Any]] = game.popups.map { p in
            ["text": p.text, "style": "\(p.style)", "tone": "\(p.tone)",
             "position": arr(game.popupAnchors[p.id]?.entity.position ?? .zero)]
        }
        let state: [String: Any] = [
            "phase": "\(game.phase)", "level": game.levelID, "levelName": game.level.name,
            "energy": game.energy, "hand": game.hand.map { $0?.rawValue ?? "" }, "next": game.nextCard?.rawValue ?? "",
            "secondsLeft": game.secondsLeft, "overtime": game.overtime, "countdown": game.countdown ?? -1,
            "playerStars": game.playerStars, "enemyStars": game.enemyStars,
            "structureHealth": game.structureHealth, "flickCharges": game.flickCharges,
            "bossHealth": game.bossHealth ?? -1, "paused": game.paused, "toast": game.toast ?? "",
            "tutorialStep": game.tutorialStep ?? -1, "popups": popups,
            "result": game.result.map { ["won": $0.won, "stars": $0.stars, "scrap": $0.scrap] as [String: Any] } ?? [:],
        ]
        let doc: [String: Any] = [
            "name": name, "note": note, "time": w.time,
            "camera": ["eye": arr(eye), "target": arr(target)],
            "assets": assets, "prims": prims, "hands": hands, "state": state,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: doc, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: dir.appendingPathComponent("\(name).json"))
            print("    📸 \(name)")
        }
    }

    // MARK: - Scene walk

    private typealias Mat = [[Float]] // row-major 4x4
    private static let identity: Mat = [[1, 0, 0, 0], [0, 1, 0, 0], [0, 0, 1, 0], [0, 0, 0, 1]]

    private static func walk(_ e: Entity, board: Entity, parentMatrix: Mat, parentScale: SIMD3<Float>, opacity: Float,
                             assets: inout [[String: Any]], prims: inout [[String: Any]]) {
        guard e.isEnabled else { return }
        var local = compose(e.position, e.orientation, e.scale)
        let worldScale = parentScale * e.scale
        if e.components.has(BillboardComponent.self) {
            // Face the eye, keeping position and scale.
            let p = apply(parentMatrix, e.position)
            let d = eye - p
            let yaw = atan2(d.x, d.z)
            let pitch = -atan2(d.y, (d.x * d.x + d.z * d.z).squareRoot())
            let q = simd_quatf(angle: yaw, axis: SIMD3(0, 1, 0)) * simd_quatf(angle: pitch, axis: SIMD3(1, 0, 0))
            let world = compose(p, q, worldScale)
            local = mul(invertRigid(parentMatrix, parentScale), world)
        }
        let m = mul(parentMatrix, local)
        let alpha = opacity * (e.components[OpacityComponent.self]?.opacity ?? 1)

        if e.name.hasPrefix("asset:") {
            let name = String(e.name.dropFirst("asset:".count))
            var joints: [String: Any] = [:]
            for d in e.descendants() where FakeArt.rest[name]?[d.name] != nil {
                let rest = FakeArt.rest[name]![d.name]!
                let delta = d.orientation * rest.rotation.conjugate
                joints[d.name] = ["rotation": [delta.vector.x, delta.vector.y, delta.vector.z, delta.vector.w],
                                  "offset": arr(d.position - rest.position)]
            }
            assets.append(["name": name, "matrix": m, "joints": joints, "opacity": alpha])
            return
        }
        if let model = e.components[ModelComponent.self] {
            var item: [String: Any] = ["kind": model.mesh.kind, "half": arr(model.mesh.bounds.max), "matrix": m, "opacity": alpha]
            if let simple = model.materials.first as? SimpleMaterial {
                item["color"] = rgba(simple.color)
                item["unlit"] = false
            } else if let pbr = model.materials.first as? PhysicallyBasedMaterial {
                item["color"] = rgba(pbr.baseColor.tint)
                item["unlit"] = false
                var look: [String: Any] = ["rough": pbr.roughness.scale, "metal": pbr.metallic.scale,
                                           "emissive": rgba(pbr.emissiveColor.color), "emissiveIntensity": pbr.emissiveIntensity,
                                           "uvScale": [pbr.textureCoordinateTransform.scale.x, pbr.textureCoordinateTransform.scale.y]]
                if let t = pbr.baseColor.texture { look["albedo"] = t.resource.path }
                if let t = pbr.normal.texture { look["normal"] = t.resource.path }
                if let t = pbr.roughness.texture { look["roughMap"] = t.resource.path }
                item["pbr"] = look
            } else if let unlit = model.materials.first as? UnlitMaterial {
                var c = rgba(unlit.color.tint)
                if let t = unlit.color.texture { item["texture"] = t.resource.path }
                if case .transparent(let o) = unlit.blending { c[3] *= o.scale }
                item["color"] = c
                item["unlit"] = true
            }
            if model.mesh.kind.hasPrefix("text:") { item["text"] = String(model.mesh.kind.dropFirst(5)) }
            prims.append(item)
        }
        for child in e.children {
            walk(child, board: board, parentMatrix: m, parentScale: worldScale, opacity: alpha, assets: &assets, prims: &prims)
        }
    }

    private static func arr(_ v: SIMD3<Float>) -> [Float] { [v.x, v.y, v.z] }
    private static func rgba(_ c: UIColor) -> [Float] { [c.rgba.x, c.rgba.y, c.rgba.z, c.rgba.w] }

    private static func compose(_ t: SIMD3<Float>, _ q: simd_quatf, _ s: SIMD3<Float>) -> Mat {
        let x = q.act(SIMD3(1, 0, 0)) * s.x, y = q.act(SIMD3(0, 1, 0)) * s.y, z = q.act(SIMD3(0, 0, 1)) * s.z
        return [[x.x, y.x, z.x, t.x], [x.y, y.y, z.y, t.y], [x.z, y.z, z.z, t.z], [0, 0, 0, 1]]
    }

    private static func mul(_ a: Mat, _ b: Mat) -> Mat {
        (0..<4).map { i in (0..<4).map { j in (0..<4).reduce(Float(0)) { $0 + a[i][$1] * b[$1][j] } } }
    }

    private static func apply(_ m: Mat, _ p: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(m[0][0] * p.x + m[0][1] * p.y + m[0][2] * p.z + m[0][3],
              m[1][0] * p.x + m[1][1] * p.y + m[1][2] * p.z + m[1][3],
              m[2][0] * p.x + m[2][1] * p.y + m[2][2] * p.z + m[2][3])
    }

    /// Inverse of a rotation * axis-scale * translation matrix.
    private static func invertRigid(_ m: Mat, _ s: SIMD3<Float>) -> Mat {
        // columns of the 3x3 are rotation axes times scale; inverse = S^-1 R^T, then translate
        var r: Mat = identity
        let sc = [s.x, s.y, s.z]
        for i in 0..<3 { for j in 0..<3 { r[i][j] = m[j][i] / (sc[i] * sc[i]) } }
        let t = SIMD3(m[0][3], m[1][3], m[2][3])
        let it = apply(r, t)
        r[0][3] = -it.x; r[1][3] = -it.y; r[2][3] = -it.z
        return r
    }
}
