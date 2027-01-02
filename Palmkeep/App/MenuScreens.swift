import SwiftUI

// The launcher's other screens: the ways to play besides the campaign, the feats, and the settings.

struct ModesScreen: View {
    let game: GameController
    var play: () -> Void

    var body: some View {
        let progress = game.progress
        let held = progress.siegeBest >= Siege.waves
        let today = progress.dailyBest(on: Gauntlet.today())
        ZStack(alignment: .topLeading) {
            QuietBackdrop()
            // (One more than fit: the last ones are past the window's edge.)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 20) {
                    Poster(picture: "poster-ball", title: "SCRAP BALL", text: "Flick the ball into their goal. \(League.teams.count) sides to beat.",
                           best: progress.isChampion ? "League champion" : progress.ballWins > 0 ? "\(progress.ballWins) of \(League.teams.count) beaten" : nil,
                           lock: progress.ballOpen ? nil : League.unlockLevel, isNew: !Prefs.bool(Prefs.usedBall, default: false)) { game.startBall(); play() }
                    Poster(picture: "poster-gauntlet", title: "GAUNTLET", text: "Round after round, tougher every time. Pick an augment between them.",
                           best: progress.gauntletBest > 0 ? "Best: \(rounds(progress.gauntletBest))" : nil, lock: progress.gauntletOpen ? nil : Gauntlet.unlockLevel) { game.startGauntlet(); play() }
                    Poster(picture: "poster-rush", title: "BOSS RUSH", text: "Three warlords, one after another. Beat the clock.",
                           best: progress.rushMedal.map { "Best: \(clockTime(progress.rushBest)), \($0.name)" } ?? (progress.rushBeaten > 0 ? "\(progress.rushBeaten) of \(Siege.warlords.count) beaten" : nil),
                           lock: progress.rushOpen ? nil : Siege.rushUnlock, isNew: !Prefs.bool(Prefs.usedRush, default: false)) { game.startSiege(rush: true); play() }
                    Poster(picture: "poster-daily", title: "DAILY RUN", text: "The same run for everyone today. A new one at midnight.",
                           best: today > 0 ? "Today: \(rounds(today))" : nil, none: "Not played yet today", lock: progress.gauntletOpen ? nil : Gauntlet.unlockLevel) { game.startGauntlet(daily: true); play() }
                    Poster(picture: "poster-siege", title: "LAST STAND", text: "\(Siege.waves) waves come through one gate. Hold your core.",
                           best: held ? "All \(Siege.waves) waves held" : progress.siegeBest > 0 ? "Best: \(waves(progress.siegeBest))" : nil, lock: progress.siegeOpen ? nil : Siege.unlockLevel) { game.startSiege(); play() }
                    Poster(picture: "poster-lab", title: "ROOM LAB", text: "Bring in whatever you like and practice on it.",
                           best: nil, none: "Nothing counts here", lock: nil, action: "OPEN") { game.startLab(); play() }
                }
                .padding(.horizontal, Menu.margin)
            }
            .mask { LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.04), .init(color: .black, location: 0.93), .init(color: .clear, location: 1)],
                                   startPoint: .leading, endPoint: .trailing) }
            .padding(.top, Menu.top)
        }
        .frame(width: Menu.width, height: Menu.height)
    }
}

/// A way to play, as a film poster.
private struct Poster: View {
    let picture: String
    let title: String
    let text: String
    /// How far you've got, once you've played it, and what it says until then.
    let best: String?
    var none = "Not played yet"
    /// The mission to win first, if it's still shut.
    let lock: Int?
    var action = "START"
    var isNew = false
    var start: () -> Void

