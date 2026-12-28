import SwiftUI

// The in-world UI: every piece is a small SwiftUI view in a RealityView attachment, so text is
// real, crisp type. 1 m is about 1360 points; the far panels sit about a metre from your eyes.
// One quiet look: dark plates with a hairline edge, SF Pro, sentence case, colour only where it
// means something (cyan is yours, red is theirs, gold is a reward).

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
    /// The plate behind every in-world panel (#0E1116).
    static let plate = Color(red: 0.055, green: 0.067, blue: 0.086)
    static let secondary = Color.white.opacity(0.6)
    static let tertiary = Color.white.opacity(0.4)
    static let fill = Color.white.opacity(0.07)
    static let hairline = Color.white.opacity(0.1)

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

// MARK: - Plates and buttons

/// The frame every in-world panel shares: a solid dark plate with a 1 pt inner edge.
/// Solid on purpose: glass would blur the board behind it, and even 90% let the room show
/// through the scoreboard over their end.
struct Plate: ViewModifier {
    var radius: CGFloat = 24

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(Look.plate, in: shape)
            .overlay(shape.strokeBorder(Look.hairline, lineWidth: 1))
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
    func plate(radius: CGFloat = 24) -> some View { modifier(Plate(radius: radius)) }
    func panelEntrance() -> some View { modifier(PanelEntrance()) }
}

/// In-world buttons: a filled capsule (primary), a quiet capsule (secondary) or a 60 pt circle
/// (icon). Every one is at least 60 pt tall, the visionOS hit target.
struct HUDButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, icon }
    var kind: Kind = .secondary
    var tint: Color = Look.cyan
    /// Fill the width it's given (a grid of buttons) instead of hugging the label.
    var wide = false

    func makeBody(configuration: Configuration) -> some View {
        HUDButtonBody(label: configuration.label, pressed: configuration.isPressed, kind: kind, tint: tint, wide: wide)
    }
}

private struct HUDButtonBody: View {
    let label: ButtonStyleConfiguration.Label
    let pressed: Bool
    let kind: HUDButtonStyle.Kind
    let tint: Color
    let wide: Bool
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Group {
            if kind == .icon {
                label
                    .font(Look.font(24, .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 60, height: 60)
                    .background(Color.white.opacity(0.12), in: Circle())
                    .contentShape(.hoverEffect, Circle())
            } else if wide {
                styled(label.frame(maxWidth: .infinity, minHeight: 60))
            } else {
                styled(label.fixedSize().frame(minHeight: 60))
            }
        }
        .opacity(enabled ? 1 : 0.4)
        .scaleEffect(pressed ? 0.96 : 1)
        .animation(.spring(duration: 0.2, bounce: 0.2), value: pressed)
        .hoverEffect()
    }

    private func styled(_ content: some View) -> some View {
        let primary = kind == .primary
        return content
            .font(Look.font(primary ? 22 : 20, .semibold))
            .lineLimit(1)
            .foregroundStyle(primary ? Look.plate : Color.white)
            .padding(.horizontal, primary ? 32 : 24)
            .background(primary ? tint : Color.white.opacity(0.12), in: Capsule())
            .contentShape(.hoverEffect, Capsule())
    }
}

extension ButtonStyle where Self == HUDButtonStyle {
    static func hud(_ kind: HUDButtonStyle.Kind = .secondary, tint: Color = Look.cyan, wide: Bool = false) -> HUDButtonStyle {
        HUDButtonStyle(kind: kind, tint: tint, wide: wide)
    }
}

/// A grouped list inside a panel: rows on a slightly lighter card, hairlines between them.
struct InfoRow<Value: View>: View {
    let symbol: String
    let label: String
    var tint: Color = Look.secondary
    let value: Value

    init(symbol: String, label: String, tint: Color = Look.secondary, @ViewBuilder value: () -> Value) {
        self.symbol = symbol
        self.label = label
        self.tint = tint
        self.value = value()
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(Look.font(18, .semibold))
                .foregroundStyle(tint)
                .frame(width: 26)
            Text(label)
                .font(Look.font(18))
                .foregroundStyle(Look.secondary)
                .lineLimit(1)
                .fixedSize()
            Spacer(minLength: 12)
            value
        }
        .padding(.horizontal, 18)
        .frame(minHeight: 48)
    }
}

/// A hairline between grouped rows.
struct RowDivider: View {
    /// Lines up with the row's text, past its icon.
    var inset: CGFloat = 56

    var body: some View {
        Rectangle().fill(Look.hairline).frame(height: 1).padding(.leading, inset)
    }
}

extension View {
    /// The lighter card a group of rows sits on.
    func rowGroup() -> some View {
        self.background(Look.fill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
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
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .plate(radius: 20)
            .fixedSize()
        case .banner:
            VStack(spacing: 4) {
                Text(popup.text.sentenceCased)
                    .font(Look.digits(88))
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
            .padding(.horizontal, 28)
            .padding(.vertical, 18)
            .plate(radius: 24)
            .fixedSize()
        }
    }
}

// MARK: - Scoreboard (floats over their base)

/// Your stars, the clock, their stars, and pause. The boss bar and a live grid event join it
/// only while they're happening.
struct Scoreboard: View {
    let game: GameController

