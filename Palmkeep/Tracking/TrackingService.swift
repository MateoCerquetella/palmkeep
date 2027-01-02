import Foundation
import ARKit
import QuartzCore
import Observation
import simd

/// A horizontal surface that is a good candidate for the board.
struct TableSurface {
    var center: SIMD3<Float>
    var yaw: Float
    var width: Float
    var depth: Float
    /// ARKit says it's a table, and not just something flat at that height.
    var isTable = false

    /// How far its edge is from under `eye` (metres): nothing, with your head over it.
    func gap(to eye: SIMD3<Float>) -> Float {
        let p = yawRotation(-yaw).act(eye - center)
        return simd_length(SIMD2<Float>(max(abs(p.x) - width / 2, 0), max(abs(p.z) - depth / 2, 0)))
    }
}

/// A wall ARKit found: where it is, which way it faces (either way: the game turns it toward
/// the board), and how big it is.
struct WallSurface {
    var center: SIMD3<Float>
    var normal: SIMD3<Float>
    var width: Float
    var height: Float
}

extension WallSurface {
    /// A vertical plane ARKit found, if it's a wall (or big enough to be one).
    init?(_ anchor: PlaneAnchor) {
        let extent = anchor.geometry.extent
        guard anchor.alignment == .vertical, anchor.classification == .wall || extent.width > 0.6 else { return nil }
        let transform = anchor.originFromAnchorTransform * extent.anchorFromExtentTransform
        // The plane's normal is whichever of the anchor's other two axes lies flat.
        let a = SIMD3<Float>(transform.columns.1.x, transform.columns.1.y, transform.columns.1.z)
        let b = SIMD3<Float>(transform.columns.2.x, transform.columns.2.y, transform.columns.2.z)
        var normal = abs(a.y) < abs(b.y) ? a : b
        normal.y = 0
        guard simd_length(normal) > 1e-3 else { return nil }
        self.init(center: transform.translation, normal: simd_normalize(normal), width: extent.width, height: extent.height)
    }
}

/// Owns the ARKit session: hands, planes (tables and walls) and the head pose.
@MainActor
@Observable
final class TrackingService {
    // High-frequency data: read by the game loop, not observed by SwiftUI.
    @ObservationIgnored private(set) var leftHand: HandPose?
    @ObservationIgnored private(set) var rightHand: HandPose?
    @ObservationIgnored private(set) var tables: [UUID: TableSurface] = [:]
    @ObservationIgnored private(set) var wallPoints: [UUID: SIMD3<Float>] = [:]
    /// The rest of the room, for the fights that spill off the table: walls, the floor and
    /// ceiling heights, and other surfaces (seats, shelves, other tables) robots can perch on.
    @ObservationIgnored private(set) var walls: [UUID: WallSurface] = [:]
    @ObservationIgnored private(set) var floors: [UUID: Float] = [:]
    @ObservationIgnored private(set) var ceilings: [UUID: Float] = [:]
    @ObservationIgnored private(set) var perches: [UUID: TableSurface] = [:]

    private(set) var isRunning = false
    /// It's on its way: you may still be reading what the system asks you about your hands and your room.
    private(set) var isStarting = false
    private(set) var handsAuthorized = false
    /// You said no to it: robots are flicked by looking and pinching until you allow it.
    private(set) var handsRefused = false

    /// False in the simulator or if the person declined hand tracking.
    var handTrackingAvailable: Bool { lentHands || (HandTrackingProvider.isSupported && handsAuthorized) }
    /// Debug builds: hands lent by the harness or the showcase (the simulator has none).
    private(set) var lentHands = false

    @ObservationIgnored private var session: ARKitSession?
    @ObservationIgnored private var worldTracking: WorldTrackingProvider?
    @ObservationIgnored private var handTracking: HandTrackingProvider?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    /// Changes on every start/stop, so a start() that resumes after stop() knows to bail.
    @ObservationIgnored private var generation = 0
    /// What you allowed when it started, of what it asked for.
    @ObservationIgnored private var granted: [ARKitSession.AuthorizationType: ARKitSession.AuthorizationStatus] = [:]
    @ObservationIgnored private var startedAt: TimeInterval = 0
    /// How many times in a row it has had to start again.
    @ObservationIgnored private var goes = 0
    /// A spot in your real room that's kept an eye on (`hold`), and where it was last.
    @ObservationIgnored private var held: (id: UUID, place: simd_float4x4)?
    @ObservationIgnored private var shift: simd_float4x4?

