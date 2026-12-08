import SwiftUI

// The in-world UI: every piece is a small SwiftUI view in a RealityView attachment, so text is
// real, crisp type. Few words, big numbers, the game's colours. (1 m is about 1360 points.)

enum Look {
    static let cyan = Color(red: 0.20, green: 0.90, blue: 1.00)
    static let red = Color(red: 1.00, green: 0.30, blue: 0.38)
    static let gold = Color(red: 1.00, green: 0.82, blue: 0.32)
    static let magenta = Color(red: 1.00, green: 0.34, blue: 0.86)
    static let lime = Color(red: 0.60, green: 1.00, blue: 0.45)
    static let ink = Color(red: 0.04, green: 0.05, blue: 0.09)

    static func tone(_ t: Popup.Tone) -> Color {
        switch t {
        case .white: return .white
        case .cyan: return cyan
        case .red: return red
        case .gold: return gold
        case .magenta: return magenta
        case .lime: return lime
        }
    }

    static func rarity(_ card: CardKind) -> Color {
        switch card.rarity {
        case .common: return cyan
        case .rare: return lime
        case .epic: return magenta
        case .legendary: return gold
        }
    }

    // Chakra Petch (SIL OFL, Resources/Fonts): squared, cut-corner letters that read as machine HUD text.
    static func display(_ size: CGFloat) -> Font { .custom("ChakraPetch-Bold", size: size) }
    static func label(_ size: CGFloat) -> Font { .custom("ChakraPetch-SemiBold", size: size) }
    static func body(_ size: CGFloat) -> Font { .custom("ChakraPetch-Medium", size: size) }
}

/// A rectangle with its top-left and bottom-right corners cut at 45°: the frame of every panel,
/// tile, chip and button.
struct Chamfer: Shape {
    var cut: CGFloat = 14

    func path(in r: CGRect) -> Path {
        let c = min(cut, r.width / 2, r.height / 2)
        var p = Path()
        p.move(to: CGPoint(x: r.minX + c, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - c))
        p.addLine(to: CGPoint(x: r.maxX - c, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + c))
        p.closeSubpath()
        return p
    }
}

/// Buttons: a filled chamfered slab (prominent) or a neon outline (ghost), uppercase, with gaze highlight.
struct NeonButtonStyle: ButtonStyle {
    var tint: Color = Look.cyan
    var prominent = true
    var cut: CGFloat = 12

    func makeBody(configuration: Configuration) -> some View {
        NeonButtonBody(label: configuration.label, pressed: configuration.isPressed, tint: tint,
                       prominent: prominent, cut: cut)
    }
}

private struct NeonButtonBody: View {
    let label: ButtonStyleConfiguration.Label
    let pressed: Bool
    let tint: Color
    let prominent: Bool
    let cut: CGFloat
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let shape = Chamfer(cut: cut)
        label
            .font(Look.label(20))
            .textCase(.uppercase)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .foregroundStyle(prominent ? Look.ink : tint)
            .background(shape.fill(prominent ? tint : tint.opacity(0.1)))
            .overlay(shape.stroke(tint.opacity(prominent ? 1 : 0.75), lineWidth: 1.5))
            .shadow(color: tint.opacity(prominent && enabled ? 0.5 : 0), radius: 10)
            .opacity(enabled ? (pressed ? 0.75 : 1) : 0.35)
            .scaleEffect(pressed ? 0.97 : 1)
            .contentShape(.hoverEffect, shape)
            .hoverEffect()
    }
}

extension ButtonStyle where Self == NeonButtonStyle {
    static func neon(_ tint: Color = Look.cyan, prominent: Bool = true) -> NeonButtonStyle {
        NeonButtonStyle(tint: tint, prominent: prominent)
    }
    /// A square icon button (+, −, pause).
    static func neonIcon(_ tint: Color = .white) -> NeonButtonStyle { NeonButtonStyle(tint: tint, prominent: false, cut: 8) }
}

/// The game's name with a cyan/magenta split, like a signal slightly out of phase.
struct GlitchTitle: View {
    let text: String
    var size: CGFloat = 52

    var body: some View {
        ZStack {
            Text(text).font(Look.display(size)).tracking(size * 0.14).foregroundStyle(Look.magenta).offset(x: -2.5, y: 1)
            Text(text).font(Look.display(size)).tracking(size * 0.14).foregroundStyle(Look.cyan).offset(x: 2.5, y: -1)
            Text(text).font(Look.display(size)).tracking(size * 0.14).foregroundStyle(.white)
        }
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text.capitalized)
    }
}

