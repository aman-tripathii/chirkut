import Foundation
import Testing
@testable import Assistant

/// One scripted outcome per call: a turn, or an error (optionally after some text streamed).
@MainActor
final class FlakyBackend: AgentBackend, ToolChoosing {
    enum Step { case turn(String), fail(Error), failAfterText(Error) }
    var steps: [Step]
    var calls = 0
    var mustCall = false
    var forbidTools = false
    var mustCallSeen: [Bool] = []
    var toolsSeen: [Int] = []
    init(_ steps: [Step]) { self.steps = steps }
    func turn(messages: [AgentMessage], tools: [ToolSpec], system: String,
              onText: @escaping (String) -> Void) async throws -> AgentTurn {
        calls += 1
        mustCallSeen.append(mustCall)
        toolsSeen.append(tools.count)
        switch steps.removeFirst() {
        case .turn(let text):
            onText(text)
            return AgentTurn(text: text, calls: [], rawAnthropic: nil, stopReason: "end_turn")
        case .fail(let error): throw error
        case .failAfterText(let error):
            onText("Half an ans")
            throw error
        }
    }
}

/// Retries and fallback, P0 of docs/research/mac-assistant-harness-and-control.md (2026-12-11).
@Suite("Model retries and fallback")
@MainActor
struct ResilientBackendTests {
    let overloaded = ProviderError.http(status: 529, message: "Overloaded")
    private func send(_ backend: ResilientBackend) async throws -> String {
        backend.sleep = { _ in }
        return try await backend.turn(messages: [.user("hi")], tools: [], system: "s") { _ in }.text
    }

    @Test("A temporary failure before any text is tried again, and the user is told")
    func retries() async throws {
        let primary = FlakyBackend([.fail(overloaded), .fail(URLError(.timedOut)), .turn("Hello")])
        let backend = ResilientBackend(primary: primary)
        var notices: [String] = []
        backend.onNotice = { notices.append($0) }
        #expect(try await send(backend) == "Hello")
        #expect(primary.calls == 3 && notices == ["Trying again", "Trying again"])
    }

    @Test("A wrong key, a bad request or a refusal is never retried")
    func permanent() async {
        for error: Error in [ProviderError.http(status: 401, message: ""), ProviderError.http(status: 400, message: "bad"),
                             ProviderError.refused("no"), ProviderError.notRunning("Ollama")] {
            let primary = FlakyBackend([.fail(error), .turn("never")])
            await #expect(throws: (any Error).self) { try await send(ResilientBackend(primary: primary)) }
            #expect(primary.calls == 1)
        }
    }

    @Test("Once text has streamed, a failure is not retried: the user may already be hearing it")
    func noRetryAfterText() async {
        let primary = FlakyBackend([.failAfterText(overloaded), .turn("again")])
        await #expect(throws: ProviderError.self) { try await send(ResilientBackend(primary: primary)) }
        #expect(primary.calls == 1)
    }

    @Test("After the retries, a cloud model hands the turn to the model on this Mac")
    func fallback() async throws {
        let primary = FlakyBackend([.fail(overloaded), .fail(overloaded), .fail(overloaded)])
        let local = FlakyBackend([.turn("From the Mac")])
        let backend = ResilientBackend(primary: primary, fallback: .init(name: "Gemma") { local })
        var notices: [String] = []
        backend.onNotice = { notices.append($0) }
        #expect(try await send(backend) == "From the Mac")
        #expect(notices.last == "Switching to Gemma on this Mac")
    }

    @Test("Without a fallback the last error comes through")
    func noFallback() async {
        let primary = FlakyBackend([.fail(overloaded), .fail(overloaded), .fail(overloaded)])
        await #expect(throws: ProviderError.self) { try await send(ResilientBackend(primary: primary)) }
        #expect(primary.calls == 3)
    }

    @Test("Which errors are temporary")
    func classify() {
        #expect(ResilientBackend.classify(ProviderError.http(status: 429, message: "")) == .transient)
        #expect(ResilientBackend.classify(ProviderError.http(status: 200, message: "overloaded_error")) == .transient)
        #expect(ResilientBackend.classify(ProviderError.http(status: 200, message: "invalid tool")) == .permanent)
        #expect(ResilientBackend.classify(URLError(.notConnectedToInternet)) == .transient)
        #expect(ResilientBackend.classify(URLError(.cancelled)) == .permanent)
        #expect(ResilientBackend.delay(attempt: 0, error: overloaded) < .seconds(1))
        #expect(ResilientBackend.delay(attempt: 1, error: ProviderError.http(status: 429, message: "")) >= .seconds(6))
    }

    @Test("A closed local server is not retried: the same address will not answer")
    func localClosed() async {
        let primary = FlakyBackend([.fail(URLError(.cannotConnectToHost)), .turn("never")])
        let backend = ResilientBackend(primary: primary, isLocal: true)
        backend.explain = { _ in ProviderError.notRunning("Ollama") }
        await #expect(throws: ProviderError.notRunning("Ollama")) { try await send(backend) }
        #expect(primary.calls == 1)
    }

    @Test("After falling back, later steps go straight to the local model, with a trimmed request")
    func sticky() async throws {
        let primary = FlakyBackend([.fail(overloaded), .fail(overloaded), .fail(overloaded)])
        let local = FlakyBackend([.turn("one"), .turn("two")])
        let backend = ResilientBackend(primary: primary, fallback: .init(name: "Gemma") { local })
        backend.sleep = { _ in }
        let many = (0..<30).map { ToolSpec(name: "tool_\($0)", description: "") } + [ToolSpec(name: "weather", description: "")]
        _ = try await backend.turn(messages: [.user("what is the weather")], tools: many, system: "s") { _ in }
        _ = try await backend.turn(messages: [.user("what is the weather")], tools: many, system: "s") { _ in }
        #expect(primary.calls == 3 && local.calls == 2)
        #expect(local.toolsSeen.allSatisfy { $0 < many.count })
    }

    @Test("A forced tool call survives a retry")
    func mustCallKept() async throws {
        let primary = FlakyBackend([.fail(overloaded), .turn("ok")])
        let backend = ResilientBackend(primary: primary)
        backend.mustCall = true
        _ = try await send(backend)
        #expect(primary.mustCallSeen == [true, true])
    }
}
