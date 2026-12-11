import Foundation
import Testing
@testable import Assistant

/// One scripted outcome per call: a turn, or an error (optionally after some text streamed).
@MainActor
final class FlakyBackend: AgentBackend {
    enum Step { case turn(String), fail(Error), failAfterText(Error) }
    var steps: [Step]
    var calls = 0
    init(_ steps: [Step]) { self.steps = steps }
    func turn(messages: [AgentMessage], tools: [ToolSpec], system: String,
              onText: @escaping (String) -> Void) async throws -> AgentTurn {
        calls += 1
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
        let backend = ResilientBackend(primary: primary) { (local, "Gemma") }
        var notices: [String] = []
        backend.onNotice = { notices.append($0) }
        #expect(try await send(backend) == "From the Mac")
        #expect(notices.last == "Answering with Gemma on this Mac")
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
}
