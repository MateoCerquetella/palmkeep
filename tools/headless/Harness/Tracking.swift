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
    await recentred(onTable: true)
    await recentred(onTable: false)
    await firstLaunch()
}

/// The system asks about your hands and your room over the top of the game, and you read what it says.
@MainActor
private func firstLaunch() async {
    let w = World(), g = w.game
    GameController.autoPlaces = true
    defer {
        GameController.autoPlaces = false
        ARKitSession.thinking = nil
        w.tracking.stop()
    }
    ARKitSession.answers = [.handTracking: .allowed, .worldSensing: .allowed]
    let (answered, answer) = AsyncStream<Void>.makeStream()
    ARKitSession.thinking = { for await _ in answered { return } }
    Task { await w.tracking.start() }
    try? await Task.sleep(for: .milliseconds(100))
    w.idle(20)
    check(w.tracking.isStarting && g.phase == .placing && g.board == nil, "while you read what it asks, the board isn't put down somewhere behind it")
    answer.yield()
    try? await Task.sleep(for: .milliseconds(100))
    check(!w.tracking.isStarting && w.tracking.isRunning, "then it all begins")
    w.idle(Tuning.autoPlaceAfter + 0.1)
    check(g.phase == .ready && g.board != nil, "and so does the board's wait for a table")
}

/// You hold down the Digital Crown, turned to the left and a step further back: the room's origin comes to you.
@MainActor
private func recentred(onTable: Bool) async {
    let w = World(), g = w.game
    await w.tracking.start()
    // One from an earlier visit.
    try? await WorldTrackingProvider.latest?.addAnchor(WorldAnchor(originFromAnchorTransform: .identity))
    if onTable {
        g.placeOnTable(TableSurface(center: SIMD3(0.3, 0.72, -0.9), yaw: 0.2, width: 1, depth: 0.6))
    } else {
        g.placeInFront()
    }
    w.idle(0.1)
    func settle() async { try? await Task.sleep(for: .milliseconds(100)) }
    await settle()
    check(WorldTrackingProvider.latest?.anchors.count == 1, "one spot of your room is kept an eye on, and none from before")
    let place = g.boardPose, turn = yawRotation(-0.8), step = SIMD3<Float>(0.4, 0, -0.5)
    var move = simd_float4x4(SIMD4(turn.act(SIMD3(1, 0, 0)), 0), SIMD4(turn.act(SIMD3(0, 1, 0)), 0), SIMD4(turn.act(SIMD3(0, 0, 1)), 0), SIMD4(step, 1))
    WorldTrackingProvider.latest?.move(by: move)
    await settle()
    w.idle(0.1)
    let table = turn.act(place.position) + step
    if onTable {
        check(simd_distance(g.boardPose.position, table) < 0.001 && abs(g.boardPose.yaw - place.yaw + 0.8) < 0.001 && simd_distance(g.board!.position, table) < 0.03,
              "view recentred: the board stays on your table")
        move = .init([1, 0, 0, 0], [0, 1, 0, 0], [0, 0, 1, 0], [0.02, 0, 0, 1])
        WorldTrackingProvider.latest?.move(by: move)
        await settle()
        w.idle(0.1)
        check(simd_distance(g.boardPose.position, table) < 0.001, "and doesn't twitch with every little thing ARKit learns")

        // Out on the rooftop, and the system has stopped tracking meanwhile.
        let city = City(), pose = g.boardPose
        g.cityOut = city
        city.root.position = SIMD3(0.1, 0, 0.2)
        city.root.orientation = yawRotation(pose.yaw)
        let off = yawRotation(-pose.yaw).act(city.root.position - pose.position)
        let session = ARKitSession.latest
        session?.send(.dataProviderStateChanged(dataProviders: [], newState: .stopped, error: nil))
        for _ in 0..<40 where !(ARKitSession.latest !== session && w.tracking.isRunning) { try? await Task.sleep(for: .milliseconds(100)) }
        await settle()
        check(ARKitSession.latest !== session && WorldTrackingProvider.latest?.anchors.count == 1, "tracking starts again, with its eye on the same spot")
        WorldTrackingProvider.latest?.move(by: simd_float4x4(SIMD4(turn.act(SIMD3(1, 0, 0)), 0), SIMD4(turn.act(SIMD3(0, 1, 0)), 0),
                                                             SIMD4(turn.act(SIMD3(0, 0, 1)), 0), SIMD4(step, 1)))
        await settle()
        w.idle(0.1)
        check(simd_distance(g.boardPose.position, turn.act(pose.position) + step) < 0.03 && abs(g.boardPose.yaw - pose.yaw + 0.8) < 0.001, "recentred then, the board still stays on your table")
        check(simd_distance(yawRotation(-g.boardPose.yaw).act(city.root.position - g.boardPose.position), off) < 0.001
              && simd_dot(city.root.orientation.act(SIMD3(0, 0, -1)), g.board!.orientation.act(SIMD3(0, 0, -1))) > 0.9999, "and the rooftop under it goes along")
        g.cityOut = nil
    } else {
        check(simd_distance(g.boardPose.position, place.position) < 0.001, "with no table under it, it comes round to you with everything else")
    }
    w.tracking.stop()
}
