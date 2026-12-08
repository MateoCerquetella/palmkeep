import SwiftUI

/// The launcher window: the campaign map, your deck, and settings.
struct ContentView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace
    @State private var tab = Tab.campaign

    enum Tab: String, CaseIterable, Identifiable {
        case campaign = "Campaign", deck = "Deck", feats = "Feats", settings = "Settings"
        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .campaign: return "map.fill"
            case .deck: return "rectangle.stack.fill"
            case .feats: return "trophy.fill"
            case .settings: return "gearshape.fill"
            }
        }
    }

    var body: some View {
        let game = appModel.game
        VStack(alignment: .leading, spacing: 18) {
            header(game)
            HStack(spacing: 10) {
                ForEach(Tab.allCases) { t in
                    Button {
                        tab = t
                    } label: {
                        Label(t.rawValue, systemImage: t.symbol)
                            .font(Look.label(18))
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .buttonStyle(.neon(tab == t ? Look.cyan : .white.opacity(0.6), prominent: tab == t))
                }
                Spacer()
                HStack(spacing: 6) {
                    Image(systemName: "star.fill").foregroundStyle(Look.gold)
                    Text("\(game.progress.totalStars)").monospacedDigit()
                    Image(systemName: "gearshape.2.fill").foregroundStyle(Look.lime).padding(.leading, 10)
                    Text("\(game.progress.scrap)").monospacedDigit()
                }
                .font(Look.display(22))
                .fixedSize()
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(game.progress.totalStars) stars, \(game.progress.scrap) scrap")
            }
            ScrollView {
                switch tab {
                case .campaign: CampaignMap(game: game, play: { Task { await play() } })
                case .deck: DeckView(game: game)
                case .feats: FeatsView(game: game)
                case .settings: SettingsView(game: game)
                }
            }
        }
        .padding(30)
        .background(Look.ink.opacity(0.72))
        // Four level tiles side by side, never wrapped words.
        .frame(minWidth: 780, minHeight: 680)
        .onAppear { appModel.launcherOpen = true }
        .onDisappear { appModel.launcherOpen = false }
        #if DEBUG
        .task { await enterForDemo() }
        #endif
    }

    #if DEBUG
    private func enterForDemo() async {
        guard Demo.enabled else { return }
        if Demo.isShowcase {
            // The launcher's own App Store shot: the campaign map, then the deck.
            Demo.fillProgress(appModel.game)
            try? await Task.sleep(for: .seconds(4))
            await Demo.shot("0-launcher", appModel.game)
            tab = .deck
            try? await Task.sleep(for: .seconds(1))
            await Demo.shot("0-deck", appModel.game)
            tab = .feats
            try? await Task.sleep(for: .seconds(1))
            await Demo.shot("0-feats", appModel.game)
            tab = .settings
            try? await Task.sleep(for: .seconds(1))
            await Demo.shot("0-settings", appModel.game)
            tab = .campaign
        }
        await play()
    }
    #endif

    @ViewBuilder
    private func header(_ game: GameController) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                GlitchTitle(text: "PALMKEEP", size: 52)
                Text("// TABLETOP ROBOT WAR. FLICK THEM OFF YOUR DESK.")
                    .font(Look.label(16))
                    .tracking(1.5)
                    .lineLimit(1)
                    .foregroundStyle(Look.cyan.opacity(0.7))
            }
            Spacer()
            switch appModel.immersiveState {
            case .closed:
                Button {
                    Task { await play() }
                } label: {
                    Label("Play", systemImage: "play.fill").font(Look.display(28)).padding(.horizontal, 14)
                }
                .buttonStyle(.neon(Look.cyan))
            case .inTransition:
                ProgressView()
            case .open:
                if game.phase == .placing {
                    VStack(alignment: .trailing, spacing: 6) {
                        Text("The board lands on the table in front of you by itself. Or look at a table and pinch to put it there.")
                            .font(Look.label(16)).foregroundStyle(.secondary)
                        Button("Put it in front of me", systemImage: "rectangle.portrait.and.arrow.forward") { game.placeInFront() }
                            .buttonStyle(.neon(Look.cyan, prominent: false))
                    }
                } else {
                    Button("Leave", systemImage: "xmark", role: .destructive) {
                        Task { await dismissImmersiveSpace() }
                    }
                    .buttonStyle(.neon(Look.red, prominent: false))
                }
            }
        }
    }

    private func play() async {
        guard appModel.immersiveState == .closed else { return }
        appModel.immersiveState = .inTransition
        switch await openImmersiveSpace(id: AppModel.arenaID) {
        case .opened: break
        default: appModel.immersiveState = .closed
        }
    }
}

// MARK: - Campaign

