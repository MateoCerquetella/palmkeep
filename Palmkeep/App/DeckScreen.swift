import SwiftUI

/// Your eight cards and the rest of your collection; the one you tap comes alive on the left, with what it does and what
/// an upgrade gives it.
struct DeckScreen: View {
    let game: GameController
    @State private var picked: CardKind = .troopers
    /// Your deck is full and you're bringing this one in: the next card of your deck you tap makes room for it.
    @State private var incoming: CardKind?

    var body: some View {
        let deck = game.progress.activeDeck
        let rest = CardKind.allCases.filter { !deck.contains($0) }
        ZStack(alignment: .topLeading) {
            QuietBackdrop()
            CardDetail(game: game, card: picked, inDeck: deck.contains(picked), full: deck.count >= 8, incoming: $incoming)
                .frame(width: 410, height: Menu.height - Menu.top - 44, alignment: .bottomLeading)
                .padding(.leading, Menu.margin)
                .padding(.top, Menu.top)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(incoming.map { "Which one makes room for \($0.title())?" } ?? "Your deck")
                        .font(Look.font(21, .bold)).foregroundStyle(incoming == nil ? Color.white : Look.gold)
                    Spacer()
                    if incoming != nil {
                        Button("Cancel") { incoming = nil }.buttonStyle(MenuButtonStyle(size: 16, height: 44))
                    } else {
                        Text("\(deck.count) of 8 cards, average cost \(average(deck))").font(Look.font(16)).foregroundStyle(Menu.soft)
                    }
                }
                .frame(height: 44)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(167), spacing: 14), count: 4), spacing: 14) {
                    ForEach(deck) { card in tile(card, width: 167, height: 206) }
                }
                HStack {
                    Text("Collection").font(Look.font(21, .bold)).foregroundStyle(.white)
                    Spacer()
                    if CardKind.allCases.count > game.progress.unlocked.count {
                        Text("Win missions to unlock the rest").font(Look.font(16)).foregroundStyle(Menu.soft)
                    }
                }
                .padding(.top, 12)
                HStack(spacing: 11) {
                    let wide = min(104, (710 - 11 * CGFloat(rest.count - 1)) / CGFloat(max(rest.count, 1)))
                    ForEach(rest) { card in tile(card, width: wide, height: wide * 1.3) }
                }
            }
            .frame(width: 710, alignment: .topLeading)
            .padding(.leading, Menu.width - Menu.margin - 710)
            .padding(.top, 100)
        }
        .frame(width: Menu.width, height: Menu.height)
        .overlay(alignment: .topLeading) {
            if RobotStage.has(picked, team: .player) {
                RobotStage(card: picked, team: .player, tall: 248, wide: 303, floor: 128, out: 240, yaw: 0.1, turns: true)
                    .frame(width: 430, height: 330)
                    .padding(.leading, 72)
                    .padding(.top, 104)
            }
        }
        .onAppear { picked = game.progress.fresh.first ?? game.nextUpgrade ?? deck.first ?? .troopers }
        .onDisappear {
            game.modUnlocked = nil
            game.sawNewCards()
        }
    }

    private func tile(_ card: CardKind, width: CGFloat, height: CGFloat) -> some View {
        let open = game.progress.unlocked.contains(card)
        return Button {
            tap(card)
        } label: {
            CardFace(card: card, level: open ? game.progress.level(of: card) : 0, picked: card == picked,
                     upgrade: card == game.nextUpgrade, fresh: game.progress.fresh.contains(card), width: width, height: height)
        }
        .buttonStyle(.plain)
        .leansIn()
        .accessibilityLabel("\(card.title()), costs \(card.cost)" + (open ? ", level \(game.progress.level(of: card))" : ", locked"))
    }

    private func tap(_ card: CardKind) {
        if let new = incoming, game.progress.activeDeck.contains(card) {
            game.swapDeck(card, for: new)
            UISounds.play(.cardDrop)
            incoming = nil
            withAnimation(Menu.change) { picked = new }
        } else {
            UISounds.play(.cardLift, volume: 0.6)
            incoming = nil
            withAnimation(Menu.change) { picked = card }
        }
    }

    private func average(_ deck: [CardKind]) -> String {
        String(format: "%.1f", Double(deck.reduce(0) { $0 + $1.cost }) / Double(max(deck.count, 1)))
    }
}

