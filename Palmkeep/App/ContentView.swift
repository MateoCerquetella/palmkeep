import SwiftUI

/// The launcher window. It stays open next to the battle and carries setup help.
struct ContentView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace

    var body: some View {
        let game = appModel.game
        ScrollView {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Palmkeep")
                    .font(.extraLargeTitle)
                Text("Defend a tiny neon core on your real desk, using only your hands.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }

            switch appModel.immersiveState {
            case .closed:
                Button {
                    Task { await enter() }
                } label: {
                    Label("Enter the table", systemImage: "hand.raised.fill")
                        .padding(.horizontal, 8)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.extraLarge)

            case .inTransition:
                ProgressView("Opening…")

            case .open:
                if game.phase == .placing {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Touch the front-left corner of your desk with your index fingertip and hold, then the back-right corner: your desk becomes the battlefield. Or look at a glowing table and pinch.")
                        Text(appModel.tracking.status)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Text("Tables found: \(appModel.tracking.tableCount)")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Button("No table? Place it in front of me") { game.placeInFront() }
                    }
                } else {
                    HStack {
                        Button("Move the board") { game.resetToPlacement() }
                        Spacer()
                    }
                }
                Button("Leave", role: .destructive) {
                    Task { await dismissImmersiveSpace() }
                }
            }

            if game.recordWave > 0 {
                Label("Best: wave \(game.recordWave), chain x\(game.recordChain)", systemImage: "trophy.fill")
                    .foregroundStyle(.yellow)
            }
            if game.bestStars.values.contains(where: { $0 > 0 }) {
                Text(Difficulty.allCases.map { "\($0.title) " + String(repeating: "★", count: game.bestStars[$0] ?? 0)
                    + String(repeating: "☆", count: 3 - (game.bestStars[$0] ?? 0)) }.joined(separator: "   "))
                    .foregroundStyle(.yellow)
                    .accessibilityLabel("Best stars: " + Difficulty.allCases.map { "\($0.title) \(game.bestStars[$0] ?? 0)" }.joined(separator: ", "))
            }

            FeatsSection(feats: game.feats)

            Divider()

            SettingsSection(game: game)

            HandFeelSection(game: game)

            Divider()

            VStack(alignment: .leading, spacing: 12) {
                Text("Your hands").font(.headline)
                ControlRow(symbol: "hand.pinch.fill", title: "Pinch, lift, fling",
                           detail: "Grab a raider and throw it. Hard landings, off-board tosses, and bowling into others all count.")
                ControlRow(symbol: "hand.raised.fingers.spread.fill", title: "Fist Slam",
                           detail: "Make a fist and slam the board. Everything nearby gets crushed or knocked flying.")
                ControlRow(symbol: "scope", title: "Longbow",
                           detail: "Pinch both hands together, pull one back, aim along the gold arc, let go. A longer draw shoots harder; arrows pierce what they kill.")
                ControlRow(symbol: "circle.circle", title: "Gauntlet ring",
                           detail: "A ring on the back of your left hand shows the Fist Slam and Ward charging. Touch it with your right index finger to switch between bare hands and javelins (pinch the air, throw).")
                ControlRow(symbol: "arrow.triangle.2.circlepath", title: "Turn a raider",
                           detail: "Cup a raider between your open palms and hold. It switches sides and fights for you for a while.")
                ControlRow(symbol: "hand.thumbsup", title: "Thumbs up / down",
                           detail: "On the end screen: thumbs up to play again, thumbs down to pick a new table.")
                ControlRow(symbol: "triangle", title: "Ward",
                           detail: "Thumbs together, index fingers together, held over the board until the circle fills. Banishes everything inside.")
                ControlRow(symbol: "hand.point.up.fill", title: "Finger flick",
                           detail: "Hold your middle finger against your thumb next to a raider and snap it out. It flies the way your finger moved; off the table is the end of it.")
                ControlRow(symbol: "arrow.up.left.and.arrow.down.right", title: "Size the board",
                           detail: "Pinch thumb, index and middle finger together on both hands: pull apart to grow the board, push together to shrink it, turn or move your hands to turn or slide it.")
                ControlRow(symbol: "scope", title: "Command a tower",
                           detail: "In a wave, touch a gunner on top of its tower, then point at raiders: it fires fast, hard shots wherever you point for 8 seconds.")
                ControlRow(symbol: "hand.raised.fingers.spread.fill", title: "Neon claws",
                           detail: "In a wave, make a fist: three blades slide out of your knuckles. Swipe across the table through raiders to slash them; keep slashing for a rampage.")
                ControlRow(symbol: "line.diagonal", title: "Drag a wall",
                           detail: "Carry a barrier from the stall, set it down on the desk and hold it still a moment, then drag: a wall of barriers runs to where you let go.")
                ControlRow(symbol: "storefront", title: "Market stall",
                           detail: "In the build phase, pinch a little defense on the stall beside the board, carry it over and let go to build it. Drop it on one of yours to rank it up.")
                ControlRow(symbol: "hand.point.up.left.fill", title: "Touch two desk corners",
                           detail: "When choosing where to play, hold a fingertip on your desk's front-left corner, then its back-right corner: the board fills the desk, flush with the top. Then pinch the ring on your core and lift to raise it.")
                ControlRow(symbol: "eye", title: "Look + pinch",
                           detail: "Look at a miniature on the stall and pinch to pick it, then look at the board and pinch to build. Drag the bar under the game panel to move it.")
            }
        }
        .padding(40)
        }
        .onAppear { appModel.launcherOpen = true }
        .onDisappear { appModel.launcherOpen = false }
        #if DEBUG
        .task { await enterForDemo() }
        #endif
    }

    #if DEBUG
    @MainActor
    private func enterForDemo() async {
        guard Demo.enabled, appModel.immersiveState == .closed else { return }
        await enter()
    }
    #endif

    @MainActor
    private func enter() async {
        appModel.immersiveState = .inTransition
        let result = await openImmersiveSpace(id: AppModel.arenaID)
        if case .opened = result { return }
        appModel.immersiveState = .closed
    }
}

