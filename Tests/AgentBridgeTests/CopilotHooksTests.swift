import Foundation
import Testing
@testable import AgentBridge

/// Payload shapes from GitHub's hooks reference (docs/research/more-agents.md).
@Suite("GitHub Copilot hooks")
struct CopilotHooksTests {
    private func normalized(_ json: String) throws -> JSONValue? {
        try AgentWire.normalize(Data(json.utf8), agent: .copilot).map { try JSONDecoder().decode(JSONValue.self, from: $0) }
    }

    @Test("A tool call is tagged, with its path under the key the app reads")
    func toolUse() throws {
        let event = try normalized(#"{"hook_event_name":"PostToolUse","session_id":"s","cwd":"/p","tool_name":"Edit","tool_input":{"path":"/p/a.swift"},"tool_result":{"result_type":"success"}}"#)
        #expect(event?["chirkut_agent"]?.stringValue == "copilot")
        #expect(event?["session_id"]?.stringValue == "s")
        #expect(event?["tool_input"]?["file_path"]?.stringValue == "/p/a.swift")
        #expect(event?["tool_result"] == nil)
    }

    @Test("Tool input that arrives as JSON text is read; other text is dropped")
    func textInput() throws {
        let json = try normalized(#"{"hook_event_name":"PostToolUse","session_id":"s","tool_name":"Bash","tool_input":"{\"command\":\"ls\"}"}"#)
        #expect(json?["tool_input"]?["command"]?.stringValue == "ls")
        let plain = try normalized(#"{"hook_event_name":"PostToolUse","session_id":"s","tool_name":"Bash","tool_input":"ls"}"#)
        #expect(plain?["tool_input"]?["command"] == nil)
        #expect(plain?["tool_name"]?.stringValue == "Bash")
    }

    @Test("Events Chirkut does not use are ignored, and it never answers permissions")
    func ignored() throws {
        #expect(try normalized(#"{"hook_event_name":"PreToolUse","session_id":"s"}"#) == nil)
        #expect(try normalized(#"{"sessionId":"s","toolName":"bash"}"#) == nil)
        #expect(!AgentKind.copilot.answersPermissions)
        #expect(HookDecision.allowPermission().compatible(with: .copilot) == nil)
    }

    @Test("Connect writes Chirkut's own file; disconnect deletes only that file")
    func install() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("copilot-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let installer = CopilotHookInstaller(home: home)
        #expect(installer.status() == .notInstalled)
        try installer.install(hookCommand: "/x/chirkut-hook")
        #expect(installer.status() == .installed)
        let root = try OrderedJSON.parse(Data(contentsOf: installer.settingsURL))
        #expect(root["hooks"]?["PreToolUse"] == nil)
        #expect(root["hooks"]?["PermissionRequest"] == nil)
        let mine = installer.settingsURL.deletingLastPathComponent().appendingPathComponent("mine.json")
        try Data("{}".utf8).write(to: mine)
        try installer.uninstall()
        #expect(installer.status() == .notInstalled)
        #expect(FileManager.default.fileExists(atPath: mine.path))
    }
}
