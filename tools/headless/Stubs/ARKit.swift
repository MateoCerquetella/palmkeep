import Foundation
// Headless ARKit stand-in: compiles TrackingService/HandPose. Providers never deliver
// anchors; the harness injects hand poses directly through TrackingService's DEBUG hook,
// and tells a session what the system would (Harness/Tracking.swift).
@_exported import RealityKit

public protocol DataProvider: AnyObject {}
public protocol Anchor { var originFromAnchorTransform: simd_float4x4 { get } }

public enum DataProviderState { case initialized, running, paused, stopped }

public struct AnchorUpdate<A> {
    public enum Event { case added, updated, removed }
    public let event: Event
    public let anchor: A
}

public final class ARKitSession {
    public enum AuthorizationType: Hashable { case handTracking, worldSensing }
    public enum AuthorizationStatus { case notDetermined, allowed, denied }
    public struct Error: Swift.Error { public init() {} }
    public enum Event {
        case dataProviderStateChanged(dataProviders: [any DataProvider], newState: DataProviderState, error: Error?)
        case authorizationChanged(type: AuthorizationType, status: AuthorizationStatus)
    }
    public let events: AsyncStream<Event>
    private let sender: AsyncStream<Event>.Continuation
    public init() {
        (events, sender) = AsyncStream.makeStream()
        Self.latest = self
    }
    public func requestAuthorization(for types: [AuthorizationType]) async -> [AuthorizationType: AuthorizationStatus] {
        if let think = Self.thinking { await think() }
        return Self.answers.filter { types.contains($0.key) }
    }
    public func run(_ providers: [any DataProvider]) async throws { if Self.fails { throw Error() } }
    public func stop() {}

    // For the harness: what you say when you're asked, and how long you take over it, whether it runs at all, the last session made, and
    // what the system tells it.
    nonisolated(unsafe) public static var thinking: (() async -> Void)?
    nonisolated(unsafe) public static var answers: [AuthorizationType: AuthorizationStatus] = [:]
    nonisolated(unsafe) public static var fails = false
    nonisolated(unsafe) public static var latest: ARKitSession?
    public func send(_ event: Event) { sender.yield(event) }
}

public struct HandSkeleton {
    public enum JointName {
        case wrist, thumbKnuckle, thumbIntermediateBase, thumbIntermediateTip, thumbTip
        case indexFingerMetacarpal, indexFingerKnuckle, indexFingerIntermediateBase, indexFingerIntermediateTip, indexFingerTip
        case middleFingerMetacarpal, middleFingerKnuckle, middleFingerIntermediateBase, middleFingerIntermediateTip, middleFingerTip
        case ringFingerMetacarpal, ringFingerKnuckle, ringFingerIntermediateBase, ringFingerIntermediateTip, ringFingerTip
        case littleFingerMetacarpal, littleFingerKnuckle, littleFingerIntermediateBase, littleFingerIntermediateTip, littleFingerTip
        case forearmWrist, forearmArm
    }
    public struct Joint {
        public let anchorFromJointTransform: simd_float4x4
        public let isTracked: Bool
    }
    public func joint(_ name: JointName) -> Joint { Joint(anchorFromJointTransform: .identity, isTracked: false) }
}

public struct HandAnchor: Anchor {
    public enum Chirality { case left, right }
    public let isTracked: Bool
    public let handSkeleton: HandSkeleton?
    public let chirality: Chirality
    public let originFromAnchorTransform: simd_float4x4
}

public struct PlaneAnchor: Anchor {
    public enum Alignment { case horizontal, vertical }
    public enum Classification { case wall, floor, ceiling, table, seat, window, door, unknown, notAvailable, undetermined }
    public struct Geometry {
        public struct Extent {
            public let width: Float
            public let height: Float
            public let anchorFromExtentTransform: simd_float4x4
        }
        public let extent: Extent
    }
    public let id: UUID
    public let alignment: Alignment
    public let classification: Classification
    public let geometry: Geometry
    public let originFromAnchorTransform: simd_float4x4
}

public struct DeviceAnchor: Anchor {
    public let originFromAnchorTransform: simd_float4x4
}

public final class HandTrackingProvider: DataProvider {
    public static var isSupported: Bool { true }
    public init() {}
    public var state: DataProviderState { .running }
    public var anchorUpdates: AsyncStream<AnchorUpdate<HandAnchor>> { AsyncStream { $0.finish() } }
    public func handAnchors(at timestamp: TimeInterval) -> (leftHand: HandAnchor?, rightHand: HandAnchor?) { (nil, nil) }
}

public final class PlaneDetectionProvider: DataProvider {
    public static var isSupported: Bool { true }
    public init(alignments: [PlaneAnchor.Alignment]) {}
    public var anchorUpdates: AsyncStream<AnchorUpdate<PlaneAnchor>> { AsyncStream { $0.finish() } }
}

public struct WorldAnchor: Anchor {
    public let id: UUID
    public let originFromAnchorTransform: simd_float4x4
    public let isTracked: Bool
    public init(originFromAnchorTransform place: simd_float4x4) { (id, originFromAnchorTransform, isTracked) = (UUID(), place, true) }
    init(id: UUID, place: simd_float4x4, isTracked: Bool) { (self.id, originFromAnchorTransform, self.isTracked) = (id, place, isTracked) }
}

public final class WorldTrackingProvider: DataProvider {
    public static var isSupported: Bool { true }
    public let anchorUpdates: AsyncStream<AnchorUpdate<WorldAnchor>>
    private let sender: AsyncStream<AnchorUpdate<WorldAnchor>>.Continuation
    public init() {
        (anchorUpdates, sender) = AsyncStream.makeStream()
        Self.latest = self
        for anchor in anchors { sender.yield(AnchorUpdate(event: .added, anchor: anchor)) }
    }
    public var state: DataProviderState { .running }
    public func queryDeviceAnchor(atTimestamp: Double) -> DeviceAnchor? { nil }
    public func removeAnchor(forID id: UUID) async throws { Self.lock.withLock { Self.held.removeAll { $0.id == id } } }
    public func addAnchor(_ anchor: WorldAnchor) async throws {
        Self.lock.withLock { Self.held.append(anchor) }
        sender.yield(AnchorUpdate(event: .added, anchor: anchor))
    }

    // For the harness: the last one made, the anchors the headset holds (from one session to the next), and the room's origin moving
    // under them.
    nonisolated(unsafe) public static var latest: WorldTrackingProvider?
    public var anchors: [WorldAnchor] { Self.lock.withLock { Self.held } }
    /// (They're added and taken away on other threads, as on the headset.)
    nonisolated(unsafe) private static var held: [WorldAnchor] = []
    private static let lock = NSLock()
    public func move(by move: simd_float4x4, tracked: Bool = true) {
        let moved = Self.lock.withLock {
            Self.held = Self.held.map { WorldAnchor(id: $0.id, place: move * $0.originFromAnchorTransform, isTracked: tracked) }
            return Self.held
        }
        moved.forEach { sender.yield(AnchorUpdate(event: .updated, anchor: $0)) }
    }
}
