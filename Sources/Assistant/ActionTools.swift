import AppKit
import Foundation

// Safe actions (docs/ASSISTANT-PLAN.md step C). Every one is approved in the notch first
// (AgentRunner asks before running any `.action` tool) and records how to undo it where it can.
// Mirai's rule: the Mac's own operations, not clicks.

/// What the assistant did, newest last, with how to take it back.
@MainActor
public final class AssistantUndoLog {
    public struct Entry {
        public let title: String
        let undo: (@MainActor () async throws -> Void)?
    }

    public private(set) var entries: [Entry] = []
    static let limit = 20

    public init() {}

    func record(_ title: String, undo: (@MainActor () async throws -> Void)?) {
        entries.append(Entry(title: title, undo: undo))
        if entries.count > Self.limit { entries.removeFirst(entries.count - Self.limit) }
    }

    /// Undoes every action recorded after the first `count` entries, newest first, and drops
    /// them; older entries are left alone (the task suite cleans up only its own run). Returns
    /// the titles that could not be undone.
    @discardableResult
    public func undoAll(after count: Int) async -> [String] {
        var failed: [String] = []
        while entries.count > count, let entry = entries.last {
            entries.removeLast()
            guard let undo = entry.undo else { continue }
            do { try await undo() } catch { failed.append(entry.title) }
        }
        return failed
    }

    /// Undoes the latest action that can be undone.
    public func undoLast() async throws -> String {
        guard let index = entries.lastIndex(where: { $0.undo != nil }), let undo = entries[index].undo else {
            throw ToolFailure("Nothing the assistant did can be undone.")
        }
        let title = entries[index].title
        try await undo()
        entries.remove(at: index)
        return "Undone: \(title)."
    }
}

public enum ActionTools {
    @MainActor
    public static func all(log: AssistantUndoLog) -> [AgentTool] {
        [OpenAppTool(log: log), OpenURLTool(log: log), OpenFileTool(log: log), CopyTool(log: log),
         NoteTool(log: log), ReminderTool(log: log), EmailDraftTool(log: log), ShortcutsListTool(), RunShortcutTool(log: log),
         UndoTool(log: log)]
    }
}

/// AppleScript string literal.
func appleScriptString(_ text: String) -> String {
    "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
}

/// Runs AppleScript off the main thread (`osascript`, as the mail check does); the first use per
/// app makes macOS ask for Automation permission. In-process on the main thread, that dialog froze
/// the notch for as long as it stayed up (12 s seen with Reminders, 2026-12-11). Cancelling the
/// task (the tool's time limit) stops the script.
func runAppleScript(_ source: String, app: String) async throws -> String {
    let process = Process(), out = Pipe(), err = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    process.arguments = ["-e", source]
    process.standardOutput = out
    process.standardError = err
    let (status, output, problem): (Int32, String, String) = try await withTaskCancellationHandler {
        try await Task.detached {
            do { try process.run() } catch { throw ToolFailure("Could not run the script.") }
            let output = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            let problem = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            return (process.terminationStatus, output, problem)
        }.value
    } onCancel: {
        if process.isRunning { process.terminate() }
    }
    try Task.checkCancellation()
    guard status == 0 else { throw appleScriptFailure(problem, app: app) }
    return output.trimmingCharacters(in: .newlines)
}

/// What `osascript` printed on failure, in words: "... execution error: Not authorised ... (-1743)".
func appleScriptFailure(_ problem: String, app: String) -> ToolFailure {
    if problem.contains("(-1743)") {
        return ToolFailure("Chirkut is not allowed to control \(app) yet. Allow it in the prompt macOS showed, or in System Settings, Privacy & Security, Automation, then ask again.")
    }
    var message = problem.trimmingCharacters(in: .whitespacesAndNewlines)
    if let range = message.range(of: "execution error: ") { message = String(message[range.upperBound...]) }
    return ToolFailure("\(app) refused: \(message.isEmpty ? "unknown error" : message)")
}

