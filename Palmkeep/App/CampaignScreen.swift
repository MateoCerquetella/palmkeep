import SwiftUI

/// The first thing you see: the mission you're on, who's waiting there, and one big button. Along the bottom, all twelve.
struct CampaignScreen: View {
    @Environment(AppModel.self) private var appModel
    let game: GameController
    var play: () -> Void
    var leave: () -> Void

    var body: some View {
        let level = Campaign.level(appModel.mission ?? game.progress.nextLevel)
        ZStack(alignment: .topLeading) {
            backdrop(level.district)
            MissionText(game: game, level: level, session: appModel.immersiveState, play: { fight(level) }, leave: leave)
                .padding(.leading, Menu.margin)
                .padding(.top, 118)
            MissionRail(game: game, picked: level.id) { id in
                UISounds.play(.click, volume: 0.6)
                withAnimation(Menu.change) { appModel.mission = id }
            }
            .padding(.horizontal, Menu.margin)
            .padding(.bottom, 34)
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .frame(width: Menu.width, height: Menu.height)
        // In front of the window, not in it.
        .overlay(alignment: .topTrailing) {
            RobotStage(card: level.headline, team: .enemy, boss: level.boss?.who, tall: level.isBoss ? 360 : 325, wide: 400, floor: 161, out: 300)
                .frame(width: 560, height: 570)
                .padding(.trailing, 78)
                .padding(.top, 96)
        }
    }

    private func fight(_ level: Level) {
        UISounds.play(.horn, volume: 0.5)
        game.choose(level: level.id)
        // The page stays on it while the board comes up.
        appModel.mission = level.id
        play()
    }

    private func backdrop(_ district: Int) -> some View {
        let name = ["key-docks", "key-heights", "key-core"][district]
        return MenuBackdrop(name: name) {
            ZStack {
                // Dark where the words are, and under the missions.
                LinearGradient(stops: [.init(color: Menu.ink.opacity(0.94), location: 0), .init(color: Menu.ink.opacity(0.8), location: 0.28),
                                       .init(color: Menu.ink.opacity(0.08), location: 0.62), .init(color: Menu.ink.opacity(0.2), location: 1)],
                               startPoint: .leading, endPoint: .trailing)
                LinearGradient(stops: [.init(color: Menu.ink.opacity(0.75), location: 0), .init(color: Menu.ink.opacity(0), location: 0.2),
                                       .init(color: Menu.ink.opacity(0), location: 0.6), .init(color: Menu.ink.opacity(0.78), location: 0.8),
                                       .init(color: Menu.ink.opacity(0.95), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .overlay {
            // What stands closest to you in the picture floats in front of the window, for real.
            if let near = Pictures.image(name + "-front") {
                Image(uiImage: near).resizable().scaledToFill()
                    .frame(width: Menu.width, height: Menu.height)
                    // Gone before the window's edge: that far in front of it, it would stick out past it and end in a straight cut.
                    .mask { RoundedRectangle(cornerRadius: 44, style: .continuous).padding(40).blur(radius: 18) }
                    .offset(z: 46)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .id(district)
        .transition(.opacity)
    }
}

extension Level {
    /// The robot a mission is about: its boss, or the biggest robot in their deck.
    var headline: CardKind {
        if isBoss { return .titan }
        return enemyDeck.filter { !$0.artName(for: .enemy).isEmpty }.max { $0.cost < $1.cost } ?? .scrappers
    }
}

/// A picture behind a whole screen, drifting slowly, shaded where things are written on it. The window's corners are its own.
struct MenuBackdrop<Shade: View>: View {
    let name: String
    @ViewBuilder var shade: Shade
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var drifted = false

    var body: some View {
        ZStack {
            Menu.ink
            Picture(name: name)
                .frame(width: Menu.width, height: Menu.height)
                .scaleEffect(drifted ? 1.06 : 1.01)
                .offset(x: drifted ? -14 : 6)
            shade
        }
        .frame(width: Menu.width, height: Menu.height)
        .clipShape(RoundedRectangle(cornerRadius: 44, style: .continuous))
        .onAppear {
            guard !still else { return }
            withAnimation(.easeInOut(duration: 20).repeatForever(autoreverses: true)) { drifted = true }
        }
        .accessibilityHidden(true)
    }
}

/// The backdrop for the screens you read: only a hint of the city's colour, nothing that shows between the words.
struct QuietBackdrop: View {
    var body: some View {
        MenuBackdrop(name: "key-heights") { Menu.ink.opacity(0.965) }
    }
}

private struct MissionText: View {
    let game: GameController
    let level: Level
    let session: AppModel.ImmersiveState
    var play: () -> Void
    var leave: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    Text("\(level.districtName), mission \(level.id)").font(Look.font(19, .semibold)).foregroundStyle(Look.cyan)
                    if level.isBoss { BossFlag() }
                }
                Text(level.name.uppercased())
                    .font(Look.logo(54))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(.white)
                    .padding(.top, 14)
                Text(level.brief)
                    .font(Look.font(20))
                    .foregroundStyle(Color.white.opacity(0.86))
                    .lineLimit(2, reservesSpace: true)
                    .frame(width: 470, alignment: .leading)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 8) {
                    Text("You're up against").font(Look.font(15)).foregroundStyle(Menu.soft)
                    FoeRow(level: level, room: 510)
                }
                .padding(.top, 22)
            }
            .frame(width: 720, alignment: .leading)
            .id(level.id)
            .transition(.asymmetric(insertion: .offset(x: 26).combined(with: .opacity), removal: .opacity))
            controls.padding(.top, 28)
            if !SetUpControls.wanted(session, game) {
                prizes.padding(.top, 26).id(level.id).transition(.opacity)
            }
        }
    }

    /// What there is to win, under the button: beside it the robots in the picture would be in the way.
    private var prizes: some View {
        HStack(alignment: .top, spacing: 40) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text("Bonus").foregroundStyle(Menu.soft)
                    if game.progress.challenges.contains(level.id) {
                        Image(systemName: "checkmark").foregroundStyle(Look.gold).accessibilityLabel("Done")
                    } else {
                        ScrapIcon()
                        Text("+\(Challenge.reward)").foregroundStyle(Menu.scrap).accessibilityLabel("\(Challenge.reward) scrap")
                    }
                }
                .font(Look.font(15))
                Text(level.challenge.text).font(Look.font(18, .semibold)).foregroundStyle(.white)
                if let rule = level.challenge.rule { Text(rule).font(Look.font(15)).foregroundStyle(Color.white.opacity(0.86)) }
            }
            if let prize = level.unlocks, !game.progress.unlocked.contains(prize) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Win and get").font(Look.font(15)).foregroundStyle(Menu.soft)
                    HStack(spacing: 10) {
                        Picture(name: "card-" + prize.rawValue).frame(width: 43, height: 60).clipShape(Cut(corner: 8))
                        Text(prize.title()).font(Look.font(18, .semibold)).foregroundStyle(Look.rarity(prize))
                    }
                }
            }
        }
        .fixedSize()
    }

    @ViewBuilder private var controls: some View {
        if SetUpControls.wanted(session, game) {
            SetUpControls(game: game, session: session, leave: leave)
        } else {
            HStack(spacing: 14) {
                Button("PLAY", action: play).buttonStyle(MenuButtonStyle(kind: .main, size: 28, height: 76, wide: true)).frame(width: 270)
                Segments(label: "Difficulty", options: Difficulty.allCases, title: \.title,
                         selection: Binding(get: { game.difficulty }, set: { game.difficulty = $0 }), height: 76)
                if session == .open { Button("Leave", action: leave).buttonStyle(MenuButtonStyle(height: 76)) }
            }
        }
    }
}

