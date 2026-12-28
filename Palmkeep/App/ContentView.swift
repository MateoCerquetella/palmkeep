import SwiftUI

/// The launcher window: Play (the level grid and the other modes), Deck, Feats and Settings, as a
/// system tab bar (an ornament on visionOS). A normal window, so it keeps the system glass.
struct ContentView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace

    var body: some View {
        let game = appModel.game
        TabView(selection: Binding(get: { appModel.launcherTab }, set: { appModel.launcherTab = $0 })) {
            PlayTab(game: game, play: { Task { await play() } }, leave: { Task { await dismissImmersiveSpace() } })
                .tabItem { Label("Play", systemImage: "play.fill") }
                .tag(AppModel.LauncherTab.play)
            DeckView(game: game)
                .tabItem { Label("Deck", systemImage: "rectangle.stack.fill") }
                .badge(game.upgradesReady.count)
                .tag(AppModel.LauncherTab.deck)
            FeatsView(game: game)
                .tabItem { Label("Feats", systemImage: "trophy.fill") }
                .tag(AppModel.LauncherTab.feats)
            SettingsView(game: game)
                .tabItem { Label("Settings", systemImage: "gearshape.fill") }
                .tag(AppModel.LauncherTab.settings)
        }
        // Four level tiles side by side, never wrapped words.
        .frame(minWidth: 800, minHeight: 640)
        .background(TextureKeeper())
        .onAppear {
            appModel.launcherOpen = true
            Task { await openCity() }
        }
        .onDisappear { appModel.launcherOpen = false }
        // Back from a fight (the arena closed): Neon City comes back round the launcher.
        .onChange(of: appModel.immersiveState) { _, state in
            if state == .closed && appModel.launcherOpen { Task { await openCity() } }
        }
        .onChange(of: appModel.cityOn) { _, on in
            Task { if on { await openCity() } else if appModel.cityOpen { await dismissImmersiveSpace() } }
        }
        // Through the walls or all round you: open it again the other way.
        .onChange(of: appModel.cityThroughWalls) { _, _ in
            Task {
                guard appModel.cityOpen else { return }
                await dismissImmersiveSpace()
                await openCity()
            }
        }
        #if DEBUG
        .task { await enterForDemo() }
        #endif
    }

    /// Neon City round the launcher, if it's on and no fight is open.
    private func openCity() async {
        #if DEBUG
        // The demo runs straight into fights; the showcase opens the city only for its last shot.
        if Demo.enabled && !Demo.cityPending { return }
        #endif
        guard appModel.cityOn, !appModel.cityOpen, !appModel.cityOpening, appModel.immersiveState == .closed else { return }
        appModel.cityOpening = true
        defer { appModel.cityOpening = false }
        print("Palmkeep: opening Neon City")
        let result = await openImmersiveSpace(id: AppModel.cityID)
        print("Palmkeep: Neon City \(result == .opened ? "open" : "didn't open")")
        // A fight was asked for while the city was opening: make way for it.
        if appModel.immersiveState != .closed { await dismissImmersiveSpace() }
    }

    #if DEBUG
    private func enterForDemo() async {
        guard Demo.enabled else { return }
        if Demo.cityPending {
            // Back from the last fight: Neon City behind the launcher, then into another (Demo.secondFight).
            for _ in 0..<100 where appModel.immersiveState != .closed { try? await Task.sleep(for: .seconds(0.1)) }
            await openCity()
            try? await Task.sleep(for: .seconds(6))
            await Demo.shot("0-city", appModel.game)
            await play()
            return
        }
        guard !Demo.launcherShotsTaken else { return }
        Demo.launcherShotsTaken = true
        if Demo.isShowcase {
            // The launcher's own App Store shots: the level grid, then the other tabs, in Neon City.
            Demo.fillProgress(appModel.game)
            await Art.preload()  // the level map's islands
            try? await Task.sleep(for: .seconds(4))
            await Demo.shot("0-launcher", appModel.game)
            let shots: [(AppModel.LauncherTab, String)] = [(.deck, "0-deck"), (.feats, "0-feats"), (.settings, "0-settings")]
            for (tab, name) in shots {
                appModel.launcherTab = tab
                try? await Task.sleep(for: .seconds(1))
                await Demo.shot(name, appModel.game)
            }
            appModel.launcherTab = .play
        }
        await play()
    }
    #endif

    private func play() async {
        guard appModel.immersiveState == .closed else { return }
        appModel.immersiveState = .inTransition
        // One space at a time: the city goes (once it has finished opening, if it was), then your
        // room comes back with the board.
        for _ in 0..<40 where appModel.cityOpening { try? await Task.sleep(for: .seconds(0.1)) }
        if appModel.cityOpen {
            await dismissImmersiveSpace()
            for _ in 0..<30 where appModel.cityOpen { try? await Task.sleep(for: .seconds(0.1)) }
        }
        switch await openImmersiveSpace(id: AppModel.arenaID) {
        case .opened: break
        default: appModel.immersiveState = .closed
        }
    }
}

