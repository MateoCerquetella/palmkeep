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

/// What this place is like, who's coming, and one big button. The board's own settings are a button away.
struct BriefView: View {
    let game: GameController

    var body: some View {
        let level = game.level, first = game.lessonAhead
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text(eyebrow).font(Look.font(20, .semibold)).foregroundStyle(Look.cyan)
                if level.isBoss { BossFlag(size: 15) }
            }
            Look.title((game.ball?.team.name ?? game.siege?.name ?? level.name).uppercased(), 46)
                .foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.5)
                .padding(.top, 12)
            // Your very first fight: what to do, and the button. Everything else can wait.
            Text(first ? "Flick their robots off the board." : game.lab || game.ball != nil || game.inRush ? level.brief : level.boss?.who.advice ?? game.mapLayout.note)
                .font(Look.font(first ? 26 : 21)).foregroundStyle(Color.white.opacity(0.86))
                .lineLimit(2)
            if !first {
                if let twist = game.gauntlet?.twist { TwistLine(twist: twist).padding(.top, 18) }
                facts.padding(.top, 22)
                if game.ball != nil { Ladder(game: game).padding(.top, 24) }
            }
            HStack(spacing: 14) {
                Button(game.ball == nil ? "FIGHT" : "KICK OFF") { game.startBattle() }
                    .buttonStyle(MenuButtonStyle(kind: .main, size: 28, height: 76, wide: true))
                    .frame(width: first ? nil : 262)
                if !first {
                    Segments(label: "Difficulty", options: Difficulty.allCases, title: \.title,
                             selection: Binding(get: { game.difficulty }, set: { game.difficulty = $0 }), height: 76)
                }
            }
            .padding(.top, first ? 30 : 26)
            if game.tracking.handsRefused { HandsOff().padding(.top, 18) }
            if !first { PlaceRow(game: game).padding(.top, 22) }
        }
        .padding(38)
        .frame(width: first ? 600 : 700, alignment: .leading)
        .roomPanel(corner: 34)
        .panelEntrance()
    }

    private var eyebrow: String {
        if game.lab { return "Practice" }
        if let run = game.siege { return run.rush ? "Three warlords against the clock" : "\(Siege.waves) waves, a warlord on the fourth and the last" }
        if let match = game.ball { return "Scrap Ball, match \(match.foe + 1) of \(League.teams.count)" }
        if let run = game.gauntlet { return (run.daily == nil ? "Gauntlet" : "Daily Run") + ", round \(run.round)" }
        return "\(game.level.districtName), mission \(game.level.id)"
    }

    private var facts: some View {
        let level = game.level, progress = game.progress
        return HStack(alignment: .top, spacing: 38) {
            Fact(title: "You're up against") {
                FoeRow(level: level, room: 400)
            }
            if game.ball != nil {
                Fact(title: "Your finger") {
                    Text("Flick the ball into their goal").fixedSize()
                    Text("A flick at a robot, a save with your hand or a\ncharged shot costs one of your flicks.").font(Look.font(17)).foregroundStyle(Color.white.opacity(0.86))
                }
            } else if let run = game.siege, run.rush {
                Fact(title: "Your best") {
                    if let medal = progress.rushMedal {
                        HStack(spacing: 8) {
                            Image(systemName: "medal.fill").foregroundStyle(medal.color)
                            Text(clockTime(progress.rushBest)).monospacedDigit()
                        }
                    } else {
                        Text("\(progress.rushBeaten) of \(run.waves) beaten").fixedSize()
                    }
                }
                if let goal = progress.rushMedal.map(\.next) ?? .silver, let limit = goal.limit {
                    Fact(title: goal.name.sentenceCased) { Text("Under \(clockTime(limit))").fixedSize() }
                }
            } else if game.siege != nil {
                Fact(title: "Your best") { Text(progress.siegeBest >= Siege.waves ? "All \(Siege.waves) waves" : waves(progress.siegeBest)) }
            } else if let run = game.gauntlet {
                Fact(title: run.daily == nil ? "Best run" : "Today's best") {
                    Text(rounds(run.daily.map { progress.dailyBest(on: $0) } ?? progress.gauntletBest))
                }
                if !run.augments.isEmpty { Fact(title: "Your augments") { AugmentRow(run: run) } }
            } else if !game.lab {
                Fact(title: "Bonus") {
                    Text(level.challenge.text)
                    if let rule = level.challenge.rule {
                        // (What's left beside a boss mission's faces.)
                        Text(rule).font(Look.font(17)).foregroundStyle(Color.white.opacity(0.86))
                            .frame(width: 184, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                    }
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

/// Scrap Ball's sides, one after the other: the ones you've beaten, the next, and those you haven't met. Any but those can be played.
private struct Ladder: View {
    let game: GameController

    var body: some View {
        HStack(spacing: 8) { ForEach(League.teams.indices, id: \.self) { rung($0) } }
    }

    private func rung(_ k: Int) -> some View {
        let beaten = k < game.progress.ballWins, open = k <= game.progress.ballWins, on = k == game.ball?.foe
        let name = League.teams[k].name
        return Button {
            UISounds.play(.click, volume: 0.6)
            game.startBall(foe: k)
        } label: {
            VStack(spacing: 5) {
                Image(systemName: beaten ? "checkmark" : open ? "soccerball" : "lock.fill").font(.system(size: 17, weight: .bold)).frame(height: 20)
                    .foregroundStyle(on ? Menu.ink : beaten ? Look.gold : Color.white)
                Text(name).font(Look.font(16, .semibold)).multilineTextAlignment(.center).lineLimit(2, reservesSpace: true)
                    .foregroundStyle(on ? Menu.ink : Color.white)
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 86)
            .background { Color.white.opacity(on ? 0.94 : 0.1).clipShape(Cut(corner: 12)) }
            .contentShape(.hoverEffect, Cut(corner: 12))
            .hoverEffect()
            .opacity(open ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!open)
        .accessibilityLabel(name + (beaten ? ", beaten" : open ? "" : ", locked") + (on ? ", picked" : ""))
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

/// Your room or the city, and a way to the board's size and place.
private struct PlaceRow: View {
    let game: GameController
    /// With the board's controls always there.
    var opened = false
    private enum Place: String, CaseIterable, Identifiable {
        case room = "Your room", city = "Neon City"
        var id: String { rawValue }
    }

    var body: some View {
        let open = game.boardSettingsOpen
        VStack(alignment: .leading, spacing: 14) {
            if opened { BoardControls(game: game).padding(.bottom, 4) }
            HStack(spacing: 16) {
                if game.progress.nextLevel > 1 {
                    Text("Fight in").font(Look.font(20, .semibold)).foregroundStyle(.white)
                    Segments(label: "Fight in", options: Place.allCases, title: \.rawValue,
                             selection: Binding(get: { game.roomLight == .city ? .city : .room }, set: { game.fight(inCity: $0 == .city) }))
                }
                Spacer(minLength: 0)
                if !opened {
                    Button { game.boardSettingsOpen.toggle() } label: { Label("Board", systemImage: open ? "chevron.up" : "slider.horizontal.3") }
                        .buttonStyle(MenuButtonStyle(size: 19))
                        .accessibilityLabel(open ? "Hide the board's settings" : "The board's size and place")
                }
            }
            if game.roomLight == .city {
                Text("The city hides your room: clear your table first.").font(Look.font(17)).foregroundStyle(Look.gold)
            }
            if open, !opened { BoardControls(game: game).padding(.top, 4) }
        }
    }
}

/// The board on your table, as buttons: its corners, bar and knob do the same by hand.
private struct BoardControls: View {
    let game: GameController

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                step("minus", "Smaller board") { game.setBoardSize(game.boardSize - 0.1) }
                Text("\(game.boardSpan.x) x \(game.boardSpan.y) cm")
                    .font(Look.font(19, .semibold)).monospacedDigit().foregroundStyle(.white).lineLimit(1)
                    .frame(width: 124)
                step("plus", "Bigger board") { game.setBoardSize(game.boardSize + 0.1) }
                step("rotate.left", "Turn the board left") { game.turnBoard(by: 0.26) }.padding(.leading, 14)
                step("rotate.right", "Turn the board right") { game.turnBoard(by: -0.26) }
            }
            HStack(spacing: 8) {
                if game.phase == .ready { Button("Fit to table") { game.fitToTable() } }
                Button(game.boardFloats ? "Set it down" : "Float in the air") { game.floatBoard(!game.boardFloats) }
            }
            .buttonStyle(MenuButtonStyle(size: 19, height: 60))
            Text("Or pinch a corner of the board, its bar or its knob.").font(Look.font(17)).foregroundStyle(Menu.soft).padding(.top, 2)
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
            PlaceRow(game: game, opened: true).padding(.top, 28)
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
    @State private var rowsIn = false

    /// A campaign win: the 3D stars (GameController+Trophy) sit on the panel's top edge.
    private var trophy: Bool { result.won && result.gauntletRound == nil && result.siegeWaves == nil && result.ball == nil }

    var body: some View {
        Group {
            if result.won, result.gauntletRound != nil, let run = game.gauntlet {
                AugmentDraft(game: game, run: run, result: result, quit: quit)
            } else if let boss = game.bossBeaten {
                beaten(boss)
            } else {
                receipt
            }
        }
        .roomPanel(corner: 34)
        .panelEntrance()
        .onAppear { rowsIn = true }
    }

    private var receipt: some View {
        VStack(spacing: 22) {
            VStack(spacing: 10) {
                Text(eyebrow).font(Look.font(20, .semibold)).foregroundStyle(Color.white.opacity(0.7))
                Text(result.won ? "VICTORY" : "DEFEAT")
                    .font(Look.logo(66))
                    .foregroundStyle(result.won ? Color.white : Look.red)
            }
            if let match = result.ball { FinalScore(match: match) }
            if trophy {
                StarGoals(earned: game.starsLanded)
                    .animation(.spring(duration: 0.4, bounce: 0.35), value: game.starsLanded)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(result.stars) of 3 stars")
            }
            earnings
            Text(stats).font(Look.font(18)).foregroundStyle(Menu.soft).lineLimit(1).minimumScaleFactor(0.8)
            buttons
        }
        .padding(38)
        .padding(.top, trophy ? 14 : 0)
        .frame(width: 700)
    }

    /// A boss is down, and that's all this one is about: its name, your stars (over the panel), and the way on.
    private func beaten(_ boss: Boss) -> some View {
        VStack(spacing: 0) {
            Text(boss.name.uppercased()).font(Look.logo(40)).foregroundStyle(.white)
            Text("BEATEN").font(Look.logo(112)).lineLimit(1)
                .foregroundStyle(LinearGradient(colors: Look.metal(.gold), startPoint: .top, endPoint: .bottom))
                .scaleEffect(rowsIn ? 1 : 1.5)
                .opacity(rowsIn ? 1 : 0)
                .animation(.spring(duration: 0.4, bounce: 0.3).delay(0.1), value: rowsIn)
            earnings.padding(.top, 14)
            buttons.padding(.top, 26)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(boss.name) beaten, \(result.stars) of 3 stars")
        .padding(38)
        .padding(.top, 46)
        .frame(width: 700)
    }

    /// What you got for it, one thing under the other, with a new card beside them.
    private var earnings: some View {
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
    }

    private var eyebrow: String {
        if let held = result.siegeWaves, result.rushTime != nil {
            return result.won ? "Boss Rush, all \(Siege.warlords.count) warlords beaten" : "Boss Rush, \(held) of \(Siege.warlords.count) warlords beaten"
        }
        if let held = result.siegeWaves { return result.won ? "Last Stand, all \(Siege.waves) waves held" : "Last Stand, \(waves(held)) held" }
        if let round = result.gauntletRound {
            return result.won ? "Round \(round) cleared" : "Run over after \(rounds(Gauntlet.cleared(round, won: false)))"
        }
        if let match = result.ball { return match.golden ? "Scrap Ball, on a golden goal" : "Scrap Ball, match \(match.foe + 1) of \(League.teams.count)" }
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
                Button("Leave") { quit() }.buttonStyle(MenuButtonStyle(size: 20, height: 76))
                    .accessibilityHint("Closes the battle and opens the campaign")
            }
        }
    }

    /// The bright button: what you'd want to do now.
    private var next: (title: String, act: () -> Void)? {
        if result.siegeWaves != nil { return (title: result.won ? "PLAY AGAIN" : "TRY AGAIN", act: { game.startSiege(rush: result.rushTime != nil) }) }
        if result.gauntletRound != nil {
            let daily = game.gauntlet?.daily != nil
            return (title: daily ? "TRY AGAIN" : "NEW RUN", act: { game.startGauntlet(daily: daily) })
        }
        if let match = result.ball, result.won {
            let last = match.foe + 1 == League.teams.count
            return (title: last ? "PLAY AGAIN" : "NEXT MATCH", act: { game.startBall(foe: last ? match.foe : match.foe + 1) })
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
        guard result.won, !game.lab, result.siegeWaves == nil, result.gauntletRound == nil, result.ball == nil, game.levelID < Campaign.levels.count else { return nil }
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

    /// What this battle earned: the bonus goal, scrap, a new mode, feats, and what the scrap can buy now. After a boss only
    /// what's new.
    private var rewards: [Reward] {
        var all: [Reward] = []
        let boss = game.bossBeaten != nil
        if trophy, !game.lab, !boss {
            all.append(Reward(symbol: result.challengeMet ? "checkmark" : "xmark", title: game.level.challenge.text,
                              value: result.challengeNew ? "+\(Challenge.reward)" : result.challengeMet ? "Done" : "", missed: !result.challengeMet))
        }
        if result.scrap > 0 { all.append(Reward(symbol: "hexagon.fill", title: "Scrap", value: "+\(result.scrap)", tint: Menu.scrap)) }
        if result.ballOpened { all.append(Reward(symbol: "soccerball", title: "Scrap Ball is open: see Modes", value: "New")) }
        if result.rushOpened { all.append(Reward(symbol: "stopwatch.fill", title: "Boss Rush is open: see Modes", value: "New")) }
        if result.ballNew, let match = result.ball {
            let last = match.foe + 1 == League.teams.count
            all.append(Reward(symbol: last ? "trophy.fill" : "soccerball", title: last ? "League champion" : "\(League.teams[match.foe + 1].name) want a match", value: last ? "" : "Next"))
        }
        if result.gauntletOpened { all.append(Reward(symbol: "infinity", title: "The Gauntlet is open", value: "New")) }
        if let shut {
            all.append(Reward(symbol: "lock.fill", title: "\(shut.district) opens with \(shut.stars == 1 ? "1 more star" : "\(shut.stars) more stars")", tint: Look.cyan))
        }
        if boss { return all }
        for feat in result.feats.prefix(2) { all.append(Reward(symbol: feat.symbol, title: feat.title.sentenceCased, value: "+\(feat.reward)")) }
        if result.feats.count > 2 {
            let rest = result.feats.dropFirst(2)
            all.append(Reward(symbol: "trophy.fill", title: rest.count == 1 ? "1 more feat" : "\(rest.count) more feats",
                              value: "+\(rest.map(\.reward).reduce(0, +))"))
        }
        if !game.lab {
            if let card = game.nextUpgrade {
                all.append(Reward(symbol: "arrow.up", title: game.modReady == card ? "New upgrade ready: \(card.mod.name) (\(card.title()))"
                                      : "Upgrade ready: \(card.title())", value: "Deck", tint: Look.cyan))
            }
        }
        if let time = result.rushTime {
            if result.won {
                let medal = Medal(time: time)
                all.append(Reward(symbol: "stopwatch.fill", title: result.newBest ? "New record" : "Your time", value: clockTime(time), tint: result.newBest ? Look.gold : Color.white))
                all.append(Reward(symbol: "medal.fill", title: medal.name.sentenceCased, value: medal.next.flatMap { next in next.limit.map { "\(next.name.sentenceCased) under \(clockTime($0))" } } ?? "The best there is",
                                  tint: medal.color))
            } else if game.progress.rushBest > 0 {
                all.append(Reward(symbol: "stopwatch.fill", title: "Your record", value: clockTime(game.progress.rushBest), tint: Color.white))
            }
        } else if result.siegeWaves != nil {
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
        if let match = result.ball {
            var parts = [result.shots == 1 ? "1 shot" : "\(result.shots) shots", "\(match.yours) in"]
            if result.saves > 0 { parts.append(result.saves == 1 ? "1 save" : "\(result.saves) saves") }
            if result.ringOuts > 0 { parts.append("\(result.ringOuts) off the field") }
            return parts.joined(separator: ", ")
        }
        var parts = [result.flicks == 1 ? "1 flick" : "\(result.flicks) flicks",
                     result.ringOuts == 1 ? "1 off the board" : "\(result.ringOuts) off the board"]
        if result.shockKills > 0 { parts.append("\(result.shockKills) shocked") }
        if result.bestCombo >= 2 { parts.append("best combo x\(result.bestCombo)") }
        if result.elites > 0 { parts.append(result.elites == 1 ? "1 elite" : "\(result.elites) elites") }
        return parts.joined(separator: ", ")
    }
}

/// How a match ended.
private struct FinalScore: View {
    let match: BallMatch

    var body: some View {
        HStack(spacing: 12) {
            side("You", match.you, Look.cyan)
            side(match.team.name, match.them, Look.red)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("You \(match.you), \(match.team.name) \(match.them)")
    }

    private func side(_ name: String, _ goals: Int, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(goals)").font(Look.digits(84)).monospacedDigit().foregroundStyle(.white).frame(height: 74)
            Text(name).font(Look.font(18, .semibold)).foregroundStyle(Color.white.opacity(0.86)).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .menuPanel(corner: 16, fill: color.opacity(0.22))
    }
}

/// The three stars' goals, side by side: each lights gold as its star (GameController+Trophy) lands.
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

/// A Gauntlet round won: one of three comes with you into the next. That's all there is to do here.
private struct AugmentDraft: View {
    let game: GameController
    let run: GauntletRun
    let result: BattleResult
    var quit: () -> Void
    /// You said you want out: asked once more, because the whole run goes with it.
    @State private var leaving = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 20) {
                Text("Round \(run.round) cleared").foregroundStyle(Look.cyan)
                if result.scrap > 0 {
                    HStack(spacing: 6) {
                        ScrapIcon()
                        Text("+\(result.scrap)")
                    }
                    .foregroundStyle(Menu.scrap)
                }
                if let feat = result.feats.first {
                    HStack(spacing: 6) {
                        Image(systemName: "trophy.fill")
                        Text(result.feats.count == 1 ? feat.title.sentenceCased : "\(result.feats.count) feats")
                    }
                    .foregroundStyle(Look.gold)
                }
                Spacer(minLength: 0)
                if leaving {
                    Button("End it") { quit() }.buttonStyle(MenuButtonStyle(kind: .danger, size: 17, height: 52))
                        .accessibilityHint("Closes the battle and opens the campaign")
                    Button("Keep going") { leaving = false }.buttonStyle(MenuButtonStyle(size: 17, height: 52)).padding(.leading, -8)
                } else {
                    Button("End the run") { leaving = true }.buttonStyle(MenuButtonStyle(size: 17, height: 52))
                }
            }
            .font(Look.font(20, .semibold))
            .lineLimit(1)
            Text(leaving ? "END THE RUN?" : "PICK AN AUGMENT").font(Look.logo(46)).foregroundStyle(.white).padding(.top, 20)
            Text(leaving ? "You start again from round 1, without your augments." : "It's yours until the run ends.")
                .font(Look.font(21)).foregroundStyle(Color.white.opacity(0.86)).padding(.top, 2)
            HStack(spacing: 16) { ForEach(run.offer) { choice($0) } }
                .opacity(leaving ? 0.35 : 1)
                .disabled(leaving)
                .padding(.top, 26)
        }
        .padding(38)
        .frame(width: 792)
    }

    private func choice(_ a: Augment) -> some View {
        let held = run.count(a)
        return Button { game.pickAugment(a) } label: {
            VStack(spacing: 0) {
                Image(systemName: a.symbol).font(.system(size: 60, weight: .semibold)).foregroundStyle(Look.cyan)
                    .frame(height: 118)
                Text(a.title.sentenceCased).font(Look.font(23, .bold)).foregroundStyle(.white)
                Text(a.text).font(Look.font(18)).foregroundStyle(Color.white.opacity(0.86))
                    .multilineTextAlignment(.center).lineLimit(3, reservesSpace: true)
                    .padding(.horizontal, 16).padding(.top, 6)
                Text("TAKE").font(Look.logo(20)).foregroundStyle(Menu.ink).offset(y: 2)
                    .frame(maxWidth: .infinity, minHeight: 58)
                    .background { MenuButtonFill(main: true) }
                    .padding(.top, 14)
            }
            .frame(width: 228)
            .background { Color.white.opacity(0.11) }
            .overlay(alignment: .topTrailing) {
                if held > 0 { Text("You have \(held)").font(Look.font(15, .semibold)).foregroundStyle(Look.green).padding(12) }
            }
            .clipShape(Cut(corner: 22))
            .contentShape(Cut(corner: 22))
        }
        .buttonStyle(.plain)
        .leansIn()
        .accessibilityLabel("\(a.title.sentenceCased), \(a.text)")
    }
}

extension Medal {
    var color: Color {
        switch self {
        case .gold: return Look.gold
        case .silver: return Color(red: 0.80, green: 0.85, blue: 0.92)
        case .bronze: return Color(red: 0.88, green: 0.56, blue: 0.34)
        }
    }
}
