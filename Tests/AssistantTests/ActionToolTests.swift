import Foundation
import Testing
@testable import Assistant

@MainActor
final class FakeAction: AgentTool {
    let spec = ToolSpec(name: "create_note", description: "Make a note", parameters: [ToolParameter("title", .string, "Title")], effect: .action)
    var runs = 0
    func summary(_ arguments: [String: Any]) -> String { "New note \(arguments["title"] as? String ?? "")" }
    func run(_ arguments: [String: Any]) async throws -> String { runs += 1; return "made" }
}

@Suite("Assistant actions")
@MainActor
struct ActionToolTests {
    private let call = ToolCall(id: "a1", name: "create_note", arguments: #"{"title":"Groceries"}"#)

    @Test("An action runs only after approval, and the card shows what will happen")
    func approved() async {
        let tool = FakeAction()
        let runner = AgentRunner(backend: ScriptedBackend([]), tools: [tool])
        var asked: (String, String)?
        runner.approve = { title, detail in asked = (title, detail); return true }
        let result = await runner.execute(call)
        #expect(!result.isError && tool.runs == 1)
        #expect(asked?.0 == "Create note" && asked?.1 == "New note Groceries")
    }

    @Test("Declined: the tool never runs and the model is told to stop and ask")
    func declined() async {
        let tool = FakeAction()
        let runner = AgentRunner(backend: ScriptedBackend([]), tools: [tool])
        runner.approve = { _, _ in false }
        let result = await runner.execute(call)
        #expect(tool.runs == 0)
        #expect(result.content.contains("declined"))
    }

    @Test("With no way to ask, actions are refused")
    func noApprover() async {
        let tool = FakeAction()
        let result = await AgentRunner(backend: ScriptedBackend([]), tools: [tool]).execute(call)
        #expect(result.isError && tool.runs == 0)
    }

    @Test("Only web and mail links open")
    func links() {
        #expect(OpenURLTool.allowed("https://trymirai.com") != nil)
        #expect(OpenURLTool.allowed("mailto:me@example.com") != nil)
        #expect(OpenURLTool.allowed("file:///etc/passwd") == nil)
        #expect(OpenURLTool.allowed("javascript:alert(1)") == nil)
        #expect(OpenURLTool.allowed("x-apple.systempreferences:com.apple.preference.security") == nil)
    }

    @Test("Undo takes back the latest undoable action")
    func undo() async throws {
        let log = AssistantUndoLog()
        var undone: [String] = []
        log.record("note A") { undone.append("A") }
        log.record("opened Safari", undo: nil)
        #expect(try await log.undoLast() == "Undone: note A.")
        #expect(undone == ["A"])
        await #expect(throws: ToolFailure.self) { try await log.undoLast() }
    }

    @Test("Text is quoted safely for AppleScript; apps are found by name")
    func helpers() {
        #expect(appleScriptString(#"say "hi" \ bye"#) == #""say \"hi\" \\ bye""#)
        #expect(OpenAppTool.find("Notes")?.lastPathComponent == "Notes.app")
        #expect(OpenAppTool.find("No Such App 123") == nil)
    }
}
