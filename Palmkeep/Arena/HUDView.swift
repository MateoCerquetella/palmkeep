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

    /// A tone's shades from the top of a big word to its foot, as if it were cast.
    static func metal(_ t: Popup.Tone) -> [Color] {
        switch t {
        case .gold: return [Color(red: 1, green: 0.96, blue: 0.78), gold, Color(red: 0.9, green: 0.5, blue: 0.12)]
        case .red: return [Color(red: 1, green: 0.72, blue: 0.68), red, Color(red: 0.72, green: 0.1, blue: 0.16)]
        case .white: return [.white, Color(red: 0.66, green: 0.72, blue: 0.84)]
        default: return [.white, tone(t)]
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

    // Type: Chakra Petch (squared, techno) for everything you read or count, Orbitron (wide, all-caps display) for titles.
    // Both SIL OFL, in Resources/Fonts.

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
    /// Every number you count with. Pair with `.monospacedDigit()` where it runs.
    static func digits(_ size: CGFloat) -> Font { font(size, .bold) }
    /// The logo and the biggest headings: Orbitron Black.
    static func logo(_ size: CGFloat) -> Font { .custom("Orbitron-Black", fixedSize: size) }
    /// A heading that may have a number in it. Orbitron's zero reads as a crossed-out box, so the number is Chakra Petch.
    static func title(_ text: String, _ size: CGFloat) -> Text {
        var runs: [(text: String, number: Bool)] = []
        for c in text {
            if runs.last?.number == c.isNumber { runs[runs.count - 1].text.append(c) } else { runs.append((String(c), c.isNumber)) }
        }
        return runs.reduce(Text("")) { $0 + Text($1.text).font($1.number ? digits(size) : logo(size)) }
    }

    /// Panels in: a small settle. Out: quick.
    static let panelIn = Animation.spring(duration: 0.35, bounce: 0.15)
    static let panelOut = Animation.easeOut(duration: 0.2)
}

extension String {
    /// Some game strings still arrive in capitals ("TOWER DOWN"): show those in sentence case.
    /// Whatever the string, it starts with a capital.
    var sentenceCased: String {
        var s = self
        if contains(where: { $0.isLetter }), !contains(where: { $0.isLowercase }) {
            s = lowercased()
            for (word, keep) in [("emp", "EMP"), ("zero-g", "Zero-G"), ("ai", "AI"), ("overlord", "Overlord"), ("foreman", "Foreman"), ("architect", "Architect"),
                                ("gauntlet", "Gauntlet")] {
                s = s.replacingOccurrences(of: "\\b\(word)\\b", with: keep, options: .regularExpression)
            }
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

    var body: some View {
        content(Look.tone(popup.tone))
            .scaleEffect(shown ? 1 : popup.style == .headline || popup.style == .banner ? 1.7 : 0.85)
            .opacity(shown && !popup.leaving ? 1 : 0)
            .animation(Look.panelOut, value: popup.leaving)
            .onAppear { withAnimation(.spring(duration: 0.35, bounce: popup.style == .banner ? 0.3 : 0.2)) { shown = true } }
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
                Look.title(popup.text.uppercased(), popup.text.count < 3 ? 132 : 96)
                    .foregroundStyle(LinearGradient(colors: Look.metal(popup.tone), startPoint: .top, endPoint: .bottom))
                if let detail = popup.detail {
                    Text(detail.sentenceCased).font(Look.font(30, .semibold)).foregroundStyle(.white)
                }
            }
            .lineLimit(1)
            .shadow(color: .black.opacity(0.5), radius: 8, y: 3)
            .fixedSize()
        case .headline:
            VStack(spacing: 0) {
                Look.title(popup.text.uppercased(), popup.text.count > 15 ? 72 : popup.text.count > 11 ? 92 : 118)
                    .foregroundStyle(LinearGradient(colors: Look.metal(popup.tone), startPoint: .top, endPoint: .bottom))
                    .shadow(color: .black.opacity(0.55), radius: 9, y: 4)
                if let detail = popup.detail {
                    // (An arena's rule is a whole sentence: no wider than its name.)
                    Text(detail.sentenceCased).font(Look.font(detail.count > 36 ? 27 : 34, .semibold)).foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.6), radius: 6, y: 2)
                }
            }
            .lineLimit(1)
            .padding(.horizontal, 90)
            .padding(.vertical, 26)
            .background { EllipticalGradient(colors: [.black.opacity(0.5), .black.opacity(0)], endRadiusFraction: 0.5) }
            .fixedSize()
        case .hint:
            VStack(spacing: 10) {
                if let lesson = popup.lesson { LessonLoop(lesson: lesson).clipShape(Cut(corner: 12)) }
                VStack(spacing: 3) {
                    Text(popup.text.sentenceCased).font(Look.font(28, .bold)).foregroundStyle(color)
                    if let detail = popup.detail {
                        Text(detail.sentenceCased).font(Look.font(19, .medium)).foregroundStyle(.white.opacity(0.9))
                            .multilineTextAlignment(.center)
                    }
                }
                // Under a film it's no wider than the film.
                .frame(width: popup.lesson == nil ? nil : 248)
                .padding(.horizontal, popup.lesson == nil ? 14 : 0)
                .padding(.bottom, 6)
            }
            .padding(8)
            .roomPanel(corner: 18)
            .fixedSize()
        }
    }
}

