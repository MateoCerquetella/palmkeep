import SwiftUI

/// Floats behind the board. Shows status, the shop and the phase controls.
struct HUDView: View {
    let game: GameController
    /// Brings back the launcher window (difficulty, sound, move the board, leave).
    var openMenu: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            powers
            Divider()
            phaseContent
            if let toast = game.toast {
                Text(toast)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.yellow)
                    .transition(.opacity)
            }
            if let feat = game.latestFeat {
                HStack(spacing: 10) {
                    Image(systemName: feat.symbol)
                        .font(.title3)
                        .foregroundStyle(.yellow)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Feat earned: \(feat.title)").font(.callout.weight(.bold))
                        Text(feat.detail).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.yellow.opacity(0.18), in: Capsule())
                .transition(.opacity)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(24)
        .frame(width: 560)
        .glassBackgroundEffect()
        .animation(.easeInOut(duration: 0.2), value: game.toast)
        .animation(.easeInOut(duration: 0.3), value: game.latestFeat)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("\(game.embers)", systemImage: "flame.fill")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.orange)
                Spacer()
                Text(game.waveTitle)
                    .font(.title3.weight(.semibold))
                Button {
                    openMenu()
                } label: {
                    Image(systemName: "line.3.horizontal")
                }
                .buttonBorderShape(.circle)
                .accessibilityLabel("Menu: difficulty, sound, move the board or leave")
            }
            ProgressView(value: Double(game.keepHP), total: Double(game.keepMaxHP)) {
                Text("Keep \(Int(game.keepHP.rounded())) / \(Int(game.keepMaxHP))")
                    .font(.callout)
            }
            .tint(game.keepHP / game.keepMaxHP > 0.35 ? Color.green : Color.red)
        }
    }

    private var powers: some View {
        HStack(spacing: 18) {
            PowerGauge(title: "Stone Fist", symbol: "hand.raised.fingers.spread.fill", charge: game.slamCharge)
            PowerGauge(title: "Ward", symbol: "triangle", charge: game.wardCharge)
            if !game.tracking.handTrackingAvailable {
                Text("No hand tracking: look at a raider and pinch to flick it. Pinch on the board to slam, or to ward while the slam recharges.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var phaseContent: some View {
        switch game.phase {
        case .placing:
            Text("Pick a table to start.")

        case .tutorial:
            VStack(alignment: .leading, spacing: 10) {
                Text("Training \(game.tutorialStep + 1) of 3")
                    .font(.headline)
                Text(game.tutorialText)
                    .font(.title3)
                HStack {
                    Button("Skip training") { game.skipTutorial() }
                    Spacer()
                    pauseButton
                }
            }

        case .building:
            VStack(alignment: .leading, spacing: 10) {
                Text("Build phase. Grab a defense from the market stall and drop it on the board. Drop it on one of yours to rank it up.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                WavePreview(entries: game.nextWavePreview, twist: game.nextWaveTwist)
                if game.tracking.handTrackingAvailable {
                    if let item = game.selectedItem {
                        ShopRow(item: item, price: game.price(of: item), owned: game.owned(item), selected: true,
                                affordable: game.embers >= game.price(of: item) && !game.isSoldOut(item)) {
                            game.selectedItem = nil
                        }
                    }
                } else {
                    // Without hand tracking the list is easier than looking at each miniature.
                    ForEach(ShopItem.allCases) { item in
                        ShopRow(item: item,
                                price: game.price(of: item),
                                owned: game.owned(item),
                                selected: game.selectedItem == item,
                                affordable: game.embers >= game.price(of: item) && !game.isSoldOut(item)) {
                            game.selectedItem = game.selectedItem == item ? nil : item
                        }
                    }
                }
                HStack {
                    Button {
                        game.mendKeep()
                    } label: {
                        Label("Mend keep (\(Tuning.mendCost))", systemImage: "hammer.fill")
                    }
                    .disabled(game.embers < Tuning.mendCost || game.keepHP >= game.keepMaxHP)
                    Spacer()
                    Button {
                        game.startWave()
                    } label: {
                        Label("Start wave \(game.wave + 1)", systemImage: "flag.fill")
                    }
                    .buttonStyle(.borderedProminent)
                }
            }

        case .wave:
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(game.paused ? "Paused" : "\(game.enemiesLeft) raiders left")
                        .font(.title3.weight(.semibold))
                    Spacer()
                    pauseButton
                }
                if let boss = game.bossHealth {
                    ProgressView(value: boss) {
                        Label("The Warlord", systemImage: "crown.fill")
                            .font(.callout.weight(.semibold))
                    }
                    .tint(Color.purple)
                    Text("Too mighty to lift. Crush it, shoot it, bowl raiders into it, or Ward it.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Fling them, crush them, ward them away.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

        case .victory:
            VStack(alignment: .leading, spacing: 12) {
                EndPanel(title: "The keep stands!", stars: game.runStars,
                         detail: "\(game.totalKills) raiders routed. Best chain: x\(game.bestChain).",
                         button: "Play again", thumbs: game.thumbsProgress) { game.restart() }
                Button {
                    game.continueEndless()
                } label: {
                    Label("Keep going: endless waves", systemImage: "infinity")
                }
            }

        case .defeat:
            EndPanel(title: "The keep has fallen",
                     detail: "You held out until \(game.endless ? "endless " : "")wave \(game.wave). Best chain: x\(game.bestChain). Record: wave \(game.recordWave).",
                     button: "Try again", thumbs: game.thumbsProgress) { game.restart() }
        }
    }
}

extension HUDView {
    private var pauseButton: some View {
        Button {
            if game.paused { game.resume() } else { game.pause() }
        } label: {
            Label(game.paused ? "Resume" : "Pause", systemImage: game.paused ? "play.fill" : "pause.fill")
        }
        .accessibilityLabel(game.paused ? "Resume the game" : "Pause the game")
    }
}

private struct PowerGauge: View {
    let title: String
    let symbol: String
    let charge: Float

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(charge >= 1 ? Color.cyan : Color.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption.weight(.semibold))
                ProgressView(value: Double(charge))
                    .frame(width: 90)
                    .tint(charge >= 1 ? Color.cyan : Color.gray)
            }
        }
    }
}

private struct ShopRow: View {
    let item: ShopItem
    let price: Int
    let owned: Int
    let selected: Bool
    let affordable: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: item.symbol)
                    .font(.title2)
                    .frame(width: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(item.title)  \(owned)/\(Tuning.maxPerDefense)").font(.body.weight(.semibold))
                    Text(item.blurb).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Label("\(price)", systemImage: "flame.fill")
                    .foregroundStyle(affordable ? Color.orange : Color.secondary)
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 10)
            .background(selected ? Color.cyan.opacity(0.25) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .disabled(!affordable && !selected)
    }
}

