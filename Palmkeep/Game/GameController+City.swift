import Foundation
import RealityKit
import simd

extension Tuning {
    /// Your room goes dark for this long (s) before the city comes up, which takes it this long (s).
    static let cityWait: Float = 0.9
    static let cityRise: Float = 0.8
}

/// Fights out in Neon City (Settings > While you fight > City). The board goes down on your own table as ever. When the fight
/// starts your room goes dark and the rooftop comes up round you, with the board where it was, on a stand. It stays out there,
/// fight after fight, until you put the board away.
extension GameController {
    /// Every frame, after `update`. The city is the one round the menu.
    func tickCity(_ city: City, dt: Float) {
        guard let board, roomLight == .city, city.built, inCity || phase == .battle else { return comeHome() }
        cityTime += dt
        guard cityTime >= Tuning.cityWait else { return }
        if !inCity { goOut(to: city) }
        let risen = (cityTime - Tuning.cityWait) / Tuning.cityRise
        if risen < 1 {
            city.root.components.set(OpacityComponent(opacity: risen))
        } else if city.root.components.has(OpacityComponent.self) {
            city.root.components.remove(OpacityComponent.self)
        }
        city.cheering = phase == .results && result?.won == true
        city.update(dt: dt)
        city.carry(board, lift: deckLift)
    }

    private func goOut(to city: City) {
        let under = boardPose.position
        // Your feet are on its deck, wherever in your room you are by now, and it looks the way the board does.
        let floor = tracking.floors.values.filter { $0 < under.y + 0.03 }.max() ?? min(0, under.y)
        let eye = viewer().eye
        city.open(in: root, at: SIMD3<Float>(eye.x, floor, eye.z), yaw: boardPose.yaw)
        cityOut = city
        inCity = true
        surroundingsChanged()
    }

    /// Back to your own room.
    func comeHome() {
        cityTime = 0
        guard inCity else { return }
        // (The menu may have it back by now.)
        if let city = cityOut, city.root.parent === root { city.root.removeFromParent() }
        root.components.remove(ImageBasedLightReceiverComponent.self)
        cityOut = nil
        inCity = false
        surroundingsChanged()
    }

    private func surroundingsChanged() {
        guard board != nil else { return }
        // Out there the board is always the whole board: there's no table for its lanes to be drawn on.
        if boardLook != .board { applyBoardLook() }
        room = scanRoom()
    }
}