/// Dark glass with a cut-corner neon edge: the frame every panel shares.
struct NeonPanel: ViewModifier {
    var accent: Color = Look.cyan
    var radius: CGFloat = 28

    func body(content: Content) -> some View {
        let shape = Chamfer(cut: radius * 0.7)
        content
            .background(Look.ink.opacity(0.93), in: shape)
            .overlay(shape.stroke(accent.opacity(0.75), lineWidth: 1.5))
            // A bright tab along the top edge, just past the cut corner: the panel's "label".
            .overlay(ZStack(alignment: .topLeading) {
                Color.clear
                Rectangle().fill(accent).frame(width: 64, height: 4).offset(x: radius * 0.7 + 10, y: -1.5)
            })
            .shadow(color: accent.opacity(0.35), radius: 18)
    }
}

extension View {
    func neonPanel(_ accent: Color = Look.cyan, radius: CGFloat = 28) -> some View {
        modifier(NeonPanel(accent: accent, radius: radius))
    }

    /// A dark outline and a coloured glow, so a word reads over any room.
    func outlined(_ glow: Color) -> some View {
        self
            .shadow(color: .black.opacity(0.9), radius: 0, x: 2, y: 2)
            .shadow(color: .black.opacity(0.9), radius: 0, x: -1, y: -1)
            .shadow(color: glow.opacity(0.8), radius: 10)
    }
}

// MARK: - Floating labels

struct PopupView: View {
    let popup: Popup
    @State private var shown = false
    @State private var gone = false

    var body: some View {
        let color = Look.tone(popup.tone)
        content(color)
            .scaleEffect(shown ? 1 : (popup.style == .banner ? 1.8 : 1.5))
            .opacity(gone ? 0 : (shown ? 1 : 0))
            .onAppear {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.55)) { shown = true }
                if popup.style != .hint {
                    let fade = max(0.1, Double(popup.life) - 0.35)
                    withAnimation(.easeIn(duration: 0.3).delay(fade)) { gone = true }
                }
            }
            .allowsHitTesting(false)
    }

    @ViewBuilder
    private func content(_ color: Color) -> some View {
        switch popup.style {
        case .damage:
            Text(popup.text)
                .font(Look.display(34))
                .monospacedDigit()
                .foregroundStyle(color)
                .outlined(color)
        case .callout:
            VStack(spacing: 0) {
                Text(popup.text).font(Look.display(44)).foregroundStyle(color).outlined(color)
                if let detail = popup.detail {
                    Text(detail).font(Look.display(30)).foregroundStyle(.white).outlined(color)
                }
            }
        case .banner:
            VStack(spacing: 2) {
                Text(popup.text)
                    .font(Look.display(110))
                    .tracking(4)
                    .foregroundStyle(LinearGradient(colors: [.white, color], startPoint: .top, endPoint: .bottom))
                    .outlined(color)
                if let detail = popup.detail {
                    Text(detail).font(Look.display(40)).tracking(3).foregroundStyle(color).outlined(color)
                }
            }
            .fixedSize()
        case .hint:
            VStack(spacing: 6) {
                Text(popup.text).font(Look.display(46)).tracking(2).foregroundStyle(color)
                if let detail = popup.detail {
                    Text(detail).font(Look.label(26)).foregroundStyle(.white.opacity(0.9))
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 16)
            .neonPanel(color, radius: 30)
            .fixedSize()
        }
    }
}

// MARK: - Scoreboard (floats over their base)

