import Foundation
import RealityKit
import UIKit
import simd

/// Each battle rolls a map: where the data pits are, and how the city around the board is
/// dressed (props along the rims, neon signs, the skyline behind their base). A Gauntlet run
/// rolls from its seed, so a Daily Run is the same map for everyone.
enum MapLayout: CaseIterable, Equatable {
    /// No pits (the first district).
    case open
    /// Two pits on the midline between the lanes.
    case twinShafts
    /// Two pits out by the rims, past the outer lanes.
    case gutters
    /// One pit in the middle lane and one by each rim.
    case sinkholeRow

    var name: String {
        switch self {
        case .open: "Open Grid"
        case .twinShafts: "Twin Shafts"
        case .gutters: "The Gutters"
        case .sinkholeRow: "Sinkhole Row"
        }
    }

    /// Pit centres on the board.
    var pits: [SIMD3<Float>] {
        let w = Layout.halfWidth
        switch self {
        case .open: return []
        case .twinShafts: return [SIMD3(-w * 0.31, 0, 0), SIMD3(w * 0.31, 0, 0)]
        case .gutters: return [SIMD3(-w * 0.86, 0, 0), SIMD3(w * 0.86, 0, 0)]
        case .sinkholeRow: return [SIMD3(0, 0, 0), SIMD3(-w * 0.86, 0, 0), SIMD3(w * 0.86, 0, 0)]
        }
    }
}

extension GameController {
    /// When off (the checks), every map is the plain one for its district: Twin Shafts, or Open.
    static var randomMaps = true

    /// Rolls this battle's map from `seed`.
    func rollMap(seed: UInt64) {
        var rng = SplitMix(seed: seed)
        if level.district < 1 {
            mapLayout = .open
        } else if Self.randomMaps {
            mapLayout = [.twinShafts, .gutters, .sinkholeRow].randomElement(using: &rng)!
        } else {
            mapLayout = .twinShafts
        }
        guard let board else { return }
        board.children.filter { $0.name == "dressing" }.forEach { $0.removeFromParent() }
        board.addChild(Models.dressing(rng: &rng, avoiding: mapLayout.pits))
    }

    /// The seed for this battle's map: the run's for a Gauntlet round, otherwise fresh.
    var nextMapSeed: UInt64 {
        if let run = gauntlet { return run.seed &+ UInt64(run.round) &* 0x9E37_79B9 }
        return UInt64.random(in: 0...UInt64.max)
    }
}

extension Models {
    static let signWords = ["OPEN 24H", "RAMEN", "NO SIGNAL", "DATA BAR", "SYNTH", "HOTEL", "CHROME",
                            "NEON", "REPAIRS", "NOODLES", "ARCADE", "LIVE", "BYTES", "DEFRAG"]
    static let signColors = [Palette.magenta, Palette.cyan, Palette.lime, Palette.orange, Palette.gold]

