import Foundation
import Testing
@testable import Assistant

/// A backend that does something in the middle of a job: before its turn number `at`, it runs `during`.
@MainActor
private final class InterruptingBackend: AgentBackend {
    var turns: [AgentTurn]
    var seen: [[AgentMessage]] = []
    let at: Int
    var during: () -> Void = {}
    init(_ turns: [AgentTurn], at: Int) { self.turns = turns; self.at = at }
    func turn(messages: [AgentMessage], tools: [ToolSpec], system: String, onText: @escaping (String) -> Void) async throws -> AgentTurn {
        if seen.count == at { during() }
        seen.append(messages)
        let next = turns.isEmpty ? AgentTurn(text: "done", calls: [], rawAnthropic: nil, stopReason: "end_turn") : turns.removeFirst()
        onText(next.text)
        return next
    }
}

@Suite("Steering a running job by voice")
@MainActor
struct SteeringTests {
    @Test("What is said during a job is a change to it; a word of reaction or a new job is not", arguments: [
        ("no, the second row", "No, the second row"),
        ("actually pay Kabir first", "Actually pay Kabir first"),
        ("use the subject Agenda instead.", "Use the subject Agenda instead"),
        ("pehle Kabir ko pay karo", "Pehle Kabir ko pay karo"),
    ])
    func changes(heard: String, change: String) {
        #expect(SpokenJob.amendment(heard) == change)
    }

    @Test("Reactions and new jobs are not changes", arguments: ["okay", "hmm", "okay thanks", "haan accha", "wow", "", "start a job to tidy the desktop now"])
    func notChanges(heard: String) {
        #expect(SpokenJob.amendment(heard) == nil)
    }

    @Test("Chirkut says what it changed")
    func line() {
        #expect(SpokenJob.amended("No, the second row") == "Changing the job: No, the second row.")
    }

    @Test("A change made while the job runs goes in its log and with the next step's request")
    func amends() async throws {
        let jobs = JobStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-jobs-\(UUID().uuidString)", isDirectory: true))
        let backend = InterruptingBackend([
            AgentTurn(text: "", calls: [ToolCall(id: "c1", name: "echo", arguments: #"{"text":"Ravi"}"#)], rawAnthropic: nil, stopReason: "tool_use"),
            AgentTurn(text: "", calls: [ToolCall(id: "c2", name: "echo", arguments: #"{"text":"Meera"}"#)], rawAnthropic: nil, stopReason: "tool_use"),
            AgentTurn(text: "Paid Meera.", calls: [], rawAnthropic: nil, stopReason: "end_turn"),
        ], at: 1)
        let provider = AgentChatProvider(id: "t", displayName: "t", isOnDevice: false, tools: [EchoTool()], status: { .ready }) { backend }
        provider.approve = { _, _ in true }
        provider.jobs = jobs
        #expect(!provider.amend("too early"), "no job is running yet")
        var took = false
        backend.during = { took = provider.amend("Pay Meera, not Ravi") }
        for try await _ in provider.reply(to: "job: Pay Ravi") {}
        #expect(took)
        func asked(_ step: Int) -> String { backend.seen[step].compactMap { if case .user(let text) = $0 { text } else { nil } }.last ?? "" }
        // Said while step 2 was being answered: it goes with step 3, the next request built.
        #expect(!asked(0).contains("Pay Meera, not Ravi") && !asked(1).contains("Pay Meera, not Ravi"))
        #expect(asked(2).contains("Changes since the job started:\n- Pay Meera, not Ravi"))
        let files = try FileManager.default.contentsOfDirectory(at: jobs.folder, includingPropertiesForKeys: nil)
        let state = JobState(events: try JobLog(url: try #require(files.first)).load())
        #expect(state.amendments == ["Pay Meera, not Ravi"])
        #expect(!provider.amend("too late"), "the job is over")
    }
}
