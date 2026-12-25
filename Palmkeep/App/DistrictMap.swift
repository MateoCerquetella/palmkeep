import SwiftUI
import RealityKit
import UIKit

/// The launcher's level map, as Gears & Goo draws its own: the district you're in as a row of
/// floating cyberpunk platforms, each carrying the robot its level is about. The next level's
/// platform glows and floats a little higher; under each one, its number, name and stars, which
/// play it.
struct DistrictMap: View {
    let game: GameController
    let district: Int
    var play: () -> Void

    /// Each level's column, and the 3D band's height, in points.
    static let column: CGFloat = 190
    static let band: CGFloat = 200
    /// A window's points per metre at its default size.
    static let pointsPerMetre: Float = 1360

    var body: some View {
        let levels = Campaign.levels.filter { $0.district == district }
        let next = game.progress.nextLevel
        let open = levels.map { game.progress.isOpen($0) }
        VStack(spacing: 6) {
            MapStage(levels: levels, open: open, next: next)
                .frame(width: DistrictMap.column * CGFloat(levels.count), height: DistrictMap.band)
                // Shallow on purpose: left to itself a RealityView in a window is deep and draws
                // its content far out in front of the glass.
                .frame(depth: 90)
                .id(open.map { $0 ? "1" : "0" }.joined() + "\(next)")
                .accessibilityHidden(true)
            HStack(spacing: 0) {
                ForEach(Array(levels.enumerated()), id: \.element.id) { i, level in
                    IslandLabel(game: game, level: level, open: open[i], next: level.id == next, play: play)
                        .frame(width: DistrictMap.column)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// A platform's caption: number badge, name and stars; the button that plays it.
struct IslandLabel: View {
    let game: GameController
    let level: Level
    let open: Bool
    let next: Bool
    var play: () -> Void

    var body: some View {
        let stars = game.progress.stars[level.id] ?? 0
        let accent = level.isBoss ? Look.red : Look.cyan
        Button {
            game.choose(level: level.id)
            if game.board == nil { play() }
        } label: {
            VStack(spacing: 4) {
                HStack(spacing: 6) {
                    Text("\(level.id)")
                        .font(Look.digits(14))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(open ? accent.opacity(next ? 1 : 0.6) : Color.white.opacity(0.14), in: Circle())
                    Text(level.name)
                        .font(Look.text(.subheadline, .semibold))
                        .foregroundStyle(open ? Color.white : Color.white.opacity(0.5))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    if !open { Image(systemName: "lock.fill").font(Look.text(.caption)).foregroundStyle(.secondary) }
                }
                HStack(spacing: 3) {
                    ForEach(0..<3, id: \.self) { i in
                        Image(systemName: "star.fill")
                            .font(Look.font(12, .bold))
                            .foregroundStyle(i < stars ? Look.gold : Color.white.opacity(0.16))
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(.hoverEffect, RoundedRectangle(cornerRadius: 14, style: .continuous))
            .hoverEffect()
        }
        .buttonStyle(.plain)
        .disabled(!open)
        .accessibilityLabel("Level \(level.id), \(level.name), \(stars) stars\(open ? "" : ", locked")")
    }
}

/// The 3D band: one platform per level, its robot on top (none while it's locked).
struct MapStage: View {
    let levels: [Level]
    let open: [Bool]
    let next: Int
    @State private var motion = Motion()

    /// Keeps the frame subscription and the robots' clips alive with the view.
    final class Motion {
        var subscription: EventSubscription?
        var puppets: [Puppet] = []
        var age: Float = 0
    }

    /// The platforms (Quaternius' Cyberpunk Platforms), their deck heights at import size.
    static let islands: [(name: String, deck: Float)] = [("IslandA", 0.0669), ("IslandB", 0.0869)]

    var body: some View {
        RealityView { content in
            await Art.preload()
            let ppm = DistrictMap.pointsPerMetre
            let spacing = Float(DistrictMap.column) / ppm
            let floor = -Float(DistrictMap.band) / ppm / 2
            let motion = self.motion
            var floats: [(Entity, Float, Bool)] = []
            for (i, level) in levels.enumerated() {
                let isNext = level.id == next
                let spot = Entity()
                spot.position = SIMD3<Float>((Float(i) - Float(levels.count - 1) / 2) * spacing, 0, 0)
                content.add(spot)
                let float = Entity()
                spot.addChild(float)
                // Bosses stand on the big platform with the billboard; the rest alternate.
                let island = level.isBoss ? MapStage.islands[0] : MapStage.islands[(i + 1) % 2]
                let scale: Float = 1.05
                var deck = island.deck * scale
                if let model = Art.instance(island.name) {
                    model.scale = SIMD3<Float>(repeating: scale)
                    float.addChild(model)
                } else {
                    deck = 0
                }
                float.position.y = floor + 0.006
                if isNext {
                    let ring = ModelEntity(mesh: Models.annulus(inner: 0.024, outer: 0.03, name: "mapRing"),
                                           materials: [Models.glow(level.isBoss ? Palette.red : Palette.cyan)])
                    ring.name = "mapRing"
                    ring.position.y = deck + 0.0006
                    float.addChild(ring)
                }
                if open[i] {
                    let robot = MapStage.headline(of: level)
                    let unit = Models.unit(robot, team: .enemy)
                    let box = unit.root.visualBounds(relativeTo: unit.root)
                    let size = box.max - box.min
                    let tall: Float = isNext ? 0.06 : 0.048
                    // As tall as the others; one that flies is all wings: as wide as they are, over the deck.
                    let flying = robot.stats.flying
                    let fit = flying ? 0.07 / size.x : tall / size.y
                    if fit.isFinite { unit.root.scale = SIMD3<Float>(repeating: fit) }
                    unit.root.position.y = deck + (flying ? 0.028 : 0)
                    // Turned three-quarters toward you.
                    unit.root.orientation = simd_quatf(angle: 0.4 - 0.25 * Float(i - 1), axis: SIMD3<Float>(0, 1, 0))
                    float.addChild(unit.root)
                    if let puppet = unit.puppet {
                        puppet.loop(.idle)
                        motion.puppets.append(puppet)
                    }
                }
                floats.append((float, Float(i) * 1.7, isNext))
            }
            let base = floor + 0.006
            motion.subscription = content.subscribe(to: SceneEvents.Update.self) { event in
                let dt = Float(event.deltaTime)
                MainActor.assumeIsolated {
                    motion.age += dt
                    // They float, each out of step; the next one higher, and its ring turns.
                    for (float, phase, isNext) in floats {
                        float.position.y = base + (isNext ? 0.008 : 0) + 0.003 * sin(motion.age * 1.1 + phase)
                        float.findEntity(named: "mapRing")?.orientation = simd_quatf(angle: motion.age * 0.8, axis: SIMD3<Float>(0, 1, 0))
                    }
                }
            }
        }
    }

    /// The robot a level is about: its boss, or the biggest robot in their deck.
    @MainActor static func headline(of level: Level) -> CardKind {
        if level.isBoss { return .titan }
        return level.enemyDeck.filter { !$0.artName(for: .enemy).isEmpty }.max { $0.cost < $1.cost } ?? .scrappers
    }
}

/// Holds the models' textures while no board is out, whichever tab is up (see `Models.textureKeeper`).
struct TextureKeeper: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        RealityView { content in
            await Art.preload()
            content.add(Models.textureKeeper())
            appModel.launcherKeepsTextures = true
        }
        .frame(width: 1, height: 1)
        .frame(depth: 1)
        .accessibilityHidden(true)
        .onDisappear { appModel.launcherKeepsTextures = false }
    }
}