// MARK: - Shared pieces

/// A tab's title row: the title (or the logo), a line under it, and your stars and scrap.
struct PageHeader: View {
    let title: String
    var subtitle: String?
    var logo = false
    let progress: Progress

    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                if logo {
                    Text(title.uppercased()).font(Look.logo(42)).tracking(3).foregroundStyle(.white)
                        .shadow(color: Look.cyan.opacity(0.7), radius: 10)
                        .accessibilityLabel(title)
                        .accessibilityAddTraits(.isHeader)
                } else {
                    Text(title.uppercased()).font(Look.text(.largeTitle)).tracking(2)
                        .shadow(color: Look.cyan.opacity(0.45), radius: 8)
                        .accessibilityLabel(title)
                        .accessibilityAddTraits(.isHeader)
                }
                if let subtitle {
                    Text(subtitle).font(Look.text(.body)).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 16)
            Wallet(progress: progress)
        }
    }
}

/// Stars earned and scrap to spend.
struct Wallet: View {
    let progress: Progress

    var body: some View {
        HStack(spacing: 18) {
            HStack(spacing: 6) {
                Image(systemName: "star.fill").foregroundStyle(Look.gold)
                Text("\(progress.totalStars)").monospacedDigit()
            }
            HStack(spacing: 6) {
                Image(systemName: "gearshape.2.fill").foregroundStyle(.secondary)
                Text("\(progress.scrap)").monospacedDigit()
            }
        }
        .font(Look.text(.title3, .semibold))
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(progress.totalStars) stars, \(progress.scrap) scrap")
    }
}

/// The lighter platter tiles sit on inside the window's glass.
struct Tile: ViewModifier {
    var radius: CGFloat = 24
    var highlighted = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(Color.white.opacity(highlighted ? 0.1 : 0.06), in: shape)
            .overlay(shape.strokeBorder(highlighted ? Look.cyan : Color.clear, lineWidth: 2))
    }
}

extension View {
    func tile(radius: CGFloat = 24, highlighted: Bool = false) -> some View {
        modifier(Tile(radius: radius, highlighted: highlighted))
    }
}

/// A titled group of settings rows on one platter.
struct SettingsGroup<Content: View>: View {
    let title: String
    var footer: String?
    let content: Content

    init(_ title: String, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Look.text(.headline)).foregroundStyle(.secondary).padding(.leading, 20)
            VStack(alignment: .leading, spacing: 0) { content }
                .tile(radius: 24)
            if let footer {
                Text(footer).font(Look.text(.footnote)).foregroundStyle(.secondary).padding(.horizontal, 20)
            }
        }
    }
}

/// A row inside a SettingsGroup: at least 60 pt tall, 20 pt in from the edges.
extension View {
    func settingsRow() -> some View {
        self.padding(.horizontal, 20).padding(.vertical, 10).frame(minHeight: 60)
    }
}

// MARK: - Play

struct PlayTab: View {
    @Environment(AppModel.self) private var appModel
    let game: GameController
    var play: () -> Void
    var leave: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                PageHeader(title: "Palmkeep", subtitle: "Tabletop robot war. Flick them off your desk.", logo: true,
                           progress: game.progress)
                if appModel.immersiveState != .closed { SessionBar(game: game, state: appModel.immersiveState, leave: leave) }
                HeroCard(game: game, play: play)
                ForEach(Campaign.districts.indices, id: \.self) { d in
                    DistrictSection(game: game, district: d, play: play)
                }
                ModesSection(game: game, play: play)
            }
            .padding(32)
        }
    }
}

/// While the board is out: what's happening, and a way to put it down or leave.
struct SessionBar: View {
    let game: GameController
    let state: AppModel.ImmersiveState
    var leave: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            if state == .inTransition {
                ProgressView()
                Text("Opening the arena…").font(Look.text(.headline))
                Spacer()
            } else if game.phase == .placing {
                Image(systemName: "viewfinder").font(Look.text(.title2)).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Looking for a table").font(Look.text(.headline))
                    Text("The board lands in front of you by itself, or look at a table and pinch.")
                        .font(Look.text(.callout)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 16)
                Button("Put it in front of me", systemImage: "arrow.down.to.line") { game.placeInFront() }
                    .buttonStyle(.borderedProminent)
                Button("Leave", systemImage: "xmark", action: leave)
                    .buttonStyle(.bordered)
            } else {
                Image(systemName: "cube.transparent").font(Look.text(.title2)).foregroundStyle(.secondary)
                Text("The board is out.").font(Look.text(.headline))
                Spacer()
                Button("Leave", systemImage: "xmark", action: leave)
                    .buttonStyle(.bordered)
            }
        }
        .padding(20)
        .tile(radius: 28)
    }
}