    var body: some View {
        let shape = Cut(corner: 26)
        ZStack(alignment: .bottomLeading) {
            Picture(name: picture)
                .frame(width: 277, height: 620)
                .saturation(lock == nil ? 1 : 0.15)
                .opacity(lock == nil ? 1 : 0.5)
            LinearGradient(stops: [.init(color: Menu.ink.opacity(0), location: 0.38), .init(color: Menu.ink.opacity(0.85), location: 0.66),
                                   .init(color: Menu.ink.opacity(0.97), location: 1)], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(Look.logo(27)).foregroundStyle(.white)
                Text(text).font(Look.font(17)).foregroundStyle(Color.white.opacity(0.84))
                    .lineLimit(3, reservesSpace: true).padding(.top, 8)
                Text(best ?? none).font(Look.font(16, .semibold)).foregroundStyle(best == nil ? Menu.soft : Look.gold).padding(.top, 10)
                if let lock {
                    Label("Win mission \(lock)", systemImage: "lock.fill").font(Look.font(18, .semibold)).foregroundStyle(Menu.soft)
                        .frame(maxWidth: .infinity, minHeight: 64)
                        .background { Color.white.opacity(0.06).clipShape(Cut(corner: 16)) }
                        .padding(.top, 14)
                } else {
                    Button(action) {
                        UISounds.play(.horn, volume: 0.5)
                        start()
                    }
                    .buttonStyle(MenuButtonStyle(kind: .main, size: 20, height: 64, wide: true))
                    .padding(.top, 14)
                }
            }
            .padding(22)
        }
        .frame(width: 277, height: 620)
        .overlay(alignment: .topTrailing) {
            if isNew, lock == nil {
                Text("NEW").font(Look.font(17, .bold)).foregroundStyle(Menu.ink)
                    .padding(.horizontal, 14).frame(height: 32)
                    .background { Look.gold.clipShape(Cut(corner: 8)) }
                    .padding(14)
            }
        }
        .clipShape(shape)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Feats

struct FeatsScreen: View {
    let game: GameController

    var body: some View {
        let done = Feat.allCases.filter { game.progress.feats.contains($0) }.count
        // What you've done, then the ones you're nearest to.
        let feats = Feat.allCases.sorted { rank($0) > rank($1) }
        ZStack(alignment: .topLeading) {
            QuietBackdrop()
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .firstTextBaseline) {
                    Look.title("\(done) OF \(Feat.allCases.count) DONE", 32).foregroundStyle(.white)
                    Spacer()
                    Text("Each one pays its scrap once").font(Look.font(17)).foregroundStyle(Menu.soft)
                }
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 3), spacing: 14) {
                        ForEach(feats) { FeatRow(feat: $0, progress: game.progress) }
                    }
                    .padding(.bottom, 40)
                }
                // The list goes on under the window's edge.
                .mask { LinearGradient(stops: [.init(color: .black, location: 0.86), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }
            }
            .padding(.horizontal, Menu.margin)
            .padding(.top, Menu.top)
        }
        .frame(width: Menu.width, height: Menu.height)
    }

    private func rank(_ feat: Feat) -> Double { game.progress.feats.contains(feat) ? 2 : Double(game.progress.progress(of: feat)) }
}

/// A feat with its picture: grey until it's done, then in colour.
private struct FeatRow: View {
    let feat: Feat
    let progress: Progress