/// A card: its picture, what it costs and its level. In the deck screen, on your tray and on the results.
struct CardFace: View {
    let card: CardKind
    /// 0 while it's locked.
    let level: Int
    var picked = false
    var upgrade = false
    /// You've just got it.
    var fresh = false
    /// How much bigger than in the deck screen its words are.
    var type: CGFloat = 1
    /// The share of its cost you haven't got yet: that much of it is in the shade.
    var short: Double = 0
    /// A word in place of its name and level.
    var caption: String?
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        let small = width < 120
        let corner: CGFloat = small ? 10 : 16
        ZStack(alignment: .topLeading) {
            Group {
                if let image = Pictures.card(card) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    ZStack {
                        LinearGradient(colors: [Look.rarity(card).opacity(0.5), Menu.ink], startPoint: .top, endPoint: .bottom)
                        Image(systemName: card.symbol).font(.system(size: width * 0.3, weight: .semibold)).foregroundStyle(.white)
                    }
                }
            }
            .frame(width: width, height: height)
            .saturation(level == 0 ? 0 : short > 0 ? 0.45 : 1)
            .opacity(level > 0 ? 1 : 0.4)
            VStack(spacing: 0) {
                Menu.ink.opacity(0.5).frame(height: height * short)
                LinearGradient(colors: [Menu.ink.opacity(0.5), Menu.ink.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: short > 0 ? 30 : 0)
            }
            // Held to the card: with no energy the shade is taller than it, and would push the price off the top.
            .frame(width: width, height: height, alignment: .top)
            LinearGradient(stops: [.init(color: Menu.ink.opacity(0), location: 0.52), .init(color: Menu.ink.opacity(0.86), location: 0.8),
                                   .init(color: Menu.ink.opacity(0.97), location: 1)], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: (small ? 4 : 6) * type) {
                Text(caption ?? card.title()).font(Look.font((small ? 14 : 18) * type, .bold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.75)
                if caption != nil {
                    EmptyView()
                } else if level > 0 {
                    LevelPips(card: card, level: level, width: (small ? 9 : 15) * type)
                } else {
                    Image(systemName: "lock.fill").font(.system(size: small ? 11 : 14, weight: .bold)).foregroundStyle(Menu.soft)
                }
            }
            .padding(.leading, small ? 9 : 13)
            .padding(.bottom, small ? 9 : 13)
            .frame(width: width, height: height, alignment: .bottomLeading)
            Text("\(card.cost)")
                .font(Look.digits((small ? 20 : 28) * type))
                .foregroundStyle(Menu.ink)
                .frame(width: (small ? 32 : 46) * type, height: (small ? 30 : 42) * type)
                .background { (level > 0 && short == 0 ? Look.cyan : Color(white: 0.6)).clipShape(Cut(corner: corner * 0.72)) }
            if fresh {
                Text("NEW").font(Look.font(small ? 12 : 16, .black)).foregroundStyle(Menu.ink)
                    .padding(.horizontal, small ? 6 : 9).frame(height: small ? 24 : 32)
                    .background { Look.gold.clipShape(Cut(corner: 7)) }
                    .padding(small ? 4 : 7)
                    .frame(width: width, alignment: .topTrailing)
            } else if upgrade {
                Image(systemName: "arrow.up")
                    .font(.system(size: small ? 12 : 16, weight: .black))
                    .foregroundStyle(Menu.ink)
                    .frame(width: small ? 24 : 32, height: small ? 24 : 32)
                    .background { Look.gold.clipShape(Cut(corner: 7)) }
                    .padding(small ? 4 : 7)
                    .frame(width: width, alignment: .topTrailing)
                    .accessibilityLabel("Upgrade ready")
            }
        }
        .frame(width: width, height: height)
        .clipShape(Cut(corner: corner))
        .overlay { Cut(corner: corner).stroke(Color.white.opacity(picked ? 1 : 0.18), lineWidth: picked ? 3 : 1) }
        .contentShape(Cut(corner: corner))
    }
}

/// A card's level, one mark each, in its rarity's colour. The third is where its mod comes on.
struct LevelPips: View {
    let card: CardKind
    let level: Int
    var width: CGFloat = 15

    var body: some View {
        HStack(spacing: width * 0.24) {
            ForEach(1...Tuning.maxCardLevel, id: \.self) { k in
                Rectangle().fill(k <= level ? Look.rarity(card) : Color.white.opacity(0.24)).frame(width: width, height: max(4, width * 0.34))
            }
        }
        .accessibilityLabel("Level \(level)")
    }
}

