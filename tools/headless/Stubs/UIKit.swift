@_exported import Foundation

// MARK: - UIKit / CoreText

public final class UIColor: @unchecked Sendable {
    public let rgba: SIMD4<Float>
    public init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        rgba = [Float(red), Float(green), Float(blue), Float(alpha)]
    }
    public static let white = UIColor(red: 1, green: 1, blue: 1, alpha: 1)
    public static let black = UIColor(red: 0, green: 0, blue: 0, alpha: 1)
    public static let yellow = UIColor(red: 1, green: 1, blue: 0, alpha: 1)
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

public enum CTTextAlignment { case left, right, center, justified, natural }
public enum CTLineBreakMode { case byWordWrapping, byCharWrapping, byClipping, byTruncatingHead, byTruncatingTail, byTruncatingMiddle }

