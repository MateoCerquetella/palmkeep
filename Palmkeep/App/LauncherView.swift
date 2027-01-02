import SwiftUI
import simd

/// The launcher window: the opening film, then the navigation along the top and one screen under it. It opens your
/// room's board (`play`), and Neon City round itself in between.
struct LauncherView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace

    var body: some View {
        Group {
            if appModel.introDone && appModel.ending {
                EndingScreen(sound: appModel.game.soundEffectsOn) {
                    appModel.game.sawEnding()
                    withAnimation(.easeInOut(duration: 0.6)) { appModel.ending = false }
                }
                .transition(.opacity)
            } else if appModel.introDone {
                screens.transition(.opacity)
            } else {
                IntroScreen(sound: appModel.game.soundEffectsOn) { withAnimation(.easeInOut(duration: 0.6)) { appModel.introDone = true } }.transition(.opacity)
            }
        }
        .frame(width: Menu.width, height: Menu.height)
        // The lights in your room go down for a film.
        .preferredSurroundingsEffect(appModel.introDone && !appModel.ending ? nil : .dark)
        #if DEBUG
        .opacity(outOfTheWay ? 0 : 1)
        #endif
        #if targetEnvironment(simulator)
        .overlay(alignment: .bottomLeading) { KeepTextures().padding(48) }
        #endif
        .onAppear {
            appModel.launcherOpen = true
            Task { await openCity() }
        }
        .onDisappear { appModel.launcherOpen = false }
        // While the film plays, so the city is there when it ends.
        .task {
            #if DEBUG
            // (CI's Macs are short of memory: a demo reads it when it shows it.)
            if Demo.enabled { return }
            #endif
            if appModel.cityOn { await City.load() }
        }
        .onChange(of: appModel.introDone) { _, _ in Task { await openCity() } }
        .onChange(of: appModel.ending) { _, _ in Task { await openCity() } }
        .onChange(of: musicWanted, initial: true) { _, wanted in UISounds.music(wanted) }
        .onChange(of: rainWanted, initial: true) { _, wanted in UISounds.rain(wanted) }
        // Back from Home, or a call: the system had stopped the music, and closed the city.
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            UISounds.goOn()
            Task { await openCity() }
        }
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

    private var screens: some View {
        let game = appModel.game
        return ZStack(alignment: .top) {
            Group {
                switch appModel.launcherTab {
                case .campaign: CampaignScreen(game: game, play: start, leave: leave)
                case .modes: ModesScreen(game: game, play: start)
                case .deck: DeckScreen(game: game)
                case .feats: FeatsScreen(game: game)
                case .settings: SettingsScreen(game: game, play: start)
                }
            }
            .transition(.opacity)
            // The campaign page has these in its own place.
            if appModel.launcherTab != .campaign, SetUpControls.wanted(appModel.immersiveState, game) {
                SetUpControls(game: game, session: appModel.immersiveState, leave: leave)
                    .padding(32)
                    .menuPanel(corner: 24)
                    .menuPanel(corner: 24, fill: Menu.ink)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background { RoundedRectangle(cornerRadius: 44, style: .continuous).fill(Menu.ink.opacity(0.78)) }
                    .transition(.opacity)
            }
            MenuBar(game: game, tab: Binding(get: { appModel.launcherTab }, set: { appModel.launcherTab = $0 }))
        }
        .animation(.easeInOut(duration: 0.22), value: appModel.launcherTab)
        .animation(.easeInOut(duration: 0.22), value: appModel.immersiveState)
    }

    /// The films and the arena have their own.
    private var musicWanted: Bool {
        appModel.launcherOpen && appModel.introDone && !appModel.ending && appModel.immersiveState == .closed && appModel.game.musicOn
    }

    /// Out on the rooftop it rains. (Behind your walls you don't hear it.)
    private var rainWanted: Bool {
        appModel.launcherOpen && appModel.cityOpen && !appModel.cityThroughWalls && appModel.game.soundEffectsOn
    }

    private func start() {
        if appModel.game.board == nil { Task { await play() } }
    }

    private func leave() { Task { await dismissImmersiveSpace() } }

    private var cityWanted: Bool {
        appModel.introDone && !appModel.ending && appModel.cityOn && !appModel.cityOpen && !appModel.cityOpening && appModel.immersiveState == .closed
    }

    /// Neon City round the launcher, if it's on and no fight is open.
    private func openCity() async {
        #if DEBUG
        // The demo runs straight into fights; the showcase opens the city only for its last shot.
        if Demo.enabled && !Demo.cityPending && !Demo.cityOnly { return }
        #endif
        guard cityWanted else { return }
        // Built before it opens: an empty space is black all round you.
        await City.load()
        appModel.city.build()
        guard cityWanted else { return }
        appModel.cityOpening = true
        defer { appModel.cityOpening = false }
        print("Palmkeep: opening Neon City")
        let result = await openImmersiveSpace(id: AppModel.cityID)
        print("Palmkeep: Neon City \(result == .opened ? "open" : "didn't open")")
        // A fight was asked for while the city was opening: make way for it.
        if appModel.immersiveState != .closed { await dismissImmersiveSpace() }
    }

    private func play() async {
        guard appModel.immersiveState == .closed else { return }
        appModel.immersiveState = .inTransition
        Task { await Slab.fetch(appModel.game.nextArena) }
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

    #if DEBUG
    /// For pictures of the city without the menu in front of it.
    @State private var outOfTheWay = false

    private func enterForDemo() async {
        guard Demo.enabled else { return }
        if Demo.cityOnly {
            Demo.fillProgress(appModel.game)
            appModel.introDone = true
            await openCity()
            try? await Task.sleep(for: .seconds(12))
            await Demo.shot("c-menu", appModel.game)
            outOfTheWay = true
            // (No rain in the simulator, but its rings on the puddles.)
            appModel.city.raining = true
            // The simulator's camera can't turn: the city turns round it.
            let ways: [(String, Float, Float)] = [("c-front", 0, 0), ("c-left", 60, 0), ("c-right", -60, 0), ("c-back", 180, 0), ("c-down", 0, 35), ("c-up", 0, -35)]
            for (name, yaw, pitch) in ways {
                // The train is right ahead when the picture's taken.
                appModel.city.ride = 4.5
                let turn = simd_quatf(angle: pitch * .pi / 180, axis: SIMD3<Float>(1, 0, 0)) * yawRotation(-yaw * .pi / 180)
                let eye = SIMD3<Float>(0, City.eye, 0)
                appModel.city.root.orientation = turn
                appModel.city.root.position = eye - turn.act(eye)
                try? await Task.sleep(for: .seconds(2.5))
                await Demo.shot(name, appModel.game)
            }
            print("PALMKEEP_SHOT done")
            return
        }
        if Demo.endingOnly {
            // (preview.yml photographs it as it goes by.)
            Demo.fillProgress(appModel.game)
            for mission in Campaign.levels { appModel.game.progress.stars[mission.id] = 3 }
            appModel.launcherTab = .settings
            appModel.introDone = true
            try? await Task.sleep(for: .seconds(20))
            print("Palmkeep demo: the closing film")
            appModel.ending = true
            return
        }
        if Demo.cityPending {
            // Back from the last fight: Neon City behind the launcher, then into another (Demo.secondFight).
            for _ in 0..<600 where appModel.immersiveState != .closed { try? await Task.sleep(for: .seconds(0.1)) }
            await openCity()
            try? await Task.sleep(for: .seconds(6))
            await Demo.shot("0-city", appModel.game)
            await play()
            return
        }
        guard !Demo.launcherShotsTaken else { return }
        Demo.launcherShotsTaken = true
        appModel.introDone = true
        if Demo.isShowcase || Demo.menuOnly {
            // The launcher's own App Store shots.
            Demo.fillProgress(appModel.game)
            await Art.preload()
            try? await Task.sleep(for: .seconds(5))
            await Demo.shot("0-campaign", appModel.game)
            appModel.mission = 4
            try? await Task.sleep(for: .seconds(4))
            await Demo.shot("0-campaign-boss", appModel.game)
            if Demo.menuOnly {
                appModel.mission = 8
                try? await Task.sleep(for: .seconds(4))
                await Demo.shot("0-campaign-boss2", appModel.game)
            }
            let shots: [(AppModel.LauncherTab, String)] = [(.modes, "0-modes"), (.deck, "0-deck"), (.feats, "0-feats"), (.settings, "0-settings")]
            for (tab, name) in shots {
                appModel.launcherTab = tab
                try? await Task.sleep(for: .seconds(3.5))
                await Demo.shot(name, appModel.game)
            }
            appModel.launcherTab = .campaign
            appModel.mission = nil
            if Demo.menuOnly {
                // Too few stars for the next district; and a mode that's looking for your table.
                appModel.game.progress.stars = [1: 1, 2: 1, 3: 1, 4: 1]
                try? await Task.sleep(for: .seconds(4))
                await Demo.shot("0-campaign-shut", appModel.game)
                appModel.launcherTab = .modes
                appModel.immersiveState = .open
                try? await Task.sleep(for: .seconds(2))
                await Demo.shot("0-modes-setup", appModel.game)
                appModel.immersiveState = .closed
                Demo.howToPlay = true
                appModel.launcherTab = .settings
                // (The films start as they come up: this is where each has its best moment.)
                try? await Task.sleep(for: .seconds(6))
                await Demo.shot("0-how-to-play", appModel.game)
                Demo.goodToKnow = true
                appModel.launcherTab = .feats
                try? await Task.sleep(for: .seconds(1))
                appModel.launcherTab = .settings
                try? await Task.sleep(for: .seconds(2.5))
                await Demo.shot("0-good-to-know", appModel.game)
                print("PALMKEEP_SHOT done")
                return
            }
        }
        await play()
    }
    #endif
}

/// The logo, the five screens, your stars and your scrap.
struct MenuBar: View {
    let game: GameController
    @Binding var tab: AppModel.LauncherTab
    @Namespace private var line

    var body: some View {
        ZStack {
            HStack {
                Text("PALMKEEP").font(Look.logo(23)).foregroundStyle(.white).accessibilityAddTraits(.isHeader)
                Spacer()
                Wallet(progress: game.progress)
            }
            HStack(spacing: 2) {
                ForEach(AppModel.LauncherTab.allCases) { item($0) }
            }
        }
        .padding(.horizontal, Menu.margin)
        .frame(width: Menu.width, height: 64)
        .padding(.top, 20)
    }

    private func item(_ item: AppModel.LauncherTab) -> some View {
        let on = item == tab
        let fresh = item == .deck && !game.progress.fresh.isEmpty, ready = item == .deck && game.nextUpgrade != nil
        return Button {
            UISounds.play(.click, volume: 0.6)
            tab = item
        } label: {
            Text(item.title)
                .font(Look.font(19, .semibold))
                .foregroundStyle(on ? Color.white : Menu.soft)
                .padding(.horizontal, 20)
                .frame(height: 60)
                .overlay(alignment: .bottom) {
                    if on {
                        Cut(corner: 2).fill(Look.cyan).frame(height: 4).padding(.horizontal, 20).padding(.bottom, 8)
                            .matchedGeometryEffect(id: "line", in: line)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    // The same mark as on the card it's about.
                    if fresh {
                        Text("NEW").font(Look.font(11, .black)).foregroundStyle(Menu.ink)
                            .padding(.horizontal, 5).frame(height: 20)
                            .background { Look.gold.clipShape(Cut(corner: 5)) }
                            .offset(x: 10, y: 6)
                            .accessibilityLabel("New card")
                    } else if ready {
                        Image(systemName: "arrow.up").font(.system(size: 11, weight: .black)).foregroundStyle(Menu.ink)
                            .frame(width: 20, height: 20)
                            .background { Look.gold.clipShape(Cut(corner: 5)) }
                            .offset(x: 2, y: 6)
                            .accessibilityLabel("Upgrade ready")
                    }
                }
                .contentShape(.hoverEffect, Cut(corner: 14))
                .hoverEffect()
        }
        .buttonStyle(.plain)
        .animation(Menu.change, value: tab)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Stars taken and scrap to spend.
struct Wallet: View {
    let progress: Progress

    var body: some View {
        HStack(spacing: 24) {
            HStack(spacing: 8) {
                Image(systemName: "star.fill").foregroundStyle(Look.gold)
                Text("\(progress.totalStars)").font(Look.digits(21)).foregroundStyle(.white)
                Text("/ \(Campaign.levels.count * 3)").font(Look.font(16)).foregroundStyle(Menu.soft)
            }
            HStack(spacing: 8) {
                ScrapIcon()
                Text("\(progress.scrap)").font(Look.digits(21)).foregroundStyle(.white)
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.5), value: progress.scrap)
            }
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(progress.totalStars) stars, \(progress.scrap) scrap")
    }
}
