import Foundation

/// The harness drives this clock so hand velocities are measured in simulated time.
nonisolated(unsafe) public var headlessMediaTime: Double = 0
public func CACurrentMediaTime() -> Double { headlessMediaTime }
