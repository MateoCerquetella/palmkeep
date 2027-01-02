@_exported import Foundation
// Type-checking stand-in for the slice of SwiftUI (and RealityView) Palmkeep's UI uses.
// Nothing here renders; it exists so `build.sh --typecheck-only` can catch type errors
// between the UI files and the game code on Linux. Modifiers erase to AnyView.
import RealityKit
@_exported import Observation
@_exported import UIKit

// MARK: - Core

@MainActor @preconcurrency public protocol View {
    associatedtype Body: View = Never
    @ViewBuilder @MainActor var body: Body { get }
}
extension Never: View { public typealias Body = Never }
extension View where Body == Never {
    public var body: Never { fatalError("primitive view") }
}
public struct AnyView: View {
    public init<V: View>(_ v: V) {}
    public typealias Body = Never
}

@resultBuilder public enum ViewBuilder {
    public static func buildExpression<V: View>(_ v: V) -> AnyView { AnyView(v) }
    public static func buildBlock(_ parts: AnyView...) -> AnyView { AnyView(EmptyView()) }
    public static func buildOptional(_ v: AnyView?) -> AnyView { AnyView(EmptyView()) }
    public static func buildEither(first v: AnyView) -> AnyView { v }
    public static func buildEither(second v: AnyView) -> AnyView { v }
    public static func buildLimitedAvailability(_ v: AnyView) -> AnyView { v }
}
public struct EmptyView: View { public init() {}; public typealias Body = Never }

// MARK: - Styles and shapes

public protocol ShapeStyle {}
public struct Color: ShapeStyle, View {
    public typealias Body = Never
    public init(red: Double, green: Double, blue: Double, opacity: Double = 1) {}
    public init(white: Double, opacity: Double = 1) {}
    init() {}
    public static let green = Color(), red = Color(), cyan = Color(), gray = Color(), orange = Color(), black = Color()
    public static let yellow = Color(), clear = Color(), secondary = Color(), accentColor = Color(), purple = Color()
    public static let white = Color()
    public func opacity(_ o: Double) -> Color { self }
}
public struct HierarchicalShapeStyle: ShapeStyle { public static let secondary = HierarchicalShapeStyle() }
extension ShapeStyle where Self == Color {
    public static var orange: Color { .orange }
    public static var yellow: Color { .yellow }
    public static var white: Color { Color.white }
    public static var black: Color { Color.black }
    public static var gray: Color { Color.gray }
    public static var clear: Color { Color.clear }
}
extension ShapeStyle where Self == HierarchicalShapeStyle {
    public static var secondary: HierarchicalShapeStyle { HierarchicalShapeStyle() }
}
public struct UnitPoint {
    public static let top = UnitPoint(), bottom = UnitPoint(), leading = UnitPoint(), trailing = UnitPoint(), center = UnitPoint()
    public static let topLeading = UnitPoint(), topTrailing = UnitPoint(), bottomLeading = UnitPoint(), bottomTrailing = UnitPoint()
}
public struct Gradient { public struct Stop { public init(color: Color, location: CGFloat) {} } }
public struct LinearGradient: ShapeStyle, View {
    public typealias Body = Never
    public init(colors: [Color], startPoint: UnitPoint, endPoint: UnitPoint) {}
    public init(stops: [Gradient.Stop], startPoint: UnitPoint, endPoint: UnitPoint) {}
}
public struct Angle {
    public static func degrees(_ d: Double) -> Angle { Angle() }
}

