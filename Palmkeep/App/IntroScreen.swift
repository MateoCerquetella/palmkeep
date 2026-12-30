import SwiftUI
import UIKit
#if canImport(AVFoundation)
import AVFoundation
#endif

/// What you see while the robots load: our opening film (tools/assets/render_film.py), which ends on the title picture, your
/// squad in the palm of a great steel hand, and the name under it. The whole film the first time, only its last shot after
/// that. Tap it to go straight in.
struct IntroScreen: View {
    /// Whether sound effects are on.
    let sound: Bool
    var done: () -> Void
    @Environment(\.accessibilityReduceMotion) private var still
    /// Models loaded so far, out of all of them.
    @State private var loaded = 0.0
    @State private var titled = false
    @State private var leaving = false

    /// Where the film's last shot begins, and where the name comes up in it (s): its frames 261 and 306, 24 a second.
    static let palm = 260.0 / 24, name = 305.0 / 24
    private static let seenKey = "introSeen"
    /// Next time it's the whole film again.
    static func rewind() { UserDefaults.standard.set(false, forKey: seenKey) }
    #if DEBUG
    /// CI slows it down to photograph it (`-filmPace 0.05`): one picture takes the simulator seconds.
    static let pace = { $0 > 0 ? $0 : 1 }(UserDefaults.standard.double(forKey: "filmPace"))
    #else
    static let pace = 1.0
    #endif

    var body: some View {
        ZStack(alignment: .bottom) {
            Menu.ink
            #if canImport(AVFoundation)
            if let film = Film.url("intro"), !still {
                FilmView(url: film, from: UserDefaults.standard.bool(forKey: Self.seenKey) ? Self.palm : 0, sound: sound)
            } else {
                Picture(name: "key-title").frame(width: Menu.width, height: Menu.height)
            }
            #endif
            LinearGradient(stops: [.init(color: Menu.ink.opacity(0), location: 0.68), .init(color: Menu.ink.opacity(0.85), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .opacity(titled ? 1 : 0)
            VStack(spacing: 20) {
                Text("PALMKEEP").font(Look.logo(104)).foregroundStyle(.white).accessibilityAddTraits(.isHeader)
                    // It lands with the film's last chord.
                    .scaleEffect(titled || still ? 1 : 1.25)
                    .blur(radius: titled || still ? 0 : 14)
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color.white.opacity(0.16))
                    Rectangle().fill(Look.cyan).frame(width: 420 * loaded)
                }
                .frame(width: 420, height: 5)
                .opacity(loaded < 1 ? 1 : 0)
                .accessibilityLabel("Loading")
            }
            .padding(.bottom, 44)
            .opacity(titled ? 1 : 0)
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
            let at = Date().timeIntervalSince(start) * Self.pace + (still || Film.url("intro") == nil ? Self.name : seen ? Self.palm : 0)
            if at > Self.name { title() }
            if at > Self.name + 1.7, loaded >= 1 { return leave() }
            try? await Task.sleep(for: .seconds(0.05))
        }
    }

    private func title() {
        guard !titled else { return }
        withAnimation(.easeOut(duration: 0.45)) { titled = true }
    }

    private func leave() {
        guard !leaving else { return }
        leaving = true
        UserDefaults.standard.set(true, forKey: Self.seenKey)
        done()
    }
}

enum Film {
    static func url(_ name: String) -> URL? { Bundle.main.url(forResource: name, withExtension: "mp4") }
}

#if canImport(AVFoundation)
/// A film, filling its frame, with no controls on it.
struct FilmView: UIViewRepresentable {
    let url: URL
    var from = 0.0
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