    var body: some View {
        let done = progress.feats.contains(feat)
        let share = min(max(Double(progress.progress(of: feat)), 0), 1)
        HStack(alignment: .center, spacing: 16) {
            FeatPicture(feat: feat)
                .saturation(done ? 1 : 0)
                .opacity(done ? 1 : 0.5)
                .overlay(alignment: .bottomTrailing) {
                    if done {
                        Image(systemName: "checkmark").font(.system(size: 14, weight: .black)).foregroundStyle(Menu.ink)
                            .frame(width: 28, height: 28)
                            .background { Look.gold.clipShape(Cut(corner: 7)) }
                            .offset(x: 6, y: 6)
                    }
                }
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(feat.title.sentenceCased).font(Look.font(18, .bold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 8)
                    if !done {
                        HStack(spacing: 5) {
                            ScrapIcon().font(.system(size: 13))
                            Text("\(feat.reward)")
                        }
                        .font(Look.font(16, .semibold)).foregroundStyle(Menu.scrap).fixedSize()
                    }
                }
                Text(feat.text).font(Look.font(15)).foregroundStyle(Color.white.opacity(done ? 0.86 : 0.72)).lineLimit(2, reservesSpace: true)
                HStack(spacing: 10) {
                    if done {
                        Text("Done").font(Look.font(15, .semibold)).foregroundStyle(Look.gold)
                    } else {
                        GeometryReader { space in
                            ZStack(alignment: .leading) {
                                Rectangle().fill(Color.white.opacity(0.13))
                                Rectangle().fill(Look.cyan).frame(width: space.size.width * share)
                            }
                        }
                        .frame(height: 7)
                        Text("\(min(progress.lifetime(feat.goal.stat), feat.goal.target)) / \(feat.goal.target)")
                            .font(Look.font(15, .semibold)).foregroundStyle(Menu.soft).fixedSize()
                    }
                }
                .frame(height: 20)
            }
        }
        .padding(14)
        .menuPanel(fill: done ? Look.gold.opacity(0.1) : Menu.panel)
        .accessibilityElement(children: .combine)
    }
}

/// Who or what a feat is about: one of theirs on red, or a piece of one of the game's pictures.
private struct FeatPicture: View {
    let feat: Feat

    var body: some View {
        let robot = feat.picture.hasPrefix("portrait-")
        Group {
            if let image = Pictures.image(feat.picture) {
                if robot { Image(uiImage: image).resizable().scaledToFit() } else { Image(uiImage: image).resizable().scaledToFill() }
            } else {
                Image(systemName: feat.symbol).font(.system(size: 30, weight: .bold)).foregroundStyle(.white)
            }
        }
        .frame(width: 88, height: 88, alignment: feat.picture == "key-core" ? .trailing : .center)
        .background {
            LinearGradient(colors: [Color(red: 0.36, green: 0.09, blue: 0.16), Color(red: 0.14, green: 0.05, blue: 0.1)],
                           startPoint: .topTrailing, endPoint: .bottomLeading)
        }
        .clipShape(Cut(corner: 14))
        .accessibilityHidden(true)
    }
}

private extension Feat {
    var picture: String {
        switch self {
        case .firstOut: "portrait-Scrapper"
        case .sweeper: "portrait-Gunbot"
        case .gravity: "portrait-Crusher"
        case .bowler: "card-buzzsaw"
        case .returnToSender: "portrait-Hazmat"
        case .netrunner: "card-hack"
        case .bountyHunter: "portrait-Mech"
        case .chain: "card-orbital"
        case .scavenger: "card-gunship"
        case .veteran: "card-troopers"
        case .runner: "poster-gauntlet"
        case .legend: "card-titan"
        case .fullMarks: "key-title"
        case .parry: "portrait-Overlord"
        case .pitfall: "key-core"
        case .firstSpark: "card-emp"
        case .overload: "poster-lab"
        case .handsOff: "portrait-Crawler"
        case .pinball: "card-bumper"
        case .magnetic: "card-magnet"
        case .hatTrick: "portrait-Ball"
        case .safeHands: "feat-save"
        case .champion: "poster-ball"
        case .kingslayer: "poster-rush"
        case .goldRush: "portrait-Foreman"
        }
    }
}

// MARK: - Settings

