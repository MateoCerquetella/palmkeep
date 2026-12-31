// Headless stand-ins for the Apple frameworks Palmkeep's game code uses, so the real
// game logic compiles and runs on Linux. Signatures follow the visionOS 2 SDK; behaviour
// is the minimum the game needs (real transform math, no rendering, no audio).
// Physics is NOT simulated here: the harness integrates dynamic bodies itself.
import Foundation
// UIColor and UIFont come from UIKit, which (like the real RealityKit) this does not re-export.
import UIKit

// MARK: - simd

public typealias simd_float4 = SIMD4<Float>

public struct simd_float4x4 {
    public var columns: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
    public init(_ c0: SIMD4<Float>, _ c1: SIMD4<Float>, _ c2: SIMD4<Float>, _ c3: SIMD4<Float>) {
        columns = (c0, c1, c2, c3)
    }
    public static var identity: simd_float4x4 {
        simd_float4x4([1, 0, 0, 0], [0, 1, 0, 0], [0, 0, 1, 0], [0, 0, 0, 1])
    }
    public static func * (a: simd_float4x4, b: simd_float4x4) -> simd_float4x4 {
        func mul(_ v: SIMD4<Float>) -> SIMD4<Float> {
            a.columns.0 * v.x + a.columns.1 * v.y + a.columns.2 * v.z + a.columns.3 * v.w
        }
        return simd_float4x4(mul(b.columns.0), mul(b.columns.1), mul(b.columns.2), mul(b.columns.3))
    }
    public static func * (a: simd_float4x4, v: SIMD4<Float>) -> SIMD4<Float> {
        a.columns.0 * v.x + a.columns.1 * v.y + a.columns.2 * v.z + a.columns.3 * v.w
    }
    /// (Of a place: a turn and a move, no scale.)
    public var inverse: simd_float4x4 {
        let (x, y, z, t) = columns
        func along(_ a: SIMD4<Float>) -> Float { -(a * t).sum() }
        return simd_float4x4([x.x, y.x, z.x, 0], [x.y, y.y, z.y, 0], [x.z, y.z, z.z, 0], [along(x), along(y), along(z), 1])
    }
}
public let matrix_identity_float4x4 = simd_float4x4.identity

public struct simd_quatf: Equatable {
    public var vector: SIMD4<Float> // ix, iy, iz, r
    public init(ix: Float, iy: Float, iz: Float, r: Float) { vector = [ix, iy, iz, r] }
    public init(vector: SIMD4<Float>) { self.vector = vector }
    public init(angle: Float, axis: SIMD3<Float>) {
        let len = (axis * axis).sum().squareRoot()
        let n = len > 0 ? axis / len : SIMD3<Float>(0, 1, 0)
        let s = Foundation.sin(angle / 2)
        vector = [n.x * s, n.y * s, n.z * s, Foundation.cos(angle / 2)]
    }
    public var imag: SIMD3<Float> { SIMD3(vector.x, vector.y, vector.z) }
    public var real: Float { vector.w }
    public var conjugate: simd_quatf { simd_quatf(ix: -vector.x, iy: -vector.y, iz: -vector.z, r: vector.w) }
    public var inverse: simd_quatf { simd_quatf(vector: SIMD4<Float>(-vector.x, -vector.y, -vector.z, vector.w) / (vector * vector).sum()) }
    public static func * (a: simd_quatf, b: simd_quatf) -> simd_quatf {
        let v = a.imag * b.real + b.imag * a.real + cross(a.imag, b.imag)
        let w = a.real * b.real - (a.imag * b.imag).sum()
        return simd_quatf(ix: v.x, iy: v.y, iz: v.z, r: w)
    }
    public func act(_ p: SIMD3<Float>) -> SIMD3<Float> {
        let t = cross(imag, p) * 2
        return p + t * real + cross(imag, t)
    }
}

@inline(__always) func cross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
    SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}

