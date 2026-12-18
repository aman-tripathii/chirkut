import Foundation
import Testing
@testable import Assistant

/// Slice 7.7, part 3: finished jobs in a full-text index, searchable by later jobs.
@Suite("Past jobs")
@MainActor
struct RunIndexTests {
    static func folder() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-index-\(UUID().uuidString)", isDirectory: true) }

    static func events(_ goal: String, stopped: StoppedBy? = .finished, answer: String = "Saved 4,650.") -> [JobEvent] {
        var events: [JobEvent] = [
            .created(goal: GoalContract(outcome: goal), at: Date(timeIntervalSince1970: 1_800_000_000)),
            .said(.user(goal)),
            .said(.assistant(text: "Note: INV-31 is 1,250 rupees", calls: [JobCall(id: "1", name: "ui_click", arguments: "{}")], rawAnthropic: nil)),
            .approvalAsked(callID: "1", title: "Ui click", detail: "Click the tab “Inbox” in Suite Desk"), .approvalAnswered(callID: "1", allow: true),
            .actionStarted(callID: "1", key: "k", commit: false), .actionFinished(callID: "1", ok: true),
            .result(JobResult(callID: "1", name: "ui_click", content: "Clicked", isError: false)),
            .said(.assistant(text: answer, calls: [], rawAnthropic: nil)),
        ]
        if let stopped { events.append(.stopped(stopped)) }
        return events
    }

    @Test("A finished job's row: goal, how it ended in words, steps that worked, notes, last answer; an unfinished job has none")
    func row() throws {
        let id = UUID()
        let run = try #require(PastRun.from(Self.events("Add up the two invoices in Suite Desk"), job: id, checked: .done))
        #expect(run.goal == "Add up the two invoices in Suite Desk" && run.verdict == "finished, confirmed done on screen")
        #expect(run.steps == ["Click the tab “Inbox” in Suite Desk"] && run.notes == ["INV-31 is 1,250 rupees"] && run.answer == "Saved 4,650.")
        #expect(PastRun.from(Self.events("x", stopped: .stepLimit), job: id)?.verdict == "ran out of steps, unchecked")
        #expect(PastRun.from(Self.events("x", stopped: nil), job: id) == nil)
    }