    var body: some View {
        VStack(spacing: 14) {
            if let run = game.siege {
                siegeRow(run)
            } else {
                duelRow
            }
            if let boss = game.bossHealth {
                HStack(spacing: 12) {
                    Image(systemName: "crown.fill").font(Look.font(22, .semibold)).foregroundStyle(Look.red)
                    Text("Boss").font(Look.font(22, .semibold)).foregroundStyle(.white).lineLimit(1)
                    Meter(value: boss, color: Look.red).frame(width: 280, height: 12)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Boss health \(Int(boss * 100)) percent")
            }
            if let line = game.eventLine {
                Label(line.sentenceCased, systemImage: "exclamationmark.triangle.fill")
                    .font(Look.font(24, .semibold))
                    .foregroundStyle(Look.violet)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 16)
        .plate(radius: 32)
        .fixedSize()
    }

    /// A battle: your stars, the clock, their stars.
    private var duelRow: some View {
        HStack(spacing: 24) {
            SideStars(label: "You", count: game.playerStars, color: Look.cyan)
                .accessibilityLabel("You: \(game.playerStars) stars")
            VStack(spacing: 0) {
                Text(clock)
                    .font(Look.digits(64))
                    .monospacedDigit()
                    .contentTransition(.numericText(countsDown: true))
                    .foregroundStyle(.white)
                    .animation(.spring(duration: 0.3, bounce: 0), value: game.secondsLeft)
                Text(game.overtime ? "Overtime · 2× energy" : game.level.name)
                    .font(Look.font(24, .semibold))
                    .foregroundStyle(game.overtime ? Color.white : Look.secondary)
                    .lineLimit(1)
            }
            .frame(minWidth: 200)
            SideStars(label: "Them", count: game.enemyStars, color: Look.red)
                .accessibilityLabel("Them: \(game.enemyStars) stars")
            pauseButton
        }
    }

    /// Last Stand: the stars you still hold (one per building standing), the wave, what's left of it.
    private func siegeRow(_ run: SiegeRun) -> some View {
        HStack(spacing: 24) {
            SideStars(label: "Holding", count: max(0, 3 - game.enemyStars), color: Look.cyan)
                .accessibilityLabel("Holding \(max(0, 3 - game.enemyStars)) stars")
            VStack(spacing: 0) {
                Text("Wave \(run.wave)/\(Siege.waves)")
                    .font(Look.digits(56))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(.white)
                    .animation(.spring(duration: 0.3, bounce: 0), value: run.wave)
                Text(game.siegeLine)
                    .font(Look.font(24, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Look.secondary)
                    .lineLimit(1)
            }
            .frame(minWidth: 260)
            pauseButton
        }
    }

    private var pauseButton: some View {
        Button {
            if game.paused { game.resume() } else { game.pause() }
        } label: {
            Image(systemName: game.paused ? "play.fill" : "pause.fill")
        }
        .buttonStyle(.hud(.icon))
        .accessibilityLabel(game.paused ? "Resume" : "Pause")
    }

    private var clock: String {
        let s = game.secondsLeft
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }
}

/// One side's stars on the scoreboard, named underneath.
struct SideStars: View {
    let label: String
    let count: Int
    let color: Color

    var body: some View {
        VStack(spacing: 4) {
            StarRow(count: count, color: color, size: 30)
            Text(label).font(Look.font(15, .bold)).foregroundStyle(color.opacity(0.85)).lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
    }
}

struct StarRow: View {
    let count: Int
    let color: Color
    var size: CGFloat = 30

    var body: some View {
        HStack(spacing: size * 0.15) {
            ForEach(0..<3, id: \.self) { i in
                Image(systemName: "star.fill")
                    .font(Look.font(size, .bold))
                    // Empty slots keep a hint of the side's colour, so you can tell whose row it is.
                    .foregroundStyle(i < count ? color : color.opacity(0.22))
                    .scaleEffect(i < count ? 1 : 0.86)
            }
        }
        .animation(.spring(duration: 0.4, bounce: 0.35), value: count)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(count) stars")
    }
}

struct Meter: View {
    let value: Double
    let color: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.black.opacity(0.55))
                Capsule()
                    .fill(color)
                    .frame(width: max(0, geo.size.width * min(1, value)))
            }
        }
        .animation(.spring(duration: 0.3, bounce: 0), value: value)
    }
}

// MARK: - Tray (under your cards)

struct TrayBar: View {
    let game: GameController