@MainActor
final class OpenAppTool: AgentTool {
    let spec = ToolSpec(name: "open_app", description: "Opens an app by name, e.g. Safari or Notes.",
                        parameters: [ToolParameter("name", .string, "The app's name")], effect: .action)
    let log: AssistantUndoLog
    init(log: AssistantUndoLog) { self.log = log }

    func summary(_ arguments: [String: Any]) -> String { "Open \(arguments["name"] as? String ?? "an app")" }

    func run(_ arguments: [String: Any]) async throws -> String {
        let name = (arguments["name"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        guard let url = Self.find(name) else { throw ToolFailure("No app called \(name) in Applications.") }
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
        log.record("opened \(name)", undo: nil)
        return "Opened \(url.deletingPathExtension().lastPathComponent)."
    }

    static func find(_ name: String) -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let folders = ["/Applications", "/System/Applications", "/System/Applications/Utilities", "\(home)/Applications"]
        let wanted = name.lowercased().replacingOccurrences(of: ".app", with: "")
        for folder in folders {
            guard let items = try? FileManager.default.contentsOfDirectory(atPath: folder) else { continue }
            if let match = items.first(where: { $0.lowercased() == wanted + ".app" }) {
                return URL(fileURLWithPath: folder).appendingPathComponent(match)
            }
        }
        return nil
    }
}

/// Opens an app by its name; false when there is none.
@MainActor
public func openApp(named name: String) async throws -> Bool {
    guard let url = OpenAppTool.find(name) else { return false }
    _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
    return true
}

@MainActor
final class OpenURLTool: AgentTool {
    let spec = ToolSpec(name: "open_url", description: "Opens a web link (https or http) or a mailto link in its default app.",
                        parameters: [ToolParameter("url", .string, "The link")], effect: .action)
    let log: AssistantUndoLog
    init(log: AssistantUndoLog) { self.log = log }

    func summary(_ arguments: [String: Any]) -> String { "Open \(arguments["url"] as? String ?? "a link")" }

    func run(_ arguments: [String: Any]) async throws -> String {
        guard let url = Self.allowed(arguments["url"] as? String) else {
            throw ToolFailure("Only https, http and mailto links can be opened.")
        }
        NSWorkspace.shared.open(url)
        log.record("opened \(url.absoluteString)", undo: nil)
        return "Opened \(url.absoluteString)."
    }

    /// Web and mail links only: never file:, javascript: or custom app schemes.
    static func allowed(_ text: String?) -> URL? {
        guard let text, let url = URL(string: text.trimmingCharacters(in: .whitespaces)),
              let scheme = url.scheme?.lowercased(), ["https", "http", "mailto"].contains(scheme) else { return nil }
        return url
    }
}

@MainActor
final class OpenFileTool: AgentTool {
    let spec = ToolSpec(name: "open_file", description: "Opens a file or folder in its default app (use paths from spotlight_search or recent_files).",
                        parameters: [ToolParameter("path", .string, "Full path")], effect: .action)
    let log: AssistantUndoLog
    init(log: AssistantUndoLog) { self.log = log }

    func summary(_ arguments: [String: Any]) -> String { "Open \(arguments["path"] as? String ?? "a file")" }

    func run(_ arguments: [String: Any]) async throws -> String {
        let path = (arguments["path"] as? String ?? "") as NSString
        let url = URL(fileURLWithPath: path.expandingTildeInPath)
        guard FileManager.default.fileExists(atPath: url.path) else { throw ToolFailure("No file at \(url.path).") }
        NSWorkspace.shared.open(url)
        log.record("opened \(url.lastPathComponent)", undo: nil)
        return "Opened \(url.lastPathComponent)."
    }
}

@MainActor
final class CopyTool: AgentTool {
    let spec = ToolSpec(name: "copy_to_clipboard", description: "Puts text on the clipboard.",
                        parameters: [ToolParameter("text", .string, "The text")], effect: .action)
    let log: AssistantUndoLog
    init(log: AssistantUndoLog) { self.log = log }

