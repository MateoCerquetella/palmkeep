import SwiftUI

/// What the last boss was for: our closing film (tools/assets/render_ending.py), and the credits over its last picture, which goes
/// on breathing while the music plays. Once, after you've won the last mission; Settings > Credits has it again.
struct EndingScreen: View {
    /// Whether sound effects are on.
    let sound: Bool
    var done: () -> Void
    @Environment(\.accessibilityReduceMotion) private var still
    /// The credit you're reading.
    @State private var card: Int?
    /// You've tapped it: there's a way out for a moment.
    @State private var skippable = false
    @State private var leaving = false

    /// How long the film is (288 frames, 24 a second), and each credit after it (s). The file is as long as all of it.
    static let film = 12.0, each = 4.5

    var body: some View {
        ZStack(alignment: .leading) {
            Menu.ink
            #if canImport(AVFoundation)
            if let film = Film.url("ending") {
                // (With Reduce Motion it's the credits' music, behind a still picture.)
                FilmView(url: film, from: still ? Self.film : 0, sound: sound)
            }
            if still || Film.url("ending") == nil {
                Picture(name: "key-ending").frame(width: Menu.width, height: Menu.height)
            }
            #endif
            LinearGradient(stops: [.init(color: Menu.ink.opacity(0.9), location: 0), .init(color: Menu.ink.opacity(0.7), location: 0.3), .init(color: Menu.ink.opacity(0), location: 0.6)],
                           startPoint: .leading, endPoint: .trailing)
                .opacity(card == nil ? 0 : 1)
            if let card { page(card).id(card).transition(.opacity) }
        }
        .frame(width: Menu.width, height: Menu.height)
        .overlay(alignment: .bottomTrailing) {
            if skippable { Button("Skip", action: leave).buttonStyle(MenuButtonStyle()).padding(40).transition(.opacity) }
        }
        .clipShape(RoundedRectangle(cornerRadius: 44, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 44, style: .continuous))
        // (One tap can be an accident, and you've earned this.)
        .gesture(TapGesture().onEnded { withAnimation(Menu.change) { skippable.toggle() } })
        .task { await run() }
    }

    private func page(_ i: Int) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if i == 0 {
                Text("THE CITY\nIS YOURS").font(Look.logo(58)).foregroundStyle(.white).accessibilityAddTraits(.isHeader)
            } else if i <= Credit.all.count {
                Text(Credit.all[i - 1].title).font(Look.font(22, .semibold)).foregroundStyle(Look.cyan)
                ForEach(Credit.all[i - 1].lines, id: \.self) { Text($0).font(Look.font(29, .semibold)).foregroundStyle(.white) }
            } else {
                Text("PALMKEEP").font(Look.logo(58)).foregroundStyle(.white)
                Text("Thank you for playing.").font(Look.font(24)).foregroundStyle(Color.white.opacity(0.85))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 440, alignment: .leading)
        .padding(.leading, 84)
        .accessibilityElement(children: .combine)
    }

    private func run() async {
        let start = Date()
        while !Task.isCancelled && !leaving {
            let at = Date().timeIntervalSince(start) * IntroScreen.pace - (still || Film.url("ending") == nil ? 1.5 : Self.film)
            if at > 0 {
                let i = Int(at / Self.each)
                if i > Credit.all.count + 1 { return leave() }
                if i != card { withAnimation(.easeInOut(duration: 0.7)) { card = i } }
            }
            try? await Task.sleep(for: .seconds(0.05))
        }
    }

    private func leave() {
        guard !leaving else { return }
        leaving = true
        done()
    }
}

/// Who made what: for the credits page, and after the closing film.
struct Credit {
    let symbol: String, title: String, lines: [String]

    static let all = [
        Credit(symbol: "cube.fill", title: "Robots, arenas, pictures, films", lines: ["Palmkeep's own, built in Blender"]),
        Credit(symbol: "speaker.wave.2.fill", title: "Sound effects, boss and ending music", lines: ["Palmkeep's own, synthesised from nothing"]),
        Credit(symbol: "music.note", title: "Menu music", lines: ["Electric City by Tsorthan Grove", "Corrupt Data Stream by Tsorthan Grove"]),
        Credit(symbol: "music.note", title: "Battle music", lines: ["Electric City by Tsorthan Grove", "Neon Hyperdrive by Adiutorium", "Open Warfare by Ruskerdax", "Net Infiltration by vitalezzz"]),
        Credit(symbol: "music.note", title: "Overtime music", lines: ["Cyber Runner by Luis Zuno (ansimuz)", "The Rush by tebruno99"]),
        Credit(symbol: "textformat", title: "Typefaces, under the SIL Open Font License", lines: ["Chakra Petch by Cadson Demak", "Orbitron by Matt McInerney"]),
    ]
}