public func simd_slerp(_ a: simd_quatf, _ b: simd_quatf, _ t: Float) -> simd_quatf {
    var bv = b.vector
    var d = (a.vector * bv).sum()
    if d < 0 { bv = -bv; d = -d }
    var v = a.vector + (bv - a.vector) * t
    let l = (v * v).sum().squareRoot()
    if l > 1e-6 { v /= l }
    return simd_quatf(vector: v)
}
public func simd_dot(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { (a * b).sum() }
public func simd_dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { (a * b).sum() }
public func simd_length_squared(_ v: SIMD2<Float>) -> Float { (v * v).sum() }
public func simd_length_squared(_ v: SIMD3<Float>) -> Float { (v * v).sum() }
public func simd_length(_ v: SIMD2<Float>) -> Float { simd_length_squared(v).squareRoot() }
public func simd_length(_ v: SIMD3<Float>) -> Float { simd_length_squared(v).squareRoot() }
public func simd_distance(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { simd_length(a - b) }
public func simd_distance(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { simd_length(a - b) }
public func simd_normalize(_ v: SIMD3<Float>) -> SIMD3<Float> { v / simd_length(v) }
public func simd_normalize(_ v: SIMD2<Float>) -> SIMD2<Float> { v / simd_length(v) }
public func simd_cross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> { SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x) }

// MARK: - QuartzCore

/// The harness drives this clock so hand velocities are measured in simulated time.
nonisolated(unsafe) public var headlessMediaTime: Double = 0
public func CACurrentMediaTime() -> Double { headlessMediaTime }

// MARK: - Resources

public struct BoundingBox {
    public var min: SIMD3<Float>
    public var max: SIMD3<Float>
    public var center: SIMD3<Float> { (min + max) / 2 }
    public var extents: SIMD3<Float> { max - min }
    public init(min: SIMD3<Float>, max: SIMD3<Float>) { self.min = min; self.max = max }
}

@MainActor
public enum MeshBuffers {
    public struct Positions { public let elements: [SIMD3<Float>]; public init(_ e: [SIMD3<Float>]) { elements = e } }
    public struct Normals { public let elements: [SIMD3<Float>]; public init(_ e: [SIMD3<Float>]) { elements = e } }
    public struct TextureCoordinates { public let elements: [SIMD2<Float>]; public init(_ e: [SIMD2<Float>]) { elements = e } }
    public struct Tangents { public let elements: [SIMD3<Float>]; public init(_ e: [SIMD3<Float>]) { elements = e } }
}

public struct MeshDescriptor {
    public enum Primitives { case triangles([UInt32]) }
    public var name: String
    public var positions = MeshBuffers.Positions([])
    public var normals: MeshBuffers.Normals?
    public var tangents: MeshBuffers.Tangents?
    public var bitangents: MeshBuffers.Tangents?
    public var textureCoordinates: MeshBuffers.TextureCoordinates?
    public var primitives: Primitives?
    public init(name: String = "") { self.name = name }
}

public final class MeshResource {
    public typealias Font = UIFont
    public let kind: String
    public let bounds: BoundingBox
    init(_ kind: String, half: SIMD3<Float>) {
        self.kind = kind
        bounds = BoundingBox(min: -half, max: half)
    }
    public static func generateSphere(radius: Float) -> MeshResource { MeshResource("sphere", half: SIMD3(repeating: radius)) }
    public static func generateBox(size: SIMD3<Float>, cornerRadius: Float = 0) -> MeshResource { MeshResource("box", half: size / 2) }
    public static func generateBox(width: Float, height: Float, depth: Float, cornerRadius: Float = 0, splitFaces: Bool = false) -> MeshResource {
        MeshResource("box", half: SIMD3(width, height, depth) / 2)
    }
    public static func generateCylinder(height: Float, radius: Float) -> MeshResource { MeshResource("cylinder", half: SIMD3(radius, height / 2, radius)) }
    public static func generateCone(height: Float, radius: Float) -> MeshResource { MeshResource("cone", half: SIMD3(radius, height / 2, radius)) }
    public static func generatePlane(width: Float, depth: Float, cornerRadius: Float = 0) -> MeshResource { MeshResource("plane", half: SIMD3(width / 2, 0, depth / 2)) }
    public static func generatePlane(width: Float, height: Float, cornerRadius: Float = 0) -> MeshResource { MeshResource("plane", half: SIMD3(width / 2, height / 2, 0)) }
    /// Custom meshes: the stub keeps the name and the points' bounds.
    public static func generate(from descriptors: [MeshDescriptor]) throws -> MeshResource {
        let pts = descriptors.flatMap { $0.positions.elements }
        var half = SIMD3<Float>.zero
        for p in pts { half = SIMD3(max(half.x, abs(p.x)), max(half.y, abs(p.y)), max(half.z, abs(p.z))) }
        // A flat ring (Models.annulus) is recorded as "annulus:<inner/outer>" so the renderer can rebuild it.
        let radii = pts.map { ($0.x * $0.x + $0.z * $0.z).squareRoot() }
        if let lo = radii.min(), let hi = radii.max(), hi > 0, pts.allSatisfy({ abs($0.y) < 1e-5 }) {
            return MeshResource("annulus:\(lo / hi)", half: SIMD3(hi, 0, hi))
        }
        return MeshResource(descriptors.first?.name ?? "mesh", half: half)
    }
    public static func generateText(_ string: String, extrusionDepth: Float = 0.25, font: Font = .systemFont(ofSize: 0.1),
                                    containerFrame: CGRect = .zero, alignment: CTTextAlignment = .left,
                                    lineBreakMode: CTLineBreakMode = .byTruncatingTail) -> MeshResource {
        let w = Float(font.size) * 0.6 * Float(string.count)
        let m = MeshResource("text:\(string)", half: SIMD3(w / 2, Float(font.size) / 2, extrusionDepth / 2))
        return m
    }
}

public struct ShapeResource {
    public var size: SIMD3<Float>
    public var offset: SIMD3<Float> = .zero
    public static func generateBox(size: SIMD3<Float>) -> ShapeResource { ShapeResource(size: size) }
    public static func generateBox(width: Float, height: Float, depth: Float) -> ShapeResource { ShapeResource(size: SIMD3(width, height, depth)) }
    public func offsetBy(rotation: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), translation: SIMD3<Float> = .zero) -> ShapeResource {
        var copy = self
        copy.offset += translation
        return copy
    }
}

public enum MaterialScalarParameter: ExpressibleByFloatLiteral {
    case float(Float)
    public init(floatLiteral value: Float) { self = .float(value) }
}

public protocol Material {}

public struct SimpleMaterial: Material {
    public var color: UIColor
    public init(color: UIColor, roughness: MaterialScalarParameter = 0.0, isMetallic: Bool) { self.color = color }
}

/// Mirrors the real SDK: blending opacity is `PhysicallyBasedMaterial.Opacity`, not a scalar parameter.
public struct PhysicallyBasedMaterial: Material {
    public struct Opacity: ExpressibleByFloatLiteral {
        public var scale: Float
        public var texture: MaterialParameters.Texture?
        public init(scale: Float = 1, texture: MaterialParameters.Texture? = nil) { self.scale = scale; self.texture = texture }
        public init(floatLiteral value: Float) { scale = value }
    }
    public enum Blending { case opaque; case transparent(opacity: Opacity) }
    public struct BaseColor {
        public var tint: UIColor
        public var texture: MaterialParameters.Texture?
        public init(tint: UIColor = .white, texture: MaterialParameters.Texture? = nil) { self.tint = tint; self.texture = texture }
    }
    public struct EmissiveColor {
        public var color: UIColor
        public var texture: MaterialParameters.Texture?
        public init(color: UIColor = .black, texture: MaterialParameters.Texture? = nil) { self.color = color; self.texture = texture }
    }
    public struct Roughness: ExpressibleByFloatLiteral {
        public var scale: Float
        public var texture: MaterialParameters.Texture?
        public init(floatLiteral v: Float) { scale = v }
        public init(scale: Float = 1, texture: MaterialParameters.Texture? = nil) { self.scale = scale; self.texture = texture }
    }
    public struct Normal { public var texture: MaterialParameters.Texture?; public init(texture: MaterialParameters.Texture? = nil) { self.texture = texture } }
    public struct Clearcoat { public var scale: Float; public init(scale: Float = 1) { self.scale = scale } }
    public struct ClearcoatRoughness { public var scale: Float; public init(scale: Float = 1) { self.scale = scale } }
    public struct TextureCoordinateTransform {
        public var offset: SIMD2<Float>
        public var scale: SIMD2<Float>
        public var rotation: Float
        public init(offset: SIMD2<Float> = .zero, scale: SIMD2<Float> = .one, rotation: Float = 0) {
            self.offset = offset; self.scale = scale; self.rotation = rotation
        }
    }
    public struct Metallic: ExpressibleByFloatLiteral { public var scale: Float; public init(floatLiteral v: Float) { scale = v } }
    public var baseColor = BaseColor()
    public var emissiveColor = EmissiveColor()
    public var emissiveIntensity: Float = 1
    public var roughness = Roughness(floatLiteral: 1)
    public var metallic = Metallic(floatLiteral: 0)
    public var normal = Normal()
    public var clearcoat = Clearcoat(scale: 0)
    public var clearcoatRoughness = ClearcoatRoughness(scale: 0)
    public var textureCoordinateTransform = TextureCoordinateTransform()
    public var blending: Blending = .opaque
    public init() {}
}

public enum MaterialParameters {
    public struct Texture { public let resource: TextureResource; public init(_ resource: TextureResource) { self.resource = resource } }
}

public final class TextureResource {
    public enum Semantic { case color, normal, raw, hdrColor, scalar }
    public struct CreateOptions { public var semantic: Semantic?; public init(semantic: Semantic?) { self.semantic = semantic } }
    /// The image file it came from (headless only).
    public let path: String
    /// How many have been read (headless only).
    nonisolated(unsafe) public static var made = 0
    public init(image: CGImage, withName resourceName: String? = nil, options: CreateOptions) throws {
        path = image.path
        Self.made += 1
    }
}

public struct UnlitMaterial: Material {
    public typealias Blending = PhysicallyBasedMaterial.Blending
    public typealias BaseColor = PhysicallyBasedMaterial.BaseColor
    public var color: BaseColor
    public var blending: Blending = .opaque
    public var writesDepth = true
    public var faceCulling: MaterialParameterTypes.FaceCulling = .back
    public init(color: UIColor = .white) { self.color = BaseColor(tint: color) }
    public init(applyPostProcessToneMap: Bool) { color = BaseColor() }
    public init(program: Program) { color = BaseColor() }
    public struct Program {
        public struct Descriptor {
            public var blendMode: MaterialParameterTypes.BlendMode?
            public var applyPostProcessToneMap = true
            public init() {}
        }
        public init(descriptor: Descriptor) async {}
    }
}

public enum MaterialParameterTypes {
    public enum BlendMode { case alpha, add }
    public enum FaceCulling { case none, front, back }
}

public final class AudioFileResource {
    public let name: String
    public let loops: Bool
    init(name: String, loops: Bool = false) { self.name = name; self.loops = loops }
    public enum LoadingStrategy { case preload, stream }
    public struct Configuration {
        public var loadingStrategy: LoadingStrategy
        public var shouldLoop: Bool
        public init(loadingStrategy: LoadingStrategy = .preload, shouldLoop: Bool = false) {
            self.loadingStrategy = loadingStrategy
            self.shouldLoop = shouldLoop
        }
    }
    public static func load(named name: String) throws -> AudioFileResource { AudioFileResource(name: name) }
    public static func load(named name: String, configuration: Configuration) throws -> AudioFileResource {
        AudioFileResource(name: name, loops: configuration.shouldLoop)
    }
}

@MainActor
public final class AudioPlaybackController {
    public var gain: Double = 0
    public var speed: Double = 1
    public let resource: AudioFileResource
    init(resource: AudioFileResource) { self.resource = resource }
    public func fade(to gain: Double, duration: TimeInterval) { self.gain = gain }
    public func stop() {}
}
public struct AmbientAudioComponent: Component { public init() {} }
public enum Audio {
    public typealias Decibel = Double
    public enum DistanceAttenuation { case rolloff(factor: Double) }
}
public struct SpatialAudioComponent: Component {
    public var gain: Audio.Decibel
    public init(gain: Audio.Decibel = 0, distanceAttenuation: Audio.DistanceAttenuation = .rolloff(factor: 1)) { self.gain = gain }
}

/// Every sound the game starts, for the harness to inspect.
@MainActor public var headlessAudioLog: [String] = []

// MARK: - Components

public protocol Component {}
extension Component { public static func registerComponent() {} }

public struct ComponentSet {
    var storage: [ObjectIdentifier: Any] = [:]
    public subscript<T: Component>(_ type: T.Type) -> T? {
        get { storage[ObjectIdentifier(type)] as? T }
        set { storage[ObjectIdentifier(type)] = newValue }
    }
    public mutating func set<T: Component>(_ component: T) { storage[ObjectIdentifier(T.self)] = component }
    public mutating func remove<T: Component>(_ type: T.Type) { storage[ObjectIdentifier(type)] = nil }
    public func has<T: Component>(_ type: T.Type) -> Bool { storage[ObjectIdentifier(type)] != nil }
}

public struct CollisionComponent: Component {
    public enum Mode { case `default`, trigger }
    public var shapes: [ShapeResource]
    public var mode: Mode = .default
    public init(shapes: [ShapeResource]) { self.shapes = shapes }
}

public enum PhysicsBodyMode { case `static`, kinematic, dynamic }

public struct PhysicsMassProperties { public static let `default` = PhysicsMassProperties() }

public final class PhysicsMaterialResource {
    public let friction: Float
    public let restitution: Float
    init(friction: Float, restitution: Float) { self.friction = friction; self.restitution = restitution }
    public static func generate(friction: Float = 0.8, restitution: Float = 0.8) -> PhysicsMaterialResource {
        PhysicsMaterialResource(friction: friction, restitution: restitution)
    }
}

public struct PhysicsBodyComponent: Component {
    public var mode: PhysicsBodyMode
    public var material: PhysicsMaterialResource?
    public var isContinuousCollisionDetectionEnabled = false
    public init(massProperties: PhysicsMassProperties = .default, material: PhysicsMaterialResource? = nil, mode: PhysicsBodyMode = .dynamic) {
        self.mode = mode
        self.material = material
    }
}

public struct PhysicsMotionComponent: Component {
    public var linearVelocity: SIMD3<Float>
    public var angularVelocity: SIMD3<Float>
    public init(linearVelocity: SIMD3<Float> = .zero, angularVelocity: SIMD3<Float> = .zero) {
        self.linearVelocity = linearVelocity
        self.angularVelocity = angularVelocity
    }
}

public struct InputTargetComponent: Component { public init() {} }
public struct HoverEffectComponent: Component {
    public struct HighlightHoverEffectStyle { public init(color: UIColor, strength: Float) {} }
    public struct HoverEffect { public static func highlight(_ style: HighlightHoverEffectStyle) -> HoverEffect { HoverEffect() } }
    public init() {}
    public init(_ effect: HoverEffect) {}
}
public struct BillboardComponent: Component { public init() {} }
public struct WorldComponent: Component { public init() {} }
public struct PortalComponent: Component {
    public enum ClippingMode {
        public enum Plane { case positiveX, negativeX, positiveY, negativeY, positiveZ, negativeZ }
        case disabled
        case plane(Plane)
    }
    public enum CrossingMode { case disabled, plane(ClippingMode.Plane) }
    public var target: Entity?
    public var clippingMode: ClippingMode = .disabled
    public var crossingMode: CrossingMode = .disabled
    public init(target: Entity) { self.target = target }
}
public struct PortalMaterial: Material { public init() {} }
public struct PortalCrossingComponent: Component { public init() {} }
public struct OpacityComponent: Component {
    public var opacity: Float
    public init(opacity: Float) { self.opacity = opacity }
}
public enum HeadlessAssetError: Error { case unavailable(String) }
public struct GroundingShadowComponent: Component {
    public var castsShadow: Bool
    public init(castsShadow: Bool) { self.castsShadow = castsShadow }
}
public struct ModelComponent: Component {
    public var mesh: MeshResource
    public var materials: [any Material]
    public init(mesh: MeshResource, materials: [any Material]) { self.mesh = mesh; self.materials = materials }
}

// MARK: - Animation

public protocol AnimationDefinition {
    var name: String { get }
}
public enum AnimationRepeatMode { case none, `repeat`, autoReverse, cumulative }
public struct AnimationFillMode: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let forwards = AnimationFillMode(rawValue: 1)
    public static let backwards = AnimationFillMode(rawValue: 2)
}
/// Headless: a named clip with a duration; nothing is evaluated.
public struct HeadlessClip: AnimationDefinition {
    public var name: String
    public var duration: Double
    public init(name: String, duration: Double) { self.name = name; self.duration = duration }
}
public struct AnimationView: AnimationDefinition {
    public var name: String
    public var source: any AnimationDefinition
    public var repeatMode: AnimationRepeatMode
    public var trimStart: TimeInterval?
    public var trimEnd: TimeInterval?
    public init(source: any AnimationDefinition, name: String = "", bindTarget: String? = nil, blendLayer: Int32 = 0,
                repeatMode: AnimationRepeatMode = .none, fillMode: AnimationFillMode = [],
                trimStart: TimeInterval? = nil, trimEnd: TimeInterval? = nil, trimDuration: TimeInterval? = nil,
                offset: TimeInterval = 0, delay: TimeInterval = 0, speed: Float = 1) {
        self.name = name
        self.source = source
        self.repeatMode = repeatMode
        self.trimStart = trimStart
        self.trimEnd = trimEnd
    }
}
public final class AnimationResource {
    public let definition: any AnimationDefinition
    public init(definition: any AnimationDefinition) { self.definition = definition }
    public static func generate(with definition: any AnimationDefinition) throws -> AnimationResource {
        if let view = definition as? AnimationView, let a = view.trimStart, let b = view.trimEnd, b <= a {
            throw HeadlessAssetError.unavailable("empty trim for \(view.name)")
        }
        return AnimationResource(definition: definition)
    }
}
public final class AnimationPlaybackController {
    public var speed: Float = 1
    public private(set) var isPaused: Bool
    public var isComplete = false
    public let clip: String
    init(clip: String, paused: Bool) { self.clip = clip; self.isPaused = paused }
    public func pause() { isPaused = true }
    public func resume() { isPaused = false }
    public func stop() {}
}

