import Foundation

/// A section timer for the frame loop. Off unless the demo or a test turns it on.
@MainActor
enum Profile {
    static var on = false
    private static var sections: [String: (ms: Double, worst: Double, calls: Int)] = [:]

    static func measure<T>(_ name: String, _ body: () throws -> T) rethrows -> T {
        guard on else { return try body() }
        let started = DispatchTime.now().uptimeNanoseconds
        defer {
            let ms = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000
            var entry = sections[name, default: (0, 0, 0)]
            entry.ms += ms
            entry.worst = max(entry.worst, ms)
            entry.calls += 1
            sections[name] = entry
        }
        return try body()
    }

    /// The costliest sections since the last report, then starts over.
    static func report(top: Int = 6) -> String {
        let lines = sections.sorted { $0.value.ms > $1.value.ms }.prefix(top).map {
            String(format: "%@ %.1f ms (worst %.1f, %d calls)", $0.key, $0.value.ms, $0.value.worst, $0.value.calls)
        }
        sections.removeAll()
        return lines.joined(separator: "; ")
    }
}