    func start() async {
        guard !isRunning else { return }
        generation += 1
        let myGeneration = generation
        isStarting = true
        defer { if generation == myGeneration { isStarting = false } }
        startedAt = CACurrentMediaTime()
        let session = ARKitSession()

        var wanted: [ARKitSession.AuthorizationType] = []
        if HandTrackingProvider.isSupported { wanted.append(.handTracking) }
        if PlaneDetectionProvider.isSupported { wanted.append(.worldSensing) }
        let answers = wanted.isEmpty ? [:] : await session.requestAuthorization(for: wanted)
        guard generation == myGeneration else { return }
        granted = answers
        handsRefused = granted[.handTracking] == .denied

        var providers: [any DataProvider] = []
        var hands: HandTrackingProvider?
        var planes: PlaneDetectionProvider?
        if HandTrackingProvider.isSupported, granted[.handTracking] == .allowed {
            let provider = HandTrackingProvider()
            hands = provider
            providers.append(provider)
        }
        if PlaneDetectionProvider.isSupported, granted[.worldSensing] == .allowed {
            let provider = PlaneDetectionProvider(alignments: [.horizontal, .vertical])
            planes = provider
            providers.append(provider)
        }
        let world: WorldTrackingProvider? = WorldTrackingProvider.isSupported ? WorldTrackingProvider() : nil
        if let world { providers.append(world) }

        // Hands count as available only once the session is actually running (set below): if
        // `run` fails, the look-and-pinch fallback controls must stay on.
        handsAuthorized = false
        guard !providers.isEmpty else { return }

        do {
            try await session.run(providers)
        } catch {
            if generation == myGeneration { startAgain() }
            return
        }
        guard generation == myGeneration else {
            session.stop()
            return
        }

        self.session = session
        self.worldTracking = world
        handTracking = hands
        handsAuthorized = hands != nil
        isRunning = true

        tasks.append(Task { [weak self] in await self?.watch(session) })
        if let hands {
            tasks.append(Task { [weak self] in await self?.consume(hands) })
        }
        if let planes {
            tasks.append(Task { [weak self] in await self?.consume(planes) })
        }
        if let world {
            tasks.append(Task { [weak self] in await self?.consume(world) })
        }
    }

    func stop() {
        generation += 1
        tasks.forEach { $0.cancel() }
        tasks.removeAll()
        session?.stop()
        session = nil
        worldTracking = nil
        handTracking = nil
        leftHand = nil
        rightHand = nil
        handsAuthorized = false
        held = nil
        shift = nil
        tables.removeAll()
        wallPoints.removeAll()
        walls.removeAll()
        floors.removeAll()
        ceilings.removeAll()
        perches.removeAll()
        isRunning = false
        isStarting = false
    }

    /// The system can stop tracking under a fight, and you can change your mind about your hands in Settings. What's been stopped
    /// never runs again, so then it all begins again from the top.
    private func watch(_ session: ARKitSession) async {
        let mine = generation
        for await event in session.events {
            guard generation == mine else { return }
            let again: Bool
            switch event {
            case .dataProviderStateChanged(_, let state, _): again = state == .stopped
            case .authorizationChanged(let type, let status): again = granted[type].map { $0 != status } ?? false
            @unknown default: again = false
            }
            if again { return startAgain() }
        }
    }