struct Scoreboard: View {
    let game: GameController
    var openMenu: () -> Void = {}

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 22) {
                StarRow(count: game.playerStars, color: Look.cyan)
                VStack(spacing: -4) {
                    Text(clock)
                        .font(Look.display(64))
                        .monospacedDigit()
                        .foregroundStyle(game.overtime ? Look.magenta : .white)
                    Text(game.overtime ? "OVERTIME · 2× ⚡" : game.level.name.uppercased())
                        .font(Look.label(18))
                        .tracking(2)
                        .foregroundStyle(game.overtime ? Look.magenta : .white.opacity(0.6))
                }
                .frame(minWidth: 190)
                StarRow(count: game.enemyStars, color: Look.red)
                Button {
                    if game.paused { game.resume() } else { game.pause() }
                } label: {
                    Image(systemName: game.paused ? "play.fill" : "pause.fill")
                        .font(.system(size: 26, weight: .bold))
                }
                .buttonStyle(.neonIcon())
                .accessibilityLabel(game.paused ? "Resume" : "Pause")
            }
            ChallengeChip(symbol: game.gauntlet?.symbol ?? game.level.challenge.symbol, text: game.challengeLine, state: game.challengeState)
            if let line = game.eventLine {
                Text("⚠ " + line)
                    .font(Look.display(20))
                    .tracking(2)
                    .foregroundStyle(Look.ink)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 4)
                    .background(Chamfer(cut: 6).fill(Look.magenta))
                    .shadow(color: Look.magenta.opacity(0.7), radius: 10)
            }
            if let boss = game.bossHealth {
                HStack(spacing: 10) {
                    Image(systemName: "crown.fill").foregroundStyle(Look.red)
                    Text(game.level.name.uppercased()).font(Look.label(18)).tracking(2).foregroundStyle(Look.red)
                    Meter(value: boss, color: Look.red).frame(width: 260, height: 12)
                }
            }
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 14)
        .neonPanel(game.overtime ? Look.magenta : Look.cyan)
        .fixedSize()
    }

    private var clock: String {
        let s = game.secondsLeft
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }
}

struct StarRow: View {
    let count: Int
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { i in
                Image(systemName: i < count ? "star.fill" : "star")
                    .font(.system(size: 30, weight: .black))
                    .foregroundStyle(i < count ? color : color.opacity(0.3))
                    .shadow(color: i < count ? color : .clear, radius: 8)
            }
        }
        .accessibilityLabel("\(count) stars")
    }
}

struct Meter: View {
    let value: Double
    let color: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Chamfer(cut: 5).fill(.black.opacity(0.6))
                Chamfer(cut: 5)
                    .fill(LinearGradient(colors: [color.opacity(0.75), color], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(0, geo.size.width * value))
                    .shadow(color: color.opacity(0.8), radius: 6)
            }
        }
    }
}

// MARK: - Tray (under your cards)

struct TrayBar: View {
    let game: GameController

    var body: some View {
        HStack(spacing: 18) {
            // Pause within reach, on the tray in front of you (the scoreboard is across the board).
            Button {
                game.pause()
            } label: {
                Image(systemName: "pause.fill").font(.system(size: 30, weight: .black))
            }
            .buttonStyle(.neonIcon())
            .accessibilityLabel("Pause")
            HStack(spacing: 6) {
                Image(systemName: "bolt.fill").font(.system(size: 30, weight: .black)).foregroundStyle(Look.magenta)
                Text("\(Int(game.energyShown))")
                    .font(Look.display(48))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .frame(width: 60)
            }
            EnergyBar(energy: game.energyShown)
                .frame(width: 330, height: 26)
            FlickGauge(charges: game.flickCharges, total: game.maxFlickCharges, refill: game.flickRefill)
            if game.liftUnlocked {
                LiftGauge(ready: game.liftReady, refill: game.liftRefill)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
        .neonPanel(Look.magenta, radius: 26)
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Energy \(Int(game.energyShown)) of 10. Flicks \(game.flickCharges)" + (game.liftReady ? ". Lift ready" : ""))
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
                        Chamfer(cut: 4).fill(.white.opacity(0.1))
                        Chamfer(cut: 4)
                            .fill(LinearGradient(colors: [Look.magenta, Color(red: 1, green: 0.55, blue: 0.95)], startPoint: .bottom, endPoint: .top))
                            .frame(width: geo.size.width * fill)
                            .opacity(fill >= 1 ? 1 : 0.55)
                            .shadow(color: fill >= 1 ? Look.magenta : .clear, radius: 5)
                    }
                }
            }
        }
    }
}

