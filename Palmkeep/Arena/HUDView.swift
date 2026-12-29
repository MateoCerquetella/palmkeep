import SwiftUI

// What floats over the board in a fight: small SwiftUI views in RealityView attachments, so text is real, crisp type.
// 1 m is about 1360 points; the far panels sit about a metre from your eyes. The launcher's look (MenuKit), and colour
// only where it means something: cyan is yours, red is theirs, gold is a reward.

enum Look {
    /// Yours.
    static let cyan = Color(red: 0.32, green: 0.82, blue: 1.00)
    /// Theirs.
    static let red = Color(red: 1.00, green: 0.38, blue: 0.38)
    /// Rewards only: stars, scrap, feats.
    static let gold = Color(red: 1.00, green: 0.80, blue: 0.36)
    /// Room and grid events.
    static let violet = Color(red: 0.74, green: 0.58, blue: 1.00)
    /// Something on your side (a helpful protocol, an augment).
    static let green = Color(red: 0.46, green: 0.88, blue: 0.58)

    static func tone(_ t: Popup.Tone) -> Color {
        switch t {
        case .white: return .white
        case .cyan: return cyan
        case .red: return red
        case .gold: return gold
        case .magenta: return violet
        case .lime: return green
        }
    }

    static func rarity(_ card: CardKind) -> Color {
        switch card.rarity {
        case .common: return Color(white: 0.78)
        case .rare: return Color(red: 0.38, green: 0.66, blue: 1.00)
        case .epic: return Color(red: 0.74, green: 0.52, blue: 1.00)
        case .legendary: return Color(red: 1.00, green: 0.62, blue: 0.26)
        }
    }

    static func rarityName(_ card: CardKind) -> String {
        switch card.rarity {
        case .common: return "Common"
        case .rare: return "Rare"
        case .epic: return "Epic"
        case .legendary: return "Legendary"
        }
    }

    // Type: Chakra Petch (squared, techno) for everything you read, Orbitron (wide, all-caps
    // display) for titles and numbers. Both SIL OFL, in Resources/Fonts.

    /// The Chakra Petch face for a weight (it has four).
    static func face(_ weight: Font.Weight) -> String {
        switch weight {
        case .ultraLight, .thin, .light, .regular: return "ChakraPetch-Regular"
        case .medium: return "ChakraPetch-Medium"
        case .semibold: return "ChakraPetch-SemiBold"
        default: return "ChakraPetch-Bold"
        }
    }

    /// Chakra Petch at a fixed size (attachments don't follow Dynamic Type's window sizes).
    static func font(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font { .custom(face(weight), fixedSize: size) }
    /// Scoreboard and counter digits: Orbitron Bold. Pair with `.monospacedDigit()`.
    static func digits(_ size: CGFloat) -> Font { .custom("Orbitron-Bold", fixedSize: size) }
    /// The logo and the biggest headings: Orbitron Black.
    static func logo(_ size: CGFloat) -> Font { .custom("Orbitron-Black", fixedSize: size) }

    /// A window's text style in the game's type: Chakra Petch, a touch bigger than SF (it sets
    /// small), following Dynamic Type. Titles are Orbitron.
    static func text(_ style: Font.TextStyle, _ weight: Font.Weight = .regular) -> Font {
        switch style {
        case .extraLargeTitle: return .custom("Orbitron-Black", size: 50, relativeTo: style)
        case .largeTitle: return .custom("Orbitron-Black", size: 40, relativeTo: style)
        case .title: return .custom("Orbitron-Bold", size: 30, relativeTo: style)
        case .title2: return .custom("Orbitron-Bold", size: 24, relativeTo: style)
        case .title3: return .custom(face(weight == .regular ? .semibold : weight), size: 23, relativeTo: style)
        case .headline: return .custom(face(weight == .regular ? .bold : weight), size: 19, relativeTo: style)
        case .body: return .custom(face(weight), size: 19, relativeTo: style)
        case .callout: return .custom(face(weight), size: 17, relativeTo: style)
        case .subheadline: return .custom(face(weight), size: 16, relativeTo: style)
        case .footnote: return .custom(face(weight), size: 14, relativeTo: style)
        case .caption: return .custom(face(weight == .regular ? .medium : weight), size: 13, relativeTo: style)
        default: return .custom(face(weight == .regular ? .medium : weight), size: 12, relativeTo: style)
        }
    }

    /// Panels in: a small settle. Out: quick.
    static let panelIn = Animation.spring(duration: 0.35, bounce: 0.15)
    static let panelOut = Animation.easeOut(duration: 0.2)
}

extension String {
    /// Some game strings still arrive in capitals ("TURRET DOWN"): show those in sentence case.
    /// Mixed-case text passes through untouched.
    var sentenceCased: String {
        guard contains(where: { $0.isLetter }), !contains(where: { $0.isLowercase }) else { return self }
        var s = lowercased()
        for (word, keep) in [("emp", "EMP"), ("zero-g", "Zero-G"), ("ai", "AI"), ("overlord", "Overlord"), ("gauntlet", "Gauntlet")] {
            s = s.replacingOccurrences(of: "\\b\(word)\\b", with: keep, options: .regularExpression)
        }
        if let i = s.firstIndex(where: { $0.isLetter || $0.isNumber }), s[i].isLetter {
            s.replaceSubrange(i...i, with: String(s[i]).uppercased())
        }
        return s
    }
}

/// Panels settle in (scale 0.94 to 1 and fade) when they appear.
struct PanelEntrance: ViewModifier {
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(shown ? 1 : 0.94)
            .opacity(shown ? 1 : 0)
            .onAppear { withAnimation(Look.panelIn) { shown = true } }
    }
}

