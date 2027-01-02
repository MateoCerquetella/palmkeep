import SwiftUI
import RealityKit
import UIKit

// The game's look, in the launcher and over the board: pictures of our own robots, big type, and dark panels with two
// corners cut off. Solid on purpose: no glass, and nothing framed in neon. One bright button per screen says what's next.

enum Menu {
    /// The window, in points: everything is laid out for this size, so it isn't resizable.
    static let width: CGFloat = 1280
    static let height: CGFloat = 800
    static let margin: CGFloat = 56
    /// Where a screen's own things start, under the navigation.
    static let top: CGFloat = 112
    static let ink = Color(red: 0.027, green: 0.024, blue: 0.059)
    static let panel = Color.white.opacity(0.07)
    static let soft = Color.white.opacity(0.62)
    static let scrap = Color(red: 1.0, green: 0.62, blue: 0.35)
    /// A change of screen, or of what's picked on it.
    static let change = Animation.spring(duration: 0.4, bounce: 0.12)
}

/// A rectangle with its top left and bottom right corners cut off: the shape of everything on screen (and of the cards:
/// `Models.cutPlate`). `mirrored`: the other two.
struct Cut: Shape {
    var corner: CGFloat = 14
    var mirrored = false

    func path(in rect: CGRect) -> Path {
        let c = min(corner, rect.width / 2, rect.height / 2)
        let left = mirrored ? rect.maxX : rect.minX, right = mirrored ? rect.minX : rect.maxX
        let inward = mirrored ? -c : c
        var path = Path()
        path.move(to: CGPoint(x: left + inward, y: rect.minY))
        path.addLine(to: CGPoint(x: right, y: rect.minY))
        path.addLine(to: CGPoint(x: right, y: rect.maxY - c))
        path.addLine(to: CGPoint(x: right - inward, y: rect.maxY))
        path.addLine(to: CGPoint(x: left, y: rect.maxY))
        path.addLine(to: CGPoint(x: left, y: rect.minY + c))
        path.closeSubpath()
        return path
    }
}

/// `main` is the one bright button on a screen; the rest are quiet.
struct MenuButtonStyle: ButtonStyle {
    enum Kind { case main, quiet, danger }
    var kind: Kind = .quiet
    var size: CGFloat = 19
    var height: CGFloat = 60
    /// Fills the width it's given.
    var wide = false
    /// For a symbol on its own: about as wide as it's high.
    var square = false

    func makeBody(configuration: Configuration) -> some View {
        MenuButtonBody(label: configuration.label, pressed: configuration.isPressed, style: self)
    }
}

private struct MenuButtonBody: View {
    let label: ButtonStyleConfiguration.Label
    let pressed: Bool
    let style: MenuButtonStyle
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let main = style.kind == .main
        let shape = Cut(corner: style.height * 0.26)
        label
            .font(main ? Look.logo(style.size) : Look.font(style.size, .semibold))
            .foregroundStyle(main ? Menu.ink : style.kind == .danger ? Look.red : Color.white)
            .lineLimit(1)
            .fixedSize(horizontal: !style.wide, vertical: false)
            // Orbitron sits high on its line.
            .offset(y: main ? style.size * 0.1 : 0)
            .padding(.horizontal, style.height * (style.square ? 0.31 : 0.4))
            .frame(maxWidth: style.wide ? CGFloat.infinity : nil, minHeight: style.height, maxHeight: style.height)
            .background { MenuButtonFill(main: main).clipShape(shape) }
            .contentShape(.hoverEffect, shape)
            .hoverEffect()
            .scaleEffect(pressed ? 0.97 : 1)
            .opacity(enabled ? 1 : 0.4)
            .animation(.spring(duration: 0.2, bounce: 0.2), value: pressed)
    }
}

struct MenuButtonFill: View {
    let main: Bool

    var body: some View {
        if main {
            LinearGradient(colors: [Color(red: 0.65, green: 0.93, blue: 1), Look.cyan, Color(red: 0.18, green: 0.7, blue: 0.92)],
                           startPoint: .top, endPoint: .bottom)
        } else {
            Color.white.opacity(0.13)
        }
    }
}

/// A few choices side by side, one of them on.
struct Segments<Option: Identifiable & Equatable>: View {
    let label: String
    let options: [Option]
    let title: (Option) -> String
    @Binding var selection: Option
    var height: CGFloat = 60

    var body: some View {
        HStack(spacing: 2) { ForEach(options) { choice($0) } }
            .padding(5)
            .background { Color.white.opacity(0.1).clipShape(Cut(corner: 12)) }
            .animation(Look.panelOut, value: selection)
    }