/// Three gold dots: flicks ready. The next one refills around the last dot.
struct FlickGauge: View {
    let charges: Int
    var total = Tuning.flickCharges
    let refill: Double

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "hand.point.up.left.fill")
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(charges > 0 ? Look.gold : .white.opacity(0.35))
            ForEach(0..<total, id: \.self) { i in
                ZStack {
                    Circle().fill(i < charges ? Look.gold : .white.opacity(0.12))
                    if i == charges && refill > 0 {
                        Circle().trim(from: 0, to: refill).stroke(Look.gold, lineWidth: 3).rotationEffect(.degrees(-90))
                    }
                }
                .frame(width: 18, height: 18)
                .shadow(color: i < charges ? Look.gold : .clear, radius: 5)
            }
        }
    }
}

/// The palm lift: an open hand, lit when it's ready, with a ring filling while it recharges.
struct LiftGauge: View {
    let ready: Bool
    let refill: Double

    var body: some View {
        ZStack {
            Circle().fill(ready ? Look.cyan.opacity(0.25) : .white.opacity(0.08))
            if !ready {
                Circle().trim(from: 0, to: refill).stroke(Look.cyan, lineWidth: 3).rotationEffect(.degrees(-90))
            }
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(ready ? Look.cyan : .white.opacity(0.35))
        }
        .frame(width: 40, height: 40)
        .shadow(color: ready ? Look.cyan : .clear, radius: 6)
    }
}

/// The Room Lab's buttons: fire any room feature on demand.
struct LabPanel: View {
    let game: GameController

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("ROOM LAB").font(Look.display(30)).tracking(4).foregroundStyle(Look.lime)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Button("Breach", systemImage: "rectangle.split.3x3") { game.labBreach() }
                        .buttonStyle(.neon(Look.magenta))
                    Button("Sniper", systemImage: "scope") { game.labSniper() }
                        .buttonStyle(.neon(Look.red))
                }
                HStack(spacing: 10) {
                    Button("Pod", systemImage: "arrow.down.to.line") { game.labPod() }
                        .buttonStyle(.neon(Look.red))
                    Button("Boss pod", systemImage: "crown.fill") { game.labBoss() }
                        .buttonStyle(.neon(Look.red))
                }
                HStack(spacing: 10) {
                    Button("Robots", systemImage: "ant.fill") { game.labRobots() }
                        .buttonStyle(.neon(Look.gold))
                    Button("Refill", systemImage: "bolt.fill") { game.labRefill() }
                        .buttonStyle(.neon(Look.cyan))
                }
            }
            Toggle("Rogue AI plays", isOn: Binding(get: { game.labAI }, set: { game.setLabAI($0) }))
                .font(Look.label(18))
            Toggle("Fallen robots climb back", isOn: Binding(get: { game.labClimbBack }, set: { game.labClimbBack = $0 }))
                .font(Look.label(18))
            Text("Robots: flick them off the edge to see the floor.\nLift: open palm up on your troops.")
                .font(Look.body(15)).foregroundStyle(.white.opacity(0.6))
        }
        .padding(22)
        .frame(width: 400)
        .neonPanel(Look.lime, radius: 26)
    }
}

/// Lies on a card's face: the cost in a gem at the top, the name along the bottom.
struct CardLabel: View {
    let game: GameController
    let slot: Int

    var body: some View {
        if let card = game.hand[slot] {
            let affordable = game.energyShown >= Double(card.cost) - 0.001
            VStack {
                HStack {
                    Text("\(card.cost)")
                        .font(Look.display(26))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Chamfer(cut: 9).fill(affordable ? Look.magenta : .gray))
                        .shadow(color: affordable ? Look.magenta : .clear, radius: 6)
                    Spacer()
                    if game.progress.level(of: card) > 1 {
                        Text("L\(game.progress.level(of: card))")
                            .font(Look.label(15))
                            .foregroundStyle(Look.gold)
                    }
                }
                Spacer()
                Text(card.title().uppercased())
                    .font(Look.label(14))
                    .tracking(0.5)
                    .foregroundStyle(Look.rarity(card))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .frame(maxWidth: .infinity)
                    .background(Chamfer(cut: 5).fill(.black.opacity(0.75)))
            }
            .padding(6)
            .frame(width: 72, height: 94)
            .allowsHitTesting(false)
        }
    }
}

// MARK: - Structure health

struct StructureBar: View {
    let game: GameController
    let index: Int

