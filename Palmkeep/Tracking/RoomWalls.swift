import Foundation
import ARKit

/// Finds your room's walls while Neon City is open, so the city can show through them. Its own
/// small ARKit session (vertical planes only), separate from the fight's, so opening and closing
/// the city never touches the arena's tracking.
@MainActor
final class RoomWalls {
    private(set) var walls: [UUID: WallSurface] = [:]
    /// Goes up whenever a wall is found, moves or goes.
    private(set) var version = 0
    private var session: ARKitSession?
    private var task: Task<Void, Never>?
    /// Changes on every start/stop, so a start() that resumes after stop() knows to bail.
    private var generation = 0

    func start() async {
        guard session == nil, PlaneDetectionProvider.isSupported else { return }
        generation += 1
        let mine = generation
        let session = ARKitSession()
        let granted = await session.requestAuthorization(for: [.worldSensing])
        guard generation == mine, granted[.worldSensing] == .allowed else { return }
        let planes = PlaneDetectionProvider(alignments: [.vertical])
        do {
            try await session.run([planes])
        } catch {
            print("Palmkeep: couldn't look for walls: \(error.localizedDescription)")
            return
        }
        guard generation == mine else {
            session.stop()
            return
        }
        self.session = session
        task = Task { [weak self] in
            for await update in planes.anchorUpdates {
                guard let self else { return }
                let wall = update.event == .removed ? nil : WallSurface(update.anchor)
                if wall != nil || self.walls[update.anchor.id] != nil {
                    self.walls[update.anchor.id] = wall
                    self.version += 1
                }
            }
        }
    }

    func stop() {
        generation += 1
        task?.cancel()
        task = nil
        session?.stop()
        session = nil
        walls.removeAll()
        version += 1
    }
}