/// What's going on between PLAY and the board landing on your table, and the ways out of waiting for it.
struct SetUpControls: View {
    let game: GameController
    let session: AppModel.ImmersiveState
    var leave: () -> Void

    static func wanted(_ session: AppModel.ImmersiveState, _ game: GameController) -> Bool {
        session == .inTransition || session == .open && game.phase == .placing
    }

    var body: some View {
        if session == .open {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 14) {
                    Text("Looking for your table").font(Look.font(28, .bold)).foregroundStyle(.white)
                    ProgressView()
                }
                Text("The board lands on it by itself. Or look at a table and pinch.")
                    .font(Look.font(18)).foregroundStyle(Color.white.opacity(0.86)).padding(.top, 10)
                HStack(spacing: 14) {
                    Button("Put the board in front of me") { game.placeInFront() }.buttonStyle(MenuButtonStyle(height: 64))
                    Button("Leave", action: leave).buttonStyle(MenuButtonStyle(height: 64))
                }
                .padding(.top, 24)
            }
        } else {
            HStack(spacing: 16) {
                ProgressView()
                Text("Setting up your table").font(Look.font(20, .semibold)).foregroundStyle(.white)
            }
            .frame(height: 76)
        }
    }
}

/// "BOSS", on a red tag.
struct BossFlag: View {
    var size: CGFloat = 14

