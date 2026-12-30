import SwiftUI

// The big panel behind the far edge of the board: before a fight, while it's paused, and after it.

struct CenterPanel: View {
    let game: GameController
    /// Closes the battle and opens the launcher on the campaign.
    var quit: () -> Void = {}

    var body: some View {
        Group {
            if game.phase == .results, let result = game.result {
                ResultsView(game: game, result: result, quit: quit)
            } else if game.paused {
                PauseView(game: game, quit: quit)
            } else if game.phase == .ready {
                BriefView(game: game)
            }
        }
        .fixedSize()
    }
}

/// A small heading over the thing it's about.
private struct Fact<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Look.font(17)).foregroundStyle(Menu.soft)
            content
        }
        .font(Look.font(20, .semibold))
        .foregroundStyle(.white)
        .fixedSize()
    }
}

// MARK: - Before

/// What this place is like, who's coming, and one big button. Under that, the board on your table.
struct BriefView: View {
    let game: GameController

    var body: some View {
        let level = game.level
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text(eyebrow).font(Look.font(20, .semibold)).foregroundStyle(Look.cyan)
                if level.isBoss { BossFlag(size: 15) }
            }
            Look.title((game.siege == nil ? level.name : "Last Stand").uppercased(), 46)
                .foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.5)
                .padding(.top, 12)
            Text(game.lab ? level.brief : level.boss?.who.advice ?? game.mapLayout.note)
                .font(Look.font(21)).foregroundStyle(Color.white.opacity(0.86))
                .lineLimit(2)
            if let twist = game.gauntlet?.twist { TwistLine(twist: twist).padding(.top, 18) }
            facts.padding(.top, 22)
            HStack(spacing: 14) {
                Button("FIGHT") { game.startBattle() }
                    .buttonStyle(MenuButtonStyle(kind: .main, size: 28, height: 76, wide: true))
                    .frame(width: 262)
                Segments(label: "Difficulty", options: Difficulty.allCases, title: \.title,
                         selection: Binding(get: { game.difficulty }, set: { game.difficulty = $0 }), height: 76)
            }
            .padding(.top, 26)
            if game.tracking.handsRefused { HandsOff().padding(.top, 18) }
            BoardControls(game: game).padding(.top, 28)
        }
        .padding(38)
        .frame(width: 700, alignment: .leading)
        .roomPanel(corner: 34)
        .panelEntrance()
    }

    private var eyebrow: String {
        if game.lab { return "Practice" }
        if game.siege != nil { return "\(Siege.waves) waves, a warlord on the fourth and the last" }
        if let run = game.gauntlet { return (run.daily == nil ? "Gauntlet" : "Daily Run") + ", round \(run.round)" }
        return "\(game.level.districtName), mission \(game.level.id)"
    }

    private var facts: some View {
        let level = game.level, progress = game.progress
        return HStack(alignment: .top, spacing: 38) {
            Fact(title: "You're up against") {
                FoeRow(level: level, room: 400, powers: false)
            }
            if game.siege != nil {
                Fact(title: "Your best") { Text(progress.siegeBest >= Siege.waves ? "All \(Siege.waves) waves" : waves(progress.siegeBest)) }
            } else if let run = game.gauntlet {
                Fact(title: run.daily == nil ? "Best run" : "Today's best") {
                    Text(rounds(run.daily.map { progress.dailyBest(on: $0) } ?? progress.gauntletBest))
                }
                if !run.augments.isEmpty { Fact(title: "You carry") { AugmentRow(run: run) } }
            } else if !game.lab {
                Fact(title: "Bonus") {
                    Text(level.challenge.text)
                    if let rule = level.challenge.rule { Text(rule).font(Look.font(17)).foregroundStyle(Color.white.opacity(0.86)) }
                    if progress.challenges.contains(level.id) {
                        Label("Done", systemImage: "checkmark").foregroundStyle(Look.gold).font(Look.font(18, .semibold))
                    } else {
                        HStack(spacing: 6) {
                            ScrapIcon().font(.system(size: 17))
                            Text("+\(Challenge.reward)")
                        }
                        .foregroundStyle(Menu.scrap).font(Look.font(18, .semibold))
                    }
                }
                if let event = GridEvent.allCases.first(where: { $0.firstLevel == level.id }) {
                    Fact(title: "New here") { Text(event.label).foregroundStyle(Look.violet) }
                }
            }
        }
    }
}