    /// Five goes in a row at most, each a second later than the last.
    private func startAgain() {
        goes = CACurrentMediaTime() - startedAt > 20 ? 1 : goes + 1
        // (Anchors last from one session to the next: where your board was, it finds again.)
        let kept = held
        stop()
        held = kept
        guard goes <= 5 else { return }
        let mine = generation, wait = Double(goes)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard let self, self.generation == mine else { return }
            await self.start()
        }
    }

    #if DEBUG
    /// Test hook: lets the headless harness (tools/headless) drive the hands.
    func injectHands(left: HandPose?, right: HandPose?) {
        leftHand = left
        rightHand = right
    }

    /// Test hook: as if you'd allowed (or refused) hand tracking.
    func injectHandsAuthorized(_ on: Bool) {
        handsAuthorized = on
        lentHands = on
    }

    /// Test hook: as if you'd said no to hand tracking.
    func injectHandsRefused(_ on: Bool) { handsRefused = on }

    /// Test hook: a table as if ARKit had found it.
    func injectTable(_ table: TableSurface?, id: UUID = UUID()) {
        if let table { tables[id] = table } else { tables.removeAll() }
    }

    /// Test hook: a room as if ARKit had scanned it.
    func injectRoom(walls: [WallSurface] = [], floor: Float? = nil, ceiling: Float? = nil, perches: [TableSurface] = []) {
        self.walls = Dictionary(uniqueKeysWithValues: walls.map { (UUID(), $0) })
        floors = floor.map { [UUID(): $0] } ?? [:]
        ceilings = ceiling.map { [UUID(): $0] } ?? [:]
        self.perches = Dictionary(uniqueKeysWithValues: perches.map { (UUID(), $0) })
    }

    /// Test hook: where your head is.
    func injectHead(_ pose: simd_float4x4?) { lentHead = pose }
    @ObservationIgnored private var lentHead: simd_float4x4?
    #endif

    // MARK: - Your room's origin

    /// Keeps an eye on `point`, a real place in your room, to tell when the room's origin moves (`takeShift`).
    func hold(_ point: SIMD3<Float>) {
        guard held == nil, let worldTracking, worldTracking.state == .running else { return }
        var place = matrix_identity_float4x4
        place.columns.3 = SIMD4<Float>(point, 1)
        let anchor = WorldAnchor(originFromAnchorTransform: place)
        held = (anchor.id, place)
        tasks.append(Task { try? await worldTracking.addAnchor(anchor) })
    }

    /// Hold down the Digital Crown and the room's origin comes to you: how everything real has moved, seen from it, since you last
    /// asked. Not the little ARKit learns about a place all the time.
    func takeShift() -> simd_float4x4? {
        defer { shift = nil }
        return shift
    }

    private func consume(_ provider: WorldTrackingProvider) async {
        for await update in provider.anchorUpdates {
            guard let was = held, update.anchor.id == was.id else {
                // The headset keeps them from one visit to the next: the old ones can go.
                if update.event == .added { try? await provider.removeAnchor(forID: update.anchor.id) }
                continue
            }
            guard update.event != .removed, update.anchor.isTracked else { continue }
            let now = update.anchor.originFromAnchorTransform, move = now * was.place.inverse
            guard simd_distance(now.translation, was.place.translation) > 0.05 || abs(atan2(move.columns.2.x, move.columns.2.z)) > 0.05 else { continue }
            held?.place = now
            shift = move * (shift ?? matrix_identity_float4x4)
        }
    }

    /// How long after an update its frame is on screen, near enough (seconds).
    private static let drawAhead: TimeInterval = 1.0 / 60

    /// Your hands (left, right) to draw things on: where they'll be when the frame is on screen, so what's on them doesn't trail
    /// behind. That's a guess, a little less steady, so the game itself plays by `leftHand` and `rightHand`.
    func handsToDraw() -> [HandPose?] {
        guard let handTracking, handTracking.state == .running, leftHand != nil || rightHand != nil else { return [leftHand, rightHand] }
        let ahead = handTracking.handAnchors(at: CACurrentMediaTime() + Self.drawAhead)
        return [leftHand.map { now in ahead.leftHand.flatMap { HandPose(anchor: $0) } ?? now },
                rightHand.map { now in ahead.rightHand.flatMap { HandPose(anchor: $0) } ?? now }]
    }

    /// Head pose in world space, if world tracking is running. A frame asks for it many times: it's one answer for all of them.
    func devicePose() -> simd_float4x4? {
        #if DEBUG
        if let lentHead { return lentHead }
        #endif
        guard let worldTracking, worldTracking.state == .running else { return nil }
        let now = CACurrentMediaTime()
        if now - head.asked > 0.004 { head = (now, worldTracking.queryDeviceAnchor(atTimestamp: now)?.originFromAnchorTransform) }
        return head.pose
    }
    @ObservationIgnored private var head: (asked: TimeInterval, pose: simd_float4x4?) = (0, nil)

    private func consume(_ provider: HandTrackingProvider) async {
        for await update in provider.anchorUpdates {
            let anchor = update.anchor
            let pose: HandPose? = update.event == .removed ? nil : HandPose(anchor: anchor)
            if anchor.chirality == .left {
                leftHand = pose
            } else {
                rightHand = pose
            }
        }
    }

    private func consume(_ provider: PlaneDetectionProvider) async {
        for await update in provider.anchorUpdates {
            let anchor = update.anchor
            if update.event == .removed {
                tables[anchor.id] = nil
                wallPoints[anchor.id] = nil
                walls[anchor.id] = nil
                floors[anchor.id] = nil
                ceilings[anchor.id] = nil
                perches[anchor.id] = nil
            } else {
                record(anchor)
            }
        }
    }

    private func record(_ anchor: PlaneAnchor) {
        let extent = anchor.geometry.extent
        let transform = anchor.originFromAnchorTransform * extent.anchorFromExtentTransform
        let center = transform.translation

        if anchor.alignment == .horizontal {
            floors[anchor.id] = anchor.classification == .floor ? center.y : nil
            ceilings[anchor.id] = anchor.classification == .ceiling ? center.y : nil
            let perch = anchor.classification != .floor && anchor.classification != .ceiling
                && extent.width > 0.2 && extent.height > 0.2
            if perch {
                let xAxis = SIMD3<Float>(transform.columns.0.x, transform.columns.0.y, transform.columns.0.z)
                perches[anchor.id] = TableSurface(center: center, yaw: atan2(-xAxis.z, xAxis.x),
                                                  width: extent.width, depth: extent.height)
            } else {
                perches[anchor.id] = nil
            }
            let isTable = anchor.classification == .table
            // (You don't play on a couch. It has a place for a sniper, though.)
            let couldBe = ![.floor, .ceiling, .seat].contains(anchor.classification) && center.y > 0.35 && center.y < 1.3
            if (isTable || couldBe) && extent.width > 0.3 && extent.height > 0.25 {
                let xAxis = SIMD3<Float>(transform.columns.0.x, transform.columns.0.y, transform.columns.0.z)
                tables[anchor.id] = TableSurface(center: center,
                                                 yaw: atan2(-xAxis.z, xAxis.x),
                                                 width: extent.width,
                                                 depth: extent.height,
                                                 isTable: isTable)
            } else {
                tables[anchor.id] = nil
            }
        } else if anchor.alignment == .vertical {
            if let wall = WallSurface(anchor) {
                wallPoints[anchor.id] = center
                walls[anchor.id] = wall
            } else {
                walls[anchor.id] = nil
            }
        }
    }
}