struct CampaignMap: View {
    let game: GameController
    var play: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            // Once it's open, the endless mode leads the list; until then it's the goal at the end.
            if game.progress.gauntletOpen { GauntletTile(game: game, play: play) }
            ForEach(Campaign.districts.indices, id: \.self) { d in
                let gate = Campaign.districtGate[d]
                let open = game.progress.totalStars >= gate
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("\(String(format: "%02d", d + 1)) // " + Campaign.districts[d].uppercased())
                            .font(Look.display(24)).tracking(3)
                            .foregroundStyle(open ? Look.cyan : .secondary)
                        if !open {
                            Label("\(gate) ★ to unlock", systemImage: "lock.fill")
                                .font(Look.label(16)).foregroundStyle(.secondary)
                        }
                    }
                    HStack(spacing: 12) {
                        ForEach(Campaign.levels.filter { $0.district == d }) { level in
                            LevelTile(game: game, level: level, play: play)
                        }
                    }
                }
            }
            if !game.progress.gauntletOpen { GauntletTile(game: game, play: play) }
            LabTile(game: game, play: play)
        }
    }
}

/// The Room Lab: a sandbox for trying the room features on demand. Always open.
struct LabTile: View {
    let game: GameController
    var play: () -> Void

    var body: some View {
        let active = game.lab
        HStack(spacing: 18) {
            Image(systemName: "flask.fill")
                .font(.system(size: 36, weight: .black))
                .foregroundStyle(Look.lime)
                .frame(width: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text("ROOM LAB // SANDBOX").font(Look.display(26)).tracking(3)
                Text("Breaches, snipers, drop pods, climbers and the palm lift, on demand. No clock, nothing saved.")
                    .font(Look.body(16)).foregroundStyle(.white.opacity(0.6))
                    .lineLimit(2)
            }
            Spacer()
            Button("Open", systemImage: "play.fill") {
                game.startLab()
                if game.board == nil { play() }
            }
            .buttonStyle(.neon(Look.lime))
            .font(Look.label(18))
        }
        .padding(16)
        .frame(maxWidth: 760)
        .background(Chamfer(cut: 18).fill(active ? Look.lime.opacity(0.18) : Look.ink.opacity(0.6)))
        .overlay(Chamfer(cut: 18).stroke(Look.lime.opacity(active ? 1 : 0.4), lineWidth: active ? 2.5 : 1.2))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Room Lab, a sandbox for the room features")
    }
}

/// The endless mode: opens once the first boss is down. A random run, or today's Daily Run
/// (the same rounds for everyone today).
struct GauntletTile: View {
    let game: GameController
    var play: () -> Void

    var body: some View {
        let open = game.progress.gauntletOpen
        let active = game.gauntlet != nil
        let accent = Look.magenta
        let today = game.progress.dailyBest(on: Gauntlet.today())
        HStack(spacing: 18) {
            Image(systemName: open ? "infinity" : "lock.fill")
                .font(.system(size: 40, weight: .black))
                .foregroundStyle(open ? accent : .secondary)
                .frame(width: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text("GAUNTLET // ENDLESS").font(Look.display(26)).tracking(3)
                    .foregroundStyle(open ? .white : .secondary)
                Text(open ? "Tougher every round, a new protocol each time, an augment after every win. One loss ends it."
                          : "Beat level \(Gauntlet.unlockLevel) to open it.")
                    .font(Look.body(16)).foregroundStyle(.white.opacity(0.6))
                    .lineLimit(2)
                if open {
                    Text("BEST \(game.progress.gauntletBest) · TODAY \(today)")
                        .font(Look.label(15)).tracking(2).foregroundStyle(Look.gold)
                }
            }
            Spacer()
            if open {
                VStack(spacing: 8) {
                    Button("Run", systemImage: "play.fill") {
                        game.startGauntlet()
                        if game.board == nil { play() }
                    }
                    .buttonStyle(.neon(accent))
                    Button("Daily", systemImage: "calendar") {
                        game.startGauntlet(daily: true)
                        if game.board == nil { play() }
                    }
                    .buttonStyle(.neon(Look.gold, prominent: false))
                }
                .font(Look.label(18))
            }
        }
        .padding(16)
        .frame(maxWidth: 760)
        .background(Chamfer(cut: 18).fill(active ? accent.opacity(0.22) : Look.ink.opacity(0.6)))
        .overlay(Chamfer(cut: 18).stroke(accent.opacity(open ? (active ? 1 : 0.5) : 0.12), lineWidth: active ? 2.5 : 1.4))
        .shadow(color: active ? accent.opacity(0.5) : .clear, radius: 12)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Gauntlet, endless mode, best \(game.progress.gauntletBest) rounds, today \(today)\(open ? "" : ", locked")")
    }
}

struct LevelTile: View {
    let game: GameController
    let level: Level
    var play: () -> Void