struct SettingsScreen: View {
    @Environment(AppModel.self) private var appModel
    let game: GameController
    var play: () -> Void
    private enum Page { case howToPlay, credits }
    #if DEBUG
    @State private var page: Page? = Demo.endingOnly ? .credits : Demo.howToPlay ? .howToPlay : nil
    #else
    @State private var page: Page?
    #endif
    @State private var resetting = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            QuietBackdrop()
            Group {
                switch page {
                case .howToPlay: HowToPlay(lesson: replayLesson) { page = nil }
                case .credits:
                    VStack(alignment: .leading, spacing: 24) {
                        TipPage(title: "CREDITS", note: Tip.version, tips: Tip.credits) { page = nil }
                        HStack(spacing: 14) {
                            Button("Watch the opening") {
                                IntroScreen.rewind()
                                appModel.introDone = false
                            }
                            // (Not before you've earned it.)
                            if game.progress.campaignWon { Button("Watch the ending") { appModel.ending = true } }
                        }
                        .buttonStyle(MenuButtonStyle())
                    }
                case nil: options
                }
            }
            .padding(.horizontal, Menu.margin)
            .padding(.top, 104)
        }
        .frame(width: Menu.width, height: Menu.height)
        .animation(Menu.change, value: page)
        .alert("Start over?", isPresented: $resetting) {
            Button("Erase everything", role: .destructive) {
                game.resetProgress()
                appModel.mission = nil
            }
            Button("Keep playing", role: .cancel) {}
        } message: {
            Text("Your stars, scrap, card levels and feats go. This can't be undone.")
        }
    }

    private func replayLesson() {
        UISounds.play(.horn, volume: 0.5)
        game.replayLesson()
        appModel.mission = 1
        play()
    }

    private var options: some View {
        HStack(alignment: .top, spacing: 28) {
            VStack(alignment: .leading, spacing: 20) {
                SettingsGroup("Game") {
                    SettingsRow("Difficulty") {
                        Segments(label: "Difficulty", options: Difficulty.allCases, title: \.title,
                                 selection: Binding(get: { game.difficulty }, set: { game.difficulty = $0 }), height: 54)
                    }
                    SettingsRow("Sound effects") { Switch("Sound effects", Binding(get: { game.soundEffectsOn }, set: { game.soundEffectsOn = $0 })) }
                    SettingsRow("Music", last: true) { Switch("Music", Binding(get: { game.musicOn }, set: { game.musicOn = $0 })) }
                }
                SettingsGroup("Hands", note: "Cards on your arm: raise a forearm, like checking a watch.\nArmored gloves: the gold lights on the back are the flicks you have left.") {
                    SettingsRow("Flick and slingshot") {
                        Dial(label: "Flick and slingshot strength", range: 0.5...1.5,
                             value: Binding(get: { Double(game.flickSensitivity) }, set: { game.flickSensitivity = Float($0) }))
                    }
                    SettingsRow("Cards on your arm") { Switch("Cards on your arm", Binding(get: { game.cardsOnArm }, set: { game.cardsOnArm = $0 })) }
                    SettingsRow("Armored gloves", last: true) { Switch("Armored gloves", Binding(get: { game.handGlowOn }, set: { game.handGlowOn = $0 })) }
                }
            }
            VStack(alignment: .leading, spacing: 20) {
                SettingsGroup("Your room", note: "City: the fight moves out to a rooftop and hides your room. Clear your table first.") {
                    SettingsRow("While you fight") {
                        Segments(label: "Your room while you fight", options: RoomLight.allCases, title: \.title,
                                 selection: Binding(get: { game.roomLight }, set: { game.roomLight = $0 }), height: 54)
                    }
                    SettingsRow("On your table") {
                        Segments(label: "On your table", options: BoardLook.allCases, title: \.title,
                                 selection: Binding(get: { game.boardLook }, set: { game.boardLook = $0 }), height: 54)
                    }
                    SettingsRow("Board size") {
                        Dial(label: "Board size", range: Double(Tuning.boardScaleRange.lowerBound)...Double(Tuning.boardScaleRange.upperBound),
                             value: Binding(get: { Double(game.boardSize) }, set: { game.setBoardSize(Float($0)) }))
                    }
                    SettingsRow("City behind the menu", last: true) {
                        Segments(label: "City behind the menu", options: CityLook.allCases, title: \.title,
                                 selection: Binding(get: { appModel.cityLook }, set: { appModel.cityLook = $0 }), height: 54)
                    }
                }
                HStack(spacing: 14) {
                    Button("How to play") { page = .howToPlay }.buttonStyle(MenuButtonStyle(wide: true))
                    Button("Credits") { page = .credits }.buttonStyle(MenuButtonStyle(wide: true))
                    Button("Start over") { resetting = true }.buttonStyle(MenuButtonStyle(kind: .danger, wide: true))
                }
            }
        }
    }
}

