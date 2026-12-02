import Foundation
import Testing
@testable import AgentBridge

@Suite("Codex patches")
struct CodexPatchTests {
    private let patch = """
    *** Begin Patch
    *** Update File: Sources/App/Login.swift
    @@ func login()
     let user = load()
    -redirect(to: .home)
    +redirect(to: .dashboard)
    +log("login")
    *** Add File: Sources/App/Log.swift
    +func log(_ s: String) {}
    *** End Patch
    """

    private var input: JSONValue { .object(["command": .string(patch)]) }

    @Test("Reads the files and the changed lines")
    func parse() throws {
        let parsed = try #require(CodexPatch(patch))
        #expect(parsed.files == [.init(action: .update, path: "Sources/App/Login.swift"),
                                 .init(action: .add, path: "Sources/App/Log.swift")])
        #expect(parsed.added == 3 && parsed.removed == 1)
        #expect(CodexPatch("just text") == nil)
    }

    @Test("Step, card and diff understand apply_patch")
    func surfaces() {
        #expect(StepDescriber.describe(toolName: "apply_patch", input: input) == "Edited 2 files +3 \u{2212}1")
        let summary = ApprovalSummary(HookEnvelope(sessionID: "c", hookEventName: "PermissionRequest",
                                                   toolName: "apply_patch", toolInput: input, agentName: "codex"))
        #expect(summary.headline == "Edit 2 files")
        #expect(summary.body.hasPrefix("Update: Sources/App/Login.swift\nAdd: Sources/App/Log.swift\n- redirect"))
        let diff = LineDiff.from(toolName: "apply_patch", input: input)
        #expect(diff?.path == "Sources/App/Login.swift")
        #expect(diff?.added == 3)
    }

    @Test("A Codex session remembers its agent")
    func trackerAgent() {
        var tracker = SessionTracker()
        tracker.apply(HookEnvelope(sessionID: "c", hookEventName: "UserPromptSubmit", prompt: "go", agentName: "codex"),
                      at: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(tracker.sessions["c"]?.agent == .codex)
    }
}
