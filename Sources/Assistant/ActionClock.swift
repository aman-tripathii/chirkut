import Foundation

/// Six clock readings per action, so a slow step can be pinned on the part that was slow (freefall's six clocks;
/// written fresh here). All are system uptime in seconds, a clock every process on the Mac shares, so the app
/// that received the input can stamp its own reading.
public struct ActionTiming: Sendable, Equatable {
    public enum Stage: String, CaseIterable, Sendable {
        /// The screen or window was read.
        case observation
        /// What was read reached the model.
        case transport
        /// The model chose the action.
        case inference
        /// The input went out.
        case dispatch
        /// The target app received it (its own timestamp).
        case appResponse
        /// Chirkut saw the result.
        case feedback
    }

    public var action: String
    public var marks: [Stage: TimeInterval] = [:]
    /// How far the input landed from where it was aimed, in points, when known.
    public var miss: Double?
    /// The receiving app saw Chirkut's tag on the input.
    public var tagged: Bool?

    public init(action: String) { self.action = action }

    public mutating func mark(_ stage: Stage, at time: TimeInterval = ProcessInfo.processInfo.systemUptime) { marks[stage] = time }

    /// Seconds spent reaching each stage from the one before it that was marked.
    public var steps: [Stage: TimeInterval] {
        var out: [Stage: TimeInterval] = [:], last: TimeInterval?
        for stage in Stage.allCases {
            guard let time = marks[stage] else { continue }
            if let last { out[stage] = time - last }
            last = time
        }
        return out
    }

    public var total: TimeInterval? {
        guard let first = Stage.allCases.compactMap({ marks[$0] }).first, let end = Stage.allCases.reversed().compactMap({ marks[$0] }).first else { return nil }
        return end - first
    }

    /// One JSON line: the action, each stage's step in milliseconds, the miss and the tag.
    public var jsonLine: String {
        // One decimal, written as decimal text: a Double of 0.3 comes out as 0.29999999999999999.
        func tenth(_ value: Double) -> NSDecimalNumber { NSDecimalNumber(string: String(format: "%.1f", value)) }
        var object: [String: Any] = ["action": action]
        for (stage, seconds) in steps { object[stage.rawValue + "Ms"] = tenth(seconds * 1000) }
        if let total { object["totalMs"] = tenth(total * 1000) }
        if let miss { object["missPt"] = tenth(miss) }
        if let tagged { object["tagged"] = tagged }
        return String(decoding: (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data(), as: UTF8.self)
    }

    /// p50 and p95 of each step over many actions, as Markdown rows.
    public static func summary(_ timings: [ActionTiming]) -> String {
        var rows = ["| Step | Actions | p50 ms | p95 ms |", "|---|---|---|---|"]
        for stage in Stage.allCases {
            let values = timings.compactMap { $0.steps[stage] }.map { $0 * 1000 }
            guard let p50 = TaskSuite.percentile(values, 50), let p95 = TaskSuite.percentile(values, 95) else { continue }
            rows.append(String(format: "| %@ | %d | %.1f | %.1f |", stage.rawValue, values.count, p50, p95))
        }
        return rows.joined(separator: "\n")
    }
}