public protocol Shape: ShapeStyle, View { func path(in rect: CGRect) -> Path }
/// The shapes that come with SwiftUI draw themselves.
public protocol BuiltInShape: Shape {}
extension BuiltInShape { public func path(in rect: CGRect) -> Path { Path() } }
public struct Path {
    public init() {}
    public mutating func move(to p: CGPoint) {}
    public mutating func addLine(to p: CGPoint) {}
    public mutating func addLines(_ lines: [CGPoint]) {}
    public mutating func closeSubpath() {}
}
public struct Rectangle: BuiltInShape { public typealias Body = Never; public init() {} }
public struct ContentShapeKinds { public static let hoverEffect = ContentShapeKinds(), interaction = ContentShapeKinds() }
extension Shape {
    public func fill<S: ShapeStyle>(_ s: S) -> AnyView { AnyView(EmptyView()) }
    public func stroke<S: ShapeStyle>(_ s: S, lineWidth: CGFloat = 1) -> AnyView { AnyView(EmptyView()) }
    /// Real SwiftUI has this on InsettableShape (RoundedRectangle, Capsule, Circle).
    public func strokeBorder<S: ShapeStyle>(_ s: S, lineWidth: CGFloat = 1) -> AnyView { AnyView(EmptyView()) }
    public func trim(from: CGFloat = 0, to: CGFloat = 1) -> TrimmedShape { TrimmedShape() }
}
public struct TrimmedShape: BuiltInShape { public typealias Body = Never }
public enum RoundedCornerStyle { case circular, continuous }
public struct RoundedRectangle: BuiltInShape { public typealias Body = Never; public init(cornerRadius: CGFloat, style: RoundedCornerStyle = .circular) {} }
public struct Capsule: BuiltInShape { public typealias Body = Never; public init() {} }
public struct Circle: BuiltInShape { public typealias Body = Never; public init() {} }
public struct Ellipse: BuiltInShape { public typealias Body = Never; public init() {} }
public struct EllipticalGradient: ShapeStyle, View {
    public typealias Body = Never
    public init(colors: [Color], center: UnitPoint = .center, startRadiusFraction: CGFloat = 0, endRadiusFraction: CGFloat = 0.5) {}
}
public struct RadialGradient: ShapeStyle, View {
    public typealias Body = Never
    public init(colors: [Color], center: UnitPoint, startRadius: CGFloat, endRadius: CGFloat) {}
}

public struct GridItem {
    public enum Size { case fixed(CGFloat), flexible(minimum: CGFloat = 10, maximum: CGFloat = .infinity), adaptive(minimum: CGFloat, maximum: CGFloat = .infinity) }
    public init(_ size: Size = .flexible(), spacing: CGFloat? = nil, alignment: Alignment? = nil) {}
}

public struct Font {
    public enum Weight { case ultraLight, thin, light, regular, medium, semibold, bold, heavy, black }
    public enum Design { case `default`, rounded, monospaced }
    public static let extraLargeTitle = Font(), largeTitle = Font(), title = Font(), title2 = Font(), title3 = Font()
    public static let headline = Font(), body = Font(), callout = Font(), caption = Font(), caption2 = Font(), footnote = Font(), subheadline = Font()
    public static func system(size: CGFloat, weight: Weight = .regular, design: Design = .default) -> Font { Font() }
    public func weight(_ w: Weight) -> Font { self }
    public static func custom(_ name: String, size: CGFloat) -> Font { Font() }
    public enum TextStyle { case extraLargeTitle, largeTitle, title, title2, title3, headline, body, callout, subheadline, footnote, caption, caption2 }
    public static func custom(_ name: String, size: CGFloat, relativeTo: TextStyle) -> Font { Font() }
    public static func custom(_ name: String, fixedSize: CGFloat) -> Font { Font() }
}

public enum HorizontalAlignment { case leading, center, trailing }
public enum VerticalAlignment { case top, center, bottom, firstTextBaseline, lastTextBaseline }
public struct Alignment {
    public static let leading = Alignment(), center = Alignment(), trailing = Alignment(), top = Alignment(), bottom = Alignment(), topLeading = Alignment()
    public static let topTrailing = Alignment(), bottomLeading = Alignment(), bottomTrailing = Alignment()
}
public enum Edge { public struct Set: OptionSet { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }
    public static let horizontal = Set(rawValue: 1), vertical = Set(rawValue: 2), top = Set(rawValue: 4), bottom = Set(rawValue: 8), leading = Set(rawValue: 16), trailing = Set(rawValue: 32) } }