    @Test("Search: word stems match, the best match first, a resumed job replaces its row, odd characters cannot break the query")
    func search() throws {
        let index = RunIndex(url: Self.folder().appendingPathComponent("PastJobs.sqlite"))
        let total = UUID(), rename = UUID()
        try index.add(try #require(PastRun.from(Self.events("Add up the two invoices in Suite Desk's Inbox and save the total"), job: total, checked: .done)))
        try index.add(try #require(PastRun.from(Self.events("Rename report-old.txt in the Files tab", answer: "Renamed it."), job: rename, checked: .continue)))
        #expect(try index.search("invoice total").first?.job == total)
        #expect(try index.search("renaming files").first?.job == rename)
        #expect(try index.search("weather in Pune").isEmpty)
        for odd in ["\"", "invoice\" OR \"x", "NEAR(", "*", "", "-- ;"] { _ = try index.search(odd) }
        try index.add(try #require(PastRun.from(Self.events("Rename report-old.txt in the Files tab", answer: "Renamed it again."), job: rename, checked: .done)))
        #expect(try index.all().count == 2)
        #expect(try index.search("renamed").first?.answer == "Renamed it again.")
        #expect(try FileManager.default.attributesOfItem(atPath: index.url.path)[.posixPermissions] as? Int == 0o600)
    }

    @Test("Catching up indexes finished jobs once and skips unfinished ones")
    func catchUp() throws {
        let jobs = JobStore(folder: Self.folder())
        try FileManager.default.createDirectory(at: jobs.folder, withIntermediateDirectories: true)
        let done = UUID(), running = UUID()
        for event in Self.events("Add up the invoices") { try JobLog(url: jobs.url(for: done)).append(event) }
        for event in Self.events("Archive the card", stopped: nil) { try JobLog(url: jobs.url(for: running)).append(event) }
        let index = RunIndex(url: Self.folder().appendingPathComponent("PastJobs.sqlite"))
        #expect(try index.catchUp(jobs) == 1)
        #expect(try index.catchUp(jobs) == 0)
        #expect(try index.all().map(\.job) == [done])
    }

    @Test("End to end: a confirmed job is indexed as it ends, and the next job finds it with search_past_jobs")
    func endToEnd() async throws {
        let index = RunIndex(url: Self.folder().appendingPathComponent("PastJobs.sqlite"))
        func provider(_ turns: [AgentTurn]) -> (AgentChatProvider, ScriptedBackend) {
            let backend = ScriptedBackend(turns)
            let provider = AgentChatProvider(id: "t", displayName: "t", isOnDevice: false, tools: [PastJobsTool(index: index), ScreenTool("Suite Desk\nAmount: 4650")],
                                             status: { .ready }) { backend }
            provider.approve = { _, _ in true }
            provider.jobs = JobStore(folder: Self.folder())
            provider.pastJobs = index
            provider.screenJudge = { _, _ in true }
            return (provider, backend)
        }
        let (first, _) = provider([AgentTurn(text: "Saved the total, 4,650.", calls: [], rawAnthropic: nil, stopReason: "end_turn")])
        for try await _ in first.reply(to: "job: Add up the two invoices in Suite Desk and save the total") {}
        #expect(try index.all().first?.verdict == "finished, confirmed done on screen")
        let (second, backend) = provider([
            AgentTurn(text: "", calls: [ToolCall(id: "s", name: "search_past_jobs", arguments: #"{"words":"invoices total"}"#)], rawAnthropic: nil, stopReason: "tool_calls"),
            AgentTurn(text: "Done the same way.", calls: [], rawAnthropic: nil, stopReason: "end_turn"),
        ])
        for try await _ in second.reply(to: "job: Save the invoice total again") {}
        let results = backend.seen.last?.compactMap { if case .results(let list) = $0 { list } else { nil } }.flatMap { $0 } ?? []
        let found = try #require(results.first { $0.name == "search_past_jobs" })
        #expect(found.content.contains("Add up the two invoices in Suite Desk and save the total (finished, confirmed done on screen)"))
        #expect(found.content.contains("Answer: Saved the total, 4,650."))
    }

    @Test("The job log ends with the screen check's verdict: old logs index with it, and confirmed jobs are the verified ones")
    func checked() async throws {
        let jobs = JobStore(folder: Self.folder())
        func job(_ judge: Bool, _ prompt: String) async throws -> UUID {
            let backend = ScriptedBackend([AgentTurn(text: "Saved.", calls: [], rawAnthropic: nil, stopReason: "end_turn")])
            let provider = AgentChatProvider(id: "t", displayName: "t", isOnDevice: false, tools: [ScreenTool("Suite Desk")], status: { .ready }) { backend }
            provider.approve = { _, _ in true }
            provider.jobs = jobs
            provider.screenJudge = { _, _ in judge }
            for try await _ in provider.reply(to: prompt) {}
            return try #require(provider.lastJob)
        }
        let good = try await job(true, "job: Save the invoice total")
        let doubted = try await job(false, "job: Archive the card")
        let events = try JobLog(url: jobs.url(for: good)).load()
        #expect(events.last == .checked(.done))
        #expect(JobState(events: events).isFinished, "the verdict line does not reopen the job")
        #expect(jobs.verified() == [good])
        #expect(jobs.unfinished().isEmpty)
        // Indexed later from the logs alone, the verdicts are still there.
        let index = RunIndex(url: Self.folder().appendingPathComponent("PastJobs.sqlite"))
        #expect(try index.catchUp(jobs) == 2)
        let rows = try index.all()
        #expect(rows.first { $0.job == good }?.verdict == "finished, confirmed done on screen")
        #expect(rows.first { $0.job == doubted }?.verdict == "finished, not confirmed on screen")
        // A log from before this event still reads, as unchecked.
        #expect(PastRun.from(Self.events("Old job"), job: UUID())?.verdict == "finished, unchecked")
    }
}
