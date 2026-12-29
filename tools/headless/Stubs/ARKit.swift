import Foundation
// Headless ARKit stand-in: compiles TrackingService/HandPose. Providers never deliver
// anchors; the harness injects hand poses directly through TrackingService's DEBUG hook.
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
    public init() {}
    public func requestAuthorization(for types: [AuthorizationType]) async -> [AuthorizationType: AuthorizationStatus] { [:] }
    public func run(_ providers: [any DataProvider]) async throws {}
    public func stop() {}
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

public final class WorldTrackingProvider: DataProvider {
    public static var isSupported: Bool { true }
    public init() {}
    public var state: DataProviderState { .running }
    public func queryDeviceAnchor(atTimestamp: Double) -> DeviceAnchor? { nil }
}