public enum ControlSize { case small, regular, large, extraLarge }
public enum ButtonRole { case destructive, cancel }
public struct AnyTransition {
    public static let opacity = AnyTransition()
    public static func offset(x: CGFloat = 0, y: CGFloat = 0) -> AnyTransition { AnyTransition() }
    public static func asymmetric(insertion: AnyTransition, removal: AnyTransition) -> AnyTransition { AnyTransition() }
    public func combined(with other: AnyTransition) -> AnyTransition { self }
}
public struct Animation {
    public static func easeInOut(duration: Double) -> Animation { Animation() }
    public static func easeIn(duration: Double) -> Animation { Animation() }
    public static func easeOut(duration: Double) -> Animation { Animation() }
    public static func spring(response: Double = 0.5, dampingFraction: Double = 0.8) -> Animation { Animation() }
    public static func spring(duration: Double = 0.5, bounce: Double = 0, blendDuration: Double = 0) -> Animation { Animation() }
    public func delay(_ d: Double) -> Animation { self }
    public func repeatForever(autoreverses: Bool = true) -> Animation { self }
}
public struct ContentTransition {
    public static let identity = ContentTransition(), opacity = ContentTransition()
    public static func numericText(countsDown: Bool = false) -> ContentTransition { ContentTransition() }
}
public struct AccessibilityTraits: OptionSet {
    public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }
    public static let isHeader = AccessibilityTraits(rawValue: 1), isButton = AccessibilityTraits(rawValue: 2), isSelected = AccessibilityTraits(rawValue: 4)
}
@MainActor public func withAnimation<R>(_ a: Animation? = nil, _ body: () throws -> R) rethrows -> R { try body() }
public enum Visibility { case automatic, visible, hidden }

public protocol PrimitiveButtonStyle {}
public struct ButtonStyleConfiguration {
    public struct Label: View { public typealias Body = Never }
    public let label = Label()
    public let isPressed = false
}
@MainActor @preconcurrency public protocol ButtonStyle {
    associatedtype Body: View
    typealias Configuration = ButtonStyleConfiguration
    @ViewBuilder func makeBody(configuration: Configuration) -> Body
}
public struct BorderedProminentButtonStyle: PrimitiveButtonStyle {}
public struct BorderedButtonStyle: PrimitiveButtonStyle {}
extension PrimitiveButtonStyle where Self == BorderedButtonStyle { public static var bordered: Self { .init() } }
public struct PlainButtonStyle: PrimitiveButtonStyle {}
extension PrimitiveButtonStyle where Self == BorderedProminentButtonStyle { public static var borderedProminent: Self { .init() } }
extension PrimitiveButtonStyle where Self == PlainButtonStyle { public static var plain: Self { .init() } }

// MARK: - Views

public struct Text: View {
    public init(_ s: String) {}
    public typealias Body = Never
    public func font(_ f: Font?) -> Text { self }
    public func monospacedDigit() -> Text { self }
    public func tracking(_ t: CGFloat) -> Text { self }
    public func strikethrough(_ on: Bool = true) -> Text { self }
    public func foregroundStyle<S: ShapeStyle>(_ s: S) -> Text { self }
    public static func + (a: Text, b: Text) -> Text { a }
    public enum Case { case uppercase, lowercase }
}
public enum AccessibilityAdjustmentDirection { case increment, decrement }
public enum AccessibilityChildBehavior { case ignore, contain, combine }
public struct Label: View {
    public init(_ title: String, systemImage: String) {}
    public typealias Body = Never
}
public struct Image: View {
    public init(systemName: String) {}
    public init(uiImage: UIImage) {}
    public func resizable() -> Image { self }
    public typealias Body = Never
}
public struct Spacer: View { public init(minLength: CGFloat? = nil) {}; public typealias Body = Never }
public struct Divider: View { public init() {}; public typealias Body = Never }
public struct VStack: View {
    public init(alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> AnyView) {}
    public typealias Body = Never
}
public struct HStack: View {
    public init(alignment: VerticalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> AnyView) {}
    public typealias Body = Never
}
public struct ZStack: View {
    public init(alignment: Alignment = .center, @ViewBuilder content: () -> AnyView) {}
    public typealias Body = Never
}
public struct Group: View {
    public init(@ViewBuilder content: () -> AnyView) {}
    public typealias Body = Never
}
public struct CGSizeStub { public var width: CGFloat = 0; public var height: CGFloat = 0 }
public struct GeometryProxy { public var size = CGSizeStub() }
public struct AnimationTimelineSchedule {
    public static func animation(minimumInterval: Double? = nil, paused: Bool = false) -> AnimationTimelineSchedule { AnimationTimelineSchedule() }
}
public struct TimelineViewDefaultContext { public let date = Date() }
public struct TimelineView: View {
    public init(_ schedule: AnimationTimelineSchedule, @ViewBuilder content: @escaping (TimelineViewDefaultContext) -> AnyView) {}
    public typealias Body = Never
}
public struct GeometryReader: View {
    public init(@ViewBuilder content: @escaping (GeometryProxy) -> AnyView) {}
    public typealias Body = Never
}
public struct ForEach<Data: RandomAccessCollection>: View {
    public init(_ data: Data, @ViewBuilder content: @escaping (Data.Element) -> AnyView) where Data.Element: Identifiable {}
    public init<ID: Hashable>(_ data: Data, id: KeyPath<Data.Element, ID>, @ViewBuilder content: @escaping (Data.Element) -> AnyView) {}
    /// RealityView attachments: `ForEach(items) { Attachment(id:) { ... } }`.
    public init(_ data: Data, content: @escaping (Data.Element) -> Attachment) where Data.Element: Identifiable {}
    public typealias Body = Never
}
public struct Button: View {
    public init(_ title: String, action: @escaping () -> Void) {}
    public init(_ title: String, role: ButtonRole?, action: @escaping () -> Void) {}
    public init(_ title: String, systemImage: String, action: @escaping () -> Void) {}
    public init(_ title: String, systemImage: String, role: ButtonRole?, action: @escaping () -> Void) {}
    public init(action: @escaping () -> Void, @ViewBuilder label: () -> AnyView) {}
    public typealias Body = Never
}
public struct TabView: View {
    public init<SelectionValue: Hashable>(selection: Binding<SelectionValue>, @ViewBuilder content: () -> AnyView) {}
    public init(@ViewBuilder content: () -> AnyView) {}
    public typealias Body = Never
}
public struct Axis { public struct Set: OptionSet, Sendable { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }
    public static let horizontal = Set(rawValue: 1), vertical = Set(rawValue: 2) } }
