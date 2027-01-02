import Foundation
import simd

/// The Room Lab: a sandbox battle for trying every room feature on demand. A panel beside the
/// board fires each one (a breach, a sniper nest, a drop pod, a boss pod, robots to flick), tops
/// up energy and flicks, and turns the Rogue AI and climbing back on or off. The clock
/// never runs out and nothing is saved.
extension Campaign {
    static let lab = Level(id: 99, name: "Room Lab", district: 2, enemyDeck: [.scrappers, .troopers, .drones],
                          ai: AIProfile(style: .balanced, income: 0.5, reaction: 2.5, pushAt: 8), toughness: 0.8,
                          brief: "Try every room feature. Nothing here is saved.")
}

extension GameController {
    /// Opens the lab (from the launcher).
    func startLab() {
        gauntlet = nil
        siege = nil
        ball = nil
        lab = true
        labAI = false
        labClimbBack = true
        if board != nil && phase != .battle { prepareLevel(levelID) }
    }

    /// Set up after prepareLevel: nothing comes on a timer, everything comes from the panel.
    func setUpLab() {
        nextBreach = .infinity
        nextNest = .infinity
        nextPod = .infinity
        nextCrawlers = .infinity
        nextEvent = .infinity
        ai.enabled = labAI
    }

    var labReady: Bool { lab && phase == .battle && countdown == nil && endTimer == nil }

    func labBreach() {
        guard labReady else { return }
        closeBreach(sealed: false)
        openBreach()
        nextBreach = .infinity
    }

    func labSniper() {
        guard labReady else { return }
        if let nest { nest.sniper.perched = false; kill(nest.sniper, by: nil) }
        clearNest()
        placeNest()
        nextNest = .infinity
    }

    func labPod() {
        guard labReady else { return }
        let lane = Int.random(in: 0...2)
        dropPod(at: SIMD3<Float>(Layout.lanes[lane] * 0.9, 0, Float.random(in: -0.18 ... -0.08)), boss: nil)
    }

    func labBoss() {
        guard labReady, !pods.contains(where: { $0.boss != nil }), !combatants.contains(where: { $0.isBoss && $0.isAlive }) else { return }
        dropPod(at: bossSpot, boss: labNextBoss)
        // Another one next time.
        let all = Boss.allCases
        labNextBoss = all[(all.firstIndex(of: labNextBoss)! + 1) % all.count]
    }

    /// Three robots walking into your half: ready to flick (off the edge to see the floor).
    func labRobots() {
        guard labReady else { return }
        let x = Layout.lanes[[0, 2].randomElement()!]
        spawn(.troopers, team: .enemy, at: SIMD3<Float>(x, 0, 0.02), cardLevel: 1, toughness: level.toughness, count: 3)
    }

    /// Three over the side, after your hands.
    func labCrawlers() {
        guard labReady, combatants.filter({ $0.crawler != nil && $0.isAlive }).count < 4 else { return }
        sendCrawlers(3)
    }

    func labRefill() {
        guard labReady else { return }
        energy = Tuning.maxEnergy
        energyShown = Double(energy)
        flickCharges = maxFlickCharges
        flickTimer = 0
        flickRefill = 0
        fistCharge = Tuning.slamCost
        buildSling()
        play(.coin, at: SIMD3<Float>(0, Layout.trayY, Layout.trayZ))
    }

    func setLabAI(_ on: Bool) {
        labAI = on
        ai.enabled = on
    }
}