/// You said no to hand tracking: what works instead, and the way back.
private struct HandsOff: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "hand.raised.slash.fill").font(.system(size: 22, weight: .bold)).foregroundStyle(Look.gold).frame(width: 34)
            Text("Hand tracking is off. Look at a robot and pinch to flick it, or allow your hands in Settings.")
                .font(Look.font(18)).foregroundStyle(Color.white.opacity(0.86)).lineLimit(3)
            Spacer(minLength: 0)
            Button("Settings") { if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) } }
                .buttonStyle(MenuButtonStyle(size: 18))
        }
        .padding(.leading, 18)
        .padding([.vertical, .trailing], 12)
        .menuPanel(corner: 14, fill: Look.gold.opacity(0.13))
    }
}

func rounds(_ n: Int) -> String { n == 1 ? "1 round" : "\(n) rounds" }

/// A Gauntlet round's own rule: green when it helps you, violet when it doesn't.
private struct TwistLine: View {
    let twist: GauntletProtocol

    var body: some View {
        let color = twist.helps ? Look.green : Look.violet
        HStack(spacing: 14) {
            Image(systemName: twist.symbol).font(.system(size: 24, weight: .bold)).foregroundStyle(color).frame(width: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(twist.title.sentenceCased).font(Look.font(20, .bold)).foregroundStyle(color)
                Text(twist.text).font(Look.font(18)).foregroundStyle(Color.white.opacity(0.86))
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .menuPanel(corner: 14, fill: color.opacity(0.13))
    }
}

/// The augments a run holds.
private struct AugmentRow: View {
    let run: GauntletRun

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Augment.allCases.filter { run.count($0) > 0 }) { a in
                HStack(spacing: 5) {
                    Image(systemName: a.symbol)
                    if run.count(a) > 1 { Text("x\(run.count(a))") }
                }
                .font(Look.font(19, .semibold))
                .foregroundStyle(Look.green)
                .padding(.horizontal, 12)
                .frame(height: 40)
                .menuPanel(corner: 9, fill: Look.green.opacity(0.14))
                .accessibilityLabel(a.title.sentenceCased)
            }
        }
    }
}

/// The board on your table, as buttons (its corners, bar and knob do the same by hand), and where the fight is.
struct BoardControls: View {
    let game: GameController
    private enum Place: String, CaseIterable, Identifiable {
        case room = "Your room", city = "Neon City"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Your board").font(Look.font(20, .semibold)).foregroundStyle(.white)
                Spacer(minLength: 12)
                Text("Or pinch a corner, the bar or the knob").font(Look.font(17)).foregroundStyle(Menu.soft)
            }
            HStack(spacing: 8) {
                step("minus", "Smaller board") { game.setBoardSize(game.boardSize - 0.1) }
                Text("\(game.boardSpan.x) x \(game.boardSpan.y) cm")
                    .font(Look.font(19, .semibold)).monospacedDigit().foregroundStyle(.white).lineLimit(1)
                    .frame(width: 114)
                step("plus", "Bigger board") { game.setBoardSize(game.boardSize + 0.1) }
                step("rotate.left", "Turn the board left") { game.turnBoard(by: 0.26) }.padding(.leading, 8)
                step("rotate.right", "Turn the board right") { game.turnBoard(by: -0.26) }
                Spacer(minLength: 0)
                if game.phase == .ready { Button("Fit") { game.fitToTable() }.accessibilityLabel("Fit the board to your table") }
                Button(game.boardFloats ? "Land" : "Float") { game.floatBoard(!game.boardFloats) }
                    .accessibilityLabel(game.boardFloats ? "Set the board down" : "Float the board")
            }
            .buttonStyle(MenuButtonStyle(size: 19, height: 60))
            if game.progress.nextLevel > 1 {
                HStack(spacing: 16) {
                    Text("Fight in").font(Look.font(20, .semibold)).foregroundStyle(.white)
                    Segments(label: "Fight in", options: Place.allCases, title: \.rawValue,
                             selection: Binding(get: { game.roomLight == .city ? .city : .room }, set: { game.fight(inCity: $0 == .city) }))
                    Text("The city hides your room: clear your table first").font(Look.font(16)).foregroundStyle(Menu.soft).lineLimit(2)
                }
                .padding(.top, 10)
            }
        }
    }

    private func step(_ symbol: String, _ label: String, act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: symbol) }.accessibilityLabel(label)
            .buttonStyle(MenuButtonStyle(size: 19, height: 60, square: true))
    }
}