// MARK: - Entity

public struct Transform: Equatable {
    public var scale: SIMD3<Float>
    public var rotation: simd_quatf
    public var translation: SIMD3<Float>
    public static let identity = Transform()
    public init(scale: SIMD3<Float> = .one, rotation: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), translation: SIMD3<Float> = .zero) {
        self.scale = scale
        self.rotation = rotation
        self.translation = translation
    }
}

@MainActor
open class Entity: Identifiable {
    public typealias ID = UInt64
    nonisolated(unsafe) static var nextID: UInt64 = 1

    public let id: UInt64
    public var name: String = ""
    public var position: SIMD3<Float> = .zero
    public var orientation = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    public var scale: SIMD3<Float> = .one
    public var transform: Transform {
        get { Transform(scale: scale, rotation: orientation, translation: position) }
        set { (scale, orientation, position) = (newValue.scale, newValue.rotation, newValue.translation) }
    }
    public var isEnabled = true
    public var isEnabledInHierarchy: Bool { isEnabled && (parent?.isEnabledInHierarchy ?? true) }
    public var components = ComponentSet()
    public var availableAnimations: [AnimationResource] = []
    /// Headless: the last clip started on this entity.
    public private(set) var headlessPlaying: AnimationPlaybackController?
    public private(set) weak var parent: Entity?
    var childList: [Entity] = []
    /// Like RealityKit's: a plain Collection (no `last`, no index math the real one lacks).
    public var children: ChildCollection { ChildCollection(items: childList) }
    public struct ChildCollection: Collection {
        let items: [Entity]
        public var startIndex: Int { items.startIndex }
        public var endIndex: Int { items.endIndex }
        public func index(after i: Int) -> Int { i + 1 }
        public subscript(i: Int) -> Entity { items[i] }
    }