extension View {
    func panelEntrance() -> some View { modifier(PanelEntrance()) }
}

// MARK: - Floating labels

struct PopupView: View {
    let popup: Popup
    @State private var shown = false
    @State private var gone = false

    var body: some View {
        content(Look.tone(popup.tone))
            .scaleEffect(shown ? 1 : (popup.style == .banner ? 1.25 : 0.85))
            .opacity(gone ? 0 : (shown ? 1 : 0))
            .onAppear {
                withAnimation(.spring(duration: 0.35, bounce: popup.style == .banner ? 0.3 : 0.2)) { shown = true }
                if popup.style != .hint {
                    let fade = max(0.1, Double(popup.life) - 0.2)
                    withAnimation(Look.panelOut.delay(fade)) { gone = true }
                }
            }
            .allowsHitTesting(false)
    }

    @ViewBuilder
    private func content(_ color: Color) -> some View {
        switch popup.style {
        case .callout:
            VStack(spacing: 2) {
                Text(popup.text.sentenceCased).font(Look.font(28, .bold)).foregroundStyle(color)
                if let detail = popup.detail {
                    Text(detail.sentenceCased).font(Look.font(20, .semibold)).foregroundStyle(.white.opacity(0.85))
                }
            }
            .lineLimit(1)
            .padding(.horizontal, 22)
            .padding(.vertical, 10)
            .roomPanel(corner: 14)
            .fixedSize()
        case .banner:
            VStack(spacing: 4) {
                Text(popup.text.uppercased())
                    .font(Look.logo(84))
                    .foregroundStyle(color)
                if let detail = popup.detail {
                    Text(detail.sentenceCased).font(Look.font(30, .semibold)).foregroundStyle(.white)
                }
            }
            .lineLimit(1)
            .shadow(color: .black.opacity(0.5), radius: 8, y: 3)
            .fixedSize()
        case .hint:
            VStack(spacing: 6) {
                Text(popup.text.sentenceCased).font(Look.font(30, .bold)).foregroundStyle(color)
                if let detail = popup.detail {
                    Text(detail.sentenceCased).font(Look.font(20)).foregroundStyle(.white.opacity(0.85))
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 30)
            .padding(.vertical, 18)
            .roomPanel(corner: 18)
            .fixedSize()
        }
    }
}

// MARK: - Scoreboard (floats over their base)

/// Your stars, the clock, their stars. The boss and a live grid event join it only while they're there.
struct Scoreboard: View {
    let game: GameController

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                if let run = game.siege {
                    // Last Stand: the stars you still hold, one per building standing.
                    side("Holding", stars: max(0, 3 - game.enemyStars), color: Look.cyan)
                    middle("Wave \(run.wave) of \(Siege.waves)", line: game.siegeLine)
                } else {
                    side("You", stars: game.playerStars, color: Look.cyan)
                    middle(clock, line: game.overtime ? "Overtime, double energy" : game.lab ? "Room Lab" : game.challengeLine.sentenceCased)
                    side("Them", stars: game.enemyStars, color: Look.red, mirrored: true)
                }
            }
            if let share = game.bossHealth { BossBar(share: share) }
            if let line = game.eventLine {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 20, weight: .bold))
                    Text(line.sentenceCased).font(Look.font(23, .bold)).lineLimit(1)
                }
                .foregroundStyle(Look.violet)
                .padding(.horizontal, 22)
                .frame(height: 48)
                .roomPanel(corner: 12)
            }
        }
        .fixedSize()
    }

    private func side(_ name: String, stars: Int, color: Color, mirrored: Bool = false) -> some View {
        VStack(spacing: 7) {
            Stars(count: stars, size: 30, off: Color.white.opacity(0.17), on: color)
            Text(name).font(Look.font(18, .semibold)).foregroundStyle(Color.white.opacity(0.85))
        }
        .frame(width: 172, height: 92)
        .background {
            ZStack {
                PanelFill()
                LinearGradient(colors: [color.opacity(0.36), color.opacity(0.04)], startPoint: mirrored ? .trailing : .leading,
                               endPoint: mirrored ? .leading : .trailing)
            }
            .clipShape(Cut(corner: 20, mirrored: mirrored))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name): \(stars) of 3 stars")
    }

    /// The clock (or the wave), and what you're after under it: the bonus goal, struck out once it's lost.
    private func middle(_ big: String, line: String) -> some View {
        let done = game.siege == nil && !game.overtime && game.challengeState == true
        let lost = game.siege == nil && !game.overtime && game.challengeState == false
        return VStack(spacing: 3) {
            Text(big)
                .font(Look.digits(game.siege == nil ? 58 : 42))
                .monospacedDigit()
                .contentTransition(.numericText(countsDown: true))
                .foregroundStyle(.white)
                .animation(.spring(duration: 0.3, bounce: 0), value: big)
            HStack(spacing: 7) {
                if done { Image(systemName: "checkmark").font(.system(size: 17, weight: .black)) }
                Text(line).strikethrough(lost).font(Look.font(20, .semibold)).monospacedDigit()
            }
            .foregroundStyle(done || game.overtime ? Look.gold : Color.white.opacity(lost ? 0.4 : 0.7))
            .lineLimit(1)
        }
        .frame(width: 300, height: 112)
        .roomPanel(corner: 22)
    }

    private var clock: String {
        let s = game.secondsLeft
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }
}