/// The one big button, carry on with the campaign, over the district you're in as a 3D map.
struct HeroCard: View {
    let game: GameController
    var play: () -> Void

    var body: some View {
        let next = Campaign.level(game.progress.nextLevel)
        let started = game.progress.totalStars > 0
        let replay = (game.progress.stars[next.id] ?? 0) > 0
        VStack(spacing: 20) {
            HStack(alignment: .center, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(started ? "Next up" : "Start here")
                        .font(Look.text(.subheadline, .semibold)).foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        Text(next.name).font(Look.text(.title, .bold))
                        if next.isBoss {
                            Image(systemName: "crown.fill").font(Look.text(.title3)).foregroundStyle(Look.red)
                                .accessibilityLabel("Boss")
                        }
                    }
                    Text("\(next.districtName) · Level \(next.id) · \(next.brief)")
                        .font(Look.text(.callout)).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 16)
                Button {
                    game.choose(level: next.id)
                    if game.board == nil { play() }
                } label: {
                    Label(replay ? "Play again" : (started ? "Continue · Level \(next.id)" : "Play"), systemImage: "play.fill")
                        .font(Look.text(.title3, .semibold))
                        .padding(.horizontal, 12)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.extraLarge)
                .tint(Look.cyan)
            }
            DistrictMap(game: game, district: next.district, play: play)
        }
        .padding(28)
        .background(LinearGradient(colors: [Look.cyan.opacity(0.2), Look.cyan.opacity(0.04)], startPoint: .top, endPoint: .bottom),
                    in: RoundedRectangle(cornerRadius: 32, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 32, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
    }
}

/// A district's four levels in a row.
struct DistrictSection: View {
    let game: GameController
    let district: Int
    var play: () -> Void

    var body: some View {
        let gate = Campaign.districtGate[district]
        let open = game.progress.totalStars >= gate
        let levels = Campaign.levels.filter { $0.district == district }
        let earned = levels.reduce(0) { $0 + (game.progress.stars[$1.id] ?? 0) }
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(Campaign.districts[district]).font(Look.text(.title2, .bold))
                    .foregroundStyle(open ? Color.white : Color.white.opacity(0.5))
                Spacer()
                if open {
                    Label("\(earned) of \(levels.count * 3)", systemImage: "star.fill")
                        .font(Look.text(.callout, .semibold)).monospacedDigit().foregroundStyle(.secondary)
                } else {
                    Label("Collect \(gate) stars to open", systemImage: "lock.fill")
                        .font(Look.text(.callout)).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 16) {
                ForEach(levels) { level in
                    LevelTile(game: game, level: level, play: play)
                }
            }
        }
    }
}

/// A level as a little stage: its number badge, the robot it's about standing in a pool of light,
/// its name and the stars you've taken.
struct LevelTile: View {
    let game: GameController
    let level: Level
    var play: () -> Void