    /// Headless: how many there are right now, in the scene or not (harness/Leaks).
    nonisolated(unsafe) public static var alive = 0

    public required init() {
        id = Entity.nextID
        Entity.nextID += 1
        Entity.alive += 1
    }

    deinit { Entity.alive -= 1 }

    /// Headless: keeping the world transform keeps the position and the turn, not the scale.
    public func addChild(_ child: Entity, preservingWorldTransform: Bool = false) {
        let kept = preservingWorldTransform ? (child.position(relativeTo: nil), child.orientation(relativeTo: nil)) : nil
        child.removeFromParent()
        child.parent = self
        childList.append(child)
        if let kept {
            child.setPosition(kept.0, relativeTo: nil)
            child.setOrientation(kept.1, relativeTo: nil)
        }
    }

    /// Headless: a view attachment reports the size the harness gave it; anything else is empty.
    public var headlessSize: SIMD3<Float> = .zero
    public func visualBounds(relativeTo: Entity?) -> BoundingBox {
        BoundingBox(min: -headlessSize / 2, max: headlessSize / 2)
    }

    public func removeFromParent() {
        guard let parent else { return }
        parent.childList.removeAll { $0 === self }
        self.parent = nil
    }

    // Local space <-> world space
    func localToWorld(_ p: SIMD3<Float>) -> SIMD3<Float> {
        let inParent = position + orientation.act(p * scale)
        return parent?.localToWorld(inParent) ?? inParent
    }

