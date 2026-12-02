import Foundation

/// One hook event as an agent hands it to `chirkut-hook`, which forwards it unchanged to the app.
///
/// Field names follow Claude Code's hook input (snake_case on the wire). Re-check them against
/// the current Claude Code hooks documentation before the server is wired (docs/ROADMAP.md, 1.3).
/// Unknown fields are ignored, so a newer agent version adding fields never breaks decoding.
public struct HookEnvelope: Codable, Equatable, Sendable {
    public let sessionID: String
    public let hookEventName: String
    public let cwd: String?
    public let transcriptPath: String?
    public let toolName: String?
    public let toolInput: JSONValue?

    enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
        case hookEventName = "hook_event_name"
        case cwd
        case transcriptPath = "transcript_path"
        case toolName = "tool_name"
        case toolInput = "tool_input"
    }

    public init(
        sessionID: String,
        hookEventName: String,
        cwd: String? = nil,
        transcriptPath: String? = nil,
        toolName: String? = nil,
        toolInput: JSONValue? = nil
    ) {
        self.sessionID = sessionID
        self.hookEventName = hookEventName
        self.cwd = cwd
        self.transcriptPath = transcriptPath
        self.toolName = toolName
        self.toolInput = toolInput
    }

    /// The project folder name, for the card title.
    public var projectName: String? {
        cwd.map { URL(fileURLWithPath: $0).lastPathComponent }
    }

    /// The one-line summary the card shows: the Bash command, the file path, or the tool name.
    public var summary: String? {
        if let command = toolInput?["command"]?.stringValue { return command }
        if let path = toolInput?["file_path"]?.stringValue { return path }
        return toolName
    }
}