    var body: some View {
        let value = game.structureHealth[index]
        let color = index < 3 ? Look.cyan : Look.red
        Group {
            if value > 0 {
                Meter(value: value, color: color)
                    .frame(width: index % 3 == 1 ? 120 : 84, height: 12)
                    .overlay(Chamfer(cut: 5).stroke(.black.opacity(0.7), lineWidth: 1.5))
            } else {
                Image(systemName: "xmark.octagon.fill")
                    .font(.system(size: 22, weight: .black))
                    .foregroundStyle(color.opacity(0.7))
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - The middle panel: brief, results, pause

struct CenterPanel: View {
    let game: GameController
    var openMenu: () -> Void = {}

    var body: some View {
        Group {
            if game.phase == .results, let result = game.result {
                ResultsView(game: game, result: result, openMenu: openMenu)
            } else if game.paused {
                PauseView(game: game, openMenu: openMenu)
            } else if game.phase == .ready {
                BriefView(game: game, openMenu: openMenu)
            }
        }
        .fixedSize()
    }
}

/// The level's bonus goal as a pill: gold once met, struck through once it can't be.
struct ChallengeChip: View {
    let symbol: String
    let text: String
    let state: Bool?

    var body: some View {
        let color = state == true ? Look.gold : state == false ? Color.white.opacity(0.35) : Look.lime
        HStack(spacing: 8) {
            Image(systemName: state == true ? "checkmark.seal.fill" : state == false ? "xmark.circle" : symbol)
            Text("BONUS · " + text).strikethrough(state == false)
        }
        .font(Look.label(16))
        .tracking(1.5)
        .lineLimit(1)
        .foregroundStyle(color)
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
        .background(Chamfer(cut: 5).fill(color.opacity(0.14)))
        .overlay(Chamfer(cut: 5).stroke(color.opacity(0.5), lineWidth: 1))
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: state)
    }
}

struct BriefView: View {
    let game: GameController
    var openMenu: () -> Void

    var body: some View {
        let level = game.level
        let run = game.gauntlet
        VStack(spacing: 14) {
            Text(run.map { ($0.daily != nil ? "DAILY RUN" : "GAUNTLET") + " · ROUND \($0.round)" + (level.isBoss ? " · BOSS" : "") }
                 ?? "\(level.districtName.uppercased()) · LEVEL \(level.id)")
                .font(Look.label(20)).tracking(3).foregroundStyle(level.isBoss ? Look.red : Look.cyan)
            Text(level.name.uppercased())
                .font(Look.display(64))
                .foregroundStyle(.white)
            Text(level.brief)
                .font(Look.label(24))
                .foregroundStyle(.white.opacity(0.75))
            Label("MAP · \(game.mapLayout.name.uppercased())", systemImage: "map.fill")
                .font(Look.label(16)).tracking(2).foregroundStyle(Look.magenta)
            if let run {
                TwistChip(twist: run.twist)
                if !run.augments.isEmpty { AugmentRow(run: run) }
            } else {
                BonusLine(game: game, level: level)
            }
            HStack(spacing: 10) {
                Text("THEY BRING").font(Look.label(16)).tracking(2).foregroundStyle(.white.opacity(0.5))
                ForEach(level.enemyDeck) { card in
                    Image(systemName: card.symbol)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(Look.red)
                        .frame(width: 40, height: 40)
                        .background(Chamfer(cut: 9).fill(Look.red.opacity(0.15)))
                        .accessibilityLabel(card.title(for: .enemy))
                }
            }
            if run == nil {
                StarRow(count: game.progress.stars[level.id] ?? 0, color: Look.gold)
            } else {
                Text(run!.daily.map { "TODAY'S BEST · \(game.progress.dailyBest(on: $0)) ROUNDS" } ?? "BEST RUN · \(game.progress.gauntletBest) ROUNDS")
                    .font(Look.label(18)).tracking(2).foregroundStyle(Look.gold)
            }
            Button {
                game.startBattle()
            } label: {
                Text("FIGHT")
                    .font(Look.display(44))
                    .tracking(6)
                    .padding(.horizontal, 60)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.neon(level.isBoss ? Look.red : Look.cyan))
            BoardControls(game: game)
        }
        .padding(34)
        .frame(width: 640)
        .neonPanel(level.isBoss ? Look.red : Look.cyan, radius: 40)
    }
}

/// The campaign level's bonus goal, on the brief.
struct BonusLine: View {
    let game: GameController
    let level: Level

    var body: some View {
        let done = game.progress.challenges.contains(level.id)
        HStack(spacing: 10) {
            Image(systemName: done ? "checkmark.seal.fill" : level.challenge.symbol)
            Text("BONUS").tracking(2).foregroundStyle(.white.opacity(0.5))
            Text(level.challenge.text)
            Text(done ? "DONE" : "+\(Challenge.reward) SCRAP")
                .font(Look.label(14)).tracking(1.5)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Chamfer(cut: 5).fill((done ? Look.gold : Look.lime).opacity(0.18)))
        }
        .font(Look.label(20))
        .lineLimit(1)
        .foregroundStyle(done ? Look.gold : Look.lime)
    }
}

/// A Gauntlet round's rule twist: lime when it helps you, magenta when it doesn't.
struct TwistChip: View {
    let twist: GauntletProtocol?

    var body: some View {
        let color = twist.map { $0.helps ? Look.lime : Look.magenta } ?? Look.cyan
        HStack(spacing: 10) {
            Image(systemName: twist?.symbol ?? "flag.checkered")
            Text("PROTOCOL").tracking(2).foregroundStyle(.white.opacity(0.5))
            Text(twist?.title ?? "NONE").tracking(2)
        }
        .font(Look.display(22))
        .lineLimit(1)
        .foregroundStyle(color)
        .padding(.horizontal, 16).padding(.vertical, 6)
        .background(Chamfer(cut: 7).fill(color.opacity(0.14)))
        .overlay(Chamfer(cut: 7).stroke(color.opacity(0.6), lineWidth: 1.2))
    }
}

/// Pick one of three: the Gauntlet's between-rounds draft.
struct AugmentDraft: View {
    let game: GameController
    let offer: [Augment]
    let run: GauntletRun

    var body: some View {
        VStack(spacing: 10) {
            Text("PICK AN AUGMENT FOR ROUND \(run.round + 1)")
                .font(Look.label(18)).tracking(3).foregroundStyle(Look.cyan)
            HStack(spacing: 12) {
                ForEach(offer) { a in
                    Button {
                        game.pickAugment(a)
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: a.symbol).font(.system(size: 34, weight: .bold)).foregroundStyle(Look.lime)
                            Text(a.title).font(Look.display(20)).tracking(1).foregroundStyle(.white)
                                .lineLimit(1).minimumScaleFactor(0.7)
                            Text(a.text).font(Look.body(15)).foregroundStyle(.white.opacity(0.7))
                                .multilineTextAlignment(.center).lineLimit(3)
                            let held = run.count(a)
                            if held > 0 {
                                Text("HELD ×\(held)").font(Look.label(12)).tracking(1.5).foregroundStyle(Look.gold)
                            }
                        }
                        .padding(12)
                        .frame(width: 176, height: 172)
                        .background(Chamfer(cut: 14).fill(Look.ink.opacity(0.7)))
                        .overlay(Chamfer(cut: 14).stroke(Look.lime.opacity(0.7), lineWidth: 1.5))
                        .contentShape(.hoverEffect, Chamfer(cut: 14))
                        .hoverEffect()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(a.title), \(a.text)")
                }
            }
        }
    }
}

/// The augments a run holds, as small chips on the brief.
struct AugmentRow: View {
    let run: GauntletRun