/// The card you picked: what it is, its numbers (and what they'd become), its mod, and what you can do with it.
private struct CardDetail: View {
    let game: GameController
    let card: CardKind
    let inDeck: Bool
    let full: Bool
    @Binding var incoming: CardKind?
    /// The scrap just spent, floating up off the button.
    @State private var spent: Int?
    @State private var risen = false

    var body: some View {
        let open = game.progress.unlocked.contains(card)
        let level = open ? game.progress.level(of: card) : 1
        VStack(alignment: .leading, spacing: 0) {
            if !RobotStage.has(card, team: .player), let image = Pictures.card(card) {
                // A spell has no robot to show: its picture, big.
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: 214, height: 300)
                    .clipShape(Cut(corner: 22))
                    .frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            }
            HStack(alignment: .firstTextBaseline) {
                Text(card.title().uppercased()).font(Look.logo(34)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 12)
                Text(open ? "\(Look.rarityName(card)), level \(level)" : Look.rarityName(card))
                    .font(Look.font(17, .semibold)).foregroundStyle(Look.rarity(card)).fixedSize()
            }
            Text(card.blurb).font(Look.font(17)).foregroundStyle(Color.white.opacity(0.82))
                .lineLimit(2).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            VStack(spacing: 5) {
                ForEach(CardStat.all(card, level: level, next: open && level < Tuning.maxCardLevel)) { StatRow(stat: $0) }
            }
            .padding(.top, 12)
            mod(on: open && level >= CardKind.modLevel).padding(.top, 12)
            actions(open: open, level: level).padding(.top, 16)
        }
    }

    private func mod(on: Bool) -> some View {
        (Text(card.mod.name).foregroundStyle(on ? Look.gold : Look.rarity(card)).font(Look.font(16, .bold))
            + Text(on ? ". " : " at level \(CardKind.modLevel). ").foregroundStyle(Color.white.opacity(0.75)).font(Look.font(16))
            + Text(card.mod.text).foregroundStyle(Color.white.opacity(0.75)).font(Look.font(16)))
            .lineLimit(2, reservesSpace: true)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func actions(open: Bool, level: Int) -> some View {
        if !open {
            let mission = Campaign.levels.first { $0.unlocks == card }
            Label(mission.map { "Win mission \($0.id), \($0.name)" } ?? "Locked", systemImage: "lock.fill")
                .font(Look.font(18, .semibold)).foregroundStyle(Menu.soft).frame(height: 64)
        } else {
            HStack(spacing: 12) {
                if let cost = game.upgradeCost(card) {
                    let short = cost - game.progress.scrap
                    Button { buy(cost) } label: {
                        HStack(spacing: 14) {
                            Text(short > 0 ? "\(short) SHORT" : "UPGRADE")
                            HStack(spacing: 6) {
                                ScrapIcon(color: short > 0 ? Menu.scrap : Menu.ink).font(.system(size: 17))
                                Text("\(cost)").font(Look.digits(21))
                            }
                        }
                    }
                    .buttonStyle(MenuButtonStyle(kind: short > 0 ? .quiet : .main, size: short > 0 ? 17 : 20, height: 64, wide: true))
                    .disabled(short > 0)
                    .overlay(alignment: .topTrailing) {
                        if let spent {
                            Text("-\(spent)").font(Look.digits(25)).foregroundStyle(Look.gold)
                                .offset(x: -24, y: risen ? -54 : -8).opacity(risen ? 0 : 1).allowsHitTesting(false)
                        }
                    }
                    .accessibilityLabel(short > 0 ? "Upgrade costs \(cost) scrap, you need \(short) more" : "Upgrade to level \(level + 1) for \(cost) scrap")
                } else {
                    Text("Top level").font(Look.font(18, .semibold)).foregroundStyle(Look.gold).frame(maxWidth: .infinity, minHeight: 64)
                        .background { Color.white.opacity(0.06).clipShape(Cut(corner: 16)) }
                }
                if inDeck {
                    Button("Take out") { change { game.toggleDeck(card) } }
                        .buttonStyle(MenuButtonStyle(size: 18, height: 64))
                        .disabled(game.progress.activeDeck.count <= 5)
                } else {
                    Button(full ? "Swap in" : "Add") {
                        if full { incoming = card } else { change { game.toggleDeck(card) } }
                    }
                    .buttonStyle(MenuButtonStyle(size: 18, height: 64))
                }
            }
        }
    }

    private func change(_ act: () -> Void) {
        UISounds.play(.cardDrop, volume: 0.7)
        withAnimation(Menu.change) { act() }
    }

    /// Pays, plays the upgrade sound (and the chime for its mod) and floats the price off the button.
    private func buy(_ cost: Int) {
        let before = game.progress.level(of: card)
        withAnimation(Menu.change) { game.upgrade(card) }
        guard game.progress.level(of: card) > before else { return }
        UISounds.play(.upgrade)
        if game.progress.level(of: card) == CardKind.modLevel { UISounds.play(.star, after: 0.45) }
        spent = cost
        risen = false
        withAnimation(.easeOut(duration: 1)) { risen = true }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.1))
            spent = nil
        }
    }
}

