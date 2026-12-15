import Foundation
import Testing
@testable import Assistant

@MainActor
final class ScriptedBackend: AgentBackend, ToolChoosing {
    var mustCall = false
    var forbidTools = false
    var forbidden: [Bool] = []
    var turns: [AgentTurn]
    var seen: [[AgentMessage]] = []
    var toolCounts: [Int] = []
    var systems: [String] = []
    init(_ turns: [AgentTurn]) { self.turns = turns }
    func turn(messages: [AgentMessage], tools: [ToolSpec], system: String,
              onText: @escaping (String) -> Void) async throws -> AgentTurn {
        seen.append(messages)
        toolCounts.append(tools.count)
        forbidden.append(forbidTools)
        systems.append(system)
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

@MainActor
final class ReaderTool: AgentTool {
    let spec = ToolSpec(name: "front_app", description: "The app in front")
    var runs = 0
    func run(_ arguments: [String: Any]) async throws -> String { runs += 1; return "Cursor" }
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

    @Test("At the step cap the model is told to use no tool, and a call it makes anyway is not run")
    func cap() async throws {
        let backend = ScriptedBackend((0..<40).map { call("c\($0)", "echo", #"{"text":"\#($0)"}"#) })
        let tool = EchoTool()
        _ = try await AgentRunner(backend: backend, tools: [tool]).send("go", system: "s") { _ in }
        #expect(backend.seen.count == AgentRunner.maxSteps)
        #expect(backend.forbidden.last == true && backend.forbidden.dropLast().allSatisfy { !$0 })
        #expect(backend.toolCounts.allSatisfy { $0 == 1 })   // Claude needs the tools defined for its history
        #expect(backend.systems.last?.contains("cannot use tools") == true)
        #expect(tool.runs == AgentRunner.maxSteps - 1)
    }

    @Test("The same reading again with nothing done since is refused; an act like scrolling may repeat more")
    func repeats() async throws {
        let reader = ReaderTool()
        let backend = ScriptedBackend([call("a", "front_app", "{}"), call("b", "front_app", "{ }"), answer])
        _ = try await AgentRunner(backend: backend, tools: [reader]).send("go", system: "s") { _ in }
        #expect(reader.runs == 1)
        guard case .results(let second)? = backend.seen.last?.last else { Issue.record("no results"); return }
        #expect(second.first?.isError == true && second.first?.content.contains("nothing has changed") == true)

        // "scroll down" four times is a normal thing to ask; not a pure reading, so it has room.
        let scroller = EchoTool()
        let scrolls = ScriptedBackend((0..<4).map { call("s\($0)") } + [answer])
        _ = try await AgentRunner(backend: scrolls, tools: [scroller]).send("go", system: "s") { _ in }
        #expect(scroller.runs == 4)
    }

    @Test("Looking again after acting is normal: snapshot, click, snapshot, click, snapshot is never refused")
    func lookActLook() {
        var guardrail = LoopGuard()
        let snapshot = ToolCall(id: "s", name: "ui_snapshot", arguments: #"{"app":"Calculator"}"#)
        let click = ToolCall(id: "c", name: "ui_click", arguments: #"{"ref":"7"}"#)
        let refusals = (0..<9).map { guardrail.check($0.isMultiple(of: 2) ? snapshot : click, isAction: !$0.isMultiple(of: 2)) }
        #expect(refusals.allSatisfy { $0 == nil })
        // Pressing 7 on a keypad four times is fine; the fifth in a row is not.
        var keypad = LoopGuard()
        let presses = (0..<5).map { _ in keypad.check(click, isAction: true) }
        #expect(presses.prefix(4).allSatisfy { $0 == nil } && presses[4] != nil)
    }

    @Test("Two readings taking turns are refused, as LFM3 did with the screen and the front window (2026-12-15)")
    func alternatingReads() {
        var guardrail = LoopGuard()
        let window = ToolCall(id: "w", name: "read_front_window", arguments: "{}")
        let screen = ToolCall(id: "s", name: "read_screen_text", arguments: "{}")
        let refusals = (0..<6).map { guardrail.check($0.isMultiple(of: 2) ? window : screen) }
        #expect(refusals.prefix(2).allSatisfy { $0 == nil } && refusals.dropFirst(2).allSatisfy { $0 != nil })
    }

    @Test("One reading tool asked different things: the fourth with no action since is refused")
    func readCap() {
        var guardrail = LoopGuard()
        let lookups = (0..<5).map { guardrail.check(ToolCall(id: "\($0)", name: "wikipedia", arguments: #"{"topic":"t\#($0)"}"#)) }
        #expect(lookups.prefix(3).allSatisfy { $0 == nil } && lookups[3]?.contains("3 times") == true)
    }

    @Test("Clicking the same thing between snapshots is a loop by the fifth click")
    func clickLoop() {
        var guardrail = LoopGuard()
        let snapshot = ToolCall(id: "s", name: "ui_snapshot", arguments: #"{"app":"Chrome"}"#)
        let click = ToolCall(id: "c", name: "ui_click", arguments: #"{"ref":"reload"}"#)
        var clicks: [String?] = []
        for _ in 0..<5 { _ = guardrail.check(snapshot); clicks.append(guardrail.check(click, isAction: true)) }
        #expect(clicks.prefix(4).allSatisfy { $0 == nil } && clicks[4] != nil)
    }

    @Test("The same button through fresh snapshots is still the same button")
    func clickLoopAcrossSnapshots() {
        var guardrail = LoopGuard()
        let snapshot = ToolCall(id: "s", name: "ui_snapshot", arguments: #"{"app":"Calculator"}"#)
        var clicks: [String?] = []
        for id in ["s5ph", "s5d6", "srsx", "s35h", "s7qj"] {
            _ = guardrail.check(snapshot)
            clicks.append(guardrail.check(ToolCall(id: "c", name: "ui_click", arguments: "{\"ref\":\"\(id):e5\"}"), isAction: true))
        }
        #expect(clicks.prefix(4).allSatisfy { $0 == nil } && clicks[4] != nil)
        // A different element is a different action.
        #expect(LoopGuard.normalized(#"{"ref":"s5ph:e5"}"#) == LoopGuard.normalized(#"{"ref":"sgar:e5"}"#))
        #expect(LoopGuard.normalized(#"{"ref":"s5ph:e5"}"#) != LoopGuard.normalized(#"{"ref":"s5ph:e6"}"#))
    }

    @Test("A tool call written into the text is read as a call and kept out of the answer")
    func leakedCalls() {
        let xml = "Let me check.\n<tool_call> <function=wikipedia> <parameter=topic> Ruturaj Gaikwad </parameter> <parameter=limit> 2 </parameter> </function> </tool_call>"
        let split = AgentWire.LeakedCalls.split(xml)
        #expect(split.text == "Let me check.")
        #expect(split.calls.count == 1 && split.calls[0].name == "wikipedia")
        let arguments = (try? JSONSerialization.jsonObject(with: Data(split.calls[0].arguments.utf8))) as? [String: Any]
        #expect(arguments?["topic"] as? String == "Ruturaj Gaikwad" && arguments?["limit"] as? Int == 2)

        let json = AgentWire.LeakedCalls.split(#"<tool_call>{"name":"front_app","arguments":{}}</tool_call>"#)
        #expect(json.text.isEmpty && json.calls.first?.name == "front_app" && json.calls.first?.arguments == "{}")

        // Half written while streaming: hidden, and not a call yet.
        let partial = AgentWire.LeakedCalls.split("Sure. <tool_call> <function=wiki")
        #expect(partial.text == "Sure." && partial.calls.isEmpty)
        #expect(AgentWire.LeakedCalls.split("plain answer").text == "plain answer")

        // Gemma 4's own form, as it came out in the task suite: text between <|"|> marks, other values bare.
        let gemma = AgentWire.LeakedCalls.split(#"Done. <|tool_call>call:ui_type{ref:<|"|>sqg3:e10<|"|>,replace:true,text:<|"|>a, b: c<|"|>}<tool_call|>"#)
        #expect(gemma.text == "Done." && gemma.calls.first?.name == "ui_type")
        let typed = (try? JSONSerialization.jsonObject(with: Data((gemma.calls.first?.arguments ?? "").utf8))) as? [String: Any]
        #expect(typed?["ref"] as? String == "sqg3:e10" && typed?["replace"] as? Bool == true && typed?["text"] as? String == "a, b: c")
        #expect(AgentWire.LeakedCalls.split("<|tool_call>call:front_app{}<tool_call|>").calls.first?.arguments == "{}")
        #expect(AgentWire.LeakedCalls.split("Sure. <|tool_call>call:ui_cl").text == "Sure.")
    }

    @Test("Three failures in a row: the next turn may call no tool")
    func breaker() async throws {
        let backend = ScriptedBackend([call("a", "missing", "{}"), call("b", "missing", #"{"x":1}"#), call("c", "missing", #"{"x":2}"#), answer])
        let text = try await AgentRunner(backend: backend, tools: [EchoTool()]).send("go", system: "s") { _ in }
        #expect(backend.forbidden == [false, false, false, true])
        #expect(text == "All done.")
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

    @Test("A result without its call is dropped (history cut in the middle)")
    func orphanResult() {
        let repaired = AgentRunner.repaired([
            .results([ToolResult(callID: "gone", name: "echo", content: "old", isError: false)]),
            .user("hi"),
            .assistant(text: "", calls: [ToolCall(id: "x", name: "echo", arguments: "{}")], rawAnthropic: nil),
            .results([ToolResult(callID: "x", name: "echo", content: "ok", isError: false),
                      ToolResult(callID: "stray", name: "echo", content: "?", isError: false)]),
        ])
        #expect(repaired.count == 3)
        guard case .results(let results) = repaired.last else { Issue.record("no results"); return }
        #expect(results.map(\.callID) == ["x"])
    }

    @Test("Long output keeps its start and end, says how much is left out, and fits a small model's window")
    func truncation() {
        let text = "START" + String(repeating: "a\n", count: 15_000) + "TOTAL: 42"
        let cut = AgentRunner.truncate(text)
        #expect(cut.count < 20_200 && cut.hasPrefix("[30014 characters, 15001 lines;"))
        #expect(cut.contains("START") && cut.hasSuffix("TOTAL: 42"))
        #expect(AgentRunner.outputCap(window: 14_000) == 3_500)
        #expect(AgentRunner.outputCap(window: nil) == AgentRunner.maxToolOutput)
        #expect(AgentRunner.truncate("short", to: 10) == "short")
    }
}
