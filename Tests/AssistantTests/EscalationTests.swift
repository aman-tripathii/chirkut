import Foundation
import Testing
@testable import Assistant

@Suite("A stuck step goes to a stronger model; a new brain must make a tool call first")
@MainActor
struct EscalationTests {
    func journal() throws -> JobJournal {
        try JobJournal.start(GoalContract(outcome: "Type hi"), at: FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-jobs-\(UUID().uuidString)/job.jsonl"))
    }
    func type(_ id: String) -> AgentTurn {
        AgentTurn(text: "", calls: [ToolCall(id: id, name: "ui_type", arguments: #"{"text":"hi \#(id)"}"#)], rawAnthropic: nil, stopReason: "tool_use")
    }
    let done = AgentTurn(text: "Typed it.", calls: [], rawAnthropic: nil, stopReason: "end_turn")

    func runner(_ local: ScriptedBackend, journal: JobJournal?) -> AgentRunner {
        let runner = AgentRunner(backend: local, tools: [FailingTool(), EchoTool()])
        runner.approve = { _, _ in true }
        runner.journal = journal
        return runner
    }

    @Test("After two failed steps in a row, one turn goes to the stronger model, then the local one carries on")
    func escalates() async throws {
        let local = ScriptedBackend([type("a"), type("b"), done])
        let stronger = ScriptedBackend([AgentTurn(text: "", calls: [ToolCall(id: "s", name: "echo", arguments: #"{"text":"ok"}"#)], rawAnthropic: nil, stopReason: "tool_use")])
        let runner = runner(local, journal: try journal())
        runner.escalation = ("Claude in the cloud", { stronger })
        var notices: [String] = []
        let answer = try await runner.send("Type hi", system: "s") { if case .notice(let text) = $0 { notices.append(text) } }
        #expect(answer == "Typed it.")
        #expect(stronger.seen.count == 1)
        #expect(stronger.mustCall, "the stronger model is asked to act, not to talk")
        #expect(local.seen.count == 3)
        #expect(notices == ["Asking Claude in the cloud for this step"])
        #expect(runner.escalations == 1 && runner.escalatedCharacters > 0)
    }

    @Test("Ordinary requests never escalate")
    func notOutsideJobs() async throws {
        let stronger = ScriptedBackend([])
        let runner = runner(ScriptedBackend([type("a"), type("b"), done]), journal: nil)
        runner.escalation = ("x", { stronger })
        _ = try await runner.send("Type hi", system: "s") { _ in }
        #expect(stronger.seen.isEmpty)
    }

    @Test("At most three escalations a job")
    func limit() async throws {
        // Every step fails, local and stronger alike: the stronger model is asked three times, never a fourth.
        let local = ScriptedBackend((0..<12).map { type("l\($0)") })
        let stronger = ScriptedBackend((0..<6).map { type("s\($0)") })
        let runner = runner(local, journal: try journal())
        runner.escalation = ("x", { stronger })
        _ = try await runner.send("Type hi", system: "s") { _ in }
        #expect(stronger.seen.count <= AgentRunner.escalationLimit)
    }

    @Test("A stronger model that cannot be reached leaves the turn to the local one")
    func unreachable() async throws {
        let local = ScriptedBackend([type("a"), type("b"), done])
        let runner = runner(local, journal: try journal())
        runner.escalation = ("x", { throw ProviderError.missingKey })
        let answer = try await runner.send("Type hi", system: "s") { _ in }
        #expect(answer == "Typed it.")
        #expect(runner.escalations == 0)
    }

    @Test("The tool-call check passes a real call and names what is wrong otherwise")
    func toolCallProblems() {
        func turn(_ calls: [ToolCall], text: String = "") -> AgentTurn { AgentTurn(text: text, calls: calls, rawAnthropic: nil, stopReason: nil) }
        #expect(AgentChatProvider.toolCallProblem(turn([ToolCall(id: "1", name: "current_time", arguments: "{}")])) == nil)
        #expect(AgentChatProvider.toolCallProblem(turn([ToolCall(id: "1", name: "current_time", arguments: "")])) == nil)
        #expect(AgentChatProvider.toolCallProblem(turn([], text: "It is 9 pm.")) == "it answered in words instead of calling the tool")
        #expect(AgentChatProvider.toolCallProblem(turn([ToolCall(id: "1", name: "get_time", arguments: "{}")])) == "it called a tool that does not exist (get_time)")
        #expect(AgentChatProvider.toolCallProblem(turn([ToolCall(id: "1", name: "current_time", arguments: "{time")])) == "its tool call was not valid JSON")
    }

    @Test("The check runs one request through the brain's own backend, asking for a call")
    func checkRuns() async {
        let good = ScriptedBackend([AgentTurn(text: "", calls: [ToolCall(id: "1", name: "current_time", arguments: "{}")], rawAnthropic: nil, stopReason: "tool_use")])
        let passing = AgentChatProvider(id: "t", displayName: "t", isOnDevice: true, tools: [], status: { .ready }) { good }
        #expect(await passing.checkToolCalls() == nil)
        #expect(good.mustCall)
        #expect(good.toolCounts == [1])
        let talker = ScriptedBackend([AgentTurn(text: "It is late.", calls: [], rawAnthropic: nil, stopReason: "end_turn")])
        let failing = AgentChatProvider(id: "t", displayName: "t", isOnDevice: true, tools: [], status: { .ready }) { talker }
        #expect(await failing.checkToolCalls() == "it answered in words instead of calling the tool")
        let broken = AgentChatProvider(id: "t", displayName: "t", isOnDevice: true, tools: [], status: { .ready }) { throw ProviderError.notRunning("Ollama") }
        #expect(await broken.checkToolCalls() != nil)
    }
}