    /// The city around the board for one battle: rim props in a random order and spacing, a few
    /// neon signs off the long edges, and the skyline behind their base when the art is there.
    static func dressing(rng: inout SplitMix, avoiding pits: [SIMD3<Float>]) -> Entity {
        let root = Entity()
        root.name = "dressing"
        let w = Layout.halfWidth
        let d = Layout.halfDepth

        // Rim props: most of the slots, each a random prop at a random angle and size.
        let names = Art.propNames.filter { Art.has($0) }
        if !names.isEmpty {
            let zs: [Float] = [-0.27, -0.19, -0.1, -0.03, 0.05, 0.12, 0.2, 0.28]
            for side: Float in [-1, 1] {
                for z in zs where Float.random(in: 0...1, using: &rng) < 0.7 {
                    let p = SIMD3<Float>(side * (w - 0.022), 0, z + Float.random(in: -0.015...0.015, using: &rng))
                    guard !pits.contains(where: { simd_distance($0, p) < Tuning.pitRadius + 0.03 }),
                          let prop = Art.instance(names.randomElement(using: &rng)!) else { continue }
                    prop.position = p
                    prop.orientation = yawRotation(Float.random(in: -Float.pi...Float.pi, using: &rng))
                    prop.scale = SIMD3<Float>(repeating: Float.random(in: 0.65...0.85, using: &rng))
                    root.addChild(prop)
                }
            }
        }

        // Neon signs on poles just off the long edges, angled at you.
        var words = signWords.shuffled(using: &rng)
        let signs = Int.random(in: 3...4, using: &rng)
        let slots: [Float] = [-0.26, -0.12, 0.02, 0.16].shuffled(using: &rng)
        for k in 0..<signs {
            let side: Float = k % 2 == 0 ? -1 : 1
            let color = signColors.randomElement(using: &rng)!
            let sign = neonSign(words.removeLast(), color: color, height: Float.random(in: 0.07...0.13, using: &rng))
            sign.position = SIMD3<Float>(side * (w + 0.05), 0, slots[k % slots.count])
            sign.orientation = yawRotation(-side * Float.random(in: 0.35...0.7, using: &rng))
            root.addChild(sign)
        }
        // A big one behind their base.
        let title = neonSign(["SECTOR \(Int.random(in: 2...9, using: &rng))", "NULL CITY", "GRIDLOCK", "LOW TOWN"].randomElement(using: &rng)!,
                             color: Palette.magenta, height: 0.12, size: 0.02)
        // Off to one side, clear of the scoreboard over the middle.
        title.position = SIMD3<Float>((Bool.random(using: &rng) ? 1 : -1) * w * 0.8, 0, -d - 0.07)
        root.addChild(title)

        // The skyline: towers in a ragged row behind their base, tallest in the middle.
        let towers = Art.skylineNames.filter { Art.has($0) }
        if !towers.isEmpty {
            var x = -w - 0.08
            while x < w + 0.08 {
                guard let tower = Art.instance(towers.randomElement(using: &rng)!) else { break }
                let mid = 1 - min(1, abs(x) / (w + 0.1))
                tower.position = SIMD3<Float>(x, 0, -d - 0.12 - Float.random(in: 0...0.08, using: &rng))
                tower.orientation = yawRotation(Float(Int.random(in: 0...3, using: &rng)) * .pi / 2)
                // Kept under the scoreboard that floats over their end (towers are 12-25 cm at 1x).
                tower.scale = SIMD3<Float>(repeating: Float.random(in: 0.85...1.05, using: &rng) * (0.32 + 0.2 * mid))
                root.addChild(tower)
                x += Float.random(in: 0.05...0.08, using: &rng)
            }
        }
        return root
    }

    /// A glowing word on a thin pole: the letters, a dim backing plate and a bright frame.
    static func neonSign(_ word: String, color: UIColor, height: Float, size: Float = 0.013) -> Entity {
        let root = Entity()
        root.name = "sign"
        add(root, cylinder(height, 0.0012), metal(Palette.steel), at: SIMD3<Float>(0, height / 2, 0))
        let mesh = MeshResource.generateText(word, extrusionDepth: 0.0008, font: .systemFont(ofSize: CGFloat(size), weight: .heavy),
                                             containerFrame: .zero, alignment: .center, lineBreakMode: .byClipping)
        let lo = mesh.bounds.min
        let hi = mesh.bounds.max
        let width = hi.x - lo.x + size * 0.8
        let tall = hi.y - lo.y + size * 0.6
        let panel = Entity()
        panel.position = SIMD3<Float>(0, height + tall / 2, 0)
        root.addChild(panel)
        add(panel, box(width, tall, 0.0015), glow(Palette.deck, opacity: 0.85), at: SIMD3<Float>(0, 0, -0.001))
        for y in [-tall / 2, tall / 2] {
            add(panel, box(width, 0.0012, 0.0016), glow(color, opacity: 0.9), at: SIMD3<Float>(0, y, 0))
        }
        for x in [-width / 2, width / 2] {
            add(panel, box(0.0012, tall, 0.0016), glow(color, opacity: 0.9), at: SIMD3<Float>(x, 0, 0))
        }
        let text = ModelEntity(mesh: mesh, materials: [glow(color)])
        text.position = SIMD3<Float>(-(lo.x + hi.x) / 2, -(lo.y + hi.y) / 2, 0.0002)
        panel.addChild(text)
        return root
    }
}