    func worldToLocal(_ p: SIMD3<Float>) -> SIMD3<Float> {
        let inParent = parent?.worldToLocal(p) ?? p
        return orientation.conjugate.act(inParent - position) / scale
    }

    func worldRotation() -> simd_quatf {
        (parent?.worldRotation() ?? simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)) * orientation
    }

    public func position(relativeTo reference: Entity?) -> SIMD3<Float> {
        let world = parent?.localToWorld(position) ?? position
        return reference?.worldToLocal(world) ?? world
    }

    public func setPosition(_ p: SIMD3<Float>, relativeTo reference: Entity?) {
        let world = reference?.localToWorld(p) ?? p
        position = parent?.worldToLocal(world) ?? world
    }

    public func convert(position p: SIMD3<Float>, from reference: Entity?) -> SIMD3<Float> {
        let world = reference?.localToWorld(p) ?? p
        return worldToLocal(world)
    }

    public func convert(position p: SIMD3<Float>, to reference: Entity?) -> SIMD3<Float> {
        let world = localToWorld(p)
        return reference?.worldToLocal(world) ?? world
    }

    public func orientation(relativeTo reference: Entity?) -> simd_quatf {
        let world = worldRotation()
        return reference.map { $0.worldRotation().conjugate * world } ?? world
    }

    public func setOrientation(_ q: simd_quatf, relativeTo reference: Entity?) {
        let world = (reference?.worldRotation() ?? simd_quatf(angle: 0, axis: SIMD3(0, 1, 0))) * q
        let parentWorld = parent?.worldRotation() ?? simd_quatf(angle: 0, axis: SIMD3(0, 1, 0))
        orientation = parentWorld.conjugate * world
    }

    public func convert(direction d: SIMD3<Float>, to reference: Entity?) -> SIMD3<Float> {
        let world = worldRotation().act(d)
        return reference?.worldRotation().conjugate.act(world) ?? world
    }

    public func convert(direction d: SIMD3<Float>, from reference: Entity?) -> SIMD3<Float> {
        let world = reference?.worldRotation().act(d) ?? d
        return worldRotation().conjugate.act(world)
    }

    public func findEntity(named name: String) -> Entity? {
        for child in children {
            if child.name == name { return child }
            if let found = child.findEntity(named: name) { return found }
        }
        return nil
    }

    public func clone(recursive: Bool) -> Self {
        let copy = type(of: self).init()
        copy.name = name
        copy.position = position
        copy.orientation = orientation
        copy.scale = scale
        copy.isEnabled = isEnabled
        copy.components = components
        copy.availableAnimations = availableAnimations
        if let from = self as? ModelEntity, let to = copy as? ModelEntity { to.headlessSkeleton(from.jointNames, from.jointTransforms) }
        if recursive {
            for child in children { copy.addChild(child.clone(recursive: true)) }
        }
        return copy
    }

    /// Headless builds have no USDZ loader: this always throws, and the harness installs
    /// stand-in templates through `Art.install` instead.
    public convenience init(named name: String, in bundle: Bundle? = nil) async throws {
        self.init()
        throw HeadlessAssetError.unavailable(name)
    }

    public enum ForwardDirection { case positiveZ, negativeZ }

    public func look(at target: SIMD3<Float>, from p: SIMD3<Float>, upVector: SIMD3<Float> = SIMD3(0, 1, 0),
                     relativeTo reference: Entity?, forward: ForwardDirection = .negativeZ) {
        setPosition(p, relativeTo: reference)
        let d = target - p
        let back = forward == .negativeZ
        let yaw = atan2(d.x, d.z) + (back ? .pi : 0)
        let pitch = atan2(d.y, (d.x * d.x + d.z * d.z).squareRoot()) * (back ? 1 : -1)
        orientation = simd_quatf(angle: yaw, axis: SIMD3(0, 1, 0)) * simd_quatf(angle: pitch, axis: SIMD3(1, 0, 0))
        precondition(!orientation.vector.x.isNaN, "look(at:) produced NaN")
    }

    @discardableResult
    public func playAnimation(_ animation: AnimationResource, transitionDuration: TimeInterval = 0,
                              startsPaused: Bool = false) -> AnimationPlaybackController {
        let controller = AnimationPlaybackController(clip: animation.definition.name, paused: startsPaused)
        headlessPlaying = controller
        return controller
    }

    @discardableResult
    public func playAudio(_ resource: AudioFileResource) -> AudioPlaybackController {
        headlessAudioLog.append(resource.name)
        return AudioPlaybackController(resource: resource)
    }

    /// All descendants, depth-first (harness helper).
    public func descendants() -> [Entity] {
        children.flatMap { [$0] + $0.descendants() }
    }
}

