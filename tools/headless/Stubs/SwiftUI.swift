import Foundation
// Type-checking stand-in for the slice of SwiftUI (and RealityView) Palmkeep's UI uses.
// Nothing here renders; it exists so `build.sh --typecheck-ui` can catch type errors
// between the UI files and the game code on Linux.
@_exported import RealityKit
@_exported import Observation

// MARK: - Core

@MainActor @preconcurrency public protocol View {
    associatedtype Body: View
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

public protocol ShapeStyle {}
public protocol Shape: ShapeStyle {}
public struct Color: ShapeStyle, View {
    public typealias Body = Never
    public static let green = Color(), red = Color(), cyan = Color(), gray = Color(), orange = Color()
    public static let yellow = Color(), clear = Color(), secondary = Color(), accentColor = Color(), purple = Color()
    public static let white = Color()
    public func opacity(_ o: Double) -> Color { self }
}
public struct HierarchicalShapeStyle: ShapeStyle { public static let secondary = HierarchicalShapeStyle() }
extension ShapeStyle where Self == Color {
    public static var orange: Color { .orange }
    public static var yellow: Color { .yellow }
    public static var white: Color { .white }
}
extension ShapeStyle where Self == HierarchicalShapeStyle {
    public static var secondary: HierarchicalShapeStyle { HierarchicalShapeStyle() }
}
public struct RoundedRectangle: Shape { public init(cornerRadius: CGFloat) {} }
public struct Capsule: Shape { public init() {} }
public struct Circle: Shape { public init() {} }
public struct GridItem {
    public enum Size { case fixed(CGFloat), flexible(minimum: CGFloat = 10, maximum: CGFloat = .infinity), adaptive(minimum: CGFloat, maximum: CGFloat = .infinity) }
    public init(_ size: Size = .flexible(), spacing: CGFloat? = nil) {}
}
public struct LazyVGrid: View {
    public init(columns: [GridItem], alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil,
                @ViewBuilder content: () -> AnyView) {}
    public typealias Body = Never
}

public struct Font {
    public enum Weight { case bold, semibold, regular, black }
    public static let extraLargeTitle = Font(), title = Font(), title2 = Font(), title3 = Font()
    public static let headline = Font(), body = Font(), callout = Font(), caption = Font(), caption2 = Font(), footnote = Font(), subheadline = Font()
    public func weight(_ w: Weight) -> Font { self }
}

public enum HorizontalAlignment { case leading, center, trailing }
public enum VerticalAlignment { case top, center, bottom }
public enum Edge { public struct Set: OptionSet { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }
    public static let horizontal = Set(rawValue: 1), vertical = Set(rawValue: 2), top = Set(rawValue: 4), bottom = Set(rawValue: 8) } }
public enum ControlSize { case small, regular, large, extraLarge }
public enum ButtonRole { case destructive, cancel }
public struct AnyTransition { public static let opacity = AnyTransition() }
public struct Animation { public static func easeInOut(duration: Double) -> Animation { Animation() } }
public enum Visibility { case automatic, visible, hidden }

public protocol PrimitiveButtonStyle {}
public struct BorderedProminentButtonStyle: PrimitiveButtonStyle {}
public struct PlainButtonStyle: PrimitiveButtonStyle {}
extension PrimitiveButtonStyle where Self == BorderedProminentButtonStyle { public static var borderedProminent: Self { .init() } }
extension PrimitiveButtonStyle where Self == PlainButtonStyle { public static var plain: Self { .init() } }

// MARK: - Views