public struct ScrollView: View {
    public init(@ViewBuilder content: () -> AnyView) {}
    public init(_ axes: Axis.Set, showsIndicators: Bool = true, @ViewBuilder content: () -> AnyView) {}
    public typealias Body = Never
}
public struct LazyVGrid: View {
    public init(columns: [GridItem], alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil,
                @ViewBuilder content: () -> AnyView) {}
    public typealias Body = Never
}
public struct Slider: View {
    public init<V: BinaryFloatingPoint>(value: Binding<V>, in bounds: ClosedRange<V>) {}
    public typealias Body = Never
}
public struct Toggle: View {
    public init(_ title: String, isOn: Binding<Bool>) {}
    public init(isOn: Binding<Bool>, @ViewBuilder label: () -> AnyView) {}
    public typealias Body = Never
}
public struct ProgressView: View {
    public init() {}
    public init(_ title: String) {}
    public init(value: Double, total: Double = 1) {}
    public typealias Body = Never
}

// MARK: - View modifiers

public struct _ViewModifierContent: View { public typealias Body = Never }
@MainActor @preconcurrency public protocol ViewModifier {
    associatedtype Body: View
    typealias Content = _ViewModifierContent
    @ViewBuilder func body(content: Content) -> Body
}

extension View {
    public func modifier<M: ViewModifier>(_ m: M) -> AnyView { AnyView(self) }
    public func font(_ f: Font?) -> AnyView { AnyView(self) }
    public func foregroundStyle<S: ShapeStyle>(_ s: S) -> AnyView { AnyView(self) }
    public func padding() -> AnyView { AnyView(self) }
    public func padding(_ length: CGFloat) -> AnyView { AnyView(self) }
    public func padding(_ edges: Edge.Set, _ length: CGFloat? = nil) -> AnyView { AnyView(self) }
    public func frame(width: CGFloat? = nil, height: CGFloat? = nil, alignment: Alignment = .center) -> AnyView { AnyView(self) }
    public func frame(depth: CGFloat?) -> AnyView { AnyView(self) }
    public func frame(minWidth: CGFloat? = nil, maxWidth: CGFloat? = nil, minHeight: CGFloat? = nil, maxHeight: CGFloat? = nil,
                      alignment: Alignment = .center) -> AnyView { AnyView(self) }
    public func fixedSize() -> AnyView { AnyView(self) }
    public func fixedSize(horizontal: Bool, vertical: Bool) -> AnyView { AnyView(self) }
    public func buttonStyle<S: PrimitiveButtonStyle>(_ s: S) -> AnyView { AnyView(self) }
    public func buttonStyle<S: ButtonStyle>(_ s: S) -> AnyView { AnyView(self) }
    public func textCase(_ c: Text.Case?) -> AnyView { AnyView(self) }
    public func offset(x: CGFloat = 0, y: CGFloat = 0) -> AnyView { AnyView(self) }
    public func offset(z: CGFloat) -> AnyView { AnyView(self) }
    public func contentShape<S: Shape>(_ kind: ContentShapeKinds, _ shape: S) -> AnyView { AnyView(self) }
    public func hoverEffect() -> AnyView { AnyView(self) }
    public func tint(_ c: Color?) -> AnyView { AnyView(self) }
    public func environment<T: AnyObject & Observable>(_ object: T?) -> AnyView { AnyView(self) }
    public func disabled(_ d: Bool) -> AnyView { AnyView(self) }
    public func transition(_ t: AnyTransition) -> AnyView { AnyView(self) }
    public func glassBackgroundEffect() -> AnyView { AnyView(self) }
    public func gesture<G: Gesture>(_ g: G) -> AnyView { AnyView(self) }
    public func simultaneousGesture<G: Gesture>(_ g: G) -> AnyView { AnyView(self) }
    public func background<S: ShapeStyle, Sh: Shape>(_ s: S, in shape: Sh) -> AnyView { AnyView(self) }
    public func background<V: View>(_ v: V) -> AnyView { AnyView(self) }
    public func overlay<V: View>(_ v: V) -> AnyView { AnyView(self) }
    public func overlay<V: View>(alignment: Alignment = .center, @ViewBuilder content: () -> V) -> AnyView { AnyView(self) }
    public func contentTransition(_ t: ContentTransition) -> AnyView { AnyView(self) }
    public func accessibilityAddTraits(_ t: AccessibilityTraits) -> AnyView { AnyView(self) }
    public func tabItem<V: View>(@ViewBuilder _ label: () -> V) -> AnyView { AnyView(self) }
    public func tag<V: Hashable>(_ tag: V) -> AnyView { AnyView(self) }
    public func shadow(color: Color = .black, radius: CGFloat, x: CGFloat = 0, y: CGFloat = 0) -> AnyView { AnyView(self) }
    public func scaleEffect(_ s: CGFloat) -> AnyView { AnyView(self) }
    public func blur(radius: CGFloat, opaque: Bool = false) -> AnyView { AnyView(self) }
    public func scaleEffect(_ s: CGFloat, anchor: UnitPoint) -> AnyView { AnyView(self) }
    public func scaledToFit() -> AnyView { AnyView(self) }
    public func scaledToFill() -> AnyView { AnyView(self) }
    public func clipShape<S: Shape>(_ shape: S) -> AnyView { AnyView(self) }
    public func clipped() -> AnyView { AnyView(self) }
    public func contentShape<S: Shape>(_ shape: S) -> AnyView { AnyView(self) }
    public func background<V: View>(alignment: Alignment = .center, @ViewBuilder content: () -> V) -> AnyView { AnyView(self) }
    public func labelsHidden() -> AnyView { AnyView(self) }
    public func matchedGeometryEffect<ID: Hashable>(id: ID, in namespace: Namespace.ID) -> AnyView { AnyView(self) }
    public func alert(_ title: String, isPresented: Binding<Bool>, @ViewBuilder actions: () -> AnyView, @ViewBuilder message: () -> AnyView) -> AnyView { AnyView(self) }
    public func hoverEffect<C: HoverEffectContent>(isEnabled: Bool = true, body: @escaping @Sendable (EmptyHoverEffectContent, Bool, GeometryProxy) -> C) -> AnyView { AnyView(self) }
    public func saturation(_ s: Double) -> AnyView { AnyView(self) }
    public func colorMultiply(_ c: Color) -> AnyView { AnyView(self) }
    public func mask<V: View>(alignment: Alignment = .center, @ViewBuilder _ mask: () -> V) -> AnyView { AnyView(self) }
    public func accessibilityValue(_ s: String) -> AnyView { AnyView(self) }
    public func accessibilityAdjustableAction(_ handler: @escaping (AccessibilityAdjustmentDirection) -> Void) -> AnyView { AnyView(self) }
    public func opacity(_ o: Double) -> AnyView { AnyView(self) }
    public func persistentSystemOverlays(_ v: Visibility) -> AnyView { AnyView(self) }
    public func upperLimbVisibility(_ v: Visibility) -> AnyView { AnyView(self) }
    public func preferredSurroundingsEffect(_ e: SurroundingsEffect?) -> AnyView { AnyView(self) }
    public func rotationEffect(_ a: Angle) -> AnyView { AnyView(self) }
    public func allowsHitTesting(_ on: Bool) -> AnyView { AnyView(self) }
    public func lineLimit(_ n: Int?) -> AnyView { AnyView(self) }
    public func lineLimit(_ n: Int, reservesSpace: Bool) -> AnyView { AnyView(self) }
    public func multilineTextAlignment(_ a: TextAlignment) -> AnyView { AnyView(self) }
    public func minimumScaleFactor(_ f: CGFloat) -> AnyView { AnyView(self) }
    public func tracking(_ t: CGFloat) -> AnyView { AnyView(self) }
    public func monospacedDigit() -> AnyView { AnyView(self) }
    public func animation<V: Equatable>(_ a: Animation?, value: V) -> AnyView { AnyView(self) }
    public func controlSize(_ s: ControlSize) -> AnyView { AnyView(self) }
    public func task(_ action: @escaping @Sendable () async -> Void) -> AnyView { AnyView(self) }
    public func task<T: Equatable>(id: T, _ action: @escaping @Sendable () async -> Void) -> AnyView { AnyView(self) }
    public func onAppear(perform: (() -> Void)? = nil) -> AnyView { AnyView(self) }
    public func onDisappear(perform: (() -> Void)? = nil) -> AnyView { AnyView(self) }
    public func id<H: Hashable>(_ id: H) -> AnyView { AnyView(self) }
    public func buttonBorderShape(_ shape: ButtonBorderShape) -> AnyView { AnyView(self) }
    public func onChange<V: Equatable>(of value: V, initial: Bool = false, _ action: @escaping (V, V) -> Void) -> AnyView { AnyView(self) }
    public func accessibilityLabel(_ label: String) -> AnyView { AnyView(self) }
    public func accessibilityHidden(_ hidden: Bool) -> AnyView { AnyView(self) }
    public func badge(_ count: Int) -> AnyView { AnyView(self) }
    public func accessibilityElement(children: AccessibilityChildBehavior = .ignore) -> AnyView { AnyView(self) }
    public func accessibilityHint(_ hint: String) -> AnyView { AnyView(self) }
    public func help(_ text: String) -> AnyView { AnyView(self) }
}

