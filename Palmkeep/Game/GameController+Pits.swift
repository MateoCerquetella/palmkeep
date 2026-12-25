import Foundation
import RealityKit
import UIKit
import simd

extension Tuning {
    static let pitRadius: Float = 0.02
    /// Shutter Row: seconds each group of pits stays open, and the warning before one opens.
    static let shutterHalf: Float = 8
    static let shutterWarning: Float = 1.5
    /// The Grinder: belt speed, seconds each way (the last one is a stop), and its half depth.
    static let beltSpeed: Float = 0.02
    static let beltHalf: Float = 10
    static let beltHalfDepth: Float = 0.022
    /// The Canal: the channel's half depth, and each bridge's half width.
    static let canalHalf: Float = 0.02
    static let bridgeHalf: Float = 0.028
}

/// A pit's blast doors (Shutter Row): two plates that slide back to the rim.
struct PitDoors {
    let left: Entity
    let right: Entity
    /// The amber stripe where the doors meet, and the red one that blinks before they open.
    let stripe: Entity
    let warning: Entity
    var open: Float
}

/// Data pits: from the second district, holes on the midline. A robot flicked into one drops
/// through (a ring-out without reaching the edge); walkers go round. On Shutter Row they open and
/// close; on the Grinder a belt carries robots toward them.
extension GameController {
    /// Pit centres on the board for this battle's map (none in the first district), open or not.
    var pits: [SIMD3<Float>] { mapLayout.pits }

    /// The pits open right now.
    var openPits: [SIMD3<Float>] {
        guard mapLayout == .shutters else { return pits }
        return pits.indices.filter { shutterOpen($0) }.map { pits[$0] }
    }

    /// Shutter Row: the middle pit opens first, then the outer two, taking turns.
    func shutterOpen(_ i: Int, at time: Float? = nil) -> Bool {
        guard mapLayout == .shutters else { return true }
        let t = (time ?? mapClock).truncatingRemainder(dividingBy: 2 * Tuning.shutterHalf)
        return (t < Tuning.shutterHalf) == (mapLayout.shutterGroup(i) == 0)
    }

    /// The Grinder's belt: +1 carries robots to +x, -1 to -x, 0 while it stops to turn.
    var beltDirection: Float {
        guard mapLayout == .grinder else { return 0 }
        let t = mapClock.truncatingRemainder(dividingBy: 2 * Tuning.beltHalf)
        if t < Tuning.beltHalf - 1 { return 1 }
        if t >= Tuning.beltHalf && t < 2 * Tuning.beltHalf - 1 { return -1 }
        return 0
    }

    /// On the Grinder's belt (running or not).
    func onBelt(_ p: SIMD3<Float>) -> Bool { mapLayout == .grinder && abs(p.z) < Tuning.beltHalfDepth }

    func inPit(_ p: SIMD3<Float>) -> Bool {
        inCanal(p) || openPits.contains { simd_distance(SIMD2($0.x, $0.z), SIMD2(p.x, p.z)) < Tuning.pitRadius }
    }

    /// The Canal's bridges: over the outer lanes.
    var canalBridges: [Float] { [Layout.lanes[0], Layout.lanes[2]] }

    /// In The Canal's coolant (not on a bridge).
    func inCanal(_ p: SIMD3<Float>) -> Bool {
        mapLayout == .canal && abs(p.z) < Tuning.canalHalf && !canalBridges.contains { abs(p.x - $0) < Tuning.bridgeHalf }
    }

    /// Somewhere a flicked robot can land: on the board and not over a pit.
    func onSolidGround(_ p: SIMD3<Float>) -> Bool { Layout.inBounds(p) && !inPit(p) }

    /// Keeps a walker out of the pits (pushed to the rim, so it slides round).
    func avoidPits(_ p: SIMD3<Float>, radius: Float) -> SIMD3<Float> {
        var p = p
        for pit in openPits {
            let away = SIMD3<Float>(p.x - pit.x, 0, p.z - pit.z)
            let d = simd_length(away)
            let clear = Tuning.pitRadius + radius
            guard d < clear else { continue }
            let dir = d > 1e-4 ? away / d : SIMD3<Float>(1, 0, 0)
            p = SIMD3<Float>(pit.x, 0, pit.z) + dir * clear
        }
        if mapLayout == .canal { p = keepOutOfCanal(p, radius: radius) }
        return p
    }