    var body: some View {
        HStack(spacing: 8) {
            Text("AUGMENTS").font(Look.label(14)).tracking(2).foregroundStyle(.white.opacity(0.5))
            ForEach(Augment.allCases.filter { run.count($0) > 0 }) { a in
                HStack(spacing: 4) {
                    Image(systemName: a.symbol)
                    if run.count(a) > 1 { Text("×\(run.count(a))").font(Look.label(14)) }
                }
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(Look.lime)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Chamfer(cut: 6).fill(Look.lime.opacity(0.14)))
                .accessibilityLabel(a.title)
            }
        }
    }
}

/// The board's size and turn, as buttons (the corner handles do the same by hand).
struct BoardControls: View {
    let game: GameController

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 12) {
                Button { game.setBoardSize(game.boardSize - 0.1) } label: { Image(systemName: "minus") }
                    .buttonStyle(.neonIcon())
                    .accessibilityLabel("Smaller board")
                Text("\(Int((game.boardSize * 100).rounded()))%")
                    .font(Look.label(20)).monospacedDigit().foregroundStyle(.white).frame(width: 64)
                Button { game.setBoardSize(game.boardSize + 0.1) } label: { Image(systemName: "plus") }
                    .buttonStyle(.neonIcon())
                    .accessibilityLabel("Bigger board")
            }
            Label("Pinch with both hands: pull apart to resize, turn to rotate. Pinch the board to slide it.",
                  systemImage: "hands.and.sparkles.fill")
                .font(Look.body(16))
                .foregroundStyle(.white.opacity(0.55))
        }
    }
}