public protocol HoverEffectContent {}
public struct EmptyHoverEffectContent: HoverEffectContent {
    public func scaleEffect(_ s: CGFloat) -> EmptyHoverEffectContent { self }
    public func opacity(_ o: Double) -> EmptyHoverEffectContent { self }
}
extension HoverEffectContent {
    public func animation<V: HoverEffectContent>(_ a: Animation?, body: (EmptyHoverEffectContent) -> V) -> V { body(EmptyHoverEffectContent()) }
}

// MARK: - State and environment

@propertyWrapper public struct Namespace {
    public struct ID: Hashable {}
    public init() {}
    public var wrappedValue: ID { ID() }
}

@propertyWrapper public struct State<Value> {
    private let box: Box
    final class Box { var value: Value; init(_ v: Value) { value = v } }
    public init(wrappedValue: Value) { box = Box(wrappedValue) }
    public var wrappedValue: Value {
        get { box.value }
        nonmutating set { box.value = newValue }
    }
    public var projectedValue: Binding<Value> { Binding(get: { box.value }, set: { box.value = $0 }) }
}

@propertyWrapper public struct Binding<Value> {
    private let get: () -> Value
    private let set: (Value) -> Void
    public init(get: @escaping () -> Value, set: @escaping (Value) -> Void) { self.get = get; self.set = set }
    public static func constant(_ v: Value) -> Binding<Value> { Binding(get: { v }, set: { _ in }) }
    public var wrappedValue: Value { get { get() } nonmutating set { set(newValue) } }
    public var projectedValue: Binding<Value> { self }
}
public enum ScenePhase: Equatable { case active, inactive, background }