    var body: some View {
        let energy = game.energyWhole
        HStack(spacing: 20) {
            // Pause within reach, on the tray in front of you (the scoreboard is across the board).
            Button {
                game.pause()
            } label: {
                Image(systemName: "pause.fill")
            }
            .buttonStyle(.hud(.icon))
            .accessibilityLabel("Pause")
            HStack(spacing: 6) {
                Image(systemName: "bolt.fill").font(Look.font(26, .semibold)).foregroundStyle(Look.cyan)
                Text("\(energy)")
                    .font(Look.digits(44))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(.white)
                    .frame(width: 56)
                    .animation(.spring(duration: 0.25, bounce: 0), value: energy)
            }
            EnergyBar(energy: game.energyShown)
                .frame(width: 320, height: 22)
            FlickGauge(charges: game.flickCharges, total: game.maxFlickCharges, refill: game.flickRefill)
        }
        .padding(.leading, 12)
        .padding(.trailing, 26)
        .padding(.vertical, 12)
        // Concentric with the 60 pt pause circle: 30 + 12.
        .plate(radius: 42)
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Energy \(energy) of 10. Flicks \(game.flickCharges)")
    }
}

struct EnergyBar: View {
    let energy: Double

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<10, id: \.self) { i in
                let fill = min(max(energy - Double(i), 0), 1)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.white.opacity(0.1))
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Look.cyan.opacity(fill >= 1 ? 1 : 0.45))
                            .frame(width: geo.size.width * fill)
                    }
                }
            }
        }
    }
}

/// Flicks ready, as dots. The next one refills as a ring around the first empty dot.
struct FlickGauge: View {
    let charges: Int
    var total = Tuning.flickCharges
    let refill: Double

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.point.up.left.fill")
                .font(Look.font(24, .semibold))
                .foregroundStyle(charges > 0 ? Color.white : Look.tertiary)
            ForEach(0..<total, id: \.self) { i in
                ZStack {
                    Circle().fill(i < charges ? Color.white : Color.white.opacity(0.14))
                    if i == charges && refill > 0 {
                        Circle().trim(from: 0, to: refill).stroke(Color.white.opacity(0.8), lineWidth: 3).rotationEffect(.degrees(-90))
                    }
                }
                .frame(width: 18, height: 18)
            }
        }
        .animation(.spring(duration: 0.3, bounce: 0.3), value: charges)
    }
}

/// The Room Lab's buttons: fire any room feature on demand.
struct LabPanel: View {
    let game: GameController

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Room Lab").font(Look.font(28, .bold)).foregroundStyle(.white)
                Text("Fire any room feature on demand.").font(Look.font(16)).foregroundStyle(Look.secondary)
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                Button("Breach", systemImage: "rectangle.split.3x3") { game.labBreach() }
                Button("Sniper", systemImage: "scope") { game.labSniper() }
                Button("Pod", systemImage: "arrow.down.to.line") { game.labPod() }
                Button("Boss pod", systemImage: "crown.fill") { game.labBoss() }
                Button("Robots", systemImage: "figure.walk") { game.labRobots() }
                Button("Crawlers", systemImage: "ant.fill") { game.labCrawlers() }
                Button("Refill", systemImage: "bolt.fill") { game.labRefill() }
            }
            .buttonStyle(.hud(.secondary, wide: true))
            VStack(spacing: 0) {
                Toggle("Rogue AI plays", isOn: Binding(get: { game.labAI }, set: { game.setLabAI($0) }))
                    .padding(.horizontal, 18).frame(minHeight: 60)
                RowDivider(inset: 18)
                Toggle("Fallen robots climb back", isOn: Binding(get: { game.labClimbBack }, set: { game.labClimbBack = $0 }))
                    .padding(.horizontal, 18).frame(minHeight: 60)
            }
            .font(Look.font(18))
            .tint(Look.cyan)
            .rowGroup()
            Text("Flick the robots off the edge to see the floor.")
                .font(Look.font(15)).foregroundStyle(Look.secondary)
        }
        .padding(24)
        .frame(width: 440)
        .plate(radius: 32)
    }
}

/// Lies on a card's face: the cost at the top, the name along the bottom.
struct CardLabel: View {
    let game: GameController
    let slot: Int

