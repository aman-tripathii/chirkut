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

struct FeedbackSection: View {
    let notes: FeedbackNotes

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Text("Tell Chirkut \u{201C}give this feedback to your developer\u{201D} and it is written down here. Nothing is sent.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                ForEach(Array(notes.lines.suffix(8).enumerated()), id: \.offset) { Text($0.element).font(.callout).fixedSize(horizontal: false, vertical: true) }
                if !notes.lines.isEmpty {
                    HStack {
                        Button("Copy all") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(notes.lines.joined(separator: "\n"), forType: .string) }.accessibilityIdentifier("settings-feedback-copy")
                        Button("Clear", role: .destructive) { notes.clear() }.accessibilityIdentifier("settings-feedback-clear")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        } label: { Text("Feedback") }
    }
}

struct PersonalitySection: View {
    @AppStorage(Personality.key) private var personality = Personality.chirkut

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Picker("Personality", selection: $personality) { ForEach(Personality.allCases, id: \.self) { Text($0.name).tag($0) } }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("settings-personality")
                Text(personality == .og ? "Your street-smart Mumbai friend. Always talks Hinglish, and turns gentle when things are serious. Best with Gemma 4 E4B or a cloud model." : "Warm and witty. Answers in the language you speak.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        } label: { Text("Personality") }
    }
}
