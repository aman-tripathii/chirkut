import CryptoKit
import Foundation

/// Whether Codex will run Chirkut's hooks: each one must be trusted by the user in Codex
/// (Settings > Hooks, or /hooks in the terminal). Read only: Chirkut never writes trust.
///
/// Mirrors codex-rs v0.169 exactly (verified against real trusted entries):
/// - key: `<hooks.json path>:<event label>:<group index>:<handler index>` (`hook_key`)
/// - hash: `sha256:` + hex SHA-256 of the sorted, compact JSON of
///   `{event_name, matcher?, hooks: [{type, command, timeout, async, statusMessage?}]}` (`hook_hash`,
///   `version_for_toml`)
/// - trusted when `[hooks.state."<key>"] trusted_hash` equals that hash and it is not
///   `enabled = false`.
public enum CodexHookTrust {
    public enum Status: Equatable, Sendable {
        /// Every Chirkut hook is trusted and enabled.
        case trusted
        /// This many of Chirkut's hooks still need the user's review (new or changed).
        case needsReview(Int)
        /// No Chirkut hooks in hooks.json.
        case notInstalled
    }

    static let eventLabels: [String: String] = [
        "PreToolUse": "pre_tool_use", "PermissionRequest": "permission_request", "PostToolUse": "post_tool_use",
        "PreCompact": "pre_compact", "PostCompact": "post_compact", "SessionStart": "session_start",
        "SessionEnd": "session_end", "UserPromptSubmit": "user_prompt_submit", "SubagentStart": "subagent_start",
        "SubagentStop": "subagent_stop", "Stop": "stop", "Interrupt": "interrupt",
    ]

    public static func status(hooksURL: URL, configURL: URL) -> Status {
        guard let data = try? Data(contentsOf: hooksURL),
              let hooks = (try? JSONDecoder().decode(JSONValue.self, from: data))?["hooks"]
        else { return .notInstalled }
        let config = (try? String(contentsOf: configURL, encoding: .utf8)) ?? ""
        return status(hooks: hooks, hooksPath: hooksURL.path, config: config)
    }

    static func status(hooks: JSONValue, hooksPath: String, config: String) -> Status {
        guard case .object(let events) = hooks else { return .notInstalled }
        var ours = 0
        var untrusted = 0
        for (event, groups) in events {
            guard let label = eventLabels[event], case .array(let groupList) = groups else { continue }
            for (groupIndex, group) in groupList.enumerated() {
                guard case .array(let handlers)? = group["hooks"] else { continue }
                for (handlerIndex, handler) in handlers.enumerated() {
                    guard let command = handler["command"]?.stringValue, command.contains(HookInstaller.marker)
                    else { continue }
                    ours += 1
                    let key = "\(hooksPath):\(label):\(groupIndex):\(handlerIndex)"
                    let expected = hash(event: label, matcher: group["matcher"]?.stringValue, command: command,
                                        timeout: handler["timeout"].flatMap(intValue) ?? 600,
                                        statusMessage: handler["statusMessage"]?.stringValue)
                    let state = Self.state(for: key, in: config)
                    if state.trustedHash != expected || state.disabled { untrusted += 1 }
                }
            }
        }
        if ours == 0 { return .notInstalled }
        return untrusted == 0 ? .trusted : .needsReview(untrusted)
    }

    /// Codex's declaration hash for one command handler.
    static func hash(event: String, matcher: String?, command: String, timeout: Int, statusMessage: String? = nil) -> String {
        var handler: [String: JSONValue] = [
            "type": .string("command"),
            "command": .string(command),
            "timeout": .number(Double(timeout)),
            "async": .bool(false),
        ]
        if let statusMessage { handler["statusMessage"] = .string(statusMessage) }
        var identity: [String: JSONValue] = [
            "event_name": .string(event),
            "hooks": .array([.object(handler)]),
        ]
        if let matcher { identity["matcher"] = .string(matcher) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let bytes = (try? encoder.encode(JSONValue.object(identity))) ?? Data()
        return "sha256:" + SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    private static func intValue(_ value: JSONValue) -> Int? {
        if case .number(let number) = value { return Int(number) }
        return nil
    }

    /// The `[hooks.state."<key>"]` table's two fields, from config.toml as Codex writes it.
    /// Anything unrecognised reads as untrusted, which only ever shows a reminder.
    static func state(for key: String, in config: String) -> (trustedHash: String?, disabled: Bool) {
        let escaped = key.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let header = "[hooks.state.\"\(escaped)\"]"
        var inTable = false
        var trustedHash: String?
        var disabled = false
        for raw in config.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                if inTable { break }
                inTable = line == header
                continue
            }
            guard inTable else { continue }
            if line.hasPrefix("trusted_hash"), let value = quoted(line) { trustedHash = value }
            if line.replacingOccurrences(of: " ", with: "") == "enabled=false" { disabled = true }
        }
        return (trustedHash, disabled)
    }

    private static func quoted(_ line: String) -> String? {
        guard let first = line.firstIndex(of: "\""), let last = line.lastIndex(of: "\""), first < last else { return nil }
        return String(line[line.index(after: first)..<last])
    }
}
