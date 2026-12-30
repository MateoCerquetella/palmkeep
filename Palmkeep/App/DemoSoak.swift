#if DEBUG && targetEnvironment(simulator)
import Foundation
import RealityKit

/// `-demo soak`: the whole campaign in one sitting, twice over, the menu and Neon City in between. What the app holds on to mustn't
/// grow from one lap to the next, and the last fight has to look and run like the first.
extension Demo {
    private static var fought = 0
    private static let laps = 2

    static func soak(_ game: GameController) async {
        let missions = Campaign.levels.map(\.id), all = laps * missions.count
        for id in missions { game.progress.stars[id] = 3 }
        // (Or the last one goes on to the closing film.)
        game.progress.endingSeen = true
        cityPending = false
        while fought < all {
            let mission = missions[fought % missions.count], lap = fought / missions.count + 1
            placeForCamera(game, level: mission)
            try? await Task.sleep(for: .seconds(4))
            tally(game, "lap \(lap) mission \(mission), before it")
            game.frameStats = .init()
            let started = Date.now
            begin(game)
            let pilot = Task { @MainActor in await autopilot(game) }
            if let boss = game.level.boss {
                try? await Task.sleep(for: .seconds(6))
                game.bossSpawned = true
                game.spawnBoss(boss.who, at: SIMD3<Float>(0, 0, -0.2))
            }
            for _ in 0..<45 where game.battleTime < 22 && game.phase == .battle { try? await Task.sleep(for: .seconds(1)) }
            pilot.cancel()
            fought += 1
            tally(game, String(format: "lap %d mission %d, %.0f s into it after %.0f s", lap, mission, game.battleTime, Date.now.timeIntervalSince(started)))
            if fought.isMultiple(of: 3) { await shot("soak-\(fought)", game) }
            // Won, but every fifth is lost.
            if fought.isMultiple(of: 5), let core = game.combatants.first(where: { $0.team == .player && $0.role == .core }) {
                game.damage(core, core.hp + 1, from: nil, team: .enemy)
                try? await Task.sleep(for: .seconds(7))
            } else {
                await win(game)
            }
            if fought.isMultiple(of: 4), fought < all {
                // Out to the menu, the city round it, and back (LauncherView.enterForDemo).
                cityPending = true
                finishInCity?()
                return
            }
        }
        tally(game, "the end")
        print("PALMKEEP_SHOT done")
    }

    private static func tally(_ game: GameController, _ when: String) {
        func count(_ e: Entity) -> Int { e.children.reduce(1) { $0 + count($1) } }
        print("PALMKEEP_SOAK \(when): \(footprint) MB, \(count(game.root)) entities, \(Models.kept) meshes and materials, \(Sprites.kept) looks, " +
              "\(game.combatants.count) on the board, \(game.popupAnchors.count) labels; \(game.frameStats.summary)")
    }

    /// What the system counts against the app, in MB.
    private static var footprint: Int {
        var info = task_vm_info_data_t()
        var size = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let answer = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &size) }
        }
        return answer == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : -1
    }
}
#endif
