#if DEBUG && targetEnvironment(simulator)
import Foundation
import RealityKit

/// `-demo loads`: how long putting up a board holds the game up, step by step, and the worst moments of a fight.
extension Demo {
    static func loads(_ game: GameController) async {
        func time(_ name: String, _ work: () -> Void) async {
            _ = Profile.report()
            game.frameStats = .init()
            let start = Date.now
            work()
            print("PALMKEEP_LOADS \(name): \(Int(Date.now.timeIntervalSince(start) * 1000)) ms: \(Profile.report(top: 14))")
            try? await Task.sleep(for: .seconds(4))
            print("PALMKEEP_LOADS ... and the 4 s after it: \(game.frameStats.summary); \(Profile.report(top: 6))")
        }
        // As it is the first time on a headset: nothing built, but everything in the deck.
        fillProgress(game)
        for level in Campaign.levels { game.progress.stars[level.id] = 3 }
        game.choose(level: 1)
        await time("the first board, mission 1") { game.placeInFront() }
        await time("mission 1 again") { game.retry() }
        for level in [5, 9, 12, 2] { await time("mission \(level)") { game.choose(level: level) } }
        placeForCamera(game, level: 12)
        begin(game)
        let pilot = Task { @MainActor in await autopilot(game) }
        for _ in 0..<12 {
            _ = Profile.report()
            game.frameStats = .init()
            try? await Task.sleep(for: .seconds(5))
            print("PALMKEEP_LOADS fight at \(Int(game.battleTime)) s: units \(game.combatants.count), \(game.frameStats.summary); \(Profile.report(top: 8))")
        }
        pilot.cancel()
        print("PALMKEEP_SHOT done")
    }
}
#endif