/// The boss under way: who it is, and how much of it is left.
struct BossBar: View {
    let share: Double

    var body: some View {
        HStack(spacing: 14) {
            EnemyChip(card: .titan, size: 58)
            VStack(alignment: .leading, spacing: 8) {
                Text(CardKind.titan.title(for: .enemy)).font(Look.font(21, .bold)).foregroundStyle(.white)
                Meter(value: share, color: Look.red).frame(width: 420, height: 14)
            }
        }
        .padding(9)
        .padding(.trailing, 14)
        .roomPanel(corner: 18)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Boss health \(Int(share * 100)) percent")
    }
}

/// What's left, in a colour, and in white what the last hit took.
struct Meter: View {
    let value: Double
    let color: Color

    var body: some View {
        GeometryReader { space in
            ZStack(alignment: .leading) {
                Color.white.opacity(0.13)
                Color.white.frame(width: space.size.width * share)
                    .animation(.easeOut(duration: 0.45).delay(0.3), value: value)
                color.frame(width: space.size.width * share)
                    .animation(.easeOut(duration: 0.12), value: value)
            }
            .clipShape(Cut(corner: space.size.height * 0.5))
        }
    }

    private var share: Double { max(0, min(1, value)) }
}

// MARK: - Tray (under your cards)

/// What you have to spend: energy for cards, and flicks.
struct TrayBar: View {
    let game: GameController

    var body: some View {
        let energy = game.energyWhole
        HStack(spacing: 12) {
            Button { game.pause() } label: { Image(systemName: "pause.fill") }
                .buttonStyle(MenuButtonStyle(size: 22, height: 60))
                .accessibilityLabel("Pause")
            // The same tag as a card's price: this is what pays it.
            HStack(spacing: 5) {
                Image(systemName: "bolt.fill").font(.system(size: 21, weight: .bold))
                Text("\(energy)")
                    .font(Look.logo(34))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.spring(duration: 0.25, bounce: 0), value: energy)
            }
            .foregroundStyle(Menu.ink)
            .frame(width: 108, height: 60)
            .background { (energy >= 10 ? Color.white : Look.cyan).clipShape(Cut(corner: 15)) }
            EnergyBar(energy: game.energyShown).frame(width: 330, height: 34)
            if game.overtime { Text("2x").font(Look.logo(24)).foregroundStyle(Look.gold).accessibilityHidden(true) }
            FlickGauge(charges: game.flickCharges, total: game.maxFlickCharges, refill: game.flickRefill, jammed: game.handJammed)
                .padding(.leading, 10)
        }
        .padding(12)
        .padding(.trailing, 10)
        .roomPanel(corner: 24)
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Energy \(energy) of 10. Flicks \(game.flickCharges)")
    }
}

/// Ten points, the next one filling up. All white when there's no room for more.
struct EnergyBar: View {
    let energy: Double