private struct SettingsGroup<Content: View>: View {
    let title: String
    let note: String?
    let content: Content

    init(_ title: String, note: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.note = note
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Look.font(21, .bold)).foregroundStyle(.white)
            VStack(spacing: 0) { content }.menuPanel()
            if let note { Text(note).font(Look.font(15)).foregroundStyle(Menu.soft).lineLimit(2) }
        }
    }
}

private struct SettingsRow<Control: View>: View {
    let title: String
    let last: Bool
    let control: Control

    init(_ title: String, last: Bool = false, @ViewBuilder control: () -> Control) {
        self.title = title
        self.last = last
        self.control = control()
    }

    var body: some View {
        HStack {
            Text(title).font(Look.font(18)).foregroundStyle(.white)
            Spacer(minLength: 16)
            control
        }
        .padding(.horizontal, 22)
        .frame(height: 66)
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(Color.white.opacity(0.09)).frame(height: 1).padding(.horizontal, 22) } }
    }
}

private struct Switch: View {
    let label: String
    @Binding var on: Bool

    init(_ label: String, _ on: Binding<Bool>) {
        self.label = label
        _on = on
    }

    var body: some View {
        Toggle(isOn: $on) { EmptyView() }.labelsHidden().tint(Look.cyan).accessibilityLabel(label)
    }
}

private struct Tip: Identifiable {
    let symbol: String, title: String, text: String
    var id: String { title }

    /// What your hands can do, each with a film of it.
    static let moves: [(lesson: Lesson, title: String, text: String)] = [
        (.drag, "Play a card", "Pinch one off the tray and drop it on your half of the board."),
        (.flick, "Flick", "Middle finger against your thumb, next to a robot. Snap it out. Off the board means gone, and it pays energy. One into two others is a strike."),
        (.sling, "Slingshot", "On your core, three shockbots a fight. Pinch one with thumb and index finger, pull back, let go."),
        (.slam, "Table slam", "Flicks and hits charge your fist. Full, bring it down on your table next to the board: every robot of theirs flies."),
        (.shake, "Shake off crawlers", "They jump on your hand and jam it, and your robots can't hit them. Shake it hard, or slap them with the other hand."),
        (.bump, "Fist bump", "Won? One of yours holds its fist out. Meet it with yours."),
    ]

    /// And what else there is to know.
    static let howToPlay = [
        Tip(symbol: "bolt.fill", title: "Charge it", text: "Hold a flick until your fingertips flash, or pull the slingshot all the way: it goes through shields."),
        Tip(symbol: "hand.raised.fill", title: "Grip", text: "Their robots hold on harder every mission. Big ones only stagger, unless a hole is close."),
        Tip(symbol: "burst.fill", title: "Bombs", text: "A blinking red light is a bomb. Flick its carrier back into its friends."),
        Tip(symbol: "scope", title: "Your room", text: "Snipers and breaches come from your furniture and walls. The slingshot reaches them."),
        Tip(symbol: "star.fill", title: "Stars", text: "Win the battle for one, take both towers for two, destroy their core for all three."),
        Tip(symbol: "timer", title: "Overtime", text: "All square after two minutes? One more, with double energy. Then the base with more life left wins."),
    ]

    static let credits = Credit.all.map { Tip(symbol: $0.symbol, title: $0.title, text: $0.lines.joined(separator: ", ") + ".") }
    static var version: String { "Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")" }
}