    private func choice(_ option: Option) -> some View {
        let on = option == selection
        return Button {
            UISounds.play(.click, volume: 0.6)
            selection = option
        } label: {
            Text(title(option))
                .font(Look.font(17, .semibold))
                .foregroundStyle(on ? Menu.ink : Color.white.opacity(0.75))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 18)
                .frame(minHeight: height - 10)
                .background { Color.white.opacity(on ? 0.94 : 0).clipShape(Cut(corner: 9)) }
                .contentShape(.hoverEffect, Cut(corner: 9))
                .hoverEffect()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(label): \(title(option))\(on ? ", on" : "")")
    }
}

/// A slider in the game's shapes. It follows your hand from wherever you pinch it, so looking a little off the knob is
/// fine, and settles on 1, where everything starts.
struct Dial: View {
    let label: String
    let range: ClosedRange<Double>
    @Binding var value: Double
    @State private var from: Double?

    private let width: CGFloat = 200, knob: CGFloat = 20

    var body: some View {
        let span = range.upperBound - range.lowerBound
        let travel = (width - knob) * CGFloat((value - range.lowerBound) / span)
        let text = "\(Int((value * 100).rounded()))%"
        HStack(spacing: 14) {
            ZStack(alignment: .leading) {
                Color.white.opacity(0.16).clipShape(Cut(corner: 3)).frame(width: width, height: 8)
                Look.cyan.clipShape(Cut(corner: 3)).frame(width: travel + knob / 2, height: 8)
                Color.white.clipShape(Cut(corner: 6)).frame(width: knob, height: 32).offset(x: travel)
            }
            .frame(width: width, height: 60)
            .contentShape(Rectangle())
            .contentShape(.hoverEffect, Cut(corner: 10))
            .hoverEffect()
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    let start = from ?? value
                    from = start
                    set(start + Double(drag.translation.width / (width - knob)) * span)
                }
                .onEnded { _ in from = nil })
            Text(text).font(Look.font(17, .semibold)).monospacedDigit().foregroundStyle(Menu.soft).frame(width: 54, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(text)
        .accessibilityAdjustableAction { direction in set(value + (direction == .increment ? 0.1 : -0.1)) }
    }

    private func set(_ new: Double) {
        let near = abs(new - 1) < 0.03 ? 1 : new
        value = min(max(near, range.lowerBound), range.upperBound)
    }
}

/// What a panel standing in your room is made of: nearly black, a little lighter where the light falls on it.
struct PanelFill: View {
    var body: some View {
        LinearGradient(colors: [Color(red: 0.086, green: 0.09, blue: 0.157), Color(red: 0.035, green: 0.033, blue: 0.075)],
                       startPoint: .top, endPoint: .bottom)
    }
}

extension View {
    /// The dark panel things sit on, inside a window.
    func menuPanel(corner: CGFloat = 16, fill: Color = Menu.panel) -> some View {
        background { fill.clipShape(Cut(corner: corner)) }
    }

    /// The panel itself, over the board.
    func roomPanel(corner: CGFloat = 20) -> some View {
        background { PanelFill().clipShape(Cut(corner: corner)) }
    }

    /// Comes a little toward you when you look at it (cards and posters).
    func leansIn(_ scale: CGFloat = 1.04) -> some View {
        hoverEffect { effect, isActive, _ in
            effect.animation(.easeOut(duration: 0.18)) { $0.scaleEffect(isActive ? scale : 1) }
        }
    }
}

/// Stars taken, out of three.
struct Stars: View {
    let count: Int
    var size: CGFloat = 13
    var off = Color.white.opacity(0.2)
    var on = Look.gold

    var body: some View {
        HStack(spacing: size * 0.22) {
            ForEach(0..<3, id: \.self) { i in
                Image(systemName: "star.fill").font(.system(size: size, weight: .bold)).foregroundStyle(i < count ? on : off)
                    .scaleEffect(i < count ? 1 : 0.86)
            }
        }
        .animation(.spring(duration: 0.4, bounce: 0.35), value: count)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(count) of 3 stars")
    }
}

/// What scrap looks like: a nut.
struct ScrapIcon: View {
    var color = Menu.scrap

    var body: some View { Image(systemName: "hexagon.fill").foregroundStyle(color).accessibilityLabel("scrap") }
}

/// The launcher's pictures: key art, posters, cards and portraits, all rendered from our own models
/// (tools/assets/render_key.py and render_cards.py).
@MainActor
enum Pictures {
    private static var loaded: [String: UIImage] = [:]

