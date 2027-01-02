@_exported import Foundation

// MARK: - UIKit / CoreText

public final class UIColor: Equatable, @unchecked Sendable {
    public let rgba: SIMD4<Float>
    public static func == (a: UIColor, b: UIColor) -> Bool { a.rgba == b.rgba }
    public init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        rgba = [Float(red), Float(green), Float(blue), Float(alpha)]
    }
    public var cgColor: CGColor { CGColor(rgba: rgba) }
    public static let white = UIColor(red: 1, green: 1, blue: 1, alpha: 1)
    public static let black = UIColor(red: 0, green: 0, blue: 0, alpha: 1)
    public static let yellow = UIColor(red: 1, green: 1, blue: 0, alpha: 1)
    public convenience init(white: CGFloat, alpha: CGFloat) { self.init(red: white, green: white, blue: white, alpha: alpha) }
    public func setFill() {}
    @discardableResult
    public func getRed(_ r: inout CGFloat, green g: inout CGFloat, blue b: inout CGFloat, alpha a: inout CGFloat) -> Bool {
        r = CGFloat(rgba.x); g = CGFloat(rgba.y); b = CGFloat(rgba.z); a = CGFloat(rgba.w); return true
    }
}

public final class UIFont {
    public struct Weight { public static let black = Weight(); public static let heavy = Weight() }
    public let size: CGFloat
    init(size: CGFloat) { self.size = size }
    public static func systemFont(ofSize size: CGFloat, weight: Weight) -> UIFont { UIFont(size: size) }
    public static func systemFont(ofSize size: CGFloat) -> UIFont { UIFont(size: size) }
}

/// The headset's accessibility settings. A check turns them on.
@MainActor public enum UIApplication { public static let openSettingsURLString = "app-settings:" }
@MainActor public enum UIAccessibility { public static var isReduceMotionEnabled = false }

public enum CTTextAlignment { case left, right, center, justified, natural }
public enum CTLineBreakMode { case byWordWrapping, byCharWrapping, byClipping, byTruncatingHead, byTruncatingTail, byTruncatingMiddle }


public final class CGColor: Sendable {
    public let rgba: SIMD4<Float>
    init(rgba: SIMD4<Float>) { self.rgba = rgba }
}

/// CoreGraphics' image, for texture loading. On Linux it only remembers which file it was, so
/// snapshots can name the texture for the offline renderer.
public final class CGImage {
    public let path: String
    init(path: String) { self.path = path }
}

/// Drawing: nothing is drawn here, it's for the launcher's type checks.
public final class UIGraphicsImageRendererFormat {
    public enum Range { case unspecified, automatic, extended, standard }
    public var scale: CGFloat = 1
    public var opaque = false
    public var preferredRange = Range.unspecified
    public init() {}
}
public enum CGBlendMode { case normal, multiply }
public final class UIGraphicsImageRendererContext { public func fill(_ rect: CGRect) {} }
public final class UIGraphicsImageRenderer {
    public init(size: CGSize, format: UIGraphicsImageRendererFormat) {}
    public func image(actions: (UIGraphicsImageRendererContext) -> Void) -> UIImage { UIImage(contentsOfFile: "drawn") ?? UIImage() }
}

public final class UIImage {
    public let cgImage: CGImage?
    init() { cgImage = nil }
    /// Finds `<name>.png` among the app's textures and pictures (the harness runs from the repo root).
    public init?(named name: String) {
        let file = name.contains(".") ? name : "\(name).png"
        guard let path = ["Textures", "Pictures"].map({ "Palmkeep/Resources/\($0)/\(file)" }).first(where: { FileManager.default.fileExists(atPath: $0) }) else { return nil }
        cgImage = CGImage(path: path)
    }
    public init?(contentsOfFile path: String) { cgImage = CGImage(path: path) }
    public func byPreparingForDisplay() async -> UIImage? { self }
    public var size: CGSize { .zero }
    public func draw(in rect: CGRect, blendMode: CGBlendMode, alpha: CGFloat) {}
}