    var body: some View {
        let open = game.progress.isOpen(level)
        let stars = game.progress.stars[level.id] ?? 0
        let bonus = game.progress.challenges.contains(level.id)
        let current = game.gauntlet == nil && game.siege == nil && !game.lab && game.levelID == level.id
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        let accent = level.isBoss ? Look.red : (stars == 3 ? Look.gold : Look.cyan)
        Button {
            game.choose(level: level.id)
            if game.board == nil { play() }
        } label: {
            VStack(spacing: 6) {
                ZStack(alignment: .top) {
                    // The pool of light it stands in.
                    Ellipse()
                        .fill(RadialGradient(colors: [accent.opacity(open ? 0.55 : 0.15), accent.opacity(0)],
                                             center: .center, startRadius: 2, endRadius: 60))
                        .frame(width: 130, height: 34)
                        .padding(.top, 82)
                    if let portrait = Portrait.image(MapStage.headline(of: level)) {
                        Image(uiImage: portrait)
                            .resizable()
                            .scaledToFit()
                            .frame(height: 104)
                            .saturation(open ? 1 : 0)
                            .opacity(open ? 1 : 0.35)
                            .shadow(color: .black.opacity(0.35), radius: 6, y: 4)
                    }
                    HStack(alignment: .top) {
                        Text("\(level.id)")
                            .font(Look.digits(17))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(open ? accent.opacity(0.85) : Color.white.opacity(0.14), in: Circle())
                        Spacer()
                        VStack(spacing: 6) {
                            if level.isBoss { Image(systemName: "crown.fill").foregroundStyle(Look.red).accessibilityLabel("Boss") }
                            if bonus { Image(systemName: "checkmark.seal.fill").foregroundStyle(Look.gold) }
                            if !open { Image(systemName: "lock.fill").foregroundStyle(.secondary) }
                            if let card = level.unlocks, stars == 0, open {
                                Image(systemName: card.symbol)
                                    .foregroundStyle(Look.rarity(card))
                                    .accessibilityLabel("Unlocks \(card.title())")
                            }
                        }
                        .font(Look.font(16, .semibold))
                    }
                }
                .frame(height: 112)
                Text(level.name)
                    .font(Look.text(.headline))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                HStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { i in
                        Image(systemName: "star.fill")
                            .font(Look.font(16, .bold))
                            .foregroundStyle(i < stars ? Look.gold : Color.white.opacity(0.16))
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity)
            .tile(radius: 24, highlighted: current && open)
            .opacity(open ? 1 : 0.6)
            .contentShape(.hoverEffect, shape)
            .hoverEffect()
        }
        .buttonStyle(.plain)
        .disabled(!open)
        .accessibilityLabel("Level \(level.id), \(level.name), \(stars) stars\(bonus ? ", bonus done" : "")\(open ? "" : ", locked")")
    }
}

/// Rendered portraits of their robots (tools: a Blender render of each model, tinted for their
/// side as in the game), for the level tiles.
@MainActor
enum Portrait {
    private static var cache: [String: UIImage] = [:]

    /// Their robot (the level tiles) or your unit (the deck), as the game draws that side.
    static func image(_ card: CardKind, team: Team = .enemy) -> UIImage? {
        guard let name = model(card, team: team) else { return nil }
        let file = (team == .player ? "portrait-player-" : "portrait-") + name
        if let hit = cache[file] { return hit }
        let image = UIImage(named: file)
        if let image { cache[file] = image }
        return image
    }

    /// Fixed names: the launcher draws before the 3D models load, so it can't ask `Art`.
    static func model(_ card: CardKind, team: Team = .enemy) -> String? {
        switch card {
        case .troopers: return team == .player ? "Soldier" : "Digger"
        case .scrappers: return "Gnawling"
        case .hazmat: return "Archer"
        case .drones: return "KiteRaider"
        case .gunship: return team == .player ? "ShipPlayer" : "ShipEnemy"
        case .crusher: return "Brute"
        case .mech: return "Mech"
        case .titan: return "Warlord"
        case .turret: return "Turret"
        case .orbital, .emp, .hack, .buzzsaw: return nil
        }
    }
}

/// The Gauntlet, the Daily Run and the Room Lab.
struct ModesSection: View {
    let game: GameController
    var play: () -> Void

    var body: some View {
        let open = game.progress.gauntletOpen
        let today = game.progress.dailyBest(on: Gauntlet.today())
        let running = game.gauntlet
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("More ways to play").font(Look.text(.title2, .bold))
                Spacer()
                if !open {
                    Label("Beat level \(Gauntlet.unlockLevel) to open", systemImage: "lock.fill")
                        .font(Look.text(.callout)).foregroundStyle(.secondary)
                }
            }
            let siegeOpen = game.progress.siegeOpen
            ModeTile(symbol: "shield.lefthalf.filled", title: "Last Stand",
                     text: "No base to take, a new map: \(Siege.waves) waves pour out of a portal gate, Warlords on the 4th and the last. Hold your core."
                         + (siegeOpen ? "" : " Beat level \(Siege.unlockLevel) to open."),
                     stat: game.progress.siegeBest >= Siege.waves ? "Best · all \(Siege.waves) waves" : "Best · \(waves(game.progress.siegeBest))",
                     cta: "Hold the gate", open: siegeOpen, active: game.siege != nil) {
                game.startSiege()
                if game.board == nil { play() }
            }
            HStack(alignment: .top, spacing: 16) {
                ModeTile(symbol: "infinity", title: "Gauntlet",
                         text: "Tougher every round, a new protocol each time, an augment after every win. One loss ends it.",
                         stat: "Best · \(rounds(game.progress.gauntletBest))",
                         cta: "Start run", open: open, active: running != nil && running?.daily == nil) {
                    game.startGauntlet()
                    if game.board == nil { play() }
                }
                ModeTile(symbol: "calendar", title: "Daily run",
                         text: "Today's rounds, the same for everyone. Come back tomorrow for new ones.",
                         stat: "Today · \(rounds(today))",
                         cta: "Play today's run", open: open, active: running?.daily != nil) {
                    game.startGauntlet(daily: true)
                    if game.board == nil { play() }
                }
            }
            LabRow(game: game, play: play)
        }
    }
}

