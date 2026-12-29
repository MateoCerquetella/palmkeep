// Nothing may show up in the wrong place. A piece that's switched on before it's put where it goes stands somewhere else for
// one frame: a climber's cable did, as a metre of black wire in the middle of the board. This looks at everything that can be
// seen, frame by frame.

import Foundation
import RealityKit
import simd

@MainActor
final class FlickerWatch {
    private struct Look {
        var at: SIMD3<Float>
        var size: Float
        var name: String
    }

    private var last: [UInt64: Look] = [:]
    /// What the last frame was the first to show.
    private var fresh: Set<UInt64> = []
    /// What jumped, or changed size, right after it appeared: by name, how often and how.
    private(set) var found: [String: (times: Int, how: String)] = [:]

    func look(at root: Entity, frame: Int) {
        var now: [UInt64: Look] = [:]
        now.reserveCapacity(last.count)
        visit(root, "", &now)
        for id in fresh {
            guard let was = last[id], let look = now[id] else { continue }
            let moved = simd_distance(was.at, look.at)
            let grew = max(was.size, look.size) / max(min(was.size, look.size), 1e-5)
            guard moved > 0.05 || (grew > 3 && abs(was.size - look.size) > 0.03) else { continue }
            let how = String(format: "frame %d: %.3f m across, then %.3f, %.3f m away", frame, was.size, look.size, moved)
            found[look.name, default: (0, how)].times += 1
        }
        fresh = Set(now.keys.filter { last[$0] == nil })
        last = now
    }

    private func visit(_ e: Entity, _ path: String, _ now: inout [UInt64: Look]) {
        guard e.isEnabled, (e.components[OpacityComponent.self]?.opacity ?? 1) > 0.02 else { return }
        let name = e.name.isEmpty ? path : path + "/" + e.name
        if let mesh = e.components[ModelComponent.self]?.mesh {
            let middle = (mesh.bounds.min + mesh.bounds.max) / 2, half = (mesh.bounds.max - mesh.bounds.min) / 2
            let at = e.convert(position: middle, to: nil)
            let reach = [SIMD3<Float>(half.x, 0, 0), SIMD3(0, half.y, 0), SIMD3(0, 0, half.z)]
                .map { simd_distance(e.convert(position: middle + $0, to: nil), at) }
            let size = (reach.max() ?? 0) * 2
            // Under two millimetres nobody sees it.
            if size > 0.002 { now[e.id] = Look(at: at, size: size, name: name.isEmpty ? mesh.kind : name + ":" + mesh.kind) }
        }
        for child in e.children { visit(child, name, &now) }
    }
}