    var body: some View {
        if let card = game.hand[slot] {
            let affordable = game.energyWhole >= card.cost
            let level = game.progress.level(of: card)
            VStack(spacing: 0) {
                HStack(alignment: .top) {
                    Text("\(card.cost)")
                        .font(Look.digits(24))
                        .monospacedDigit()
                        .foregroundStyle(affordable ? Look.plate : Color.white.opacity(0.75))
                        .frame(width: 34, height: 34)
                        .background(affordable ? Look.cyan : Color.white.opacity(0.2), in: Circle())
                        .animation(.easeOut(duration: 0.2), value: affordable)
                    Spacer(minLength: 0)
                    if level > 1 {
                        // Gold once the card's mod is on.
                        let modded = level >= CardKind.modLevel
                        Text("Lv\(level)")
                            .font(Look.font(13, .heavy))
                            .foregroundStyle(modded ? Look.plate : .white)
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(modded ? Look.gold : Look.plate.opacity(0.8), in: Capsule())
                            .accessibilityLabel(modded ? "Level \(level), mod on" : "Level \(level)")
                    }
                }
                Spacer(minLength: 0)
                Text(card.title())
                    .font(Look.font(15, .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 3)
                    .frame(maxWidth: .infinity)
                    .background(Look.plate.opacity(0.8), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    // The rarity, as a thin line under the name.
                    .overlay(alignment: .bottom) {
                        Capsule().fill(Look.rarity(card)).frame(height: 2).padding(.horizontal, 10)
                    }
            }
            .padding(5)
            .frame(width: 72, height: 94)
            .allowsHitTesting(false)
        }
    }
}

// MARK: - The middle panel: brief, results, pause

struct CenterPanel: View {
    let game: GameController
    /// Closes the battle and opens the launcher on the level grid.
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

/// "Boss", as a small red tag.
struct BossTag: View {
    var body: some View {
        Label("Boss", systemImage: "crown.fill")
            .font(Look.font(16, .bold))
            .foregroundStyle(Look.red)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Look.red.opacity(0.16), in: Capsule())
    }
}

struct BriefView: View {
    let game: GameController

    var body: some View {
        let level = game.level
        let run = game.gauntlet
        VStack(spacing: 18) {
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    if level.isBoss { BossTag() }
                    Text(eyebrow(level, run)).font(Look.font(18, .semibold)).foregroundStyle(Look.secondary)
                }
                Text(level.name).font(Look.font(34, .bold)).foregroundStyle(.white)
                // A Gauntlet round's brief is its protocol, which has its own row below.
                if run?.twist == nil {
                    Text(level.brief)
                        .font(Look.font(18))
                        .foregroundStyle(Look.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            VStack(spacing: 0) {
                InfoRow(symbol: "map.fill", label: "Map") {
                    HStack(spacing: 8) {
                        Text(game.mapLayout.name.sentenceCased).font(Look.font(18, .semibold)).foregroundStyle(.white)
                        if let note = game.mapLayout.note {
                            Text(note).font(Look.font(16)).foregroundStyle(Look.secondary)
                        }
                    }
                }
                if let run {
                    RowDivider()
                    TwistRow(twist: run.twist)
                    if !run.augments.isEmpty {
                        RowDivider()
                        InfoRow(symbol: "cpu.fill", label: "Augments") { AugmentRow(run: run) }
                    }
                } else if game.siege != nil {
                    RowDivider()
                    InfoRow(symbol: "flag.checkered", label: "Waves", tint: Look.gold) {
                        HStack(spacing: 8) {
                            Text("\(Siege.waves)").font(Look.font(18, .semibold)).monospacedDigit().foregroundStyle(.white)
                            Text("Warlords on 4 and \(Siege.waves) · +\(Int(Siege.waveBonus)) energy a wave held")
                                .font(Look.font(16)).foregroundStyle(Look.secondary)
                        }
                        .lineLimit(1)
                    }
                } else {
                    RowDivider()
                    BonusLine(game: game, level: level)
                    let hazards = GridEvent.pool(for: level)
                    if !hazards.isEmpty {
                        RowDivider()
                        InfoRow(symbol: "bolt.trianglebadge.exclamationmark.fill", label: "Grid events", tint: Look.gold) {
                            // The newest kind by name (marked if it's new here), the rest as a count.
                            let newest = hazards.max { ($0.firstLevel ?? 0) < ($1.firstLevel ?? 0) }!
                            HStack(spacing: 8) {
                                Text(newest.label).font(Look.font(18, .semibold)).foregroundStyle(.white)
                                if newest.firstLevel == level.id {
                                    Text("New").font(Look.font(14, .bold)).foregroundStyle(Look.gold)
                                        .padding(.horizontal, 7).padding(.vertical, 2)
                                        .background(Look.gold.opacity(0.18), in: Capsule())
                                }
                                Text((hazards.count > 1 ? "+\(hazards.count - 1) more · " : "") + "every \(Int(GridEvent.gap(for: level))) s")
                                    .font(Look.font(16)).foregroundStyle(Look.secondary)
                            }
                            .lineLimit(1)
                        }
                    }
                }
                RowDivider()
                InfoRow(symbol: "dial.medium.fill", label: "Difficulty", tint: Look.secondary) {
                    DifficultyPicker(game: game)
                }
                RowDivider()
                InfoRow(symbol: "hand.raised.fill", label: "Grip", tint: Look.secondary) {
                    HStack(spacing: 10) {
                        Text(Level.gripName(game.grip))
                            .font(Look.font(18, .semibold))
                            .foregroundStyle(.white)
                        Text(game.grip < 0.99 ? "\(Int(((1 - game.grip) * 100).rounded()))% lighter to flick"
                             : game.grip < 1.01 ? "Flicks at full strength" : "\(Int(((game.grip - 1) * 100).rounded()))% heavier to flick")
                            .font(Look.font(15))
                            .foregroundStyle(Look.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                RowDivider()
                InfoRow(symbol: "exclamationmark.shield.fill", label: "They bring", tint: Look.red) {
                    HStack(spacing: 6) {
                        ForEach(level.enemyDeck) { card in
                            Group {
                                if let portrait = Portrait.image(card) {
                                    Image(uiImage: portrait).resizable().scaledToFit().padding(2)
                                } else {
                                    Image(systemName: card.symbol)
                                        .font(Look.font(15, .semibold))
                                        .foregroundStyle(Look.red)
                                }
                            }
                            .frame(width: 40, height: 40)
                            .background(Look.red.opacity(0.14), in: Circle())
                            .accessibilityLabel(card.title(for: .enemy))
                        }
                    }
                }
                RowDivider()
                if game.siege != nil {
                    InfoRow(symbol: "trophy.fill", label: "Best", tint: Look.gold) {
                        Text(game.progress.siegeBest >= Siege.waves ? "All \(Siege.waves) waves held" : waves(game.progress.siegeBest) + " held")
                            .font(Look.font(18, .semibold)).monospacedDigit().foregroundStyle(.white)
                    }
                } else if let run {
                    InfoRow(symbol: "trophy.fill", label: run.daily != nil ? "Today's best" : "Best run", tint: Look.gold) {
                        Text(rounds(run.daily.map { game.progress.dailyBest(on: $0) } ?? game.progress.gauntletBest))
                            .font(Look.font(18, .semibold)).monospacedDigit().foregroundStyle(.white)
                    }
                } else {
                    InfoRow(symbol: "star.fill", label: "Best", tint: Look.gold) {
                        StarRow(count: game.progress.stars[level.id] ?? 0, color: Look.gold, size: 20)
                    }
                }
            }
            .padding(.vertical, 4)
            .rowGroup()
            Button {
                game.startBattle()
            } label: {
                Label("Fight", systemImage: "play.fill").frame(minWidth: 200)
            }
            .buttonStyle(.hud(.primary, tint: level.isBoss ? Look.red : Look.cyan))
            BoardControls(game: game)
        }
        .padding(28)
        .frame(width: 600)
        .plate(radius: 36)
        .panelEntrance()
    }

    private func eyebrow(_ level: Level, _ run: GauntletRun?) -> String {
        if game.siege != nil { return "Last Stand · \(Siege.waves) waves" }
        if let run { return (run.daily != nil ? "Daily run" : "Gauntlet") + " · Round \(run.round)" }
        return "\(level.districtName) · Level \(level.id)"
    }
}

func rounds(_ n: Int) -> String { n == 1 ? "1 round" : "\(n) rounds" }

/// The campaign level's bonus goal, on the brief.
struct BonusLine: View {
    let game: GameController
    let level: Level

    var body: some View {
        let done = game.progress.challenges.contains(level.id)
        InfoRow(symbol: done ? "checkmark.circle.fill" : level.challenge.symbol, label: "Bonus", tint: done ? Look.gold : Look.secondary) {
            HStack(spacing: 10) {
                Text(level.challenge.text)
                    .font(Look.font(18, .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(done ? "Done" : "+\(Challenge.reward)")
                    .font(Look.font(16, .bold))
                    .monospacedDigit()
                    .foregroundStyle(Look.gold)
            }
        }
    }
}

/// A Gauntlet round's rule twist: green when it helps you, violet when it doesn't.
struct TwistRow: View {
    let twist: GauntletProtocol?

    var body: some View {
        let color = twist.map { $0.helps ? Look.green : Look.violet } ?? Look.secondary
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: twist?.symbol ?? "flag.checkered")
                .font(Look.font(18, .semibold))
                .foregroundStyle(color)
                .frame(width: 26)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text("Protocol · " + (twist?.title.sentenceCased ?? "None"))
                    .font(Look.font(18, .semibold))
                    .foregroundStyle(color)
                if let twist {
                    Text(twist.text).font(Look.font(16)).foregroundStyle(Look.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }
}

/// Pick one of three: the Gauntlet's between-rounds draft.
struct AugmentDraft: View {
    let game: GameController
    let offer: [Augment]
    let run: GauntletRun

    var body: some View {
        VStack(spacing: 12) {
            Text("Pick an augment for round \(run.round + 1)")
                .font(Look.font(20, .semibold)).foregroundStyle(.white)
            HStack(spacing: 12) {
                ForEach(offer) { a in
                    Button {
                        game.pickAugment(a)
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: a.symbol)
                                .font(Look.font(28, .semibold))
                                .foregroundStyle(Look.green)
                                .frame(height: 36)
                            Text(a.title.sentenceCased)
                                .font(Look.font(18, .semibold)).foregroundStyle(.white)
                                .lineLimit(1).minimumScaleFactor(0.75)
                            Text(a.text)
                                .font(Look.font(15)).foregroundStyle(Look.secondary)
                                .multilineTextAlignment(.center).lineLimit(4).minimumScaleFactor(0.85)
                            Spacer(minLength: 0)
                            let held = run.count(a)
                            if held > 0 {
                                Text("Held ×\(held)").font(Look.font(14, .semibold)).foregroundStyle(Look.green)
                            }
                        }
                        .padding(14)
                        .frame(width: 172, height: 200)
                        .background(Look.fill, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Look.hairline, lineWidth: 1))
                        .contentShape(.hoverEffect, RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .hoverEffect()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(a.title.sentenceCased), \(a.text)")
                }
            }
        }
    }
}

/// The augments a run holds, as small chips.
struct AugmentRow: View {
    let run: GauntletRun

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Augment.allCases.filter { run.count($0) > 0 }) { a in
                HStack(spacing: 4) {
                    Image(systemName: a.symbol)
                    if run.count(a) > 1 { Text("×\(run.count(a))").font(Look.font(15, .semibold)) }
                }
                .font(Look.font(16, .semibold))
                .foregroundStyle(Look.green)
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(Look.green.opacity(0.14), in: Capsule())
                .accessibilityLabel(a.title.sentenceCased)
            }
        }
    }
}

/// Easy, Normal or Hard: how hard the Rogue AI plays.
struct DifficultyPicker: View {
    let game: GameController

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Difficulty.allCases) { level in segment(level) }
        }
        .padding(4)
        .background(Look.fill, in: Capsule())
    }

    private func segment(_ level: Difficulty) -> some View {
        let on = game.difficulty == level
        let tint = level == .easy ? Look.green : level == .hard ? Look.red : Look.cyan
        return Button {
            game.difficulty = level
            UISounds.play(.click, volume: 0.6)
        } label: {
            Text(level.title)
                .font(Look.font(16, .semibold))
                .foregroundStyle(on ? Look.plate : Color.white)
                .frame(minWidth: 84, minHeight: 36)
                .background(on ? tint : Color.clear, in: Capsule())
                .contentShape(.hoverEffect, Capsule())
                .hoverEffect()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(level.title + (on ? ", selected" : ""))
    }
}

/// Board, Lanes or None: how much of the board is drawn on your table.
struct BoardLookPicker: View {
    let game: GameController

    var body: some View {
        HStack(spacing: 4) {
            ForEach(BoardLook.allCases) { look in segment(look) }
        }
        .padding(4)
        .background(Look.fill, in: Capsule())
    }

    private func segment(_ look: BoardLook) -> some View {
        let on = game.boardLook == look
        return Button {
            game.boardLook = look
        } label: {
            Text(look.title)
                .font(Look.font(16, .semibold))
                .foregroundStyle(on ? Look.plate : Color.white)
                .frame(minWidth: 84, minHeight: 36)
                .background(on ? Look.cyan : Color.clear, in: Capsule())
                .contentShape(.hoverEffect, Capsule())
                .hoverEffect()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(look.title + (on ? ", selected" : ""))
    }
}

/// The board on your table, as buttons (its corners, bar and knob do the same by hand).
struct BoardControls: View {
    let game: GameController

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                if game.phase == .ready {
                    Button("Fit to table", systemImage: "arrow.up.left.and.arrow.down.right") { game.fitToTable() }
                        .buttonStyle(.hud(.secondary))
                }
                Button(game.boardFloats ? "Set it down" : "Float", systemImage: game.boardFloats ? "arrow.down.to.line" : "arrow.up.to.line") {
                    game.floatBoard(!game.boardFloats)
                }
                .buttonStyle(.hud(.secondary))
            }
            HStack(spacing: 14) {
                Button { game.turnBoard(by: 0.26) } label: { Image(systemName: "rotate.left") }
                    .buttonStyle(.hud(.icon))
                    .accessibilityLabel("Turn the board left")
                Button { game.setBoardSize(game.boardSize - 0.1) } label: { Image(systemName: "minus") }
                    .buttonStyle(.hud(.icon))
                    .accessibilityLabel("Smaller board")
                VStack(spacing: 0) {
                    Text("\(game.boardSpan.x) × \(game.boardSpan.y)")
                        .font(Look.font(22, .semibold)).monospacedDigit().foregroundStyle(.white)
                    Text("cm").font(Look.font(14)).foregroundStyle(Look.secondary)
                }
                .frame(width: 124)
                Button { game.setBoardSize(game.boardSize + 0.1) } label: { Image(systemName: "plus") }
                    .buttonStyle(.hud(.icon))
                    .accessibilityLabel("Bigger board")
                Button { game.turnBoard(by: -0.26) } label: { Image(systemName: "rotate.right") }
                    .buttonStyle(.hud(.icon))
                    .accessibilityLabel("Turn the board right")
            }
            Text("Or by hand: pinch a corner to match your table, or the board with both hands.")
                .font(Look.font(15))
                .foregroundStyle(Look.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct ResultsView: View {
    let game: GameController
    let result: BattleResult
    var quit: () -> Void
    @State private var shownStars = 0
    @State private var rowsIn = false

    var body: some View {
        let round = result.gauntletRound
        let rows = rewardRows
        // A campaign win: the 3D stars (GameController+Trophy) sit on the top edge, so leave them room.
        let trophy = round == nil && result.siegeWaves == nil && result.won
        VStack(spacing: 20) {
            VStack(spacing: 4) {
                Text(eyebrow).font(Look.font(18, .semibold)).foregroundStyle(Look.secondary)
                Text(result.won ? "Victory" : "Defeat")
                    .font(Look.digits(60))
                    .foregroundStyle(result.won ? Color.white : Look.red)
                if trophy {
                    Text(praise)
                        .font(Look.font(22, .semibold))
                        .foregroundStyle(Look.gold)
                        .opacity(rowsIn ? 1 : 0)
                        .animation(Look.panelIn.delay(0.9), value: rowsIn)
                }
            }
            if trophy {
                StarGoals(earned: shownStars)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(result.stars) of 3 stars")
            }
            if !rows.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                        if i > 0 { RowDivider() }
                        RewardRowView(row: row)
                            .opacity(rowsIn ? 1 : 0)
                            .offset(y: rowsIn ? 0 : 8)
                            .animation(Look.panelIn.delay(0.15 + 0.06 * Double(i)), value: rowsIn)
                    }
                }
                .padding(.vertical, 4)
                .rowGroup()
            }
            Text(stats)
                .font(Look.font(17))
                .foregroundStyle(Look.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if round != nil, result.won, let run = game.gauntlet {
                AugmentDraft(game: game, offer: run.offer, run: run)
            }
            buttons(round: round)
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 28)
        .padding(.top, trophy ? 52 : 28)
        .frame(width: 600)
        .plate(radius: 36)
        .panelEntrance()
        .onAppear { rowsIn = true }
        .task { await revealStars() }
    }

    private var eyebrow: String {
        if let held = result.siegeWaves {
            return result.won ? "Last Stand · All \(Siege.waves) waves held" : "Last Stand · \(waves(held)) held"
        }
        if let round = result.gauntletRound {
            return result.won ? "Round \(round) cleared" : "Run over · \(rounds(Gauntlet.cleared(round, won: false)))"
        }
        if game.lab { return "Room Lab" }
        return "\(game.level.districtName) · Level \(game.level.id)"
    }

    private var praise: String {
        switch result.stars {
        case 3: return "Flawless!"
        case 2: return "Well done!"
        default: return "You held on!"
        }
    }

    @ViewBuilder
    private func buttons(round: Int?) -> some View {
        HStack(spacing: 16) {
            if result.siegeWaves != nil {
                Button(result.won ? "Play again" : "Try again", systemImage: "arrow.counterclockwise") { game.startSiege() }
                    .buttonStyle(.hud(.primary))
            } else if round != nil {
                if !result.won {
                    Button(game.gauntlet?.daily != nil ? "Try again" : "New run", systemImage: "arrow.counterclockwise") {
                        game.startGauntlet(daily: game.gauntlet?.daily != nil)
                    }
                    .buttonStyle(.hud(.primary))
                }
            } else if !result.won {
                Button("Retry", systemImage: "arrow.counterclockwise") { game.retry() }
                    .buttonStyle(.hud(.primary))
            } else {
                if game.levelID < Campaign.levels.count {
                    Button("Next", systemImage: "chevron.right") { game.playNext() }
                        .buttonStyle(.hud(.primary))
                } else if game.progress.gauntletOpen {
                    Button("Gauntlet", systemImage: "infinity") { game.startGauntlet() }
                        .buttonStyle(.hud(.primary))
                }
                Button("Replay", systemImage: "arrow.counterclockwise") { game.retry() }
                    .buttonStyle(.hud(.secondary))
            }
            Button("Levels", systemImage: "square.grid.2x2") { quit() }
                .buttonStyle(.hud(.secondary))
                .accessibilityHint("Closes the battle and opens the level list")
        }
    }

    struct RewardRow {
        let symbol: String
        let title: String
        var value: String = ""
        var tint: Color = Look.gold
        var dim = false
    }

    /// What this battle earned: the bonus goal, scrap, a new card or mode, feats.
    private var rewardRows: [RewardRow] {
        var rows: [RewardRow] = []
        if result.gauntletRound == nil, result.siegeWaves == nil, result.won {
            let goal = game.level.challenge
            rows.append(RewardRow(symbol: result.challengeMet ? "checkmark.circle.fill" : "xmark.circle",
                                  title: "Bonus · " + goal.text,
                                  value: result.challengeNew ? "+\(Challenge.reward)" : (result.challengeMet ? "Done" : ""),
                                  tint: result.challengeMet ? Look.gold : Look.tertiary, dim: !result.challengeMet))
        }
        if result.scrap > 0 {
            rows.append(RewardRow(symbol: "gearshape.2.fill", title: "Scrap", value: "+\(result.scrap)"))
        }
        if let card = result.unlocked {
            rows.append(RewardRow(symbol: card.symbol, title: "New card · " + card.title(), value: "Unlocked", tint: Look.rarity(card)))
        }
        if result.gauntletOpened {
            rows.append(RewardRow(symbol: "infinity", title: "Gauntlet unlocked", value: "New mode"))
        }
        for f in result.feats.prefix(2) {
            rows.append(RewardRow(symbol: f.symbol, title: "Feat · " + f.title.sentenceCased, value: "+\(f.reward)"))
        }
        if result.feats.count > 2 {
            rows.append(RewardRow(symbol: "trophy.fill", title: "\(result.feats.count - 2) more feats",
                                  value: "+\(result.feats.dropFirst(2).map(\.reward).reduce(0, +))"))
        }
        // What the scrap can buy now: the next mod in reach, or how many upgrades are waiting.
        if !game.lab {
            if let card = game.modReady {
                rows.append(RewardRow(symbol: "bolt.shield.fill", title: "Mod ready · \(card.title()): \(card.mod.name)", value: "Upgrade"))
            } else if !game.upgradesReady.isEmpty {
                let n = game.upgradesReady.count
                rows.append(RewardRow(symbol: "arrow.up.circle.fill", title: n == 1 ? "1 upgrade ready" : "\(n) upgrades ready",
                                      value: "Deck", tint: Look.cyan))
            }
        }
        if result.siegeWaves != nil {
            let best = game.progress.siegeBest >= Siege.waves ? "All \(Siege.waves)" : waves(game.progress.siegeBest)
            rows.append(result.newBest
                        ? RewardRow(symbol: "trophy.fill", title: "New best", value: best)
                        : RewardRow(symbol: "trophy", title: "Best", value: best, tint: Look.secondary))
        }
        if result.gauntletRound != nil {
            rows.append(result.newBest
                        ? RewardRow(symbol: "trophy.fill", title: "New best run", value: rounds(game.progress.gauntletBest))
                        : RewardRow(symbol: "trophy", title: "Best run", value: rounds(game.progress.gauntletBest), tint: Look.secondary))
        }
        return rows
    }

    private var stats: String {
        var parts = [result.flicks == 1 ? "1 flick" : "\(result.flicks) flicks",
                     result.ringOuts == 1 ? "1 ring-out" : "\(result.ringOuts) ring-outs"]
        if result.rockKills > 0 { parts.append(result.rockKills == 1 ? "1 rock kill" : "\(result.rockKills) rock kills") }
        if result.bestCombo >= 2 { parts.append("best combo ×\(result.bestCombo)") }
        if result.elites > 0 { parts.append(result.elites == 1 ? "1 elite" : "\(result.elites) elites") }
        return parts.joined(separator: " · ")
    }

    /// The goals light up in step with the 3D stars landing (their chime plays there).
    private func revealStars() async {
        guard result.gauntletRound == nil, result.siegeWaves == nil, result.won else { return }
        try? await Task.sleep(for: .seconds(Double(GameController.trophyFirst)))
        for i in 0..<result.stars {
            if i > 0 { try? await Task.sleep(for: .seconds(Double(GameController.trophyGap))) }
            withAnimation(.spring(duration: 0.4, bounce: 0.35)) { shownStars = i + 1 }
        }
    }
}

/// The three stars' goals, side by side: each lights gold when its star lands.
struct StarGoals: View {
    let earned: Int
    static let goals = ["Win the battle", "Take both towers", "Destroy their core"]

    var body: some View {
        HStack(spacing: 10) {
            ForEach(0..<3, id: \.self) { i in
                let lit = i < earned
                VStack(spacing: 6) {
                    Image(systemName: lit ? "star.fill" : "star")
                        .font(Look.font(22, .bold))
                        .foregroundStyle(lit ? Look.gold : Look.tertiary)
                        .scaleEffect(lit ? 1 : 0.85)
                    Text(Self.goals[i])
                        .font(Look.font(15, .semibold))
                        .foregroundStyle(lit ? Color.white : Look.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(lit ? Look.gold.opacity(0.12) : Look.fill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(lit ? Look.gold.opacity(0.35) : Look.hairline, lineWidth: 1))
            }
        }
    }
}

struct RewardRowView: View {
    let row: ResultsView.RewardRow

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: row.symbol)
                .font(Look.font(18, .semibold))
                .foregroundStyle(row.tint)
                .frame(width: 26)
            Text(row.title)
                .font(Look.font(18, .semibold))
                .foregroundStyle(row.dim ? Look.secondary : Color.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 12)
            Text(row.value)
                .font(Look.font(18, .bold))
                .monospacedDigit()
                .foregroundStyle(row.tint)
        }
        .padding(.horizontal, 18)
        .frame(minHeight: 46)
        .accessibilityElement(children: .combine)
    }
}

struct PauseView: View {
    let game: GameController
    var quit: () -> Void

    var body: some View {
        VStack(spacing: 22) {
            Text("Paused").font(Look.font(34, .bold)).foregroundStyle(.white)
            Button {
                game.resume()
            } label: {
                Label("Resume", systemImage: "play.fill").frame(minWidth: 200)
            }
            .buttonStyle(.hud(.primary))
            HStack(spacing: 16) {
                Button("Restart", systemImage: "arrow.counterclockwise") { game.retry() }
                Button("Quit to levels", systemImage: "square.grid.2x2") { quit() }
                    .accessibilityHint("Closes the battle and opens the level list")
            }
            .buttonStyle(.hud(.secondary))
            Rectangle().fill(Look.hairline).frame(height: 1)
            BoardControls(game: game)
        }
        .padding(28)
        .frame(width: 520)
        .plate(radius: 36)
        .panelEntrance()
    }
}