    var body: some View {
        let open = game.progress.isOpen(level)
        let stars = game.progress.stars[level.id] ?? 0
        let selected = game.gauntlet == nil && !game.lab && game.levelID == level.id
        let accent = level.isBoss ? Look.red : Look.cyan
        Button {
            game.choose(level: level.id)
            if game.board == nil { play() }
        } label: {
            VStack(spacing: 6) {
                HStack {
                    Text("\(level.id)").font(Look.display(30)).foregroundStyle(open ? .white : .secondary)
                    Spacer()
                    if game.progress.challenges.contains(level.id) {
                        Image(systemName: "checkmark.seal.fill").foregroundStyle(Look.gold)
                    }
                    if level.isBoss { Image(systemName: "crown.fill").foregroundStyle(Look.red) }
                    if !open { Image(systemName: "lock.fill").foregroundStyle(.secondary) }
                }
                Text(level.name.uppercased())
                    .font(Look.label(15))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(open ? .white : .secondary)
                HStack(spacing: 2) {
                    ForEach(0..<3, id: \.self) { i in
                        Image(systemName: i < stars ? "star.fill" : "star")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(i < stars ? Look.gold : .white.opacity(0.25))
                    }
                    Spacer()
                    if let card = level.unlocks, stars == 0 {
                        Image(systemName: card.symbol).font(.system(size: 14)).foregroundStyle(Look.rarity(card))
                    }
                }
            }
            .padding(12)
            .frame(width: 150, height: 112)
            .background(Chamfer(cut: 16).fill(selected ? accent.opacity(0.24) : Look.ink.opacity(0.6)))
            .overlay(Chamfer(cut: 16).stroke(selected ? accent : accent.opacity(open ? 0.35 : 0.1), lineWidth: selected ? 2.5 : 1.2))
            .shadow(color: selected ? accent.opacity(0.5) : .clear, radius: 12)
            .contentShape(.hoverEffect, Chamfer(cut: 16))
            .hoverEffect()
        }
        .buttonStyle(.plain)
        .disabled(!open)
        .accessibilityLabel("Level \(level.id), \(level.name), \(stars) stars\(game.progress.challenges.contains(level.id) ? ", bonus done" : "")\(open ? "" : ", locked")")
    }
}

// MARK: - Deck

struct DeckView: View {
    let game: GameController

    var body: some View {
        let deck = game.progress.activeDeck
        VStack(alignment: .leading, spacing: 12) {
            Text("Your deck: \(deck.count) of 8. Tap a card to take it in or out (at least 5). Upgrades cost scrap.")
                .font(Look.label(16)).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 12)], spacing: 12) {
                ForEach(CardKind.allCases) { card in
                    CardTile(game: game, card: card, inDeck: deck.contains(card))
                }
            }
        }
    }
}

struct CardTile: View {
    let game: GameController
    let card: CardKind
    let inDeck: Bool

    var body: some View {
        let unlocked = game.progress.unlocked.contains(card)
        let color = Look.rarity(card)
        let level = game.progress.level(of: card)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: card.symbol).font(.system(size: 26, weight: .bold)).foregroundStyle(unlocked ? color : .secondary)
                Spacer()
                Text("\(card.cost)")
                    .font(Look.display(20)).foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Chamfer(cut: 8).fill(Look.magenta))
            }
            Text(card.title().uppercased()).font(Look.display(20)).foregroundStyle(unlocked ? .white : .secondary)
            Text(unlocked ? card.blurb : lockedText).font(Look.body(15)).foregroundStyle(.secondary).lineLimit(2)
            if unlocked {
                HStack {
                    Text("LV \(level)").font(Look.label(15)).foregroundStyle(Look.gold)
                    Spacer()
                    if let cost = game.upgradeCost(card) {
                        Button {
                            game.upgrade(card)
                        } label: {
                            Label("\(cost)", systemImage: "arrow.up.circle.fill").font(Look.label(15))
                        }
                        .buttonStyle(NeonButtonStyle(tint: Look.lime, prominent: false, cut: 7))
                        .disabled(game.progress.scrap < cost)
                    } else {
                        Text("MAX").font(Look.label(15)).foregroundStyle(Look.gold)
                    }
                }
                Button {
                    game.toggleDeck(card)
                } label: {
                    Label(inDeck ? "In deck" : "Add", systemImage: inDeck ? "checkmark.circle.fill" : "plus.circle")
                        .font(Look.label(15))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.neon(inDeck ? Look.cyan : .white.opacity(0.6), prominent: inDeck))
            }
        }
        .padding(14)
        .background(Chamfer(cut: 18).fill(Look.ink.opacity(0.62)))
        .overlay(Chamfer(cut: 18).stroke(inDeck ? color : color.opacity(0.2), lineWidth: inDeck ? 2 : 1))
        // The rarity stripe down the left edge.
        .overlay(HStack { Rectangle().fill(color.opacity(unlocked ? 0.9 : 0.25)).frame(width: 3).padding(.vertical, 22); Spacer() })
    }

    private var lockedText: String {
        if let level = Campaign.levels.first(where: { $0.unlocks == card }) { return "Beat level \(level.id) to unlock." }
        return "Locked."
    }
}