    /// The Canal: a walker that meets the water slides along the bank to the nearest bridge, and
    /// one on a bridge keeps to it.
    private func keepOutOfCanal(_ p: SIMD3<Float>, radius: Float) -> SIMD3<Float> {
        var p = p
        let bank = Tuning.canalHalf + radius
        guard abs(p.z) < bank else { return p }
        let bridge = canalBridges.min { abs(p.x - $0) < abs(p.x - $1) }!
        let room = max(Tuning.bridgeHalf - radius, 0.004)
        let off = p.x - bridge
        if abs(off) <= room { return p }
        if abs(p.z) < Tuning.canalHalf && abs(off) < Tuning.bridgeHalf + radius {
            // Stepping off the side of a bridge: back onto it.
            p.x = bridge + (off > 0 ? room : -room)
            return p
        }
        // On the bank: stay on it, and turn the step into the water into a step toward the bridge.
        let side: Float = p.z >= 0 ? 1 : -1
        let push = bank - abs(p.z)
        p.z = side * bank
        let slide = min(abs(off) - room, max(push, 0.0015))
        p.x -= (off > 0 ? 1 : -1) * slide
        return p
    }

    /// A robot on the deck that the map drops: a hatch opened under it, or the belt carried it in.
    /// Not a boss: it keeps its footing (walking, it steps back off the rim).
    func dropIntoPit(_ c: Combatant) {
        guard c.isAlive, c.role == .unit, !c.isFlying, !c.isBoss, c.state != .airborne, !c.inRoom else { return }
        c.pitDrop = true
        c.toughFall = false
        c.velocity = SIMD3<Float>(0, -0.2, 0)
        setState(c, .falling)
        c.healthBar?.holder.isEnabled = false
        effects.shockwave(at: SIMD3<Float>(c.position.x, 0.002, c.position.z), radius: Tuning.pitRadius * 1.6,
                          color: Palette.magenta, life: 0.4)
        play(.fall, at: c.position)
        if c.team == .enemy { stats.pitDrops += 1 }
    }

    func buildPits() {
        guard let board else { return }
        pitDoors = []
        belt = nil
        mapClock = 0
        for (i, pit) in pits.enumerated() {
            let root = Entity()
            root.name = "pit"
            root.position = pit
            let r = Tuning.pitRadius
            // A black hole in a hazard-striped steel rim, and a warm glow from below: it reads as
            // "a drop" from across the room.
            Models.add(root, Models.cylinder(0.001, 1), Models.glow(UIColor(red: 0.01, green: 0.01, blue: 0.02, alpha: 1)),
                       at: SIMD3<Float>(0, 0.0006, 0), scale: SIMD3<Float>(r * 1.1, 1, r * 1.1))
            if let rim = Art.instance("HatchRim", shadows: false) {
                // Modelled round a hole of radius 24 mm.
                rim.scale = SIMD3<Float>(repeating: r / 0.024)
                root.addChild(rim)
            } else {
                Models.add(root, Models.cylinder(0.0008, 1), Models.glow(Palette.gold, opacity: 0.95),
                           at: SIMD3<Float>(0, 0.0004, 0), scale: SIMD3<Float>(r * 1.25, 1, r * 1.25))
            }
            Models.add(root, Models.cylinder(0.0012, 1), Models.glow(UIColor(red: 1, green: 0.45, blue: 0.1, alpha: 1), opacity: 0.3),
                       at: SIMD3<Float>(0, 0.0008, 0), scale: SIMD3<Float>(r * 0.55, 1, r * 0.55))
            if mapLayout == .shutters { pitDoors.append(Self.makeDoors(on: root, open: shutterOpen(i))) }
            board.addChild(root)
        }
        if mapLayout == .grinder { buildBelt(on: board) }
        if mapLayout == .canal { buildCanal(on: board) }
    }