struct ResultsView: View {
    let game: GameController
    let result: BattleResult
    var openMenu: () -> Void
    @State private var shownStars = 0

    var body: some View {
        let accent = result.won ? Look.gold : Look.red
        let round = result.gauntletRound
        VStack(spacing: 16) {
            if let round {
                Text(result.won ? "ROUND \(round) CLEARED" : "RUN OVER · \(Gauntlet.cleared(round, won: false)) ROUNDS")
                    .font(Look.label(22)).tracking(3).foregroundStyle(Look.cyan)
            }
            Text(result.won ? "VICTORY" : "DEFEAT")
                .font(Look.display(92))
                .tracking(6)
                .foregroundStyle(LinearGradient(colors: [.white, accent], startPoint: .top, endPoint: .bottom))
                .outlined(accent)
            if round == nil { HStack(spacing: 14) {
                ForEach(0..<3, id: \.self) { i in
                    Image(systemName: i < shownStars ? "star.fill" : "star")
                        .font(.system(size: 64, weight: .black))
                        .foregroundStyle(i < shownStars ? Look.gold : .white.opacity(0.2))
                        .shadow(color: i < shownStars ? Look.gold : .clear, radius: 14)
                        .scaleEffect(i < shownStars ? 1 : 0.8)
                }
            } }
            HStack(spacing: 28) {
                Stat(symbol: "gearshape.2.fill", value: "+\(result.scrap)", label: "SCRAP", color: Look.lime)
                Stat(symbol: "hand.point.up.left.fill", value: "\(result.flicks)", label: "FLICKS", color: Look.gold)
                Stat(symbol: "arrow.down.forward.circle.fill", value: "\(result.ringOuts)", label: "RING OUTS", color: Look.magenta)
                if result.elites > 0 {
                    Stat(symbol: "crown.fill", value: "\(result.elites)", label: "ELITES", color: Look.gold)
                }
                if result.bestCombo >= 2 {
                    Stat(symbol: "flame.fill", value: "×\(result.bestCombo)", label: "BEST COMBO", color: Look.cyan)
                }
            }
            if round != nil {
                Text(result.newBest ? "NEW BEST RUN" : "BEST RUN · \(game.progress.gauntletBest) ROUNDS")
                    .font(Look.display(24)).tracking(2)
                    .foregroundStyle(result.newBest ? Look.lime : .white.opacity(0.55))
            } else if result.won {
                let goal = game.level.challenge
                HStack(spacing: 10) {
                    Image(systemName: result.challengeMet ? "checkmark.seal.fill" : "xmark.circle")
                    Text("BONUS · " + goal.text)
                    if result.challengeNew { Text("+\(Challenge.reward)").foregroundStyle(Look.lime) }
                }
                .font(Look.label(20))
                .lineLimit(1)
                .foregroundStyle(result.challengeMet ? Look.gold : .white.opacity(0.45))
            }
            if !result.feats.isEmpty {
                HStack(spacing: 10) {
                    ForEach(result.feats.prefix(2)) { f in
                        HStack(spacing: 8) {
                            Image(systemName: f.symbol).foregroundStyle(Look.gold)
                            Text("FEAT · " + f.title).foregroundStyle(.white)
                            Text("+\(f.reward)").foregroundStyle(Look.lime)
                        }
                        .font(Look.label(17))
                        .lineLimit(1)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Chamfer(cut: 7).fill(Look.gold.opacity(0.14)))
                        .overlay(Chamfer(cut: 7).stroke(Look.gold.opacity(0.6), lineWidth: 1.2))
                    }
                    if result.feats.count > 2 {
                        Text("+\(result.feats.count - 2) MORE").font(Look.label(15)).foregroundStyle(Look.gold)
                    }
                }
            }
            if result.gauntletOpened {
                HStack(spacing: 12) {
                    Image(systemName: "infinity").font(.system(size: 30, weight: .black)).foregroundStyle(Look.magenta)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("NEW MODE").font(Look.label(16)).tracking(2).foregroundStyle(.white.opacity(0.6))
                        Text("GAUNTLET OPEN").font(Look.display(32)).foregroundStyle(Look.magenta)
                    }
                }
                .padding(.horizontal, 22).padding(.vertical, 10)
                .neonPanel(Look.magenta, radius: 22)
            }
            if let card = result.unlocked {
                HStack(spacing: 12) {
                    Image(systemName: card.symbol).font(.system(size: 30, weight: .bold)).foregroundStyle(Look.rarity(card))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("NEW CARD").font(Look.label(16)).tracking(2).foregroundStyle(.white.opacity(0.6))
                        Text(card.title().uppercased()).font(Look.display(32)).foregroundStyle(Look.rarity(card))
                    }
                }
                .padding(.horizontal, 22).padding(.vertical, 10)
                .neonPanel(Look.rarity(card), radius: 22)
            }
            if round != nil, result.won, let run = game.gauntlet {
                AugmentDraft(game: game, offer: run.offer, run: run)
            }
            HStack(spacing: 14) {
                if round != nil && !result.won {
                    Button {
                        game.startGauntlet(daily: game.gauntlet?.daily != nil)
                    } label: {
                        Label(game.gauntlet?.daily != nil ? "Try again" : "New run", systemImage: "arrow.counterclockwise")
                            .font(Look.display(30)).padding(.horizontal, 16)
                    }
                    .buttonStyle(.neon(Look.cyan))
                }
                if round == nil && result.won && game.levelID == Campaign.levels.count && game.progress.gauntletOpen {
                    Button {
                        game.startGauntlet()
                    } label: {
                        Label("Gauntlet", systemImage: "infinity").font(Look.display(30)).padding(.horizontal, 16)
                    }
                    .buttonStyle(.neon(Look.magenta))
                }
                if round == nil && result.won && game.levelID < Campaign.levels.count {
                    Button {
                        game.playNext()
                    } label: {
                        Label("Next", systemImage: "chevron.right.2").font(Look.display(30)).padding(.horizontal, 16)
                    }
                    .buttonStyle(.neon(Look.cyan))
                }
                if round == nil {
                    Button {
                        game.retry()
                    } label: {
                        Label("Retry", systemImage: "arrow.counterclockwise").font(Look.display(26))
                    }
                    .buttonStyle(.neon(.white, prominent: false))
                }
                Button {
                    openMenu()
                } label: {
                    Label("Levels", systemImage: "map.fill").font(Look.display(26))
                }
                .buttonStyle(.neon(.white, prominent: false))
            }
        }
        .padding(36)
        .frame(width: 640)
        .neonPanel(accent, radius: 40)
        .task { await revealStars() }
    }

    /// The stars land one by one, each with a chime.
    private func revealStars() async {
        for i in 0..<result.stars {
            try? await Task.sleep(for: .milliseconds(450))
            withAnimation(.spring(response: 0.3, dampingFraction: 0.5)) { shownStars = i + 1 }
            game.play(.star)
        }
    }
}

struct Stat: View {
    let symbol: String
    let value: String
    let label: String
    let color: Color

    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: symbol).font(.system(size: 24, weight: .bold)).foregroundStyle(color)
            Text(value).font(Look.display(34)).monospacedDigit().foregroundStyle(.white)
            Text(label).font(Look.label(14)).tracking(2).foregroundStyle(.white.opacity(0.55))
        }
        .accessibilityElement(children: .combine)
    }
}

struct PauseView: View {
    let game: GameController
    var openMenu: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Text("PAUSED").font(Look.display(64)).tracking(6).foregroundStyle(.white)
            Button {
                game.resume()
            } label: {
                Label("Resume", systemImage: "play.fill").font(Look.display(32)).padding(.horizontal, 30)
            }
            .buttonStyle(.neon(Look.cyan))
            BoardControls(game: game)
            HStack(spacing: 14) {
                Button("Restart", systemImage: "arrow.counterclockwise") { game.retry() }
                Button("Levels", systemImage: "map.fill") { openMenu() }
            }
            .font(Look.label(22))
            .buttonStyle(.neon(.white, prominent: false))
        }
        .padding(36)
        .frame(width: 620)
        .neonPanel(Look.cyan, radius: 40)
    }
}
