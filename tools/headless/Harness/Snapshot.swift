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
    static let eye = SIMD3<Float>(0, 0.5, 0.6)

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
            "camera": ["eye": arr(eye), "target": arr(SIMD3<Float>(0, 0.05, -0.1))],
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
            } else if let unlit = model.materials.first as? UnlitMaterial {
                var c = rgba(unlit.color)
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