    func summary(_ arguments: [String: Any]) -> String {
        "Copy to the clipboard: \((arguments["text"] as? String ?? "").prefix(200))"
    }

    func run(_ arguments: [String: Any]) async throws -> String {
        let text = arguments["text"] as? String ?? ""
        let board = NSPasteboard.general
        let previous = board.string(forType: .string)
        board.clearContents()
        board.setString(text, forType: .string)
        log.record("copied text") {
            board.clearContents()
            if let previous { board.setString(previous, forType: .string) }
        }
        return "Copied \(text.count) characters."
    }
}

/// A new email in the person's own mail app, filled in, for them to read and send: Chirkut drafted a team email
/// and then could only say "copy it into your email" (2026-12-15). It never sends anything itself.
@MainActor
final class EmailDraftTool: AgentTool {
    let spec = ToolSpec(name: "compose_email",
                        description: "Opens a new email in the user's mail app with the recipient, subject and text filled in, for them to check and send. Chirkut never sends it.",
                        parameters: [ToolParameter("subject", .string, "The subject line"),
                                     ToolParameter("body", .string, "The email's text"),
                                     ToolParameter("to", .string, "Email addresses, separated by commas; leave out if not known", required: false)],
                        effect: .action)
    let log: AssistantUndoLog
    init(log: AssistantUndoLog) { self.log = log }

    func summary(_ arguments: [String: Any]) -> String {
        let to = (arguments["to"] as? String).map { " to \($0)" } ?? ""
        return "New email\(to): \u{201C}\(arguments["subject"] as? String ?? "")\u{201D}"
    }

    static func url(to: String?, subject: String, body: String) -> URL? {
        var parts = URLComponents()
        parts.scheme = "mailto"
        parts.path = (to ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: ",")
        parts.queryItems = [URLQueryItem(name: "subject", value: subject), URLQueryItem(name: "body", value: body)]
        // mailto wants spaces as %20, never "+".
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url
    }

    func run(_ arguments: [String: Any]) async throws -> String {
        let subject = arguments["subject"] as? String ?? "", body = arguments["body"] as? String ?? ""
        guard !subject.isEmpty || !body.isEmpty else { throw ToolFailure("Give the email a subject or some text.") }
        guard let url = Self.url(to: arguments["to"] as? String, subject: subject, body: body) else { throw ToolFailure("Could not make the email.") }
        guard NSWorkspace.shared.urlForApplication(toOpen: url) != nil else { throw ToolFailure("No mail app is set up on this Mac to open an email.") }
        NSWorkspace.shared.open(url)
        log.record("opened an email draft \u{201C}\(subject)\u{201D}", undo: nil)
        return "Opened a new email \u{201C}\(subject)\u{201D} in the mail app, filled in. The user checks it and presses Send; Chirkut did not send it."
    }
}

@MainActor
final class NoteTool: AgentTool {
    let spec = ToolSpec(name: "create_note", description: "Creates a note in the Notes app.",
                        parameters: [ToolParameter("title", .string, "The note's title"),
                                     ToolParameter("body", .string, "The note's text", required: false)],
                        effect: .action)
    let log: AssistantUndoLog
    init(log: AssistantUndoLog) { self.log = log }

    func summary(_ arguments: [String: Any]) -> String {
        "New note \u{201C}\(arguments["title"] as? String ?? "")\u{201D}" + ((arguments["body"] as? String).map { ": \($0.prefix(200))" } ?? "")
    }

    func run(_ arguments: [String: Any]) async throws -> String {
        let title = arguments["title"] as? String ?? "Note"
        let body = Self.escapeHTML(arguments["body"] as? String ?? "").replacingOccurrences(of: "\n", with: "<br>")
        let html = "<h1>\(Self.escapeHTML(title))</h1>" + (body.isEmpty ? "" : "<div>\(body)</div>")
        let id = try await runAppleScript("tell application \"Notes\" to return id of (make new note with properties {body:\(appleScriptString(html))})", app: "Notes")
        log.record("created note \u{201C}\(title)\u{201D}") {
            _ = try await runAppleScript("tell application \"Notes\" to delete note id \(appleScriptString(id))", app: "Notes")
        }
        return "Created the note \u{201C}\(title)\u{201D}."
    }

