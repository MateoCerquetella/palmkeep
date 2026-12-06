#if DEBUG
import Foundation
import RealityKit
import simd

/// Debug-only autopilot for unattended runs (CI screenshots in the visionOS simulator):
/// launch with `-demo` and the app enters the table, places the board, builds a few defenses
/// and starts wave 1 on its own. `-demo build` stops in the build phase. `-demo showcase` stages
/// App Store screenshots: it freezes the game at each moment and prints `PALMKEEP_SHOT <name>`,
/// which the CI job waits for before it captures the simulator screen.
@MainActor
enum Demo {
    static var enabled: Bool { ProcessInfo.processInfo.arguments.contains("-demo") }
    private static var stage: String {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-demo"), i + 1 < args.count else { return "wave" }
        return args[i + 1]
    }
    private static var started = false

    static func run(_ game: GameController) async {
        guard enabled, !started else { return }
        started = true
        GameController.persistsProgress = false
        print("Palmkeep demo: start (\(stage))")
        // The simulator has no head pose: put the board at table height, in clear view.
        GameController.fallbackBoardPoint = SIMD3<Float>(0, 1.3, -0.95)
        try? await Task.sleep(for: .seconds(3))
        // The models must be in before the board goes down, or it's built from the fallbacks.
        await Art.preload()
        print("Palmkeep demo: \(Art.loadedCount)/\(Art.names.count) models loaded")
        game.placeInFront()
        // The simulator camera can't look down at a table: lift the board to just below eye level
        // and push it back a little so the whole diorama is in frame.
        if let board = game.board {
            if stage == "showcase" {
                // Closer, and tipped toward the camera as if seen from above a real table.
                board.position.y += 0.3
                board.position += board.convert(direction: SIMD3<Float>(0, 0, -0.2), to: board.parent)
                board.orientation = simd_quatf(angle: 0.32, axis: SIMD3<Float>(1, 0, 0)) * board.orientation
                game.hud?.orientation = simd_quatf(angle: -0.32, axis: SIMD3<Float>(1, 0, 0))  // HUD stays upright
            } else {
                board.position.y += 0.38
                board.position += board.convert(direction: SIMD3<Float>(0, 0, -0.25), to: board.parent)
            }
        }
        game.skipTutorial()
        game.embers += 800
        let build: [(ShopItem, SIMD3<Float>)] = [
            (.archerTower, [-0.11, 0, -0.07]), (.archerTower, [0.11, 0, -0.07]),
            (.warden, [-0.08, 0, 0.13]), (.warden, [0.08, 0, 0.13]), (.palisade, [0, 0, -0.16]),
            (.bramble, [-0.154, 0, -0.118]), (.bramble, [0.154, 0, -0.118]),
        ]
        for (item, spot) in build {
            game.selectedItem = item
            game.placeSelectedItem(at: spot)
        }
        game.selectedItem = nil
        game.placeSelectedItem(at: [-0.11, 0, -0.07])  // rank up the first tower: shows the pennant
        print("Palmkeep demo: built \(game.towers.count) towers, \(game.wardens.count) wardens, \(game.walls.count) walls; phase \(game.phase)")
        guard stage != "build" else { return }
        if stage == "showcase" {
            await showcase(game)
            return
        }
        try? await Task.sleep(for: .seconds(8))
        game.startWave()
        print("Palmkeep demo: wave \(game.wave) started")
        for _ in 0..<12 {
            try? await Task.sleep(for: .seconds(5))
            print("Palmkeep demo: phase \(game.phase), raiders \(game.enemies.count), keep \(Int(game.keepHP)), embers \(game.embers)")
        }
    }

    /// Freezes the scene, signals the CI job to capture it, and carries on.
    private static func shot(_ name: String, _ game: GameController, hold: Double = 4) async {
        game.photo(freeze: true)
        print("PALMKEEP_SHOT \(name)")
        try? await Task.sleep(for: .seconds(hold))
        game.photo(freeze: false)
    }