/// A page's name, and the way back.
private struct PageTitle: View {
    let title: String
    var note = ""
    /// What else you can do here.
    var extra: (title: String, act: () -> Void)?
    var back: () -> Void

    var body: some View {
        HStack(spacing: 20) {
            Text(title).font(Look.logo(32)).foregroundStyle(.white)
            Text(note).font(Look.font(17)).foregroundStyle(Menu.soft)
            Spacer()
            HStack(spacing: 14) {
                if let extra { Button(extra.title, action: extra.act) }
                Button("Back", action: back)
            }
            .buttonStyle(MenuButtonStyle())
        }
    }
}

/// Everything your hands can do, each move a film of it. And on the other page, what else there is to know.
private struct HowToPlay: View {
    private enum Part: String, CaseIterable, Identifiable {
        case moves = "Moves", rest = "Good to know"
        var id: Self { self }
    }

    var lesson: () -> Void
    var back: () -> Void
    #if DEBUG
    @State private var part = Demo.goodToKnow ? Part.rest : .moves
    #else
    @State private var part = Part.moves
    #endif
    private let row: CGFloat = 178, gap: CGFloat = 14

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageTitle(title: "HOW TO PLAY", extra: ("Play the lesson", lesson), back: back)
                .overlay { Segments(label: "Page", options: Part.allCases, title: \.rawValue, selection: $part) }
            VStack(spacing: gap) {
                switch part {
                case .moves:
                    ForEach(0..<3, id: \.self) { k in
                        HStack(spacing: gap) { ForEach(Tip.moves[(k * 2)..<(k * 2 + 2)], id: \.lesson) { move($0.lesson, $0.title, $0.text) } }
                    }
                case .rest:
                    ForEach(0..<2, id: \.self) { k in
                        HStack(spacing: gap) { ForEach(Tip.howToPlay[(k * 3)..<(k * 3 + 3)]) { note($0) } }
                    }
                }
            }
        }
    }

    private func move(_ lesson: Lesson, _ title: String, _ text: String) -> some View {
        HStack(spacing: 18) {
            LessonLoop(lesson: lesson, width: 243).clipShape(Cut(corner: 12))
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(Look.font(24, .bold)).foregroundStyle(.white)
                Text(text).font(Look.font(17)).foregroundStyle(Color.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .frame(maxWidth: .infinity)
        .frame(height: row)
        .menuPanel()
        .accessibilityElement(children: .combine)
    }

    private func note(_ tip: Tip) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(systemName: tip.symbol).font(.system(size: 28, weight: .semibold)).foregroundStyle(Look.cyan)
                Text(tip.title).font(Look.font(26, .bold)).foregroundStyle(.white)
            }
            .frame(height: 34)
            Text(tip.text).font(Look.font(20)).foregroundStyle(Color.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .frame(height: 224)
        .menuPanel()
        .accessibilityElement(children: .combine)
    }
}

/// A screen of short notes, three across.
private struct TipPage: View {
    let title: String
    var note = ""
    let tips: [Tip]
    var back: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageTitle(title: title, note: note, back: back)
            VStack(spacing: 14) {
                ForEach(0..<(tips.count + 2) / 3, id: \.self) { row in
                    // As tall as the tallest of the three.
                    HStack(spacing: 14) { ForEach(tips.dropFirst(row * 3).prefix(3)) { panel($0) } }.fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func panel(_ tip: Tip) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: tip.symbol).font(.system(size: 24, weight: .semibold)).foregroundStyle(Look.cyan).frame(width: 34)
            VStack(alignment: .leading, spacing: 6) {
                Text(tip.title).font(Look.font(20, .bold)).foregroundStyle(.white)
                Text(tip.text).font(Look.font(17)).foregroundStyle(Color.white.opacity(0.8)).lineLimit(5, reservesSpace: true)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .menuPanel()
        .accessibilityElement(children: .combine)
    }
}