// MARK: - Paused

struct PauseView: View {
    let game: GameController
    var quit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("PAUSED").font(Look.logo(46)).foregroundStyle(.white)
            HStack(spacing: 12) {
                Button("RESUME") { game.resume() }
                    .buttonStyle(MenuButtonStyle(kind: .main, size: 26, height: 76, wide: true))
                Button("Restart") { game.retry() }.buttonStyle(MenuButtonStyle(size: 20, height: 76))
                Button("Leave") { quit() }.buttonStyle(MenuButtonStyle(size: 20, height: 76))
                    .accessibilityHint("Closes the battle and opens the campaign")
            }
            .padding(.top, 20)
            BoardControls(game: game).padding(.top, 28)
        }
        .padding(38)
        .frame(width: 660)
        .roomPanel(corner: 34)
        .panelEntrance()
    }
}

// MARK: - After

struct ResultsView: View {
    let game: GameController
    let result: BattleResult
    var quit: () -> Void
    @State private var shownStars = 0
    @State private var rowsIn = false

    /// A campaign win: the 3D stars (GameController+Trophy) sit on the panel's top edge.
    private var trophy: Bool { result.won && result.gauntletRound == nil && result.siegeWaves == nil }

    var body: some View {
        VStack(spacing: 22) {
            VStack(spacing: 10) {
                Text(eyebrow).font(Look.font(20, .semibold)).foregroundStyle(Color.white.opacity(0.7))
                Text(result.won ? "VICTORY" : "DEFEAT")
                    .font(Look.logo(66))
                    .foregroundStyle(result.won ? Color.white : Look.red)
            }
            if trophy {
                StarGoals(earned: shownStars)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(result.stars) of 3 stars")
            }
            HStack(alignment: .top, spacing: 18) {
                if let card = result.unlocked { newCard(card) }
                VStack(spacing: 6) {
                    ForEach(Array(rewards.enumerated()), id: \.offset) { i, reward in
                        RewardRow(reward: reward)
                            .opacity(rowsIn ? 1 : 0)
                            .offset(x: rowsIn ? 0 : 24)
                            .animation(Look.panelIn.delay(0.15 + 0.08 * Double(i)), value: rowsIn)
                    }
                }
            }
            Text(stats).font(Look.font(18)).foregroundStyle(Menu.soft).lineLimit(1).minimumScaleFactor(0.8)
            if result.won, result.gauntletRound != nil, let run = game.gauntlet { AugmentDraft(game: game, run: run) }
            buttons
        }
        .padding(38)
        .padding(.top, trophy ? 14 : 0)
        .frame(width: 700)
        .roomPanel(corner: 34)
        .panelEntrance()
        .onAppear { rowsIn = true }
        .task { await revealStars() }
    }

    private var eyebrow: String {
        if let held = result.siegeWaves { return result.won ? "Last Stand, all \(Siege.waves) waves held" : "Last Stand, \(waves(held)) held" }
        if let round = result.gauntletRound {
            return result.won ? "Round \(round) cleared" : "Run over after \(rounds(Gauntlet.cleared(round, won: false)))"
        }
        return game.lab ? "Room Lab" : "\(game.level.districtName), \(game.level.name)"
    }

    /// The card this win gave you, turned face up.
    private func newCard(_ card: CardKind) -> some View {
        CardFace(card: card, level: 1, width: 160, height: 208)
            .overlay(alignment: .topTrailing) {
                Text("NEW CARD").font(Look.font(16, .bold)).foregroundStyle(Menu.ink)
                    .padding(.horizontal, 12).frame(height: 28)
                    .background { Look.gold.clipShape(Cut(corner: 7)) }
                    .offset(x: 10, y: -12)
            }
            .scaleEffect(rowsIn ? 1 : 0.4)
            .rotationEffect(.degrees(rowsIn ? 0 : -14))
            .opacity(rowsIn ? 1 : 0)
            .animation(.spring(duration: 0.55, bounce: 0.35).delay(0.5), value: rowsIn)
    }