public struct OpenImmersiveSpaceAction {
    public enum Result { case opened, userCancelled, error }
    @MainActor public func callAsFunction(id: String) async -> Result { .opened }
}
public struct DismissImmersiveSpaceAction {
    @MainActor public func callAsFunction() async {}
}
public struct OpenWindowAction {
    @MainActor public func callAsFunction(id: String) {}
}
public struct DismissWindowAction {
    @MainActor public func callAsFunction(id: String) {}
}
public struct OpenURLAction {
    @MainActor public func callAsFunction(_ url: URL) {}
}
public struct EnvironmentValues {
    public var openURL: OpenURLAction { OpenURLAction() }
    public var openWindow: OpenWindowAction { OpenWindowAction() }
    public var dismissWindow: DismissWindowAction { DismissWindowAction() }
    public var openImmersiveSpace: OpenImmersiveSpaceAction { OpenImmersiveSpaceAction() }
    public var dismissImmersiveSpace: DismissImmersiveSpaceAction { DismissImmersiveSpaceAction() }
    public var scenePhase: ScenePhase { .active }
    public var isEnabled: Bool { true }
    public var accessibilityReduceMotion: Bool { false }
}
@propertyWrapper public struct Environment<Value> {
    public init(_ type: Value.Type) where Value: AnyObject & Observable {}
    public init(_ keyPath: KeyPath<EnvironmentValues, Value>) {}
    public var wrappedValue: Value { fatalError() }
}