struct ModeTile: View {
    let symbol: String
    let title: String
    let text: String
    let stat: String
    let cta: String
    let open: Bool
    let active: Bool
    var start: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: open ? symbol : "lock.fill")
                    .font(Look.text(.title2, .semibold))
                    .foregroundStyle(open ? Look.cyan : Color.white.opacity(0.5))
                    .frame(width: 32)
                Text(title).font(Look.text(.title3, .bold))
                Spacer()
                if open {
                    Text(stat).font(Look.text(.callout, .semibold)).monospacedDigit().foregroundStyle(Look.gold)
                }
            }
            Text(text).font(Look.text(.callout)).foregroundStyle(.secondary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(cta, systemImage: "play.fill", action: start)
                .buttonStyle(.bordered)
                .disabled(!open)
        }
        .padding(20)
        .frame(maxWidth: .infinity, minHeight: 200, alignment: .topLeading)
        .tile(radius: 28, highlighted: active)
        .opacity(open ? 1 : 0.6)
        .accessibilityElement(children: .contain)
    }
}

/// The Room Lab: a sandbox for trying the room features on demand. Always open.
struct LabRow: View {
    let game: GameController
    var play: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: "flask.fill").font(Look.text(.title2)).foregroundStyle(.secondary).frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text("Room Lab").font(Look.text(.headline))
                Text("Breaches, snipers, drop pods and climbers on demand. No clock, nothing saved.")
                    .font(Look.text(.callout)).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 16)
            Button("Open lab") {
                game.startLab()
                if game.board == nil { play() }
            }
            .buttonStyle(.bordered)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .tile(radius: 24, highlighted: game.lab)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Room Lab, a sandbox for the room features")
    }
}

// MARK: - Deck

struct DeckView: View {
    let game: GameController

    var body: some View {
        let deck = game.progress.activeDeck
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                PageHeader(title: "Deck",
                           subtitle: "\(deck.count) of 8 cards in your deck. Keep at least 5. Upgrades cost scrap; level \(CardKind.modLevel) turns on a card's mod.",
                           progress: game.progress)
                if let card = game.modUnlocked { ModUnlockedBanner(card: card) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 16, alignment: .top)], spacing: 16) {
                    ForEach(CardKind.allCases) { card in
                        CardTile(game: game, card: card, inDeck: deck.contains(card))
                    }
                }
            }
            .padding(32)
        }
        .onDisappear { game.modUnlocked = nil }
    }
}

/// A card's art: your unit's portrait standing in a glow of its rarity colour, or the spell's
/// symbol when it has no model.
struct CardArt: View {
    let card: CardKind
    let unlocked: Bool
    let rarity: Color

    var body: some View {
        ZStack {
            Circle().fill(RadialGradient(colors: [rarity.opacity(unlocked ? 0.45 : 0.12), rarity.opacity(0)],
                                         center: .center, startRadius: 4, endRadius: 46))
            if let portrait = Portrait.image(card, team: .player) {
                Image(uiImage: portrait)
                    .resizable()
                    .scaledToFit()
                    .padding(4)
                    .saturation(unlocked ? 1 : 0)
                    .opacity(unlocked ? 1 : 0.45)
                    .shadow(color: .black.opacity(0.35), radius: 4, y: 3)
            } else {
                Image(systemName: card.symbol)
                    .font(Look.font(30, .semibold))
                    .foregroundStyle(unlocked ? Color.white : Color.white.opacity(0.4))
            }
        }
        .frame(width: 84, height: 84)
        .accessibilityHidden(true)
    }
}

struct CardTile: View {
    let game: GameController
    let card: CardKind
    let inDeck: Bool
    /// The scrap just spent, floating up off the button.
    @State private var spent: Int?
    @State private var spentRise = false
    @State private var levelPop = false

