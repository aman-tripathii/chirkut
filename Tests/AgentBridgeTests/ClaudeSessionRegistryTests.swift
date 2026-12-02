import Foundation
import Testing
@testable import AgentBridge

@Suite("ClaudeSessionRegistry")
struct ClaudeSessionRegistryTests {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ck-reg-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("Reads <pid>.json entries and never touches .key files or other names")
    func reads() throws {
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try #"{"pid":51556,"sessionId":"s1","status":"waiting","name":"auth refactor"}"#
            .write(to: dir.appendingPathComponent("51556.json"), atomically: true, encoding: .utf8)
        try #"{"sessionId":"s2","status":"idle","name":""}"#
            .write(to: dir.appendingPathComponent("20917.json"), atomically: true, encoding: .utf8)
        try "secret".write(to: dir.appendingPathComponent("51556.abc123.key"), atomically: true, encoding: .utf8)
        try #"{"sessionId":"evil"}"#.write(to: dir.appendingPathComponent("notes.json"), atomically: true, encoding: .utf8)

        let entries = ClaudeSessionRegistry.read(directory: dir)
        #expect(entries.keys.sorted() == ["s1", "s2"])
        #expect(entries["s1"]?.isWaiting == true)
        #expect(entries["s1"]?.name == "auth refactor")
        #expect(entries["s1"]?.pid == 51556)
        #expect(entries["s2"]?.name == nil, "an empty name is no name")
        #expect(!ClaudeSessionRegistry.isRegistryFile("51556.abc123.key"))
        #expect(!ClaudeSessionRegistry.isRegistryFile("notes.json"))
    }

    @Test("Waiting that ends is reported once; never-waiting or vanished sessions are not")
    func watch() {
        func entry(_ id: String, _ status: String) -> ClaudeSessionRegistry.Entry {
            .init(sessionID: id, pid: nil, status: status, name: nil)
        }
        var watch = RegistryWatch()
        #expect(watch.update(["a": entry("a", "busy")]).isEmpty)
        #expect(watch.update(["a": entry("a", "waiting"), "b": entry("b", "waiting")]).isEmpty)
        // a answered in the terminal; b's session ended and left the registry.
        #expect(watch.update(["a": entry("a", "busy")]) == ["a"])
        #expect(watch.update(["a": entry("a", "busy")]).isEmpty)
    }

    @Test("The registry name becomes a known session's title; unknown sessions are not created")
    func titles() {
        var tracker = SessionTracker()
        tracker.apply(HookEnvelope(sessionID: "s1", hookEventName: "UserPromptSubmit", prompt: "go"), at: .now)
        tracker.applyRegistry([
            "s1": .init(sessionID: "s1", pid: nil, status: "busy", name: "auth refactor"),
            "zz": .init(sessionID: "zz", pid: nil, status: "idle", name: "stranger"),
        ])
        #expect(tracker.sessions["s1"]?.label == "auth refactor")
        #expect(tracker.sessions["zz"] == nil)
    }
}