    var body: some View {
        Text("BOSS").font(Look.font(size, .bold)).foregroundStyle(Color(red: 0.12, green: 0.01, blue: 0.02))
            .padding(.horizontal, size * 0.7).padding(.vertical, size * 0.2)
            .background { Look.red.clipShape(Cut(corner: size * 0.4)) }
            .fixedSize()
    }
}

/// All twelve missions in their three districts, on one line.
private struct MissionRail: View {
    let game: GameController
    let picked: Int
    var pick: (Int) -> Void

    var body: some View {
        HStack(spacing: 28) {
            ForEach(Campaign.districts.indices, id: \.self) { district in
                let levels = Campaign.levels.filter { $0.district == district }
                let short = game.progress.starsShort(of: district)
                VStack(spacing: 18) {
                    HStack {
                        Text(Campaign.districts[district]).font(Look.font(16, .semibold)).foregroundStyle(Color.white.opacity(0.85))
                        Spacer()
                        HStack(spacing: 5) {
                            Text(short > 0 ? "\(short) more" : "\(levels.reduce(0) { $0 + (game.progress.stars[$1.id] ?? 0) }) / \(levels.count * 3)")
                            Image(systemName: "star.fill").font(.system(size: 12))
                            if short > 0 { Text("to open") }
                        }
                        .font(Look.font(16)).foregroundStyle(Menu.soft)
                    }
                    .padding(.horizontal, 4)
                    HStack(spacing: 10) {
                        ForEach(levels) { MissionTile(level: $0, stars: game.progress.stars[$0.id] ?? 0, open: game.progress.isOpen($0), picked: $0.id == picked, pick: pick) }
                    }
                }
            }
        }
    }
}

private struct MissionTile: View {
    let level: Level
    let stars: Int
    let open: Bool
    let picked: Bool
    var pick: (Int) -> Void

    var body: some View {
        Button { pick(level.id) } label: {
            VStack(spacing: 8) {
                if open {
                    Text("\(level.id)").font(Look.digits(28)).foregroundStyle(picked ? Menu.ink : Color.white)
                    Stars(count: stars, off: picked ? Color.black.opacity(0.3) : Color.white.opacity(0.26),
                          on: picked ? Color(red: 0.88, green: 0.58, blue: 0) : Look.gold)
                } else {
                    Image(systemName: "lock.fill").font(.system(size: 20, weight: .semibold)).foregroundStyle(Color.white.opacity(0.6))
                }
            }
            .frame(maxWidth: .infinity, minHeight: 86)
            .background {
                (picked ? Color.white : Color(red: 0.12, green: 0.125, blue: 0.22).opacity(open ? 0.92 : 0.62)).clipShape(Cut())
            }
            .contentShape(.hoverEffect, Cut())
            .hoverEffect()
            .overlay(alignment: .top) { if level.isBoss { BossFlag(size: 13).offset(y: -11) } }
        }
        .buttonStyle(.plain)
        .disabled(!open)
        .accessibilityLabel("Mission \(level.id), \(level.name), \(stars) stars\(level.isBoss ? ", boss" : "")\(open ? "" : ", locked")")
    }
}
