import AppKit
import Assistant
import Observation
import SwiftUI

/// What the user wants the developer to know, written down when they say it to Chirkut. Stays on
/// this Mac until they copy it themselves.
@MainActor
@Observable
final class FeedbackNotes {
    private(set) var lines: [String]
    @ObservationIgnored private let file: URL

    init(file: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Chirkut/feedback.txt")) {
        self.file = file
        lines = ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    func add(_ text: String) {
        lines = (lines + ["\(Date().formatted(.iso8601.year().month().day())) \(text.split(whereSeparator: \.isNewline).joined(separator: " ").prefix(500))"]).suffix(100)
        save()
    }

    func clear() { lines = []; save() }

    private func save() {
        try? Data(lines.joined(separator: "\n").utf8).write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}

@MainActor
final class FeedbackTool: AgentTool {
    let spec = ToolSpec(name: "write_feedback", description: "Writes down the user's feedback, complaint or wish about Chirkut for its developer.",
                        parameters: [ToolParameter("feedback", .string, "What they want changed, in one clear English sentence, using what was said before")])
    private let notes: FeedbackNotes
    init(notes: FeedbackNotes) { self.notes = notes }

    func run(_ arguments: [String: Any]) async throws -> String {
        let text = (arguments["feedback"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > 5 else { throw ToolFailure("Ask the user what the feedback is.") }
        notes.add(text)
        return "Written down in Settings, Assistant, Feedback. It is not sent by itself; the user can copy it from there."
    }
}

@MainActor
final class BatteryTool: AgentTool {
    let spec = ToolSpec(name: "battery", description: "The Mac's battery level and whether it is plugged in.")
    func run(_ arguments: [String: Any]) async throws -> String {
        let now = PowerMonitor.read()
        guard let percent = now.percent else { return "This Mac has no battery." }
        return "The battery is at \(percent) percent, \(now.onAdapter ? "plugged in" : "not plugged in")."
    }
}