public struct SurroundingsEffect: Sendable, Equatable {
    public static let systemDark = SurroundingsEffect()
    public static let semiDark = SurroundingsEffect()
    public static let dark = SurroundingsEffect()
    public static let ultraDark = SurroundingsEffect()
}

// MARK: - App and scenes

public protocol Scene {}
public struct AnyScene: Scene {}
@resultBuilder public enum SceneBuilder {
    public static func buildExpression<S: Scene>(_ s: S) -> AnyScene { AnyScene() }
    public static func buildBlock(_ parts: AnyScene...) -> AnyScene { AnyScene() }
}
@MainActor @preconcurrency public protocol App {
    associatedtype Body: Scene
    @SceneBuilder @MainActor var body: Body { get }
    @MainActor init()
}
extension App { public static func main() {} }

public struct WindowGroup: Scene {
    public init(@ViewBuilder content: () -> AnyView) {}
    public init(id: String, @ViewBuilder content: () -> AnyView) {}
}
public struct ImmersiveSpace: Scene { public init(id: String, @ViewBuilder content: () -> AnyView) {} }

public protocol ImmersionStyle {}
public struct MixedImmersionStyle: ImmersionStyle {}
extension ImmersionStyle where Self == MixedImmersionStyle { public static var mixed: MixedImmersionStyle { .init() } }
public struct FullImmersionStyle: ImmersionStyle {}
extension ImmersionStyle where Self == FullImmersionStyle { public static var full: FullImmersionStyle { .init() } }
public struct ProgressiveImmersionStyle: ImmersionStyle {
    public init() {}
    public init(immersion: ClosedRange<Double>?, initialAmount: Double?) {}
}
extension ImmersionStyle where Self == ProgressiveImmersionStyle { public static var progressive: ProgressiveImmersionStyle { .init() } }

extension Scene {
    public func defaultSize(width: CGFloat, height: CGFloat) -> AnyScene { AnyScene() }
    public func immersionStyle(selection: Binding<any ImmersionStyle>, in styles: any ImmersionStyle...) -> AnyScene { AnyScene() }
    public func windowResizability(_ r: WindowResizability) -> AnyScene { AnyScene() }
    public func windowStyle(_ s: PlainWindowStyle) -> AnyScene { AnyScene() }
}
public struct PlainWindowStyle { public static let plain = PlainWindowStyle() }

public struct WindowResizability: Sendable {
    public static let automatic = WindowResizability()
    public static let contentSize = WindowResizability()
    public static let contentMinSize = WindowResizability()
}

// MARK: - Gestures

public struct Transaction {}
@propertyWrapper public struct GestureState<Value> {
    private let value: Value
    public init(wrappedValue: Value) { value = wrappedValue }
    public var wrappedValue: Value { value }
    public var projectedValue: GestureState<Value> { self }
}