public struct Text: View {
    public init(_ s: String) {}
    public typealias Body = Never
    public func font(_ f: Font?) -> Text { self }
    public func monospacedDigit() -> Text { self }
}
public enum AccessibilityChildBehavior { case ignore, contain, combine }
public struct Label: View {
    public init(_ title: String, systemImage: String) {}
    public typealias Body = Never
}
public struct Image: View { public init(systemName: String) {}; public typealias Body = Never }
public struct Spacer: View { public init() {}; public typealias Body = Never }
public struct Divider: View { public init() {}; public typealias Body = Never }
public struct VStack: View {
    public init(alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> AnyView) {}
    public typealias Body = Never
}
public struct HStack: View {
    public init(alignment: VerticalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> AnyView) {}
    public typealias Body = Never
}
public struct ForEach<Data: RandomAccessCollection>: View where Data.Element: Identifiable {
    public init(_ data: Data, @ViewBuilder content: @escaping (Data.Element) -> AnyView) {}
    public typealias Body = Never
}
public struct Button: View {
    public init(_ title: String, action: @escaping () -> Void) {}
    public init(_ title: String, role: ButtonRole?, action: @escaping () -> Void) {}
    public init(action: @escaping () -> Void, @ViewBuilder label: () -> AnyView) {}
    public typealias Body = Never
}
public struct ScrollView: View {
    public init(@ViewBuilder content: () -> AnyView) {}
    public typealias Body = Never
}
public struct DisclosureGroup: View {
    public init(_ title: String, @ViewBuilder content: () -> AnyView) {}
    public typealias Body = Never
}
public struct Slider: View {
    public init<V: BinaryFloatingPoint>(value: Binding<V>, in bounds: ClosedRange<V>) {}
    public typealias Body = Never
}
public struct Toggle: View {
    public init(_ title: String, isOn: Binding<Bool>) {}
    public typealias Body = Never
}
public struct ProgressView: View {
    public init(_ title: String) {}
    public init(value: Double, total: Double = 1) {}
    public init(value: Double, total: Double = 1, @ViewBuilder label: () -> AnyView) {}
    public typealias Body = Never
}

// MARK: - Modifiers (all erase to AnyView)

extension View {
    public func font(_ f: Font?) -> AnyView { AnyView(self) }
    public func foregroundStyle<S: ShapeStyle>(_ s: S) -> AnyView { AnyView(self) }
    public func padding() -> AnyView { AnyView(self) }
    public func padding(_ length: CGFloat) -> AnyView { AnyView(self) }
    public func padding(_ edges: Edge.Set, _ length: CGFloat? = nil) -> AnyView { AnyView(self) }
    public func frame(width: CGFloat? = nil, height: CGFloat? = nil) -> AnyView { AnyView(self) }
    public func buttonStyle<S: PrimitiveButtonStyle>(_ s: S) -> AnyView { AnyView(self) }
    public func tint(_ c: Color?) -> AnyView { AnyView(self) }
    public func environment<T: AnyObject & Observable>(_ object: T?) -> AnyView { AnyView(self) }
    public func disabled(_ d: Bool) -> AnyView { AnyView(self) }
    public func transition(_ t: AnyTransition) -> AnyView { AnyView(self) }
    public func glassBackgroundEffect() -> AnyView { AnyView(self) }
    public func gesture<G: Gesture>(_ g: G) -> AnyView { AnyView(self) }
    public func simultaneousGesture<G: Gesture>(_ g: G) -> AnyView { AnyView(self) }
    public func background<S: ShapeStyle, Sh: Shape>(_ s: S, in shape: Sh) -> AnyView { AnyView(self) }
    public func animation<V: Equatable>(_ a: Animation?, value: V) -> AnyView { AnyView(self) }
    public func controlSize(_ s: ControlSize) -> AnyView { AnyView(self) }
    public func task(_ action: @escaping @Sendable () async -> Void) -> AnyView { AnyView(self) }
    public func onAppear(perform: (() -> Void)? = nil) -> AnyView { AnyView(self) }
    public func onDisappear(perform: (() -> Void)? = nil) -> AnyView { AnyView(self) }
    public func buttonBorderShape(_ shape: ButtonBorderShape) -> AnyView { AnyView(self) }
    public func onChange<V: Equatable>(of value: V, initial: Bool = false, _ action: @escaping (V, V) -> Void) -> AnyView { AnyView(self) }
    public func accessibilityLabel(_ label: String) -> AnyView { AnyView(self) }
    public func accessibilityElement(children: AccessibilityChildBehavior = .ignore) -> AnyView { AnyView(self) }
    public func accessibilityHint(_ hint: String) -> AnyView { AnyView(self) }
    public func help(_ text: String) -> AnyView { AnyView(self) }
}