    /// The Canal: glowing coolant across the midline, amber banks, and two steel bridges.
    private func buildCanal(on board: Entity) {
        let root = Entity()
        root.name = "canal"
        let w = Layout.halfWidth
        let d = Tuning.canalHalf
        Models.add(root, Models.box(1, 0.0006, 1), Models.glow(UIColor(red: 0.01, green: 0.02, blue: 0.04, alpha: 1)),
                   at: SIMD3<Float>(0, 0.0003, 0), scale: SIMD3<Float>(2 * w, 1, 2 * d))
        Models.add(root, Models.box(1, 0.0008, 1), Models.glow(Palette.cyan, opacity: 0.55),
                   at: SIMD3<Float>(0, 0.0006, 0), scale: SIMD3<Float>(2 * w, 1, 2 * d * 0.7))
        for side in [Float(-1), 1] {
            Models.add(root, Models.box(1, 0.0014, 0.0022), Models.glow(Palette.gold, opacity: 0.95),
                       at: SIMD3<Float>(0, 0.0007, side * d), scale: SIMD3<Float>(2 * w, 1, 1))
        }
        let steel = Models.metal(UIColor(red: 0.42, green: 0.45, blue: 0.52, alpha: 1), roughness: 0.4, metallic: 0.6)
        for x in canalBridges {
            Models.add(root, Models.box(1, 0.002, 1), steel, at: SIMD3<Float>(x, 0.001, 0),
                       scale: SIMD3<Float>(2 * Tuning.bridgeHalf, 1, 2 * d + 0.008))
        }
        board.addChild(root)
    }

    /// Two plates over the hole, each hinged at the rim so it can draw back to it.
    private static func makeDoors(on root: Entity, open: Bool) -> PitDoors {
        let r = Tuning.pitRadius
        let plate = Models.metal(UIColor(red: 0.16, green: 0.17, blue: 0.21, alpha: 1), roughness: 0.45, metallic: 0.35)
        var halves: [Entity] = []
        for side in [Float(-1), 1] {
            let hinge = Entity()
            hinge.position = SIMD3<Float>(side * r * 1.05, 0.0013, 0)
            Models.add(hinge, Models.hatchPlateMesh, plate, at: SIMD3<Float>(-side * r * 1.05, 0.0003, 0),
                       scale: SIMD3<Float>(r * 1.02, 1, r * 1.02), rotation: yawRotation(side > 0 ? 0 : .pi))
            root.addChild(hinge)
            halves.append(hinge)
        }
        // The stripes sit on the left plate's inner edge, where the two meet.
        let stripe = Models.add(halves[0], Models.box(1, 0.0014, 1), Models.glow(Palette.gold),
                            at: SIMD3<Float>(r * 1.02, 0, 0), scale: SIMD3<Float>(0.0016, 1, r * 1.98))
        let warning = Models.add(halves[0], Models.box(1, 0.0016, 1), Models.glow(Palette.red),
                             at: SIMD3<Float>(r * 1.02, 0, 0), scale: SIMD3<Float>(0.0024, 1, r * 1.98))
        warning.isEnabled = false
        let doors = PitDoors(left: halves[0], right: halves[1], stripe: stripe, warning: warning, open: open ? 1 : 0)
        setDoors(doors)
        return doors
    }

    private static func setDoors(_ d: PitDoors) {
        let k = 1 - d.open * d.open * (3 - 2 * d.open) * 0.94
        d.left.scale = SIMD3<Float>(k, 1, 1)
        d.right.scale = SIMD3<Float>(k, 1, 1)
        d.left.isEnabled = d.open < 0.999
        d.right.isEnabled = d.open < 0.999
    }

    private func buildBelt(on board: Entity) {
        let root = Entity()
        root.name = "belt"
        let w = Layout.halfWidth
        let depth = Tuning.beltHalfDepth
        Models.add(root, Models.box(1, 0.0006, 1), Models.metal(UIColor(red: 0.07, green: 0.075, blue: 0.09, alpha: 1), roughness: 0.6, metallic: 0.2),
                   at: SIMD3<Float>(0, 0.0003, 0), scale: SIMD3<Float>(2 * w, 1, 2 * depth))
        // Its rails, in amber.
        for side in [Float(-1), 1] {
            Models.add(root, Models.box(1, 0.0012, 0.0016), Models.glow(Palette.gold, opacity: 0.9),
                       at: SIMD3<Float>(0, 0.0006, side * depth), scale: SIMD3<Float>(2 * w, 1, 1))
        }
        // Chevrons that scroll the way it runs.
        var chevrons: [Entity] = []
        let count = Int(2 * w / Tuning.chevronGap)
        for _ in 0..<count {
            let chevron = Entity()
            for side in [Float(-1), 1] {
                let arm = Models.add(chevron, Models.box(0.0018, 0.0008, 0.016), Models.glow(Palette.gold, opacity: 0.55),
                                     at: SIMD3<Float>(0, 0, side * 0.0055))
                arm.orientation = simd_quatf(angle: side * 0.7, axis: SIMD3<Float>(0, 1, 0))
            }
            chevron.position.y = 0.0008
            root.addChild(chevron)
            chevrons.append(chevron)
        }
        board.addChild(root)
        belt = (root, chevrons, 0)
        placeChevrons(direction: 1)
    }

