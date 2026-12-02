import Foundation
import Testing
@testable import AgentBridge

@Suite("HookEnvelope")
struct HookEnvelopeTests {
    private func decode(_ json: String) throws -> HookEnvelope {
        try JSONDecoder().decode(HookEnvelope.self, from: Data(json.utf8))
    }

    @Test("Decodes a Bash permission request and summarises the command")
    func bashPermission() throws {
        let envelope = try decode("""
        {
          "session_id": "abc123",
          "hook_event_name": "PermissionRequest",
          "cwd": "/Users/me/code/chirkut",
          "transcript_path": "/Users/me/.claude/projects/x/abc123.jsonl",
          "tool_name": "Bash",
          "tool_input": { "command": "git push origin main", "description": "Push" }
        }
        """)
        #expect(envelope.hookEventName == "PermissionRequest")
        #expect(envelope.projectName == "chirkut")
        #expect(envelope.summary == "git push origin main")
    }

    @Test("Falls back to the file path, then the tool name")
    func summaryFallbacks() throws {
        let edit = try decode("""
        {"session_id":"s","hook_event_name":"PermissionRequest","tool_name":"Edit",
         "tool_input":{"file_path":"/tmp/a.swift","old_string":"a","new_string":"b"}}
        """)
        #expect(edit.summary == "/tmp/a.swift")

        let other = try decode("""
        {"session_id":"s","hook_event_name":"PermissionRequest","tool_name":"WebFetch","tool_input":{}}
        """)
        #expect(other.summary == "WebFetch")
    }

    @Test("Ignores fields it does not know, so newer agents never break decoding")
    func unknownFields() throws {
        let envelope = try decode("""
        {"session_id":"s","hook_event_name":"Stop","permission_mode":"default","stop_hook_active":false}
        """)
        #expect(envelope.hookEventName == "Stop")
        #expect(envelope.toolName == nil)
    }

    @Test("Round-trips nested tool input")
    func roundTrip() throws {
        let original = HookEnvelope(
            sessionID: "s", hookEventName: "PreToolUse", toolName: "AskUserQuestion",
            toolInput: .object(["questions": .array([.object(["question": .string("Which?")])])])
        )
        let data = try JSONEncoder().encode(original)
        #expect(try JSONDecoder().decode(HookEnvelope.self, from: data) == original)
    }
}

@Suite("SocketLocation")
struct SocketLocationTests {
    @Test("The socket lives under Application Support, never /tmp")
    func notInTmp() {
        let socket = SocketLocation.socket(home: URL(fileURLWithPath: "/Users/someone"))
        #expect(socket.path == "/Users/someone/Library/Application Support/Chirkut/run/hook.sock")
        #expect(!socket.path.hasPrefix("/tmp"))
    }

    @Test("Owner-only permissions")
    func modes() {
        #expect(SocketLocation.directoryMode == 0o700)
        #expect(SocketLocation.socketMode == 0o600)
    }

    @Test("A typical home path fits in sockaddr_un")
    func fits() {
        let socket = SocketLocation.socket(home: URL(fileURLWithPath: "/Users/aman"))
        #expect(SocketLocation.fitsInSockaddr(socket))
    }
}