// MARK: - State and environment

@propertyWrapper public struct State<Value> {
    public init(wrappedValue: Value) { self.wrappedValue = wrappedValue }
    public var wrappedValue: Value
}

public struct Binding<Value> {
    public init() {}
    public init(get: @escaping () -> Value, set: @escaping (Value) -> Void) {}
    public static func constant(_ v: Value) -> Binding<Value> { Binding() }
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
public struct EnvironmentValues {
    public var openWindow: OpenWindowAction { OpenWindowAction() }
    public var dismissWindow: DismissWindowAction { DismissWindowAction() }
    public var openImmersiveSpace: OpenImmersiveSpaceAction { OpenImmersiveSpaceAction() }
    public var dismissImmersiveSpace: DismissImmersiveSpaceAction { DismissImmersiveSpaceAction() }
    public var scenePhase: ScenePhase { .active }
}
@propertyWrapper public struct Environment<Value> {
    public init(_ type: Value.Type) where Value: AnyObject & Observable {}
    public init(_ keyPath: KeyPath<EnvironmentValues, Value>) {}
    public var wrappedValue: Value { fatalError() }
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

extension Scene {
    public func defaultSize(width: CGFloat, height: CGFloat) -> AnyScene { AnyScene() }
    public func immersionStyle(selection: Binding<any ImmersionStyle>, in styles: any ImmersionStyle...) -> AnyScene { AnyScene() }
    public func upperLimbVisibility(_ v: Visibility) -> AnyScene { AnyScene() }
}

// MARK: - Gestures

public protocol Gesture {}
public struct Point3D {}
public enum CoordinateSpace { case local, global }
public enum SceneRealityCoordinateSpace { case scene }
public struct SpatialTapGesture: Gesture {
    public init() {}
    public func targetedToAnyEntity() -> EntityTargetedGesture { EntityTargetedGesture() }
}
public struct DragGesture: Gesture {
    public init() {}
    public func targetedToAnyEntity() -> EntityTargetedGesture { EntityTargetedGesture() }
}
public struct EntityTargetedGesture: Gesture {
    public struct Value {
        @MainActor public var entity: Entity { Entity() }
        public var location3D: Point3D { Point3D() }
        public func convert(_ p: Point3D, from: CoordinateSpace, to: SceneRealityCoordinateSpace) -> SIMD3<Float> { .zero }
    }
    public func onEnded(_ action: @escaping @MainActor (Value) -> Void) -> EntityTargetedGesture { self }
    public func onChanged(_ action: @escaping @MainActor (Value) -> Void) -> EntityTargetedGesture { self }
}

// MARK: - RealityView

@MainActor public final class ViewAttachmentEntity: Entity {
    public required init() { super.init() }
}
public struct RealityViewContent {
    @MainActor public func add(_ entity: Entity) {}
    public func subscribe<E>(to event: E.Type, _ handler: @escaping (E) -> Void) -> EventSubscription { EventSubscription() }
}
public struct RealityViewAttachments {
    @MainActor public func entity(for id: String) -> ViewAttachmentEntity? { nil }
}
public struct Attachment {
    public init<V: View>(id: String, @ViewBuilder content: () -> V) {}
}
@resultBuilder public enum AttachmentContentBuilder {
    public static func buildBlock(_ parts: Attachment...) -> [Attachment] { parts }
}
public struct RealityView: View {
    public init(make: @escaping @MainActor (inout RealityViewContent, RealityViewAttachments) async -> Void,
                update: (@MainActor (inout RealityViewContent, RealityViewAttachments) -> Void)? = nil,
                @AttachmentContentBuilder attachments: () -> [Attachment]) {}
    public typealias Body = Never
}

public struct ButtonBorderShape {
    public static let circle = ButtonBorderShape()
    public static let capsule = ButtonBorderShape()
    public static let roundedRectangle = ButtonBorderShape()
}
