import Foundation
import Testing
@testable import AgentBridge

@Suite("Agent wire translation")
struct AgentWireTests {
    static func object(_ data: Data?) throws -> [String: JSONValue] {
        let data = try #require(data)
        guard case .object(let object) = try JSONDecoder().decode(JSONValue.self, from: data) else {
            Issue.record("not an object"); return [:]
        }
        return object
    }

    @Test("Kiro's PermissionRequest becomes a Claude-shaped Bash request")
    func kiroPermission() throws {
        let input = Data(#"{"hook_event_name":"PermissionRequest","cwd":"/p","session_id":"s1","tool_name":"execute_bash","tool_input":{"command":"rm -rf build"},"permission":{"capability":"shell","command":"rm -rf build"}}"#.utf8)
        let out = try Self.object(AgentWire.normalize(input, agent: .kiro))
        #expect(out["tool_name"]?.stringValue == "Bash")
        #expect(out["tool_input"]?["command"]?.stringValue == "rm -rf build")
        #expect(out["chirkut_agent"]?.stringValue == "kiro")
        #expect(out["permission"] == nil)
        let envelope = try JSONDecoder().decode(HookEnvelope.self, from: try #require(AgentWire.normalize(input, agent: .kiro)))
        #expect(envelope.agent == .kiro)
        #expect(envelope.summary == "rm -rf build")
    }

    @Test("Kiro file tools get a file path from the permission's paths")
    func kiroRead() throws {
        let input = Data(#"{"hook_event_name":"PermissionRequest","session_id":"s","tool_name":"read_file","tool_input":{},"permission":{"capability":"fs_read","paths":["/home/a/todo.md"]}}"#.utf8)
        let out = try Self.object(AgentWire.normalize(input, agent: .kiro))
        #expect(out["tool_name"]?.stringValue == "Read")
        #expect(out["tool_input"]?["file_path"]?.stringValue == "/home/a/todo.md")
    }

    @Test("Cursor events map to Claude events keyed by conversation")
    func cursorEvents() throws {
        let shell = Data(#"{"hook_event_name":"afterShellExecution","conversation_id":"c9","command":"npm test","workspace_roots":["/repo"]}"#.utf8)
        let out = try Self.object(AgentWire.normalize(shell, agent: .cursor))
        #expect(out["hook_event_name"]?.stringValue == "PostToolUse")
        #expect(out["session_id"]?.stringValue == "c9")
        #expect(out["cwd"]?.stringValue == "/repo")
        #expect(out["tool_input"]?["command"]?.stringValue == "npm test")
        let stop = Data(#"{"hook_event_name":"stop","conversation_id":"c9","status":"completed"}"#.utf8)
        #expect(try Self.object(AgentWire.normalize(stop, agent: .cursor))["hook_event_name"]?.stringValue == "Stop")
    }

    @Test("Cursor events Chirkut does not handle are left alone")
    func cursorUnknown() {
        let read = Data(#"{"hook_event_name":"beforeReadFile","conversation_id":"c"}"#.utf8)
        #expect(AgentWire.normalize(read, agent: .cursor) == nil)
    }

    @Test("Without Chirkut, Cursor's prompt continues and nothing is ever approved")
    func passThrough() {
        let prompt = Data(#"{"hook_event_name":"beforeSubmitPrompt","conversation_id":"c","prompt":"hi"}"#.utf8)
        #expect(AgentWire.passThrough(prompt, agent: .cursor) == Data(#"{"continue":true}"#.utf8))
        let shell = Data(#"{"hook_event_name":"afterShellExecution","conversation_id":"c"}"#.utf8)
        #expect(AgentWire.passThrough(shell, agent: .cursor) == nil)
        #expect(AgentWire.passThrough(Data("{}".utf8), agent: .kiro) == nil)
    }

    @Test("Claude passes through unchanged; Codex is tagged")
    func existing() throws {
        let input = Data(#"{"hook_event_name":"Stop","session_id":"s"}"#.utf8)
        #expect(AgentWire.normalize(input, agent: .claude) == input)
        #expect(try Self.object(AgentWire.normalize(input, agent: .codex))["chirkut_agent"]?.stringValue == "codex")
    }

    @Test("Kiro gets allow or deny only; Cursor gets no decisions")
    func decisions() {
        #expect(HookDecision.allowPermission(updatedPermissions: .array([])).compatible(with: .kiro) == .allowPermission())
        #expect(HookDecision.denyPermission().compatible(with: .kiro) == .denyPermission(message: "Denied from Chirkut"))
        #expect(HookDecision.allowPermission().compatible(with: .cursor) == nil)
        #expect(!AgentKind.cursor.answersPermissions)
        #expect(!AgentKind.kiro.canStartFromNotch)
    }
}