    static func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }
}

@MainActor
final class ReminderTool: AgentTool {
    let spec = ToolSpec(name: "create_reminder", description: "Adds a reminder to the Reminders app.",
                        parameters: [ToolParameter("title", .string, "What to be reminded of"),
                                     ToolParameter("notes", .string, "Extra details", required: false)],
                        effect: .action)
    let log: AssistantUndoLog
    init(log: AssistantUndoLog) { self.log = log }

    func summary(_ arguments: [String: Any]) -> String { "New reminder \u{201C}\(arguments["title"] as? String ?? "")\u{201D}" }

    func run(_ arguments: [String: Any]) async throws -> String {
        let title = arguments["title"] as? String ?? "Reminder"
        var properties = "name:\(appleScriptString(title))"
        if let notes = arguments["notes"] as? String, !notes.isEmpty { properties += ", body:\(appleScriptString(notes))" }
        let id = try await runAppleScript("tell application \"Reminders\" to return id of (make new reminder with properties {\(properties)})", app: "Reminders")
        log.record("added reminder \u{201C}\(title)\u{201D}") {
            _ = try await runAppleScript("tell application \"Reminders\" to delete reminder id \(appleScriptString(id))", app: "Reminders")
        }
        return "Added the reminder \u{201C}\(title)\u{201D}."
    }
}

/// The user's Shortcuts, by name (read only).
@MainActor
final class ShortcutsListTool: AgentTool {
    let spec = ToolSpec(name: "list_shortcuts", description: "The names of the user's Shortcuts.")

    func run(_ arguments: [String: Any]) async throws -> String {
        let names = try await Shortcuts.run(["list"])
        return names.isEmpty ? "No shortcuts." : names
    }
}

@MainActor
final class RunShortcutTool: AgentTool {
    let spec = ToolSpec(name: "run_shortcut", description: "Runs one of the user's Shortcuts by its exact name (see list_shortcuts).",
                        parameters: [ToolParameter("name", .string, "The shortcut's exact name")], effect: .action)
    let log: AssistantUndoLog
    init(log: AssistantUndoLog) { self.log = log }

    func summary(_ arguments: [String: Any]) -> String { "Run the shortcut \u{201C}\(arguments["name"] as? String ?? "")\u{201D}" }

    func run(_ arguments: [String: Any]) async throws -> String {
        let name = arguments["name"] as? String ?? ""
        let known = try await Shortcuts.run(["list"]).components(separatedBy: "\n")
        guard known.contains(name) else { throw ToolFailure("No shortcut named \u{201C}\(name)\u{201D}.") }
        let output = try await Shortcuts.run(["run", name])
        log.record("ran \u{201C}\(name)\u{201D}", undo: nil)
        return output.isEmpty ? "Ran \u{201C}\(name)\u{201D}." : "Ran \u{201C}\(name)\u{201D}: \(output)"
    }
}

/// `/usr/bin/shortcuts`, the system's own command-line tool, arguments passed as a list (no shell).
enum Shortcuts {
    static func run(_ arguments: [String]) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            process.arguments = arguments
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw ToolFailure("The shortcut failed.") }
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }.value
    }
}

@MainActor
final class UndoTool: AgentTool {
    let spec = ToolSpec(name: "undo_last_action", description: "Undoes the assistant's latest action that can be undone.",
                        effect: .action)
    let log: AssistantUndoLog
    init(log: AssistantUndoLog) { self.log = log }

    func summary(_ arguments: [String: Any]) -> String {
        log.entries.last(where: { $0.undo != nil }).map { "Undo: \($0.title)" } ?? "Undo the last action"
    }

    func run(_ arguments: [String: Any]) async throws -> String { try await log.undoLast() }
}