    private var buttons: some View {
        HStack(spacing: 12) {
            if let next {
                Button(next.title, action: next.act)
                    .buttonStyle(MenuButtonStyle(kind: .main, size: 24, height: 76, wide: true))
            }
            if trophy { Button("Replay") { game.retry() }.buttonStyle(MenuButtonStyle(size: 20, height: 76)) }
            if shut == nil {
                Button("Leave") { quit() }.buttonStyle(MenuButtonStyle(size: 20, height: 76, wide: next == nil))
                    .accessibilityHint("Closes the battle and opens the campaign")
            }
        }
    }

    /// The bright button: what you'd want to do now. None after a Gauntlet round won: you pick an augment.
    private var next: (title: String, act: () -> Void)? {
        if result.siegeWaves != nil { return (title: result.won ? "PLAY AGAIN" : "TRY AGAIN", act: { game.startSiege() }) }
        if result.gauntletRound != nil {
            let daily = game.gauntlet?.daily != nil
            if result.won { return nil }
            return (title: daily ? "TRY AGAIN" : "NEW RUN", act: { game.startGauntlet(daily: daily) })
        }
        guard result.won, !game.lab else { return (title: "TRY AGAIN", act: { game.retry() }) }
        if shut != nil { return (title: "PICK A MISSION", act: quit) }
        if game.levelID < Campaign.levels.count { return (title: "NEXT MISSION", act: { game.playNext() }) }
        if game.endsTheGame { return (title: "WATCH THE ENDING", act: quit) }
        guard game.progress.gauntletOpen else { return nil }
        return (title: "GAUNTLET", act: { game.startGauntlet() })
    }

    /// You've won the last mission that's open, and the next district wants more stars than you have.
    private var shut: (district: String, stars: Int)? {
        guard result.won, !game.lab, result.siegeWaves == nil, result.gauntletRound == nil, game.levelID < Campaign.levels.count else { return nil }
        let district = Campaign.level(game.levelID + 1).district, short = game.progress.starsShort(of: district)
        return short > 0 ? (Campaign.districts[district], short) : nil
    }

    struct Reward {
        let symbol: String
        let title: String
        var value = ""
        var tint = Look.gold
        var missed = false
    }

    /// What this battle earned: the bonus goal, scrap, a new mode, feats, and what the scrap can buy now.
    private var rewards: [Reward] {
        var all: [Reward] = []
        if trophy, !game.lab {
            all.append(Reward(symbol: result.challengeMet ? "checkmark" : "xmark", title: game.level.challenge.text,
                              value: result.challengeNew ? "+\(Challenge.reward)" : result.challengeMet ? "Done" : "", missed: !result.challengeMet))
        }
        if result.scrap > 0 { all.append(Reward(symbol: "hexagon.fill", title: "Scrap", value: "+\(result.scrap)", tint: Menu.scrap)) }
        if result.gauntletOpened { all.append(Reward(symbol: "infinity", title: "The Gauntlet is open", value: "New")) }
        if let shut {
            all.append(Reward(symbol: "lock.fill", title: "\(shut.district) opens with \(shut.stars == 1 ? "1 more star" : "\(shut.stars) more stars")", tint: Look.cyan))
        }
        for feat in result.feats.prefix(2) { all.append(Reward(symbol: feat.symbol, title: feat.title.sentenceCased, value: "+\(feat.reward)")) }
        if result.feats.count > 2 {
            let rest = result.feats.dropFirst(2)
            all.append(Reward(symbol: "trophy.fill", title: rest.count == 1 ? "1 more feat" : "\(rest.count) more feats",
                              value: "+\(rest.map(\.reward).reduce(0, +))"))
        }
        if !game.lab {
            if let card = game.modReady {
                all.append(Reward(symbol: "bolt.shield.fill", title: "\(card.title()) can get \(card.mod.name)", value: "Deck", tint: Look.cyan))
            } else if !game.upgradesReady.isEmpty {
                let n = game.upgradesReady.count
                all.append(Reward(symbol: "arrow.up", title: n == 1 ? "1 upgrade you can afford" : "\(n) upgrades you can afford", value: "Deck", tint: Look.cyan))
            }
        }
        if result.siegeWaves != nil {
            let best = game.progress.siegeBest >= Siege.waves ? "All \(Siege.waves)" : waves(game.progress.siegeBest)
            all.append(Reward(symbol: "trophy.fill", title: result.newBest ? "New best" : "Your best", value: best, tint: result.newBest ? Look.gold : Color.white))
        }
        if result.gauntletRound != nil {
            all.append(Reward(symbol: "trophy.fill", title: result.newBest ? "New best run" : "Best run", value: rounds(game.progress.gauntletBest),
                              tint: result.newBest ? Look.gold : Color.white))
        }
        return all
    }