    private func placeChevrons(direction: Float) {
        guard let belt else { return }
        let w = Layout.halfWidth
        let gap = Tuning.chevronGap
        let keepOut = w * 0.86 - Tuning.pitRadius * 1.3
        for (k, chevron) in belt.chevrons.enumerated() {
            var x = -w + (Float(k) * gap + belt.offset).truncatingRemainder(dividingBy: 2 * w)
            if x < -w { x += 2 * w }
            chevron.position.x = x
            // Never drawn over the pits at the ends.
            let show = abs(x) < keepOut
            if chevron.isEnabled != show { chevron.isEnabled = show }
            // The arms open toward -x, so turn them round for a belt running to +x.
            let facing: Float = direction > 0 ? .pi : 0
            chevron.orientation = simd_quatf(angle: facing, axis: SIMD3<Float>(0, 1, 0))
        }
    }

    /// Runs the moving parts of this battle's map.
    func tickMap(dt: Float) {
        guard mapLayout == .shutters || mapLayout == .grinder else { return }
        let before = mapClock
        mapClock += dt
        if mapLayout == .shutters { tickShutters(from: before, dt: dt) }
        if mapLayout == .grinder { tickBelt(dt: dt) }
    }

    private func tickShutters(from before: Float, dt: Float) {
        for i in pitDoors.indices {
            let open = shutterOpen(i)
            if open && !shutterOpen(i, at: before) {
                // Opening: whatever's standing on it goes down.
                let pit = pits[i]
                for c in combatants where c.role == .unit && !c.isFlying && c.isTargetable
                    && simd_distance(c.flat, SIMD2(pit.x, pit.z)) < Tuning.pitRadius {
                    dropIntoPit(c)
                }
                effects.shockwave(at: SIMD3<Float>(pit.x, 0.002, pit.z), radius: Tuning.pitRadius * 1.3, color: Palette.magenta, life: 0.4)
                play(.drill, at: pit)
            }
            let goal: Float = open ? 1 : 0
            var doors = pitDoors[i]
            if doors.open != goal {
                doors.open = goal > doors.open ? min(goal, doors.open + dt / 0.35) : max(goal, doors.open - dt / 0.35)
                pitDoors[i] = doors
                Self.setDoors(doors)
            }
            // Before a closed one opens, its seam blinks red.
            let opensIn = open ? Float.infinity : Tuning.shutterHalf - mapClock.truncatingRemainder(dividingBy: Tuning.shutterHalf)
            let warn = opensIn <= Tuning.shutterWarning && Int(mapClock * 6) % 2 == 0
            if doors.warning.isEnabled != warn { doors.warning.isEnabled = warn }
        }
    }

    private func tickBelt(dt: Float) {
        let direction = beltDirection
        guard direction != 0, var belt else { return }
        belt.offset = (belt.offset + direction * Tuning.beltSpeed * dt + 2 * Layout.halfWidth)
            .truncatingRemainder(dividingBy: 2 * Layout.halfWidth)
        self.belt = belt
        placeChevrons(direction: direction)
        for c in combatants where c.role == .unit && !c.isFlying && !c.isBoss && c.isTargetable && !c.inRoom
            && onBelt(c.position) {
            var p = c.position
            p.x = min(max(p.x + direction * Tuning.beltSpeed * dt, -Layout.halfWidth + 0.008), Layout.halfWidth - 0.008)
            c.position = p
            if inPit(p) { dropIntoPit(c) }
        }
    }
}

extension Tuning {
    static let chevronGap: Float = 0.03
}
