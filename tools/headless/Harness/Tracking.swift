import Foundation
import ARKit

/// What the system can do to your hands' tracking, and that it comes back (async, so it's run on its own before the others).
@MainActor
func trackingChecks() async {
    /// Until `there` is a new session that runs, or it's been too long.
    func begunAgain(after old: ARKitSession?, _ tracking: TrackingService) async -> Bool {
        for _ in 0..<40 where !(ARKitSession.latest !== old && tracking.isRunning) { try? await Task.sleep(for: .milliseconds(100)) }
        return ARKitSession.latest !== old && tracking.isRunning
    }
    defer { ARKitSession.answers = [:]; ARKitSession.fails = false }

    ARKitSession.answers = [.handTracking: .denied, .worldSensing: .allowed]
    let tracking = TrackingService()
    await tracking.start()
    check(tracking.isRunning && !tracking.handTrackingAvailable && tracking.handsRefused, "no to your hands: the fight goes on without them, and it knows")

    var session = ARKitSession.latest
    session?.send(.dataProviderStateChanged(dataProviders: [], newState: .paused, error: nil))
    session?.send(.dataProviderStateChanged(dataProviders: [], newState: .running, error: nil))
    session?.send(.authorizationChanged(type: .worldSensing, status: .allowed))
    try? await Task.sleep(for: .milliseconds(200))
    check(ARKitSession.latest === session && tracking.isRunning, "a pause, or news that isn't any, changes nothing")

    ARKitSession.answers[.handTracking] = .allowed
    session?.send(.authorizationChanged(type: .handTracking, status: .allowed))
    var back = await begunAgain(after: session, tracking)
    check(back && tracking.handTrackingAvailable && !tracking.handsRefused, "allowed in Settings after all: your hands are in it at once")

    session = ARKitSession.latest
    session?.send(.dataProviderStateChanged(dataProviders: [], newState: .stopped, error: .init()))
    back = await begunAgain(after: session, tracking)
    check(back && tracking.handTrackingAvailable, "stopped by the system under a fight, tracking begins again")

    session = ARKitSession.latest
    session?.send(.dataProviderStateChanged(dataProviders: [], newState: .stopped, error: nil))
    try? await Task.sleep(for: .milliseconds(100))
    tracking.stop()
    try? await Task.sleep(for: .milliseconds(3500))
    check(ARKitSession.latest === session && !tracking.isRunning, "but not once you've left the fight")
}