private struct EndPanel: View {
    let title: String
    /// Victory: 1 to 3 stars, by how much of the keep is left. Nil on defeat.
    var stars: Int? = nil
    let detail: String
    let button: String
    /// Thumbs up (positive) or down (negative) held so far, -1...1.
    var thumbs: Double = 0
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title.weight(.bold))
            if let stars {
                HStack(spacing: 6) {
                    star(1, of: stars)
                    star(2, of: stars)
                    star(3, of: stars)
                    Text(stars == 3 ? "A near-perfect defense"
                         : stars == 2 ? "Finish with 85% of the keep standing for the third star"
                         : "Finish with half the keep standing for a second star")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(stars) of 3 stars")
            }
            Text(detail).foregroundStyle(.secondary)
            Button(button, action: action)
                .buttonStyle(.borderedProminent)
            Label("Thumbs up to play again, thumbs down for a new table", systemImage: "hand.thumbsup")
                .font(.caption)
                .foregroundStyle(.secondary)
            if thumbs != 0 {
                ProgressView(value: abs(thumbs)) {
                    Text(thumbs > 0 ? "Playing again…" : "Back to the table…").font(.caption)
                }
                .tint(thumbs > 0 ? .green : .orange)
            }
        }
    }
}

extension EndPanel {
    private func star(_ k: Int, of stars: Int) -> some View {
        Image(systemName: k <= stars ? "star.fill" : "star")
            .font(.title)
            .foregroundStyle(k <= stars ? Color.yellow : Color.white.opacity(0.35))
    }
}

/// "Coming next": one chip per raider type with its count, tagged NEW on its first wave.
private struct WavePreview: View {
    let entries: [GameController.WavePreviewEntry]
    let twist: WaveTwist?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Coming next")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            if let twist {
                HStack(spacing: 6) {
                    Image(systemName: twist.symbol)
                    Text(twist.title).font(.callout.weight(.bold))
                    Text(twist.detail).font(.caption).foregroundStyle(.secondary)
                }
                .foregroundStyle(.orange)
                .accessibilityElement(children: .combine)
            }
            HStack(spacing: 8) {
                ForEach(entries) { entry in
                    HStack(spacing: 4) {
                        Image(systemName: entry.kind.symbol)
                        Text(entry.kind.isBoss ? entry.kind.title(plural: entry.count > 1) : "\(entry.count)")
                            .monospacedDigit()
                        if entry.isNew {
                            Text("NEW")
                                .font(.caption2.weight(.black))
                                .foregroundStyle(.yellow)
                        }
                    }
                    .font(.callout.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.white.opacity(entry.isNew ? 0.18 : 0.08), in: Capsule())
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(entry.count) \(entry.kind.title(plural: entry.count != 1))\(entry.isNew ? ", new" : "")")
                }
            }
        }
    }
}