    /// The board point with the most raiders around it.
    private static func crowd(_ game: GameController) -> SIMD3<Float>? {
        let points = game.enemies.values.filter { $0.isAlive && $0.state != .burrowing && !$0.kind.isBoss }
            .map { $0.entity.position }
        return points.max { a, b in
            points.filter { simd_distance($0, a) < 0.1 }.count < points.filter { simd_distance($0, b) < 0.1 }.count
        }.map { SIMD3<Float>($0.x, 0, $0.z) }
    }

    private static func showcase(_ game: GameController) async {
        // The last campaign wave: the preview warns of the Warlord.
        game.wave = Arena.totalWaves - 1
        try? await Task.sleep(for: .seconds(4))
        let embers = game.embers
        game.embers = 400
        game.demoCarry(.archerTower, over: SIMD3<Float>(0.2, 0, 0.02))
        try? await Task.sleep(for: .seconds(1.5))
        if let ghost = game.market.carry?.ghost {
            print("Palmkeep demo: still carrying, enabled \(ghost.isEnabledInHierarchy), at \(ghost.position), scale \(ghost.scale), turn \(ghost.orientation), in board \(ghost.visualBounds(relativeTo: game.board).center) \(ghost.visualBounds(relativeTo: game.board).extents), parent \(ghost.parent === game.board)")
        }
        await shot("9-market", game)
        game.market.demoHold = false
        game.dropCarry(place: false)
        game.embers = embers
        game.selectedItem = nil
        try? await Task.sleep(for: .seconds(1))
        await shot("1-build", game)
        game.startWave()
        // Nobody is defending in the simulator: keep the keep standing for the shots.
        let guardKeep = Task { @MainActor in
            while !Task.isCancelled {
                game.keepHP = max(game.keepHP, game.keepMaxHP * 0.85)
                try? await Task.sleep(for: .seconds(0.5))
            }
        }
        defer { guardKeep.cancel() }
        try? await Task.sleep(for: .seconds(16))
        await shot("2-battle", game)
        if let p = crowd(game) {
            game.slam(at: p)
            try? await Task.sleep(for: .seconds(0.25))
            await shot("3-stone-fist", game)
        }
        try? await Task.sleep(for: .seconds(6))
        if let p = crowd(game) {
            game.fireWard(at: p, radius: 0.12)
            try? await Task.sleep(for: .seconds(0.2))
            await shot("4-ward", game)
        }
        // The longbow at full draw, aimed into the thick of them, then loosed.
        try? await Task.sleep(for: .seconds(2))
        if let p = crowd(game) {
            let from = SIMD3<Float>(p.x * 0.4 + 0.08, 0.13, Arena.halfDepth + 0.05)
            let target = p + SIMD3<Float>(0, 0.02, 0)
            game.demoDraw(from: from, at: target, loose: false)
            try? await Task.sleep(for: .seconds(0.3))
            await shot("7-longbow", game)
            game.demoDraw(from: from, at: target, loose: true)
        }
        // A raider turned to your side, marching on its old horde.
        if let mark = game.enemies.values.filter({ game.canTurn($0) })
            .min(by: { simd_length($0.entity.position.flat) < simd_length($1.entity.position.flat) }) {
            game.turn(mark)
            try? await Task.sleep(for: .seconds(1.5))
            await shot("8-turned", game)
        }
        // Wait for the Warlord to stride in, then catch it rallying near the keep.
        for _ in 0..<40 where !game.enemies.values.contains(where: { $0.kind.isBoss && simd_length($0.entity.position.flat) < 0.2 }) {
            try? await Task.sleep(for: .seconds(1))
        }
        await shot("5-warlord", game)
        // Rout the rest and take the victory.
        game.spawnQueue.removeAll()
        for enemy in Array(game.enemies.values) { game.kill(enemy, reason: "ROUTED") }
        try? await Task.sleep(for: .seconds(1.2))
        await shot("6-victory", game)
        print("PALMKEEP_SHOT done")
    }
}
#endif
