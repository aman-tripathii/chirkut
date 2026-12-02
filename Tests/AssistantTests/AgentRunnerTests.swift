import Foundation
import Testing
@testable import Assistant

@MainActor
final class ScriptedBackend: AgentBackend {
    var turns: [AgentTurn]
    var seen: [[AgentMessage]] = []
    init(_ turns: [AgentTurn]) { self.turns = turns }
    func turn(messages: [AgentMessage], tools: [ToolSpec], system: String,
              onText: @escaping (String) -> Void) async throws -> AgentTurn {
        seen.append(messages)
        let next = turns.isEmpty ? AgentTurn(text: "done", calls: [], rawAnthropic: nil, stopReason: "end_turn") : turns.removeFirst()
        onText(next.text)
        return next
    }
}

@MainActor
final class EchoTool: AgentTool {
    let spec = ToolSpec(name: "echo", description: "Echo", parameters: [ToolParameter("text", .string, "Text")])
    var runs = 0
    func run(_ arguments: [String: Any]) async throws -> String {
        runs += 1
        return "echo: \(arguments["text"] as? String ?? "")"
    }
}

@Suite("Agent loop")
@MainActor
struct AgentRunnerTests {
    private func call(_ id: String, _ name: String = "echo", _ args: String = #"{"text":"hi"}"#) -> AgentTurn {
        AgentTurn(text: "", calls: [ToolCall(id: id, name: name, arguments: args)], rawAnthropic: nil, stopReason: "tool_use")
    }
    private let answer = AgentTurn(text: "All done.", calls: [], rawAnthropic: nil, stopReason: "end_turn")

    @Test("Runs the tool, sends its result back, and returns the final answer")
    func loop() async throws {
        let backend = ScriptedBackend([call("c1"), answer])
        let tool = EchoTool()
        var events: [AgentEvent] = []
        let runner = AgentRunner(backend: backend, tools: [tool])
        let text = try await runner.send("go", system: "s") { events.append($0) }
        #expect(text == "All done.")
        #expect(tool.runs == 1)
        #expect(events.contains(.toolFinished(name: "echo", ok: true)))
        guard case .results(let results)? = backend.seen.last?.last else { Issue.record("no results sent"); return }
        #expect(results == [ToolResult(callID: "c1", name: "echo", content: "echo: hi", isError: false)])
    }

    @Test("Bad JSON, wrong types and unknown tools come back as errors; the tool never runs")
    func errors() async {
        let tool = EchoTool()
        let runner = AgentRunner(backend: ScriptedBackend([]), tools: [tool])
        let badJSON = await runner.execute(ToolCall(id: "a", name: "echo", arguments: "{text:"))
        let wrongType = await runner.execute(ToolCall(id: "b", name: "echo", arguments: #"{"text":1}"#))
        let unknown = await runner.execute(ToolCall(id: "c", name: "rm", arguments: "{}"))
        #expect(badJSON.isError && wrongType.isError && unknown.isError)
        #expect(tool.runs == 0)
    }

    @Test("Stops at the step cap instead of looping forever")
    func cap() async throws {
        let backend = ScriptedBackend((0..<40).map { call("c\($0)") })
        let text = try await AgentRunner(backend: backend, tools: [EchoTool()]).send("go", system: "s") { _ in }
        #expect(backend.seen.count == AgentRunner.maxSteps)
        #expect(text.contains("stopped after"))
    }

    @Test("An unanswered tool call is answered before the next send")
    func repair() {
        let calls = [ToolCall(id: "x", name: "echo", arguments: "{}"), ToolCall(id: "y", name: "echo", arguments: "{}")]
        let repaired = AgentRunner.repaired([
            .user("hi"),
            .assistant(text: "", calls: calls, rawAnthropic: nil),
            .results([ToolResult(callID: "x", name: "echo", content: "ok", isError: false)]),
        ])
        guard case .results(let results) = repaired.last else { Issue.record("no results"); return }
        #expect(results.map(\.callID) == ["x", "y"])
        #expect(results[1].isError)
    }

    @Test("Long tool output is cut")
    func truncation() {
        let cut = AgentRunner.truncate(String(repeating: "a", count: 25_000))
        #expect(cut.utf8.count < 21_000 && cut.contains("[cut:"))
    }
}
