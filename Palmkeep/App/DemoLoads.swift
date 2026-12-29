#if DEBUG && targetEnvironment(simulator)
import Foundation
import ImageIO
import RealityKit
import UIKit

/// `-demo loads`: how long each way of reading a picture takes, and how long it holds the main thread up at a stretch.
extension Demo {
    @MainActor private final class Gap {
        var worst = 0.0, last = Date.now
        func tick() {
            worst = max(worst, Date.now.timeIntervalSince(last))
            last = .now
        }
    }

    static func loads() async {
        await City.load()
        try? await Task.sleep(for: .seconds(10))
        let gap = Gap()
        let watch = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(3))
                gap.tick()
            }
        }
        @MainActor func time(_ name: String, _ work: @MainActor () async throws -> Void) async {
            try? await Task.sleep(for: .seconds(0.7))
            gap.last = .now
            gap.worst = 0
            let start = Date.now
            var note = ""
            do { try await work() } catch { note = " (\(error))" }
            let took = Date.now.timeIntervalSince(start)
            gap.tick()
            print("PALMKEEP_LOADS \(name): \(Int(took * 1000)) ms, main thread held up \(Int(gap.worst * 1000)) ms\(note)")
        }
        // (In an async function the async initializer is the one that's picked.)
        @MainActor func atOnce(_ image: CGImage, _ options: TextureResource.CreateOptions) throws -> TextureResource {
            try TextureResource(image: image, options: options)
        }
        let pictures: [(String, TextureResource.Semantic)] = [("city-front.jpg", .color), ("roof_albedo.jpg", .color), ("deck_docks_normal.jpg", .normal)]
        for round in 1...3 {
            await time("\(round) nothing") { try await Task.sleep(for: .seconds(0.3)) }
            for (file, semantic) in pictures {
                guard let url = Bundle.main.url(forResource: file, withExtension: nil) else {
                    print("PALMKEEP_LOADS \(file) missing")
                    continue
                }
                let options = TextureResource.CreateOptions(semantic: semantic)
                await time("\(round) \(file) image, at once") {
                    if let image = UIImage(contentsOfFile: url.path)?.cgImage { _ = try atOnce(image, options) }
                }
                await time("\(round) \(file) image, async") {
                    if let image = UIImage(contentsOfFile: url.path)?.cgImage { _ = try await TextureResource(image: image, options: options) }
                }
                await time("\(round) \(file) decoded elsewhere") {
                    let image = await Task.detached { () -> CGImage? in
                        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
                    }.value
                    if let image { _ = try await TextureResource(image: image, options: options) }
                }
                await time("\(round) \(file) file") { _ = try await TextureResource(contentsOf: url, options: options) }
            }
        }
        await time("a model") { _ = try await Entity(named: "CityNear", in: Bundle.main) }
        await time("a board") { _ = Slab.loadTextures("heights") }
        watch.cancel()
        print("PALMKEEP_SHOT done")
    }
}
#endif