/// One of a card's numbers: how it compares with the other cards, and what the next level adds.
struct CardStat: Identifiable {
    let name: String
    /// 0 to 1, against the most any card has.
    let share: Double
    /// What the next level adds to that.
    let gain: Double
    let value: String

    var id: String { name }

    @MainActor static func all(_ card: CardKind, level: Int, next: Bool) -> [CardStat] {
        let boost = Double(Tuning.levelBoost(level)), then = Double(Tuning.levelBoost(level + 1))
        /// A bar that still shows the small ones: robots go from 56 health to 2100.
        func bar(_ name: String, _ base: Double, most: Double, grows: Bool, _ text: String) -> CardStat {
            let now = (min(base * (grows ? boost : 1) / most, 1)).squareRoot()
            let later = grows && next ? (min(base * then / most, 1)).squareRoot() : now
            return CardStat(name: name, share: now, gain: later - now, value: text)
        }
        if card.role == .spell {
            let spell = card.spell
            var all: [CardStat] = []
            if spell.damage > 0 { all.append(bar("Damage", Double(spell.damage), most: 420, grows: true, "\(Int(Double(spell.damage) * boost))")) }
            if spell.stun > 0 { all.append(bar("Stuns for", Double(spell.stun), most: 4, grows: false, String(format: "%.1f s", spell.stun))) }
            if card == .magnet { all.append(bar("Pulls for", Double(Tuning.magnetTime), most: 4, grows: false, String(format: "%.1f s", Tuning.magnetTime))) }
            all.append(bar(card == .buzzsaw ? "Width" : "Reach", Double(spell.radius), most: 0.105, grows: false, "\(Int((spell.radius * 200).rounded())) cm"))
            return all
        }
        let s = card.stats
        let perSecond = Double(s.damage / s.interval) * Double(max(s.count, 1))
        var all = [bar("Health", Double(s.hp) * Double(max(s.count, 1)), most: 3000, grows: true, s.count > 1 ? "\(s.count) x \(Int(Double(s.hp) * boost))" : "\(Int(Double(s.hp) * boost))"),
                   bar("Damage", perSecond, most: 90, grows: true, "\(Int((perSecond * boost).rounded())) / s")]
        if s.speed > 0 {
            all.append(bar("Speed", Double(s.speed), most: 0.055, grows: false, s.speed > 0.045 ? "Very fast" : s.speed > 0.036 ? "Fast" : s.speed > 0.025 ? "Steady" : "Slow"))
        } else {
            all.append(bar("Lasts", Double(card.lifetime), most: 60, grows: false, "\(Int(card.lifetime)) s"))
        }
        return all
    }
}

private struct StatRow: View {
    let stat: CardStat

    var body: some View {
        HStack(spacing: 14) {
            Text(stat.name).font(Look.font(16)).foregroundStyle(Color.white.opacity(0.72)).frame(width: 78, alignment: .leading)
            GeometryReader { space in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color.white.opacity(0.13))
                    HStack(spacing: 0) {
                        Rectangle().fill(Color.white).frame(width: space.size.width * stat.share)
                        Rectangle().fill(Look.green).frame(width: space.size.width * stat.gain)
                    }
                }
            }
            .frame(height: 7)
            Text(stat.value).font(Look.font(16, .bold)).foregroundStyle(.white).frame(width: 84, alignment: .trailing)
        }
        .frame(height: 25)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(stat.name) \(stat.value)")
    }
}