private struct SettingsSection: View {
    let game: GameController

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Difficulty").font(.headline)
            HStack(spacing: 10) {
                ForEach(Difficulty.allCases) { level in
                    Button {
                        game.difficulty = level
                    } label: {
                        Label(level.title, systemImage: game.difficulty == level ? "checkmark.circle.fill" : "circle")
                    }
                    .tint(game.difficulty == level ? Color.accentColor : Color.gray)
                    .accessibilityLabel("\(level.title) difficulty\(game.difficulty == level ? ", selected" : "")")
                }
            }
            Text(game.difficulty.detail + (game.difficulty != game.runDifficulty && game.phase != .placing
                                            ? " Applies from your next run." : ""))
                .font(.callout)
                .foregroundStyle(.secondary)
            Toggle("Sound effects", isOn: Binding(get: { game.soundEffectsOn }, set: { game.soundEffectsOn = $0 }))
            Toggle("Music", isOn: Binding(get: { game.musicOn }, set: { game.musicOn = $0 }))
            VStack(alignment: .leading, spacing: 4) {
                Text("Board size \(Int((game.boardSize * 100).rounded()))%").font(.callout)
                Slider(value: Binding(get: { Double(game.boardSize) },
                                      set: { game.boardSize = Float($0); game.applyBoardSize() }),
                       in: Double(Tuning.boardScaleRange.lowerBound)...Double(Tuning.boardScaleRange.upperBound))
                Text("Or pinch thumb, index and middle finger together on both hands and pull them apart.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Toggle("Glowing hand outlines", isOn: Binding(get: { game.handGlowOn }, set: { game.handGlowOn = $0 }))
            if game.recordWave > 0 || !game.feats.isEmpty || game.bestStars.values.contains(where: { $0 > 0 }) {
                Button("Reset records and feats", role: .destructive) { game.resetRecords() }
            }
        }
    }
}

private struct FeatsSection: View {
    let feats: Set<Feat>

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Feats \(feats.count) of \(Feat.allCases.count)").font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 10)], alignment: .leading, spacing: 10) {
                ForEach(Feat.allCases) { feat in
                    let earned = feats.contains(feat)
                    Image(systemName: feat.symbol)
                        .font(.title3)
                        .frame(width: 44, height: 44)
                        .foregroundStyle(earned ? Color.yellow : Color.white.opacity(0.3))
                        .background(Color.white.opacity(earned ? 0.16 : 0.06), in: Circle())
                        .help("\(feat.title): \(feat.detail)")
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(feat.title), \(earned ? "earned" : "not yet earned"). \(feat.detail)")
                }
            }
        }
    }
}

/// Gesture thresholds and panel height, adjustable with the headset on: changes apply at once.
private struct HandFeelSection: View {
    let game: GameController

    var body: some View {
        DisclosureGroup("Hand feel") {
            VStack(alignment: .leading, spacing: 14) {
                Text("Grabs slipping, throws too weak, slams not landing? Adjust these while you play. Changes apply at once. To move the game panel, drag the bar under it.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                FeelSlider(title: "Pinch", low: "Firm", high: "Light",
                           value: binding(\.pinchClose), range: HandFeel.ranges.pinchClose)
                FeelSlider(title: "Grab reach", low: "Close", high: "Far",
                           value: binding(\.reach), range: HandFeel.ranges.reach)
                FeelSlider(title: "Throw power", low: "Gentle", high: "Strong",
                           value: binding(\.throwPower), range: HandFeel.ranges.throwPower)
                FeelSlider(title: "Fist Slam", low: "Gentle slam", high: "Hard slam",
                           value: binding(\.slamSpeed), range: HandFeel.ranges.slamSpeed)
                FeelSlider(title: "Panel height", low: "Lower", high: "Higher",
                           value: binding(\.hudFloor), range: HandFeel.ranges.hudFloor)
                if game.feel != HandFeel() {
                    Button("Reset hand feel") { game.feel = HandFeel() }
                }
            }
            .padding(.top, 8)
        }
        .font(.headline)
    }

    private func binding(_ key: WritableKeyPath<HandFeel, Float>) -> Binding<Float> {
        Binding(get: { game.feel[keyPath: key] }, set: { game.feel[keyPath: key] = $0 })
    }
}

private struct FeelSlider: View {
    let title: String
    let low: String
    let high: String
    let value: Binding<Float>
    let range: ClosedRange<Float>

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.body.weight(.semibold))
            HStack(spacing: 10) {
                Text(low).font(.caption).foregroundStyle(.secondary)
                Slider(value: value, in: range)
                    .accessibilityLabel(title)
                Text(high).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct ControlRow: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.title2)
                .frame(width: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold))
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}