// MARK: - Settings

struct SettingsView: View {
    let game: GameController

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Toggle("Sound effects", isOn: Binding(get: { game.soundEffectsOn }, set: { game.soundEffectsOn = $0 }))
            Toggle("Music", isOn: Binding(get: { game.musicOn }, set: { game.musicOn = $0 }))
            Toggle("Cyberpunk gloves", isOn: Binding(get: { game.handGlowOn }, set: { game.handGlowOn = $0 }))
            VStack(alignment: .leading, spacing: 4) {
                Text("Board size: \(Int((game.boardSize * 100).rounded()))%").font(Look.label(17))
                Slider(value: Binding(get: { Double(game.boardSize) }, set: { game.setBoardSize(Float($0)) }),
                       in: Double(Tuning.boardScaleRange.lowerBound)...Double(Tuning.boardScaleRange.upperBound))
                Text("In the game, drag the board's glowing corners to resize and turn it, or the bar on your edge to move it.")
                    .font(Look.label(14)).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Flick sensitivity").font(Look.label(17))
                Slider(value: Binding(get: { Double(game.flickSensitivity) }, set: { game.flickSensitivity = Float($0) }), in: 0.5...1.5)
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Text("// HOW TO PLAY").font(Look.display(18)).tracking(2).foregroundStyle(Look.cyan)
                HowTo(symbol: "hand.draw.fill", title: "Drag a card", detail: "Pinch a card (or look at it and pinch) and drop it on your half.")
                HowTo(symbol: "hand.point.up.left.fill", title: "Flick", detail: "Middle finger on your thumb next to a robot, then snap it out. Off the table = gone, +1 energy.")
                HowTo(symbol: "bolt.circle.fill", title: "Charge it", detail: "Hold the snap a moment first: it throws harder, breaks shields and stuns where it lands.")
                HowTo(symbol: "burst.fill", title: "Bombs", detail: "A robot with a blinking red light carries a bomb. Flick it into its friends before it reaches your turret.")
                HowTo(symbol: "star.fill", title: "Win", detail: "Each turret you take is a star. Their core is all three.")
            }
            Divider()
            Button("Reset progress", role: .destructive) { game.resetProgress() }
                .buttonStyle(.neon(Look.red, prominent: false))
        }
        .font(Look.label(17))
    }
}

struct HowTo: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.system(size: 22)).foregroundStyle(Look.cyan).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Look.label(17))
                Text(detail).font(Look.body(15)).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Feats

struct FeatsView: View {
    let game: GameController

    var body: some View {
        let done = Feat.allCases.filter { game.progress.feats.contains($0) }.count
        VStack(alignment: .leading, spacing: 12) {
            Text("\(done) of \(Feat.allCases.count) feats. Each pays scrap once, campaign or Gauntlet.")
                .font(Look.label(16)).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12)], spacing: 12) {
                ForEach(Feat.allCases) { feat in
                    FeatTile(feat: feat, progress: game.progress)
                }
            }
        }
    }
}

struct FeatTile: View {
    let feat: Feat
    let progress: Progress

    var body: some View {
        let done = progress.feats.contains(feat)
        let k = progress.progress(of: feat)
        let accent = done ? Look.gold : Look.cyan
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: feat.symbol).font(.system(size: 24, weight: .bold)).foregroundStyle(done ? Look.gold : .white.opacity(0.7))
                Spacer()
                Text(done ? "DONE" : "+\(feat.reward)").font(Look.label(14)).tracking(1.5).foregroundStyle(done ? Look.gold : Look.lime)
            }
            Text(feat.title).font(Look.display(18)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
            Text(feat.text).font(Look.body(14)).foregroundStyle(.white.opacity(0.6)).lineLimit(2)
            ZStack(alignment: .leading) {
                Rectangle().fill(.white.opacity(0.1))
                Rectangle().fill(accent).frame(width: 190 * k)
            }
            .frame(width: 190, height: 4)
            Text("\(min(progress.lifetime(feat.goal.stat), feat.goal.target)) / \(feat.goal.target)")
                .font(Look.label(12)).monospacedDigit().foregroundStyle(.white.opacity(0.5))
        }
        .padding(12)
        .frame(minWidth: 220, maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .background(Chamfer(cut: 14).fill(done ? Look.gold.opacity(0.12) : Look.ink.opacity(0.6)))
        .overlay(Chamfer(cut: 14).stroke(accent.opacity(done ? 0.8 : 0.3), lineWidth: 1.2))
        .accessibilityElement(children: .combine)
    }
}