// MARK: - Scoreboard (floats over their base)

/// Your stars and your base, the clock, theirs. The boss and a live grid event join it only while they're there.
struct Scoreboard: View {
    let game: GameController

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                if let match = game.ball {
                    goals("You", match.you, color: Look.cyan)
                    middle(match.golden ? "Golden goal" : clock, line: match.golden ? "The next one wins" : "First to \(Tuning.ballGoals) goals")
                    goals(match.team.name, match.them, color: Look.red, mirrored: true)
                } else if let run = game.siege {
                    // Last Stand: the stars you still hold, one per building standing.
                    side("Still standing", stars: max(0, 3 - game.enemyStars), left: game.baseLeft.you, color: Look.cyan)
                    middle(run.rush ? clock : "Wave \(run.wave) of \(run.waves)", line: game.siegeLine)
                } else {
                    side("You", stars: game.starsShown, left: game.baseLeft.you, color: Look.cyan)
                    middle(clock, line: game.overtime ? "Overtime, double energy" : game.lab ? "Room Lab" : goal)
                    side("Them", stars: game.enemyStars, left: game.baseLeft.them, color: Look.red, mirrored: true)
                }
            }
            if let boss = game.bossUp { BossBar(boss: boss).transition(.opacity) }
            if let line = game.eventLine {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 20, weight: .bold))
                    Text(line.sentenceCased).font(Look.font(23, .bold)).lineLimit(1)
                }
                .foregroundStyle(Look.violet)
                .padding(.horizontal, 22)
                .frame(height: 48)
                .roomPanel(corner: 12)
                .transition(.opacity)
            }
            // Room for what a boss is up to, over its head.
            if game.bossUp != nil { Color.clear.frame(width: 1, height: 48) }
        }
        .fixedSize()
        .frame(height: CGFloat(GameController.scoreboardHeight), alignment: .bottom)
        .animation(.spring(duration: 0.45, bounce: 0.1), value: game.bossUp?.who)
        .animation(.spring(duration: 0.3, bounce: 0), value: game.eventLine == nil)
        .allowsHitTesting(false)
    }

    /// Its stars, and how much of its base is left: who's ahead, long before a tower falls.
    private func side(_ name: String, stars: Int, left: Double, color: Color, mirrored: Bool = false) -> some View {
        box(name, color: color, mirrored: mirrored) {
            Stars(count: stars, size: 30, off: Color.white.opacity(0.17), on: color).frame(height: 30)
            Meter(value: left, color: color).frame(width: 132, height: 10)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name): \(stars) of 3 stars, \(Int(left * 100)) percent of the base left")
    }

    /// Scrap Ball: its goals.
    private func goals(_ name: String, _ n: Int, color: Color, mirrored: Bool = false) -> some View {
        box(name, color: color, mirrored: mirrored) {
            Text("\(n)").font(Look.digits(64)).monospacedDigit().foregroundStyle(.white).frame(height: 46)
                .contentTransition(.numericText())
                .animation(.spring(duration: 0.4, bounce: 0.3), value: n)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name): \(n) of \(Tuning.ballGoals) goals")
    }

    private func box<Content: View>(_ name: String, color: Color, mirrored: Bool, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 6) {
            content()
            Text(name).font(Look.font(18, .semibold)).foregroundStyle(Color.white.opacity(0.85)).lineLimit(1).minimumScaleFactor(0.8).frame(height: 22)
        }
        .padding(.horizontal, 10)
        .frame(width: 172, height: 98)
        .background {
            ZStack {
                PanelFill()
                LinearGradient(colors: [color.opacity(0.36), color.opacity(0.04)], startPoint: mirrored ? .trailing : .leading,
                               endPoint: mirrored ? .leading : .trailing)
            }
            .clipShape(Cut(corner: 20, mirrored: mirrored))
        }
    }

    /// The clock (or the wave), and what you're after under it: the bonus goal, struck out once it's lost.
    private func middle(_ big: String, line: String) -> some View {
        let done = game.siege == nil && !game.overtime && game.challengeState == true
        let lost = game.siege == nil && !game.overtime && game.challengeState == false
        return VStack(spacing: 5) {
            Text(big)
                .font(Look.digits(big.count < 6 ? 66 : 46))
                .monospacedDigit()
                // As high as the digits, not their line: that would push the line under them onto the box's edge.
                .frame(height: 56)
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

    /// The bonus goal, said to be one: a count under the clock on its own reads like something you're running out of.
    private var goal: String { game.gauntlet == nil ? "Bonus: " + game.challengeLine.lowercased() : game.challengeLine.sentenceCased }

    private var clock: String {
        let s = game.secondsLeft
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }
}

/// The boss under way: who it is, and how much of it is left. The notch is where it goes into Overdrive.
struct BossBar: View {
    let boss: BossUp

    var body: some View {
        HStack(spacing: 14) {
            FoeChip(foe: boss.who.foe, size: 58)
            VStack(alignment: .leading, spacing: 8) {
                Text(boss.who.name).font(Look.font(21, .bold)).foregroundStyle(.white)
                Meter(value: boss.health, color: Look.red)
                    .overlay(alignment: .leading) {
                        Color.black.opacity(0.75).frame(width: 3).offset(x: 420 * CGFloat(Tuning.enrageAt) - 1.5)
                    }
                    .frame(width: 420, height: 14)
            }
        }
        .padding(9)
        .padding(.trailing, 14)
        .roomPanel(corner: 18)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(boss.who.name), \(Int(boss.health * 100)) percent left")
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

/// What you have to spend: energy for cards, flicks, and a slam of your fist.
struct TrayBar: View {
    let game: GameController

    var body: some View {
        let energy = game.energyWhole
        HStack(spacing: 12) {
            Button { game.pause() } label: { Image(systemName: "pause.fill") }
                .buttonStyle(MenuButtonStyle(size: 22, height: 60, square: true))
                .accessibilityLabel("Pause")
            // (Scrap Ball is played without cards.)
            if game.ball == nil {
                // The same tag as a card's price: this is what pays it.
                HStack(spacing: 5) {
                    Image(systemName: "bolt.fill").font(.system(size: 21, weight: .bold))
                    Text("\(energy)")
                        .font(Look.digits(38))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .animation(.spring(duration: 0.25, bounce: 0), value: energy)
                }
                .foregroundStyle(Menu.ink)
                .frame(width: 108, height: 60)
                .background { (energy >= 10 ? Color.white : Look.cyan).clipShape(Cut(corner: 15)) }
                EnergyBar(energy: game.energyShown).frame(width: 268, height: 34)
                if game.overtime { Text("2x").font(Look.digits(26)).foregroundStyle(Look.gold).accessibilityHidden(true) }
            }
            FlickGauge(charges: game.flickCharges, total: game.maxFlickCharges, refill: game.flickRefill, jammed: game.handJammed)
                .padding(.leading, 10)
            FistGauge(charge: game.fistCharge) { game.pinchFist() }.padding(.leading, 6)
        }
        .padding(12)
        .roomPanel(corner: 24)
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel((game.ball == nil ? "Energy \(energy) of 10. " : "") + "Flicks \(game.flickCharges)")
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

/// Flicks ready, in gold like the light between your fingers; the next one fills up from below. With a crawler on your hand they're
/// out of order, and red.
struct FlickGauge: View {
    let charges: Int
    let total: Int
    let refill: Double
    let jammed: Bool

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: jammed ? "hand.raised.slash.fill" : "hand.point.up.left.fill")
                .font(.system(size: 25, weight: .semibold))
                .foregroundStyle(jammed ? Look.red : charges > 0 ? Look.gold : Color.white.opacity(0.4))
                .frame(width: 34)
            ForEach(0..<total, id: \.self) { flick($0) }
        }
        .animation(.spring(duration: 0.3, bounce: 0.3), value: charges)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(jammed ? "Hand jammed. Shake it off" : "Flicks \(charges) of \(total)")
    }

    private func flick(_ i: Int) -> some View {
        ZStack(alignment: .bottom) {
            Color.white.opacity(0.14)
            (jammed ? Look.red : Look.gold).opacity(jammed ? 0.55 : i < charges ? 1 : 0.5)
                .frame(height: 34 * (i < charges ? 1 : i == charges ? refill : 0))
        }
        .frame(width: 24, height: 34)
        .clipShape(Cut(corner: 7))
    }
}

/// What the blows of your hands have put into your fist. Full, it's all gold, and a button for whoever has no table to hit.
struct FistGauge: View {
    let charge: Int
    let hit: () -> Void

    var body: some View {
        let share = min(Double(charge) / Double(Tuning.slamCost), 1), full = share >= 1
        Button(action: hit) {
            ZStack {
                Fist().fill(Color.white.opacity(full ? 0 : 0.2))
                Fist().fill(full ? Menu.ink : Look.gold)
                    .mask(alignment: .bottom) { Rectangle().frame(height: 46 * share) }
            }
            .frame(width: 46, height: 46)
            .frame(width: 66, height: 60)
            .background { (full ? Look.gold : Color.white.opacity(0.1)).clipShape(Cut(corner: 15)) }
            .contentShape(Cut(corner: 15))
            .contentShape(.hoverEffect, Cut(corner: 15))
            .hoverEffect()
        }
        .buttonStyle(.plain)
        .scaleEffect(full ? 1.06 : 1)
        .animation(.spring(duration: 0.45, bounce: 0.55), value: charge)
        .accessibilityLabel(full ? "Fist charged. Slam the table" : "Fist, charged \(charge) of \(Tuning.slamCost)")
    }
}

/// Cut like everything else here: four fingers, the thumb across them, and the back of the hand.
struct Fist: Shape {
    private static let parts: [[SIMD2<Double>]] = [
        [SIMD2(0.08, 0.185), SIMD2(0.135, 0.13), SIMD2(0.215, 0.13), SIMD2(0.27, 0.185), SIMD2(0.27, 0.46), SIMD2(0.08, 0.46)],
        [SIMD2(0.295, 0.115), SIMD2(0.35, 0.06), SIMD2(0.43, 0.06), SIMD2(0.485, 0.115), SIMD2(0.485, 0.46), SIMD2(0.295, 0.46)],
        [SIMD2(0.51, 0.115), SIMD2(0.565, 0.06), SIMD2(0.645, 0.06), SIMD2(0.7, 0.115), SIMD2(0.7, 0.46), SIMD2(0.51, 0.46)],
        [SIMD2(0.725, 0.185), SIMD2(0.78, 0.13), SIMD2(0.86, 0.13), SIMD2(0.915, 0.185), SIMD2(0.915, 0.46), SIMD2(0.725, 0.46)],
        [SIMD2(0.08, 0.56), SIMD2(0.14, 0.5), SIMD2(0.66, 0.5), SIMD2(0.66, 0.64), SIMD2(0.6, 0.7), SIMD2(0.14, 0.7), SIMD2(0.08, 0.64)],
        [SIMD2(0.7, 0.5), SIMD2(0.915, 0.5), SIMD2(0.915, 0.74), SIMD2(0.79, 0.95), SIMD2(0.24, 0.95), SIMD2(0.13, 0.79), SIMD2(0.13, 0.745),
         SIMD2(0.66, 0.745), SIMD2(0.7, 0.705)],
    ]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for part in Self.parts {
            path.addLines(part.map { CGPoint(x: rect.minX + $0.x * rect.width, y: rect.minY + $0.y * rect.height) })
            path.closeSubpath()
        }
        return path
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
            // The next one is a smaller card: its picture, a bigger price and the word.
            CardFace(card: card, level: game.progress.level(of: card), picked: slot != nil && game.activeSlot == slot, type: slot == nil ? 1.8 : 1.3,
                     short: short, caption: slot == nil ? "NEXT" : nil, width: Self.width, height: Self.height)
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
            Text("Call something in, then practice on it.").font(Look.font(18)).foregroundStyle(Menu.soft).padding(.top, 4)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                Button("Robots") { game.labRobots() }
                Button("Crawlers") { game.labCrawlers() }
                Button("Wall breach") { game.labBreach() }
                Button("Sniper") { game.labSniper() }
                Button("Drop pod") { game.labPod() }
                Button("Boss: \(game.labNextBoss.artName)") { game.labBoss() }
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