    var body: some View {
        let unlocked = game.progress.unlocked.contains(card)
        let color = Look.rarity(card)
        let level = game.progress.level(of: card)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                CardArt(card: card, unlocked: unlocked, rarity: color)
                Spacer()
                Text("\(card.cost)")
                    .font(Look.digits(20))
                    .monospacedDigit()
                    .foregroundStyle(Look.plate)
                    .frame(width: 36, height: 36)
                    .background(unlocked ? Look.cyan : Color.white.opacity(0.4), in: Circle())
                    .accessibilityLabel("Costs \(card.cost) energy")
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(card.title()).font(Look.text(.title3, .bold))
                    .foregroundStyle(unlocked ? Color.white : Color.white.opacity(0.5))
                HStack(spacing: 6) {
                    Circle().fill(color).frame(width: 8, height: 8)
                    Text(Look.rarityName(card) + (unlocked ? " · Level \(level)" : ""))
                        .font(Look.text(.subheadline, .semibold))
                        .foregroundStyle(levelPop ? Look.gold : Color.secondary)
                        .scaleEffect(levelPop ? 1.15 : 1, anchor: .leading)
                }
            }
            Text(unlocked ? card.blurb : lockedText)
                .font(Look.text(.callout)).foregroundStyle(.secondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
            ModRow(card: card, level: unlocked ? level : 0)
            if unlocked {
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        if inDeck {
                            Button("In deck", systemImage: "checkmark") { game.toggleDeck(card) }
                                .lineLimit(1).fixedSize()
                                .buttonStyle(.borderedProminent)
                                .tint(Look.cyan)
                        } else {
                            Button("Add", systemImage: "plus") { game.toggleDeck(card) }
                                .lineLimit(1).fixedSize()
                                .buttonStyle(.bordered)
                        }
                        Spacer(minLength: 0)
                        if game.upgradeCost(card) == nil {
                            Text("Max level").font(Look.text(.subheadline, .semibold)).foregroundStyle(.secondary)
                        }
                    }
                    // Upgrading gets its own full-width row: the price always fits.
                    if let cost = game.upgradeCost(card) {
                        let short = cost - game.progress.scrap
                        Button {
                            buy(cost)
                        } label: {
                            // Short words, fixed: a tile is narrow and a truncated "Upgra…" reads as broken.
                            HStack(spacing: 6) {
                                Text(short > 0 ? "Need \(short)" : "Upgrade").fixedSize()
                                    .foregroundStyle(short > 0 ? Look.red : Look.plate)
                                Spacer(minLength: 0)
                                Image(systemName: "gearshape.2.fill")
                                Text("\(cost)").font(Look.digits(15)).monospacedDigit().fixedSize()
                            }
                            .font(Look.text(.callout, .bold))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(short <= 0 ? Look.gold : Color.white.opacity(0.12))
                        .foregroundStyle(short <= 0 ? Look.plate : Color.white.opacity(0.85))
                        .allowsHitTesting(short <= 0)
                        .accessibilityLabel(short > 0 ? "Upgrade to level \(level + 1): \(cost) scrap, \(short) more needed"
                                                      : "Upgrade to level \(level + 1) for \(cost) scrap")
                        .overlay(alignment: .trailing) {
                            if let spent {
                                Label("-\(spent)", systemImage: "gearshape.2.fill")
                                    .font(Look.digits(20)).monospacedDigit()
                                    .foregroundStyle(Look.gold)
                                    .shadow(color: Look.gold.opacity(0.8), radius: 6)
                                    .fixedSize()
                                    .offset(x: -12, y: spentRise ? -56 : -14)
                                    .opacity(spentRise ? 0 : 1)
                                    .allowsHitTesting(false)
                            }
                        }
                    }
                }
            } else {
                Label("Locked", systemImage: "lock.fill").font(Look.text(.subheadline, .semibold)).foregroundStyle(.secondary)
                    .frame(minHeight: 44)
            }
        }
        .padding(18)
        .tile(radius: 24, highlighted: inDeck)
        // The rarity, as a thin line along the top edge.
        .overlay(alignment: .top) {
            Capsule().fill(color.opacity(unlocked ? 1 : 0.35)).frame(height: 3).padding(.horizontal, 28)
        }
        .accessibilityElement(children: .contain)
    }

    /// Pays, plays the upgrade sound (the mod-on chime too at level \(CardKind.modLevel)) and
    /// floats the price off the button.
    private func buy(_ cost: Int) {
        let before = game.progress.level(of: card)
        game.upgrade(card)
        guard game.progress.level(of: card) > before else { return }
        UISounds.play(.upgrade)
        if game.progress.level(of: card) == CardKind.modLevel { UISounds.play(.star, after: 0.45) }
        spent = cost
        spentRise = false
        withAnimation(.easeOut(duration: 1.1)) { spentRise = true }
        withAnimation(.spring(duration: 0.3, bounce: 0.5)) { levelPop = true }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.5))
            withAnimation(.easeOut(duration: 0.4)) { levelPop = false }
            try? await Task.sleep(for: .seconds(0.7))
            spent = nil
        }
    }

    private var lockedText: String {
        if let level = Campaign.levels.first(where: { $0.unlocks == card }) { return "Beat level \(level.id) to unlock." }
        return "Locked."
    }
}