@MainActor
open class ModelEntity: Entity {
    public var model: ModelComponent? {
        get { components[ModelComponent.self] }
        set { components[ModelComponent.self] = newValue }
    }
    public required init() { super.init() }
    public init(mesh: MeshResource, materials: [any Material]) {
        super.init()
        model = ModelComponent(mesh: mesh, materials: materials)
    }

    /// A skinned mesh's joints ("root/Hips/Chest"), each from its parent. Headless: nothing moves them but the harness.
    public private(set) var jointNames: [String] = []
    public var jointTransforms: [Transform] = []
    public func headlessSkeleton(_ names: [String], _ transforms: [Transform]) { (jointNames, jointTransforms) = (names, transforms) }
}

public struct AnchoringComponent: Component {
    public enum Target { case head }
}
@MainActor
open class AnchorEntity: Entity {
    public required init() { super.init() }
    public init(_ target: AnchoringComponent.Target) { super.init() }
}

public struct PointLightComponent: Component {
    public var color: UIColor = .white
    public var intensity: Float = 0
    public var attenuationRadius: Float = 10
    public init(color: UIColor = .white, intensity: Float = 26963.76, attenuationRadius: Float = 10) {
        self.color = color
        self.intensity = intensity
        self.attenuationRadius = attenuationRadius
    }
}

