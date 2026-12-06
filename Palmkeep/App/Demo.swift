#if DEBUG
import Foundation
import RealityKit
import simd

/// Debug-only autopilot for unattended runs (CI screenshots in the visionOS simulator):
/// launch with `-demo` and the app enters the table, places the board, builds a few defenses
/// and starts wave 1 on its own. `-demo build` stops in the build phase.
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
        print("Palmkeep demo: start (\(stage))")
        // The simulator has no head pose: put the board at table height, in clear view.
        GameController.fallbackBoardPoint = SIMD3<Float>(0, 1.3, -0.95)
        try? await Task.sleep(for: .seconds(3))
        game.placeInFront()
        // The simulator camera can't look down at a table: lift the board to just below eye level
        // and push it back a little so the whole diorama is in frame.
        if let board = game.board {
            board.position.y += 0.38
            board.position += board.convert(direction: SIMD3<Float>(0, 0, -0.25), to: board.parent)
        }
        game.skipTutorial()
        game.embers += 800
        let build: [(ShopItem, SIMD3<Float>)] = [
            (.archerTower, [-0.11, 0, -0.07]), (.archerTower, [0.11, 0, -0.07]),
            (.warden, [-0.08, 0, 0.13]), (.warden, [0.08, 0, 0.13]), (.palisade, [0, 0, -0.16]),
        ]
        for (item, spot) in build {
            game.selectedItem = item
            game.placeSelectedItem(at: spot)
        }
        game.selectedItem = nil
        game.placeSelectedItem(at: [-0.11, 0, -0.07])  // rank up the first tower: shows the pennant
        print("Palmkeep demo: built \(game.towers.count) towers, \(game.wardens.count) wardens, \(game.walls.count) walls; phase \(game.phase)")
        guard stage != "build" else { return }
        try? await Task.sleep(for: .seconds(8))
        game.startWave()
        print("Palmkeep demo: wave \(game.wave) started")
        for _ in 0..<12 {
            try? await Task.sleep(for: .seconds(5))
            print("Palmkeep demo: phase \(game.phase), raiders \(game.enemies.count), keep \(Int(game.keepHP)), embers \(game.embers)")
        }
    }
}
#endif
