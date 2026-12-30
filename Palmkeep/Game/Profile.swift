import Foundation

/// A section timer for the frame loop. Off unless the demo or a test turns it on.
@MainActor
enum Profile {
    static var on = false
    private static var sections: [String: (ms: Double, worst: Double, calls: Int)] = [:]

    /// This frame's sections that took over a millisecond, each after the ones inside it.
    private static var frame: [(name: String, ms: Double)] = []

    /// At the end of an update: says what held a slow one up.
    static func endFrame(_ ms: Double, since last: Float) {
        guard on else { return }
        if ms > 9 {
            print(String(format: "PALMKEEP_SLOW update %.1f ms: ", ms) + frame.map { String(format: "%@ %.1f", $0.name, $0.ms) }.joined(separator: ", "))
        } else if last > 0.06 {
            print(String(format: "PALMKEEP_SLOW %.0f ms between updates", last * 1000))
        }
        frame.removeAll(keepingCapacity: true)
    }

    static func measure<T>(_ what: @autoclosure () -> String, _ body: () throws -> T) rethrows -> T {
        guard on else { return try body() }
        let name = what()
        let started = DispatchTime.now().uptimeNanoseconds
        defer {
            let ms = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000
            var entry = sections[name, default: (0, 0, 0)]
            entry.ms += ms
            entry.worst = max(entry.worst, ms)
            entry.calls += 1
            sections[name] = entry
            if ms > 1 { frame.append((name, ms)) }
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