@MainActor
open class PointLight: Entity {
    public var light: PointLightComponent {
        get { components[PointLightComponent.self] ?? PointLightComponent() }
        set { components[PointLightComponent.self] = newValue }
    }
    public required init() { super.init() }
}

// MARK: - Events

public struct DirectionalLightComponent: Component { public init(color: UIColor = .white, intensity: Float = 2145) {} }
public struct SpotLightComponent: Component {
    public init(color: UIColor = .white, intensity: Float = 6740.94, innerAngleInDegrees: Float = 45, outerAngleInDegrees: Float = 60, attenuationRadius: Float = 10) {}
}
public final class EnvironmentResource { public init(equirectangular image: CGImage, withName name: String? = nil) async throws {} }
public struct ImageBasedLightComponent: Component {
    public enum Source { case none, single(EnvironmentResource) }
    public var inheritsRotation = false
    public init(source: Source, intensityExponent: Float = 0) {}
}
public struct ImageBasedLightReceiverComponent: Component { public init(imageBasedLight: Entity) {} }

public final class EventSubscription {
    public init() {}
    public func cancel() {}
}
public enum SceneEvents {
    public struct Update { public let deltaTime: TimeInterval }
}
public enum CollisionEvents {
    @MainActor public struct Began { public let entityA: Entity; public let entityB: Entity }
}