/// After the upgrade that switches a mod on.
struct ModUnlockedBanner: View {
    let card: CardKind

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: "bolt.shield.fill")
                .font(Look.font(26, .bold))
                .foregroundStyle(Look.plate)
                .frame(width: 52, height: 52)
                .background(Look.gold, in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text("Mod unlocked · \(card.title())").font(Look.font(16, .semibold)).foregroundStyle(Look.gold)
                Text(card.mod.name).font(Look.font(26, .bold)).foregroundStyle(.white)
                Text(card.mod.text).font(Look.font(16)).foregroundStyle(Look.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .background(Look.gold.opacity(0.12), in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(Look.gold.opacity(0.6), lineWidth: 1.5))
    }
}

/// A card's mod: gold once its level reaches it, otherwise the level it needs.
struct ModRow: View {
    let card: CardKind
    /// The card's level (0 while it's locked).
    let level: Int

    var body: some View {
        let on = level >= CardKind.modLevel
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: on ? "bolt.shield.fill" : "lock.fill")
                .font(Look.font(15, .bold))
                .foregroundStyle(on ? Look.plate : Color.white.opacity(0.6))
                .frame(width: 30, height: 30)
                .background(on ? Look.gold : Color.white.opacity(0.1), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(card.mod.name).font(Look.text(.subheadline, .bold))
                        .foregroundStyle(on ? Look.gold : Color.white.opacity(0.75))
                    Text(on ? "ON" : "LV \(CardKind.modLevel)")
                        .font(Look.text(.caption2, .heavy)).foregroundStyle(on ? Look.plate : Color.white.opacity(0.7))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(on ? Look.gold : Color.white.opacity(0.12), in: Capsule())
                        .fixedSize()
                        .accessibilityLabel(on ? "Mod on" : "Mod at level \(CardKind.modLevel)")
                }
                Text(card.mod.text).font(Look.text(.caption)).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background((on ? Look.gold.opacity(0.1) : Color.white.opacity(0.04)), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Feats

struct FeatsView: View {
    let game: GameController

    var body: some View {
        let done = Feat.allCases.filter { game.progress.feats.contains($0) }.count
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                PageHeader(title: "Feats",
                           subtitle: "\(done) of \(Feat.allCases.count) done. Each pays scrap once, in the campaign or the Gauntlet.",
                           progress: game.progress)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 16)], spacing: 16) {
                    ForEach(Feat.allCases) { feat in
                        FeatTile(feat: feat, progress: game.progress)
                    }
                }
            }
            .padding(32)
        }
    }
}

struct FeatTile: View {
    let feat: Feat
    let progress: Progress

