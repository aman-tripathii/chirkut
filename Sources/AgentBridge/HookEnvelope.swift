import Foundation

/// One hook event as an agent hands it to `chirkut-hook`, which forwards it unchanged to the app.
///
/// Field names follow Claude Code's hook input, verified against the docs and the v2.1.326 binary
/// (docs/research/claude-code-hooks.md). Unknown fields are ignored, so a newer agent version
/// adding fields never breaks decoding.
public struct HookEnvelope: Codable, Equatable, Sendable {
    // Common to every event.
    public let sessionID: String
    public let hookEventName: String
    public let cwd: String?
    public let transcriptPath: String?
    public let permissionMode: String?

    // Tool events (PreToolUse, PermissionRequest).
    public let toolName: String?
    public let toolInput: JSONValue?
    /// Present on PreToolUse. **Absent on PermissionRequest**, so never use it as a key.
    public let toolUseID: String?
    /// PermissionRequest only: the rules Claude Code would save for "always allow".
    public let permissionSuggestions: JSONValue?

    /// Set when the event comes from inside a subagent (and on SubagentStart / SubagentStop).
    public let subagentID: String?
    /// "Explore", "general-purpose", or a custom agent's name.
    public let subagentType: String?

    // Notification.
    public let message: String?
    public let notificationType: String?

    // Stop.
    public let lastAssistantMessage: String?
    /// StopFailure: the error type ("rate_limit"). Any JSON, so another agent's `error` object never
    /// breaks decoding.
    public let error: JSONValue?

    // UserPromptSubmit and SessionStart.
    public let prompt: String?
    public let sessionTitle: String?

    /// `StatusLine` only (sent by `chirkut-hook statusline`, not Claude Code's hooks): the raw
    /// status-line JSON Claude Code passed to the status-line command.
    public let status: JSONValue?

    /// Set by `chirkut-hook --agent <name>` (see AgentKind); absent for Claude Code.
    public let agentName: String?

    /// Set by `HookServer` from the connection, never from the payload: where the call came from.
    public var origin: HookOrigin?

    public var agent: AgentKind { agentName.flatMap(AgentKind.init(rawValue:)) ?? .claude }

    enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
        case hookEventName = "hook_event_name"
        case cwd
        case transcriptPath = "transcript_path"
        case permissionMode = "permission_mode"
        case toolName = "tool_name"
        case toolInput = "tool_input"
        case toolUseID = "tool_use_id"
        case permissionSuggestions = "permission_suggestions"
        case subagentID = "agent_id"
        case subagentType = "agent_type"
        case message
        case notificationType = "notification_type"
        case prompt
        case lastAssistantMessage = "last_assistant_message"
        case error
        case sessionTitle = "session_title"
        case status
        case agentName = "chirkut_agent"
    }

    public init(
        sessionID: String,
        hookEventName: String,
        cwd: String? = nil,
        transcriptPath: String? = nil,
        permissionMode: String? = nil,
        toolName: String? = nil,
        toolInput: JSONValue? = nil,
        toolUseID: String? = nil,
        permissionSuggestions: JSONValue? = nil,
        subagentID: String? = nil,
        subagentType: String? = nil,
        message: String? = nil,
        notificationType: String? = nil,
        prompt: String? = nil,
        lastAssistantMessage: String? = nil,
        error: JSONValue? = nil,
        sessionTitle: String? = nil,
        status: JSONValue? = nil,
        agentName: String? = nil,
        origin: HookOrigin? = nil
    ) {
        self.agentName = agentName
        self.subagentID = subagentID
        self.subagentType = subagentType
        self.prompt = prompt
        self.lastAssistantMessage = lastAssistantMessage
        self.error = error
        self.sessionTitle = sessionTitle
        self.status = status
        self.origin = origin
        self.sessionID = sessionID
        self.hookEventName = hookEventName
        self.cwd = cwd
        self.transcriptPath = transcriptPath
        self.permissionMode = permissionMode
        self.toolName = toolName
        self.toolInput = toolInput
        self.toolUseID = toolUseID
        self.permissionSuggestions = permissionSuggestions
        self.message = message
        self.notificationType = notificationType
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
