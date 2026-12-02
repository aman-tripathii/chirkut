import Foundation
import Testing
@testable import AgentBridge

@Suite("LineDiff")
struct LineDiffTests {
    private func kinds(_ diff: LineDiff?) -> String {
        (diff?.lines ?? []).map { line in
            switch line.kind { case .added: "+"; case .removed: "-"; case .context: " " }
        }.joined()
    }

    @Test("Unchanged lines stay context; only real changes are added or removed")
    func edit() throws {
        let diff = try #require(LineDiff.from(toolName: "Edit", input: .object([
            "file_path": .string("/x/Auth.swift"),
            "old_string": .string("func a() {\n  return 1\n}"),
            "new_string": .string("func a() {\n  log()\n  return 2\n}"),
        ])))
        #expect(diff.path == "/x/Auth.swift")
        #expect(kinds(diff) == " -++ ")
        #expect(diff.added == 2 && diff.removed == 1)
    }

    @Test("Write is all added lines; MultiEdit joins its edits")
    func writeAndMulti() {
        let write = LineDiff.from(toolName: "Write", input: .object(["file_path": .string("/x/n.md"), "content": .string("a\nb")]))
        #expect(kinds(write) == "++")
        let multi = LineDiff.from(toolName: "MultiEdit", input: .object([
            "file_path": .string("/x/m.swift"),
            "edits": .array([
                .object(["old_string": .string("a"), "new_string": .string("b")]),
                .object(["old_string": .string("c"), "new_string": .string("c\nd")]),
            ]),
        ]))
        #expect(kinds(multi) == "-+ +")
    }

    @Test("Other tools have no diff; huge inputs fall back to a plain replacement")
    func limits() {
        #expect(LineDiff.from(toolName: "Bash", input: .object(["command": .string("ls")])) == nil)
        let big = (0..<500).map(String.init).joined(separator: "\n")
        let diff = LineDiff.from(toolName: "Edit", input: .object([
            "file_path": .string("/x/b"), "old_string": .string(big), "new_string": .string(big + "\nend"),
        ]))
        #expect(diff?.removed == 500 && diff?.added == 501)
    }

    @Test("A session keeps its latest edit's diff")
    func tracked() {
        var tracker = SessionTracker()
        tracker.apply(HookEnvelope(sessionID: "s", hookEventName: "PostToolUse", toolName: "Edit", toolInput: .object([
            "file_path": .string("/x/a.swift"), "old_string": .string("x"), "new_string": .string("y"),
        ])), at: .now)
        #expect(tracker.sessions["s"]?.lastDiff?.path == "/x/a.swift")
    }
}