    var body: some View {
        let done = progress.feats.contains(feat)
        let k = progress.progress(of: feat)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                Image(systemName: feat.symbol)
                    .font(Look.text(.title3, .semibold))
                    .foregroundStyle(done ? Look.gold : Color.white.opacity(0.8))
                    .frame(width: 44, height: 44)
                    .background(done ? Look.gold.opacity(0.16) : Color.white.opacity(0.08), in: Circle())
                Spacer()
                if done {
                    Label("Done", systemImage: "checkmark").font(Look.text(.subheadline, .semibold)).foregroundStyle(Look.gold)
                } else {
                    Text("+\(feat.reward)").font(Look.text(.subheadline, .semibold)).monospacedDigit().foregroundStyle(Look.gold)
                }
            }
            Text(feat.title.sentenceCased).font(Look.text(.headline)).lineLimit(1).minimumScaleFactor(0.8)
            Text(feat.text).font(Look.text(.callout)).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            HStack(spacing: 10) {
                ProgressView(value: k).tint(done ? Look.gold : Look.cyan)
                Text("\(min(progress.lifetime(feat.goal.stat), feat.goal.target)) of \(feat.goal.target)")
                    .font(Look.text(.footnote)).monospacedDigit().foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
        .padding(18)
        .tile(radius: 24)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Settings

struct SettingsView: View {
    let game: GameController
    @Environment(AppModel.self) private var appModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                PageHeader(title: "Settings", progress: game.progress)
                SettingsGroup("Sound") {
                    Toggle("Sound effects", isOn: Binding(get: { game.soundEffectsOn }, set: { game.soundEffectsOn = $0 }))
                        .settingsRow()
                    RowDivider(inset: 20)
                    Toggle("Music", isOn: Binding(get: { game.musicOn }, set: { game.musicOn = $0 }))
                        .settingsRow()
                }
                SettingsGroup("Difficulty", footer: game.difficulty.detail + " Also on the brief before every fight.") {
                    HStack {
                        Text("Rogue AI")
                        Spacer()
                        DifficultyPicker(game: game)
                    }
                    .settingsRow()
                }
                SettingsGroup("Board", footer: "Lanes: no slab, just the lanes and the bases drawn on your table. None: nothing drawn, only the robots and the buildings on your table. Also on the brief and the pause panel.") {
                    HStack {
                        Text("Look")
                        Spacer()
                        BoardLookPicker(game: game)
                    }
                    .settingsRow()
                }
                SettingsGroup("Hands", footer: "Cards on your arm: your cards wait on the tray, and raising a forearm across your view, like checking a watch, brings them over to it. Glowing gloves outline your hands while you play.") {
                    Toggle("Cards on your arm", isOn: Binding(get: { game.cardsOnArm }, set: { game.cardsOnArm = $0 }))
                        .settingsRow()
                    RowDivider(inset: 20)
                    Toggle("Glowing gloves", isOn: Binding(get: { game.handGlowOn }, set: { game.handGlowOn = $0 }))
                        .settingsRow()
                    RowDivider(inset: 20)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Flick and throw sensitivity")
                        Slider(value: Binding(get: { Double(game.flickSensitivity) }, set: { game.flickSensitivity = Float($0) }), in: 0.5...1.5)
                    }
                    .settingsRow()
                }
                SettingsGroup("Board", footer: "In the game, drag the board's corners to resize and turn it, or the bar on your edge to move it.") {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Board size")
                            Spacer()
                            Text("\(Int((game.boardSize * 100).rounded()))%").monospacedDigit().foregroundStyle(.secondary)
                        }
                        Slider(value: Binding(get: { Double(game.boardSize) }, set: { game.setBoardSize(Float($0)) }),
                               in: Double(Tuning.boardScaleRange.lowerBound)...Double(Tuning.boardScaleRange.upperBound))
                    }
                    .settingsRow()
                }
                SettingsGroup("Advanced", footer: "Neon City is all round you while you're in the menu, and you stand on a rooftop. Through your walls: you stay in your room instead, and the walls Palmkeep finds become windows looking out on it.") {
                    Toggle("Neon City round the menu", isOn: Binding(get: { appModel.cityOn }, set: { appModel.cityOn = $0 }))
                        .settingsRow()
                    RowDivider(inset: 20)
                    Toggle("City through your walls", isOn: Binding(get: { appModel.cityThroughWalls }, set: { appModel.cityThroughWalls = $0 }))
                        .settingsRow()
                        .disabled(!appModel.cityOn)
                }
                SettingsGroup("How to play") {
                    HowTo(symbol: "hand.draw.fill", title: "Drag a card", detail: "Pinch a card (or look at it and pinch) and drop it on your half.")
                    RowDivider(inset: 64)
                    HowTo(symbol: "hand.point.up.left.fill", title: "Flick", detail: "Middle finger on your thumb next to a robot, then snap it out. Off the table means gone, and +1 energy.")
                    RowDivider(inset: 64)
                    HowTo(symbol: "hand.pinch.fill", title: "Slingshot", detail: "Three rocks a battle, on top of your core. Pinch the rock with thumb and index finger, pull it back and let go. Further back flies further. It reaches snipers and wall breaches too.")
                    RowDivider(inset: 64)
                    HowTo(symbol: "bolt.circle.fill", title: "Charge it", detail: "Hold the flick a moment first, or pull the slingshot all the way back: it hits harder and breaks shields.")
                    RowDivider(inset: 64)
                    HowTo(symbol: "hand.raised.fill", title: "Grip", detail: "Their robots hold on harder every level. The brief tells you how much.")
                    RowDivider(inset: 64)
                    HowTo(symbol: "burst.fill", title: "Bombs", detail: "A robot with a blinking red light carries a bomb. Flick it into its friends before it reaches your turret.")
                    RowDivider(inset: 64)
                    HowTo(symbol: "ant.fill", title: "Crawlers", detail: "They jump on your hands. A hand with one on it can't flick, shoot or hold a card: shake it off, or swat it, crush it or flick it with the other hand.")
                    RowDivider(inset: 64)
                    HowTo(symbol: "star.fill", title: "Win", detail: "Each turret you take is a star. Their core is all three.")
                }
                SettingsGroup("Progress", footer: "Clears your stars, scrap, cards and feats. This can't be undone.") {
                    Button("Reset progress", role: .destructive) { game.resetProgress() }
                        .settingsRow()
                }
            }
            .padding(32)
        }
    }
}

struct HowTo: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: symbol).font(Look.text(.title3)).foregroundStyle(Look.cyan).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Look.text(.headline))
                Text(detail).font(Look.text(.callout)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .accessibilityElement(children: .combine)
    }
}