    static func image(_ name: String) -> UIImage? {
        if let hit = loaded[name] { return hit }
        let image = UIImage(named: name + ".jpg") ?? UIImage(named: name)
        if let image { loaded[name] = image }
        return image
    }

    /// One of theirs, head and shoulders.
    static func portrait(_ card: CardKind) -> UIImage? {
        let art = card.artName(for: .enemy)
        return art.isEmpty ? nil : image("portrait-" + art)
    }

    static func card(_ card: CardKind) -> UIImage? { image("card-" + card.rawValue) }
}

/// A picture that fills its frame; a quiet gradient while there's none.
struct Picture: View {
    let name: String

    var body: some View {
        if let image = Pictures.image(name) {
            Image(uiImage: image).resizable().scaledToFill()
        } else {
            LinearGradient(colors: [Color(red: 0.16, green: 0.12, blue: 0.3), Color(red: 0.05, green: 0.04, blue: 0.11)],
                           startPoint: .top, endPoint: .bottom)
        }
    }
}

/// Who or what a mission sends at you: a robot's face, or a picture of what a power does.
struct Foe: Identifiable {
    let id: String
    let picture: UIImage?
    /// While there's no picture.
    let symbol: String
    /// Something they do to you, not someone.
    var power: CardKind?
}

extension CardKind {
    /// It, on their side.
    @MainActor var foe: Foe {
        Foe(id: title(for: .enemy), picture: Pictures.portrait(self), symbol: symbol, power: artName(for: .enemy).isEmpty ? self : nil)
    }
}

extension Boss {
    @MainActor var foe: Foe { Foe(id: name, picture: Pictures.image("portrait-" + artName), symbol: "crown.fill") }
}

extension Level {
    /// Their robots, the crawlers and the boss, then the powers they use.
    @MainActor var foes: [Foe] {
        let cards = enemyDeck.map { $0.foe }
        var all = cards.filter { $0.power == nil }
        if hasCrawlers { all.append(Foe(id: "Crawlers", picture: Pictures.image("portrait-Crawler"), symbol: "ant.fill")) }
        let bosses = id == Siege.levelID ? (1...Siege.waves).compactMap(Siege.boss) : id == Siege.rushID ? Siege.warlords : boss.map { [$0.who] } ?? []
        all = id == Siege.rushID ? bosses.map(\.foe) + all : all + bosses.map(\.foe)
        return all + cards.filter { $0.power != nil }
    }
}

/// Everyone a mission sends at you, in one row no wider than `room`.
struct FoeRow: View {
    let level: Level
    let room: CGFloat

    var body: some View {
        let foes = level.foes
        let tile = min(60, (room - 8 * CGFloat(foes.count - 1)) / CGFloat(foes.count))
        HStack(spacing: 8) { ForEach(foes) { FoeChip(foe: $0, size: tile) } }
            .frame(height: 60, alignment: .top)
            .fixedSize()
    }
}

/// One of them on a red tile.
struct FoeChip: View {
    let foe: Foe
    let size: CGFloat

    var body: some View {
        Group {
            if let power = foe.power {
                PowerMark(card: power, size: size)
            } else if let picture = foe.picture {
                Image(uiImage: picture).resizable().scaledToFit()
            } else {
                Image(systemName: foe.symbol).font(.system(size: size * 0.38, weight: .semibold)).foregroundStyle(Look.red)
            }
        }
        .frame(width: size, height: size)
        .background {
            LinearGradient(colors: [Color(red: 0.36, green: 0.09, blue: 0.16), Color(red: 0.14, green: 0.05, blue: 0.1)],
                           startPoint: .topTrailing, endPoint: .bottomLeading)
        }
        .clipShape(Cut(corner: size * 0.17))
        .accessibilityLabel(foe.id)
    }
}

/// One of their powers, simple enough to read at this size: its card's picture would be a red blur.
private struct PowerMark: View {
    let card: CardKind
    let size: CGFloat

    var body: some View {
        let light = Color(red: 1, green: 0.82, blue: 0.8)
        if card == .orbital {
            // The beam, and the crosshair it comes down on.
            ZStack {
                LinearGradient(colors: [light, Look.red], startPoint: .top, endPoint: .bottom)
                    .frame(width: size * 0.17, height: size * 0.66).offset(y: -size * 0.17)
                Image(systemName: "scope").font(.system(size: size * 0.52, weight: .bold)).foregroundStyle(light).offset(y: size * 0.16)
            }
        } else {
            Image(systemName: card == .emp ? "bolt.fill" : card.symbol).font(.system(size: size * 0.52, weight: .bold)).foregroundStyle(light)
        }
    }
}
