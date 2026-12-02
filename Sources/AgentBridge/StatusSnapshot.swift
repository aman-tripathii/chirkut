import Foundation

/// One usage window from the status line, e.g. the 5-hour or 7-day plan limit.
public struct RateWindow: Equatable, Sendable {
    /// 0-100.
    public let usedPercent: Double
    public let resetsAt: Date

    public init(usedPercent: Double, resetsAt: Date) {
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
    }
}

/// The numbers Claude Code hands its status-line command (docs/research/claude-code-hooks.md).
///
/// Every field is optional: `rate_limits` only exists for subscribers after the first response,
/// and each window disappears once it resets.
public struct StatusSnapshot: Equatable, Sendable {
    public let sessionID: String?
    public let modelName: String?
    /// Claude Code's own client-side figure at list price.
    public let costUSD: Double?
    /// 0-100.
    public let contextPercent: Double?
    public let fiveHour: RateWindow?
    public let sevenDay: RateWindow?
    public let currentDir: String?
    public let sessionName: String?

    public init(_ json: JSONValue) {
        sessionID = json["session_id"]?.stringValue
        modelName = json["model"]?["display_name"]?.stringValue
        costUSD = json["cost"]?["total_cost_usd"]?.doubleValue
        contextPercent = json["context_window"]?["used_percentage"]?.doubleValue
        fiveHour = Self.window(json["rate_limits"]?["five_hour"])
        sevenDay = Self.window(json["rate_limits"]?["seven_day"])
        currentDir = json["workspace"]?["current_dir"]?.stringValue ?? json["cwd"]?.stringValue
        sessionName = json["session_name"]?.stringValue
    }

    private static func window(_ value: JSONValue?) -> RateWindow? {
        guard let used = value?["used_percentage"]?.doubleValue,
              let resets = value?["resets_at"]?.doubleValue
        else { return nil }
        return RateWindow(usedPercent: used, resetsAt: Date(timeIntervalSince1970: resets))
    }

    /// The compact line printed in the terminal when the user has no status line of their own,
    /// e.g. `Opus · ctx 34% · 5h 42% · 7d 18%`.
    public var terminalLine: String {
        var parts: [String] = []
        if let modelName { parts.append(modelName) }
        if let contextPercent { parts.append("ctx \(Int(contextPercent.rounded()))%") }
        if let fiveHour { parts.append("5h \(Int(fiveHour.usedPercent.rounded()))%") }
        if let sevenDay { parts.append("7d \(Int(sevenDay.usedPercent.rounded()))%") }
        return parts.joined(separator: " · ")
    }
}

extension JSONValue {
    public var doubleValue: Double? {
        if case .number(let value) = self { return value }
        return nil
    }
}