    var body: some View {
        HStack(spacing: 3) { ForEach(0..<10, id: \.self) { point($0) } }
    }

    private func point(_ i: Int) -> some View {
        let fill = min(max(energy - Double(i), 0), 1)
        return GeometryReader { space in
            ZStack(alignment: .leading) {
                Color.white.opacity(0.12)
                (energy >= 10 ? Color.white : Look.cyan).opacity(fill >= 1 ? 1 : 0.5)
                    .frame(width: space.size.width * fill)
            }
            .clipShape(Cut(corner: 7))
        }
    }
}

/// Flicks ready; the next one fills up from below. With a crawler on your hand, what to do about it.
struct FlickGauge: View {
    let charges: Int
    let total: Int
    let refill: Double
    let jammed: Bool

    var body: some View {
        if jammed {
            Text("Shake it off!")
                .font(Look.font(22, .bold))
                .foregroundStyle(Color(red: 0.12, green: 0.01, blue: 0.02))
                .padding(.horizontal, 18)
                .frame(height: 46)
                .background { Look.red.clipShape(Cut(corner: 11)) }
        } else {
            HStack(spacing: 5) {
                Image(systemName: "hand.point.up.left.fill")
                    .font(.system(size: 25, weight: .semibold))
                    .foregroundStyle(charges > 0 ? Color.white : Color.white.opacity(0.4))
                    .padding(.trailing, 5)
                ForEach(0..<total, id: \.self) { flick($0) }
            }
            .animation(.spring(duration: 0.3, bounce: 0.3), value: charges)
        }
    }

    private func flick(_ i: Int) -> some View {
        ZStack(alignment: .bottom) {
            Color.white.opacity(0.14)
            Color.white.opacity(i < charges ? 1 : 0.5)
                .frame(height: 34 * (i < charges ? 1 : i == charges ? refill : 0))
        }
        .frame(width: 24, height: 34)
        .clipShape(Cut(corner: 7))
    }
}

/// A card on your tray, lying on its plate (`Models.card`): the deck screen's face with bigger type. What you can't pay for
/// yet is in the shade, and comes out of it one point of energy at a time.
struct TrayCard: View {
    let game: GameController
    /// Nil: the one that's next.
    let slot: Int?

    static let width = CGFloat(Models.cardSize.x * GameController.cardDetail) * 1360
    static let height = CGFloat(Models.cardSize.y * GameController.cardDetail) * 1360

    var body: some View {
        if let card = slot == nil ? game.nextCard : game.hand[slot!] {
            let short = slot == nil ? 0 : Double(max(0, card.cost - game.energyWhole)) / Double(card.cost)
            CardFace(card: card, level: game.progress.level(of: card), picked: slot != nil && game.activeSlot == slot, type: 1.3, short: short,
                     width: Self.width, height: Self.height)
                .overlay(alignment: .topTrailing) {
                    if slot == nil {
                        Text("NEXT").font(Look.font(24, .bold)).foregroundStyle(.white).padding(.top, 10).padding(.trailing, 12)
                    }
                }
                .animation(.easeOut(duration: 0.3), value: short)
                .allowsHitTesting(false)
        }
    }
}

// MARK: - Room Lab

/// The Room Lab's buttons: call in anything the room can do.
struct LabPanel: View {
    let game: GameController

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("ROOM LAB").font(Look.logo(30)).foregroundStyle(.white)
            Text("Call something in, then practise on it.").font(Look.font(18)).foregroundStyle(Menu.soft).padding(.top, 4)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                Button("Robots") { game.labRobots() }
                Button("Crawlers") { game.labCrawlers() }
                Button("Wall breach") { game.labBreach() }
                Button("Sniper") { game.labSniper() }
                Button("Drop pod") { game.labPod() }
                Button("Boss") { game.labBoss() }
            }
            .buttonStyle(MenuButtonStyle(size: 19, height: 60, wide: true))
            .padding(.top, 18)
            Button("REFILL EVERYTHING") { game.labRefill() }
                .buttonStyle(MenuButtonStyle(kind: .main, size: 18, height: 60, wide: true))
                .padding(.top, 10)
            VStack(spacing: 4) {
                Toggle("They fight back", isOn: Binding(get: { game.labAI }, set: { game.setLabAI($0) })).frame(minHeight: 60)
                Toggle("Fallen robots climb back", isOn: Binding(get: { game.labClimbBack }, set: { game.labClimbBack = $0 })).frame(minHeight: 60)
            }
            .font(Look.font(19))
            .tint(Look.cyan)
            .padding(.top, 12)
        }
        .padding(28)
        .frame(width: 440)
        .roomPanel(corner: 28)
    }
}
