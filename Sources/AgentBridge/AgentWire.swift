import Foundation

/// Turns another agent's hook event into the Claude Code shaped event the app understands, and
/// the app's answer back into that agent's format. Runs inside `chirkut-hook`, so the app's
/// queue, cards and sessions stay agent-agnostic.
///
/// Formats verified from the vendors' docs (docs/research/more-agents.md):
/// - Kiro (kiro.dev/docs/hooks, Nov 2026): Claude-like field names; its own tool names.
/// - Cursor (~/.cursor/hooks.json, version 1): camelCase events, `conversation_id`.
/// - GitHub Copilot (~/.copilot/hooks, version 1): PascalCase event names select Claude-like fields.
public enum AgentWire {
    /// The event as the app expects it, tagged with the agent. Nil when Chirkut has nothing to do
    /// with it (the hook then answers with `passThrough`).
    public static func normalize(_ input: Data, agent: AgentKind) -> Data? {
        switch agent {
        case .claude: return input
        case .codex: return HookClient.tagged(input, agent: agent.rawValue)
        case .kiro, .cursor, .copilot:
            guard case .object(let object)? = try? JSONDecoder().decode(JSONValue.self, from: input),
                  let mapped = agent == .kiro ? kiro(object) : agent == .cursor ? cursor(object) : copilot(object),
                  let data = try? JSONEncoder().encode(JSONValue.object(mapped)) else { return nil }
            return data
        }
    }

    /// What the hook prints when Chirkut does not answer (not running, timed out, or nothing to
    /// decide). Never an approval: the agent carries on with its own behaviour.
    public static func passThrough(_ input: Data, agent: AgentKind) -> Data? {
        guard agent == .cursor,
              case .object(let object)? = try? JSONDecoder().decode(JSONValue.self, from: input),
              object["hook_event_name"]?.stringValue == "beforeSubmitPrompt" else { return nil }
        // Cursor's prompt hook may hold the prompt unless told to continue.
        return Data(#"{"continue":true}"#.utf8)
    }

    // MARK: Kiro

    /// Kiro already uses Claude's field names; its tools get Claude's names and the
    /// `command` / `file_path` keys the cards summarise.
    static func kiro(_ object: [String: JSONValue]) -> [String: JSONValue]? {
        guard object["hook_event_name"]?.stringValue != nil else { return nil }
        var out = object
        out["chirkut_agent"] = .string(AgentKind.kiro.rawValue)
        if out["session_id"] == nil { out["session_id"] = .string("kiro") }
        if let tool = object["tool_name"]?.stringValue {
            var input: [String: JSONValue] = {
                if case .object(let input)? = object["tool_input"] { return input }
                return [:]
            }()
            let permission: [String: JSONValue] = {
                if case .object(let p)? = object["permission"] { return p }
                return [:]
            }()
            let path = input["path"] ?? permission["paths"]?.arrayValue?.first
            switch tool {
            case "execute_bash", "execute_pwsh", "shell":
                out["tool_name"] = .string("Bash")
                if input["command"] == nil, let command = permission["command"] { input["command"] = command }
            case "fs_write", "fs_append", "str_replace":
                out["tool_name"] = .string("Edit")
                if let path { input["file_path"] = path }
            case "read_file":
                out["tool_name"] = .string("Read")
                if let path { input["file_path"] = path }
            case "delete_file":
                out["tool_name"] = .string("Delete")
                if let path { input["file_path"] = path }
            default:
                break
            }
            out["tool_input"] = .object(input)
        }
        out.removeValue(forKey: "permission")
        return out
    }

    // MARK: GitHub Copilot

    /// Events registered under PascalCase names arrive with Claude's field and tool names. Only the
    /// fields the app uses go through (Copilot's transcript is in its own format, so it stays out).
    static func copilot(_ object: [String: JSONValue]) -> [String: JSONValue]? {
        guard let event = object["hook_event_name"]?.stringValue, CopilotHookInstaller.events.contains(event),
              object["session_id"]?.stringValue != nil else { return nil }
        var out = object.filter { ["hook_event_name", "session_id", "cwd", "prompt", "source", "reason", "tool_name"].contains($0.key) }
        out["chirkut_agent"] = .string(AgentKind.copilot.rawValue)
        if event == "PostToolUse" {
            // Documented as "parsed from JSON string when possible", so it may still be text.
            var value = object["tool_input"]
            if let text = value?.stringValue { value = try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) }
            var input: [String: JSONValue] = [:]
            if case .object(let fields)? = value { input = fields }
            if input["file_path"] == nil, let path = input["path"] { input["file_path"] = path }
            out["tool_input"] = .object(input)
        }
        return out
    }

    // MARK: Cursor

    static let cursorEvents: [String: String] = [
        "sessionStart": "SessionStart",
        "beforeSubmitPrompt": "UserPromptSubmit",
        "postToolUse": "PostToolUse",
        "afterShellExecution": "PostToolUse",
        "afterFileEdit": "PostToolUse",
        "stop": "Stop",
        "sessionEnd": "SessionEnd",
    ]

    static func cursor(_ object: [String: JSONValue]) -> [String: JSONValue]? {
        guard let event = object["hook_event_name"]?.stringValue, let mapped = cursorEvents[event],
              let session = object["conversation_id"]?.stringValue ?? object["session_id"]?.stringValue
        else { return nil }
        var out: [String: JSONValue] = [
            "hook_event_name": .string(mapped),
            "session_id": .string(session),
            "chirkut_agent": .string(AgentKind.cursor.rawValue),
        ]
        if let cwd = object["cwd"] ?? object["workspace_roots"]?.arrayValue?.first { out["cwd"] = cwd }
        if let transcript = object["transcript_path"] { out["transcript_path"] = transcript }
        if let prompt = object["prompt"] { out["prompt"] = prompt }
        switch event {
        case "afterShellExecution":
            out["tool_name"] = .string("Bash")
            out["tool_input"] = .object(["command": object["command"] ?? .string("")])
        case "afterFileEdit":
            out["tool_name"] = .string("Edit")
            out["tool_input"] = .object(["file_path": object["file_path"] ?? .string("")])
        case "postToolUse":
            out["tool_name"] = object["tool_name"] ?? .string("Tool")
            out["tool_input"] = object["tool_input"] ?? .object([:])
        default:
            break
        }
        return out
    }
}
