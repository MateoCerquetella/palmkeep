import SwiftUI
import UIKit
#if canImport(AVFoundation)
import AVFoundation
#endif

/// What you see while the robots load: our opening film (tools/assets/render_film.py), which ends on the menu's first
/// picture, and the title over it. The whole film the first time, only its end after that. Tap it to go straight in.
struct IntroScreen: View {
    /// Whether sound effects are on.
    let sound: Bool
    var done: () -> Void
    @Environment(\.accessibilityReduceMotion) private var still
    /// Models loaded so far, out of all of them.
    @State private var loaded = 0.0
    @State private var titled = false
    @State private var leaving = false

    /// Where the film settles on the menu's picture (s).
    static let stage = 7.95
    private static let seenKey = "introSeen"
    #if DEBUG
    /// CI slows it down to photograph it (`-filmPace 0.05`): one picture takes the simulator seconds.
    static let pace = { $0 > 0 ? $0 : 1 }(UserDefaults.standard.double(forKey: "filmPace"))
    #else
    static let pace = 1.0
    #endif

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Menu.ink
            #if canImport(AVFoundation)
            if let film = Film.url, !still {
                FilmView(url: film, from: UserDefaults.standard.bool(forKey: Self.seenKey) ? Self.stage : 0, sound: sound)
            } else {
                Picture(name: "key-docks").frame(width: Menu.width, height: Menu.height)
            }
            #endif
            LinearGradient(stops: [.init(color: Menu.ink.opacity(0), location: 0.5), .init(color: Menu.ink.opacity(0.85), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .opacity(titled ? 1 : 0)
            VStack(alignment: .leading, spacing: 18) {
                Text("PALMKEEP").font(Look.logo(104)).foregroundStyle(.white).accessibilityAddTraits(.isHeader)
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color.white.opacity(0.16))
                    Rectangle().fill(Look.cyan).frame(width: 420 * loaded)
                }
                .frame(width: 420, height: 5)
                .opacity(loaded < 1 ? 1 : 0)
                .accessibilityLabel("Loading")
            }
            .padding(.leading, Menu.margin)
            .padding(.bottom, 64)
            .opacity(titled ? 1 : 0)
            .offset(y: titled ? 0 : 18)
        }
        .frame(width: Menu.width, height: Menu.height)
        .clipShape(RoundedRectangle(cornerRadius: 44, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 44, style: .continuous))
        .gesture(TapGesture().onEnded { if loaded >= 1 { leave() } else { title() } })
        .task { await run() }
    }

    private func run() async {
        let seen = UserDefaults.standard.bool(forKey: Self.seenKey)
        Task { await Art.preload() }
        let start = Date()
        // The title comes up as the film settles; you go in once it's there and everything has loaded.
        while !Task.isCancelled && !leaving {
            loaded = Double(Art.loadedCount) / Double(max(Art.names.count, 1))
            if Art.ready { loaded = 1 }
            let at = Date().timeIntervalSince(start) * Self.pace + (seen || still || !Film.there ? Self.stage : 0)
            if at > Self.stage + 0.25 { title() }
            if at > Self.stage + 1.9, loaded >= 1 { return leave() }
            try? await Task.sleep(for: .seconds(0.05))
        }
    }

    private func title() {
        guard !titled else { return }
        withAnimation(.easeOut(duration: 0.7)) { titled = true }
    }

    private func leave() {
        guard !leaving else { return }
        leaving = true
        UserDefaults.standard.set(true, forKey: Self.seenKey)
        done()
    }
}

private enum Film {
    static var url: URL? { Bundle.main.url(forResource: "intro", withExtension: "mp4") }
    static var there: Bool { url != nil }
}

#if canImport(AVFoundation)
/// The film, filling its frame, with no controls on it.
private struct FilmView: UIViewRepresentable {
    let url: URL
    let from: Double
    let sound: Bool

    func makeUIView(context: Context) -> Screen {
        let screen = Screen()
        // Whatever you're listening to keeps playing.
        try? AVAudioSession.sharedInstance().setCategory(.ambient)
        let player = AVPlayer(url: url)
        player.isMuted = !sound
        (screen.layer as? AVPlayerLayer)?.player = player
        (screen.layer as? AVPlayerLayer)?.videoGravity = .resizeAspectFill
        if from > 0 { player.seek(to: CMTime(seconds: from, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }
        player.rate = Float(IntroScreen.pace)
        return screen
    }

    func updateUIView(_ screen: Screen, context: Context) {}

    static func dismantleUIView(_ screen: Screen, coordinator: ()) { (screen.layer as? AVPlayerLayer)?.player?.pause() }

    final class Screen: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
    }
}
#endif
