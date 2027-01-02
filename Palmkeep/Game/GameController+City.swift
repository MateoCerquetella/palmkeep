import Foundation
import RealityKit
import simd

extension Tuning {
    /// Your room goes dark for this long (s) before the city comes up, which takes it this long (s).
    static let cityWait: Float = 0.9
    static let cityRise: Float = 0.8
}

/// Fights out in Neon City (Settings > While you fight > City, or the switch on the board's panels). The board goes down on your own
/// table as ever. When the fight starts, or as soon as you flip the switch, your room goes dark and the rooftop comes up round you,
/// with the board where it was, on a stand. It stays out there, fight after fight, until you flip it back or put the board away.
extension GameController {
    /// The switch: out to the city or back to your own room, now.
    func fight(inCity on: Bool) {
        guard on != (roomLight == .city) else { return }
        if inCity { play(.whoosh) }
        roomLight = on ? .city : homeLight
        cityCalled = on
    }

    /// Every frame, after `update`. The city is the one round the menu.
    func tickCity(_ city: City, dt: Float) {
        guard let board, roomLight == .city, city.built, inCity || cityCalled || phase == .battle else { return comeHome() }
        if cityTime == 0 { play(.cityRise) }
        cityTime += dt
        guard cityTime >= Tuning.cityWait else { return }
        if !inCity { goOut(to: city) }
        let risen = (cityTime - Tuning.cityWait) / Tuning.cityRise
        if risen < 1 {
            city.root.components.set(OpacityComponent(opacity: risen))
        } else if city.root.components.has(OpacityComponent.self) {
            city.root.components.remove(OpacityComponent.self)
        }
        city.carry(board, lift: deckLift)
        if photoFreeze { return }
        city.cheering = phase == .results && result?.won == true
        city.keepsBack = phase == .battle && endTimer == nil
        tell(city.tyrant, on: city, board)
        city.audible = soundEffectsOn
        city.update(dt: dt)
    }

    /// Their tyrant on the skyline takes a hit when you win, goes up with a boss of his (Last Stand ends with one), and gets up for
    /// the next fight.
    private func tell(_ tyrant: Tyrant, on city: City, _ board: Entity) {
        let over = pendingResult ?? result
        // From where he is, but near enough to hear.
        let there = City.toward(Tyrant.emberSpots[0].at.x, up: 9) * 1.5 + SIMD3<Float>(0, City.eye, 0)
        @MainActor func say(_ sound: Sound) { play(sound, at: board.convert(position: there, from: city.world)) }
        tyrant.gloating = over?.won == false
        if over?.won == true {
            let boss = level.isBoss || siege != nil
            if tyrant.fall(boss: boss) { say(boss ? .tyrantFalls : .tyrantHit) }
        } else if phase == .battle, tyrant.rise() {
            say(.roar)
        }
    }

    private func goOut(to city: City) {
        let under = boardPose.position
        // Your feet are on its deck, wherever in your room you are by now, and it looks the way the board does.
        let floor = tracking.floors.values.filter { $0 < under.y + 0.03 }.max() ?? min(0, under.y)
        let eye = viewer().eye
        city.open(in: root, at: SIMD3<Float>(eye.x, floor, eye.z), yaw: boardPose.yaw)
        cityOut = city
        city.sparing = sparing
        inCity = true
        effects.atNight = true
        cityCalled = false
        surroundingsChanged()
        // A sniper on your couch, or on crates beside the board, has nothing under it out here.
        if let nest, !Layout.inBounds(nest.props.position) {
            nest.sniper.perched = false
            kill(nest.sniper, by: nil)
            clearNest()
        }
    }

    /// Back to your own room.
    func comeHome() {
        cityTime = 0
        guard inCity else { return }
        // (The menu may have it back by now.)
        if let city = cityOut, city.root.parent === root { city.root.removeFromParent() }
        root.components.remove(ImageBasedLightReceiverComponent.self)
        cityOut?.sparing = false
        cityOut?.keepsBack = false
        cityOut = nil
        inCity = false
        effects.atNight = false
        surroundingsChanged()
    }

    func lightBoard() {
        board?.findEntity(named: "lamps")?.removeFromParent()
        board?.addChild(Models.lamps(inCity: inCity))
    }

    private func surroundingsChanged() {
        guard board != nil else { return }
        lightBoard()
        // Out there the board is always the whole board: there's no table for its lanes to be drawn on.
        if boardLook != .board { applyBoardLook() }
        room = scanRoom()
    }
}