    private var stats: String {
        var parts = [result.flicks == 1 ? "1 flick" : "\(result.flicks) flicks",
                     result.ringOuts == 1 ? "1 off the board" : "\(result.ringOuts) off the board"]
        if result.shockKills > 0 { parts.append("\(result.shockKills) shocked") }
        if result.bestCombo >= 2 { parts.append("best combo x\(result.bestCombo)") }
        if result.elites > 0 { parts.append(result.elites == 1 ? "1 elite" : "\(result.elites) elites") }
        return parts.joined(separator: ", ")
    }

    /// The goals light up in step with the 3D stars landing (their chime plays there).
    private func revealStars() async {
        guard trophy else { return }
        try? await Task.sleep(for: .seconds(Double(GameController.trophyFirst)))
        for i in 0..<result.stars {
            if i > 0 { try? await Task.sleep(for: .seconds(Double(GameController.trophyGap))) }
            withAnimation(.spring(duration: 0.4, bounce: 0.35)) { shownStars = i + 1 }
        }
    }
}

/// The three stars' goals, side by side: each lights gold when its star lands.
private struct StarGoals: View {
    let earned: Int
    static let goals = ["Win the battle", "Take both towers", "Destroy their core"]

    var body: some View { HStack(spacing: 10) { ForEach(0..<3, id: \.self) { goal($0) } } }

    private func goal(_ i: Int) -> some View {
        let lit = i < earned
        return HStack(spacing: 8) {
            Image(systemName: "star.fill").font(.system(size: 18, weight: .bold)).foregroundStyle(lit ? Look.gold : Color.white.opacity(0.25))
                .scaleEffect(lit ? 1 : 0.85)
            Text(Self.goals[i]).font(Look.font(17, .semibold)).foregroundStyle(Color.white.opacity(lit ? 1 : 0.55)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 50)
        .menuPanel(corner: 12, fill: lit ? Look.gold.opacity(0.16) : Menu.panel)
    }
}

private struct RewardRow: View {
    let reward: ResultsView.Reward

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: reward.symbol).font(.system(size: 19, weight: .bold)).foregroundStyle(reward.missed ? Color.white.opacity(0.4) : reward.tint)
                .frame(width: 28)
            Text(reward.title).font(Look.font(19, .semibold)).foregroundStyle(Color.white.opacity(reward.missed ? 0.5 : 1)).lineLimit(1).minimumScaleFactor(0.75)
            Spacer(minLength: 10)
            Text(reward.value).font(Look.font(20, .bold)).monospacedDigit().foregroundStyle(reward.tint)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 48)
        .menuPanel(corner: 11)
        .accessibilityElement(children: .combine)
    }
}

/// Pick one of three: what a Gauntlet round won gives you.
private struct AugmentDraft: View {
    let game: GameController
    let run: GauntletRun

    var body: some View {
        VStack(spacing: 14) {
            Text("Take one with you into round \(run.round + 1)").font(Look.font(21, .semibold)).foregroundStyle(.white)
            HStack(spacing: 12) { ForEach(run.offer) { choice($0) } }
        }
    }

    private func choice(_ a: Augment) -> some View {
        Button { game.pickAugment(a) } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: a.symbol).font(.system(size: 30, weight: .semibold)).foregroundStyle(Look.green)
                    Spacer()
                    if run.count(a) > 0 { Text("You have \(run.count(a))").font(Look.font(15)).foregroundStyle(Menu.soft) }
                }
                .frame(height: 40)
                Text(a.title.sentenceCased).font(Look.font(20, .bold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.75)
                Text(a.text).font(Look.font(17)).foregroundStyle(Color.white.opacity(0.8)).lineLimit(3, reservesSpace: true).minimumScaleFactor(0.85)
            }
            .padding(18)
            .frame(width: 200, alignment: .leading)
            .menuPanel(corner: 18, fill: Color.white.opacity(0.1))
            .contentShape(Cut(corner: 18))
        }
        .buttonStyle(.plain)
        .leansIn()
        .accessibilityLabel("\(a.title.sentenceCased), \(a.text)")
    }
}
