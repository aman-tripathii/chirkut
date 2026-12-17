import Foundation
import Testing
@testable import Assistant

@Suite("Starting and resuming jobs from the chat")
@MainActor
struct JobStartTests {
    func store() -> JobStore {
        JobStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-jobs-\(UUID().uuidString)", isDirectory: true))
    }

    func provider(_ backend: AgentBackend, tools: [AgentTool], jobs: JobStore?) -> AgentChatProvider {
        let provider = AgentChatProvider(id: "t", displayName: "t", isOnDevice: false, tools: tools, status: { .ready }) { backend }
        provider.approve = { _, _ in true }
        provider.jobs = jobs
        return provider
    }

    func answer(_ provider: AgentChatProvider, _ prompt: String) async throws -> String {
        var last = ""
        for try await text in provider.reply(to: prompt) { last = text }
        return last
    }

    @Test("\"job:\" with optional lines becomes a goal contract; anything else is no job")
    func parse() {
        let goal = GoalContract.parse("""
            Job: Pay both invoices in Suite Desk
            done when: INV-31 is paid; INV-32 is paid
            rule: use only Suite Desk
            never: delete anything
            stop if: an invoice is missing
            Kabir's first
            """)
        #expect(goal?.outcome == "Pay both invoices in Suite Desk\nKabir's first")
        #expect(goal?.verification == ["INV-31 is paid", "INV-32 is paid"])
        #expect(goal?.constraints == ["use only Suite Desk"])
        #expect(goal?.boundaries == ["delete anything"])
        #expect(goal?.stopWhen == ["an invoice is missing"])
        #expect(goal?.headline == "Pay both invoices in Suite Desk")
        #expect(GoalContract.parse("/job tidy the desktop")?.outcome == "tidy the desktop")
        #expect(GoalContract.parse("what is my next job?") == nil)
        #expect(GoalContract.parse("job:") == nil)
        #expect(GoalContract.parse("jobs are hard") == nil)
    }

    @Test("A typed job is logged from its goal to its stop, and is not offered for resume")
    func typedJob() async throws {
        let jobs = store()
        let backend = ScriptedBackend([
            AgentTurn(text: "", calls: [ToolCall(id: "c1", name: "echo", arguments: #"{"text":"hi"}"#)], rawAnthropic: nil, stopReason: "tool_use"),
            AgentTurn(text: "Paid both.", calls: [], rawAnthropic: nil, stopReason: "end_turn"),
        ])
        let provider = provider(backend, tools: [EchoTool()], jobs: jobs)
        let text = try await answer(provider, "job: Pay both invoices\ndone when: INV-31 is paid")
        #expect(text.contains("Paid both.\n\nI could not confirm this is done"), "no checker here, so it says so")
        #expect(provider.activeJob == nil)
        let files = try FileManager.default.contentsOfDirectory(at: jobs.folder, includingPropertiesForKeys: nil)
        #expect(files.count == 1)
        let state = JobState(events: try JobLog(url: files[0]).load())
        #expect(state.goal?.verification == ["INV-31 is paid"])
        #expect(state.results.count == 1)
        #expect(state.stoppedBy == .finished)
        #expect(jobs.unfinished().isEmpty)
        // The model was given the contract, not the "job:" line.
        guard case .user(let sent)? = backend.seen.first?.last else { Issue.record("no request"); return }
        #expect(sent.hasPrefix("Pay both invoices\n\nDone means:\n- INV-31 is paid"))
    }

    @Test("An ordinary question writes no job")
    func noJob() async throws {
        let jobs = store()
        let provider = provider(ScriptedBackend([]), tools: [], jobs: jobs)
        _ = try await answer(provider, "what is the time?")
        #expect(!FileManager.default.fileExists(atPath: jobs.folder.path))
    }

    @Test("A job cut off mid-Send resumes from the island without sending again")
    func resumeFromCard() async throws {
        let jobs = store()
        let id = UUID()
        let log = JobLog(url: jobs.url(for: id))
        let goal = GoalContract(outcome: "Reply to Ravi")
        let send = ToolCall(id: "c1", name: "ui_click", arguments: #"{"label":"Send","ref":"s1ab:e7"}"#)
        let key = JobJournal.key(tool: send.name, arguments: send.arguments, summary: "Click the button “Send”")
        for event: JobEvent in [.created(goal: goal, at: Date()), .said(.user(goal.prompt)),
                                .said(.assistant(text: "", calls: [JobCall(id: send.id, name: send.name, arguments: send.arguments)], rawAnthropic: nil)),
                                .approvalAsked(callID: "c1", title: "Ui click", detail: "Click the button “Send”"),
                                .approvalAnswered(callID: "c1", allow: true),
                                .actionStarted(callID: "c1", key: key, commit: true)] {
            try log.append(event)
        }
        #expect(jobs.unfinished().map(\.id) == [id])

        let world = World()
        let backend = ScriptedBackend([
            AgentTurn(text: "", calls: [ToolCall(id: "c2", name: "ui_click", arguments: #"{"label":"Send","ref":"s9zz:e7"}"#)], rawAnthropic: nil, stopReason: "tool_use"),
            AgentTurn(text: "It looks sent already.", calls: [], rawAnthropic: nil, stopReason: "end_turn"),
        ])
        let provider = provider(backend, tools: [JobPressTool(world)], jobs: jobs)
        provider.resumeJob(id)
        let text = try await answer(provider, "Continue the job: Reply to Ravi")
        #expect(text.contains("It looks sent already."))
        #expect(world.runs["Send"] == nil, "the Send was neither redone nor sent again")
        // The model first heard that the Send may have happened, then was refused when it tried again.
        let firstLook = backend.seen.first ?? []
        guard case .results(let results)? = firstLook.last else { Issue.record("no results"); return }
        #expect(results.first?.content.hasPrefix(AgentRunner.interrupted) == true)
        let state = JobState(events: try log.load())
        #expect(state.resumes == 1)
        #expect(state.stoppedBy == .finished)
        #expect(state.results.last?.content.hasPrefix("This was already done") == true)
        #expect(jobs.unfinished().isEmpty)
    }

    @Test("Discard closes a job without running anything")
    func discard() throws {
        let jobs = store()
        let id = UUID()
        try JobLog(url: jobs.url(for: id)).append(.created(goal: GoalContract(outcome: "Tidy"), at: Date()))
        #expect(jobs.unfinished().count == 1)
        try jobs.discard(id)
        #expect(jobs.unfinished().isEmpty)
        #expect(JobState(events: try JobLog(url: jobs.url(for: id)).load()).stoppedBy == .userStop)
    }

    @Test("A follow-up inside a job reopens it until its own stop")
    func reopen() {
        var state = JobState(events: [.created(goal: GoalContract(outcome: "Tidy"), at: Date()), .stopped(.finished)])
        #expect(state.isFinished)
        state.apply(.said(.user("You stopped after a look. Finish it.")))
        #expect(!state.isFinished)
    }
}