public protocol Gesture {}
public struct Point3D {}
public struct TapGesture: Gesture {
    public init(count: Int = 1) {}
    public func onEnded(_ action: @escaping () -> Void) -> TapGesture { self }
}
public enum CoordinateSpace { case local, global }
public enum SceneRealityCoordinateSpace { case scene }
public struct SpatialTapGesture: Gesture {
    public init() {}
    public func targetedToAnyEntity() -> EntityTargetedGesture { EntityTargetedGesture() }
}
public struct DragGesture: Gesture {
    public struct Value { public var translation: CGSize { .zero } }
    public init(minimumDistance: CGFloat = 10) {}
    public func onChanged(_ action: @escaping (Value) -> Void) -> DragGesture { self }
    public func onEnded(_ action: @escaping (Value) -> Void) -> DragGesture { self }
    public func targetedToAnyEntity() -> EntityTargetedGesture { EntityTargetedGesture() }
}
public struct MagnifyGesture: Gesture {
    public init() {}
    public func targetedToAnyEntity() -> EntityTargetedMagnify { EntityTargetedMagnify() }
}
public struct EntityTargetedMagnify: Gesture {
    public struct Value {
        @MainActor public var entity: Entity { Entity() }
        public var magnification: CGFloat { 1 }
    }
    public func onEnded(_ action: @escaping @MainActor (Value) -> Void) -> EntityTargetedMagnify { self }
    public func onChanged(_ action: @escaping @MainActor (Value) -> Void) -> EntityTargetedMagnify { self }
    public func updating<S>(_ state: GestureState<S>, body: @escaping (Value, inout S, inout Transaction) -> Void) -> EntityTargetedMagnify { self }
}
public struct EntityTargetedGesture: Gesture {
    public struct Value {
        @MainActor public var entity: Entity { Entity() }
        public var location3D: Point3D { Point3D() }
        public func convert(_ p: Point3D, from: CoordinateSpace, to: SceneRealityCoordinateSpace) -> SIMD3<Float> { .zero }
    }
    public func onEnded(_ action: @escaping @MainActor (Value) -> Void) -> EntityTargetedGesture { self }
    public func onChanged(_ action: @escaping @MainActor (Value) -> Void) -> EntityTargetedGesture { self }
    public func updating<S>(_ state: GestureState<S>, body: @escaping (Value, inout S, inout Transaction) -> Void) -> EntityTargetedGesture { self }
}

// MARK: - RealityView

@MainActor public final class ViewAttachmentEntity: Entity {
    public required init() { super.init() }
}
public struct Rect3D { public init() {} }
public struct LocalSpace3D { public static let local = LocalSpace3D() }
public struct SceneSpace3D { public static let scene = SceneSpace3D() }
public struct GeometryProxy3D { public func frame(in space: LocalSpace3D) -> Rect3D { Rect3D() } }
public struct GeometryReader3D: View {
    public init(@ViewBuilder content: @escaping (GeometryProxy3D) -> AnyView) {}
    public typealias Body = Never
}
public struct RealityViewContent {
    @MainActor public func add(_ entity: Entity) {}
    @MainActor public var entities: [Entity] { [] }
    @MainActor public func convert(_ rect: Rect3D, from: LocalSpace3D, to: SceneSpace3D) -> BoundingBox {
        BoundingBox(min: .zero, max: .zero)
    }
    public func subscribe<E>(to event: E.Type, _ handler: @escaping (E) -> Void) -> EventSubscription { EventSubscription() }
}
public struct RealityViewAttachments {
    @MainActor public func entity(for id: some Hashable) -> ViewAttachmentEntity? { nil }
}
public struct Attachment {
    public init<V: View>(id: some Hashable, @ViewBuilder content: () -> V) {}
}
@resultBuilder public enum AttachmentContentBuilder {
    public static func buildExpression(_ a: Attachment) -> [Attachment] { [a] }
    public static func buildExpression<D>(_ f: ForEach<D>) -> [Attachment] { [] }
    public static func buildBlock(_ parts: [Attachment]...) -> [Attachment] { parts.flatMap { $0 } }
}
public struct RealityView: View {
    public init(make: @escaping @MainActor (inout RealityViewContent, RealityViewAttachments) async -> Void,
                update: (@MainActor (inout RealityViewContent, RealityViewAttachments) -> Void)? = nil,
                @AttachmentContentBuilder attachments: () -> [Attachment]) {}
    public init(make: @escaping @MainActor (inout RealityViewContent) async -> Void,
                update: (@MainActor (inout RealityViewContent) -> Void)? = nil) {}
    public typealias Body = Never
}

public struct ButtonBorderShape {
    public static let circle = ButtonBorderShape()
    public static let capsule = ButtonBorderShape()
    public static let roundedRectangle = ButtonBorderShape()
}

public enum TextAlignment { case leading, center, trailing }
