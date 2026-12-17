import Foundation
import Testing
@testable import Assistant

/// The world the fake job acts on. It outlives every runner, as the user's Mac outlives a crash.
@MainActor
final class World {
    var runs: [String: Int] = [:]
    var asked: [String] = []
    /// Call ids whose result the model has seen. Only the last two steps are shown in full (JobView),
    /// so this stands in for the model reading its recap.
    var seen: Set<String> = []
}

/// A control press. "Send" and "Delete" cannot be taken back; the commit gate decides that from the summary.
@MainActor
final class JobPressTool: AgentTool {
    let spec = ToolSpec(name: "ui_click", description: "Press a control",
                        parameters: [ToolParameter("ref", .string, "Ref"), ToolParameter("label", .string, "Label")], effect: .action)
    let world: World
    init(_ world: World) { self.world = world }
    func run(_ arguments: [String: Any]) async throws -> String {
        world.runs[arguments["label"] as? String ?? "", default: 0] += 1
        return "Pressed."
    }
    func summary(_ arguments: [String: Any]) -> String { "Click the button “\(arguments["label"] as? String ?? "")”" }
}

@MainActor
final class JobLookTool: AgentTool {
    let spec = ToolSpec(name: "ui_snapshot", description: "Look")
    func run(_ arguments: [String: Any]) async throws -> String { "Suite Desk: Send, Delete, Next" }
}

/// A model that works through a fixed plan, one turn per group of calls. A group is done once every
/// call in it has a result of any kind, so it re-issues whatever a crash cut off, as a real model would.
@MainActor
final class JobPlanModel: AgentBackend {
    let plan: [[(String, String)]]
    let world: World
    init(_ plan: [[(String, String)]], world: World) { self.plan = plan; self.world = world }
    func turn(messages: [AgentMessage], tools: [ToolSpec], system: String, onText: @escaping (String) -> Void) async throws -> AgentTurn {
        for case .results(let results) in messages { results.forEach { world.seen.insert($0.callID) } }
        let answered = world.seen
        for (index, group) in plan.enumerated() {
            let done = group.indices.allSatisfy { item in answered.contains { $0.hasPrefix("p\(index).\(item)-") } }
            guard !done else { continue }
            let calls = group.enumerated().map { item, call in
                ToolCall(id: "p\(index).\(item)-" + UUID().uuidString.prefix(8), name: call.0, arguments: call.1)
            }
            return AgentTurn(text: "", calls: calls, rawAnthropic: nil, stopReason: "tool_use")
        }
        return AgentTurn(text: "Done.", calls: [], rawAnthropic: nil, stopReason: "end_turn")
    }
}

struct JobKilled: Error {}

@Suite("Job record and resume")
@MainActor
struct JobRecordTests {
    static func press(_ ref: String, _ label: String) -> (String, String) {
        ("ui_click", #"{"label":"\#(label)","ref":"\#(ref)"}"#)
    }
    /// Two sends and a delete among harmless steps, one turn with two calls in it.
    static let plan: [[(String, String)]] = [
        [("ui_snapshot", "{}")],
        [press("s1ab:e3", "Next")],
        [press("s1ab:e7", "Send")],
        [press("s2cd:e4", "Archive"), press("s2cd:e9", "Delete")],
        [("ui_snapshot", "{}")],
        [press("s3ef:e8", "Send to Kabir")],
    ]
    static let commits = ["Send", "Delete", "Send to Kabir"]
    static let goal = GoalContract(outcome: "Pay both invoices in Suite Desk", verification: ["INV-31 is paid", "INV-32 is paid"],
                                   boundaries: ["Do not delete anything except the old draft"])

    func folder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-jobs-\(UUID().uuidString)", isDirectory: true)
    }

    func runner(_ world: World, _ journal: JobJournal) -> AgentRunner {
        let runner = AgentRunner(backend: JobPlanModel(Self.plan, world: world), tools: [JobPressTool(world), JobLookTool()])
        runner.journal = journal
        runner.approve = { [world] _, detail in world.asked.append(detail); return true }
        return runner
    }

    @Test("A job without a crash logs everything and stops finished")
    func clean() async throws {
        let url = folder().appendingPathComponent("job.jsonl")
        let world = World()
        let journal = try JobJournal.start(Self.goal, at: url)
        let runner = runner(world, journal)
        let answer = try await runner.send(Self.goal.prompt, system: "s") { _ in }
        #expect(answer == "Done.")
        #expect(runner.stoppedBy == .finished)
        let state = JobState(events: try JobLog(url: url).load())
        #expect(state.stoppedBy == .finished)
        #expect(state.checklist.map(\.passes) == [false, false])
        #expect(state.pendingApprovals.isEmpty && state.inFlight.isEmpty)
        for label in Self.commits { #expect(world.runs[label] == 1) }
        #expect(JobStore(folder: url.deletingLastPathComponent()).unfinished().isEmpty)
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test("The goal contract becomes the prompt and an unticked checklist")
    func contract() {
        let prompt = Self.goal.prompt
        #expect(prompt.hasPrefix("Pay both invoices in Suite Desk"))
        #expect(prompt.contains("Done means:\n- INV-31 is paid\n- INV-32 is paid"))
        #expect(prompt.contains("Never:\n- Do not delete anything except the old draft"))
        var state = JobState(events: [.created(goal: Self.goal, at: Date())])
        #expect(state.checklist == [ChecklistItem(check: "INV-31 is paid", passes: false), ChecklistItem(check: "INV-32 is paid", passes: false)])
        state.apply(.verdict(index: 1, passes: true))
        #expect(state.checklist.map(\.passes) == [false, true])
    }

    @Test("A line cut short by a crash is dropped, with anything after it")
    func tornLine() throws {
        let url = folder().appendingPathComponent("job.jsonl")
        let log = JobLog(url: url)
        try log.append(.created(goal: Self.goal, at: Date()))
        try log.append(.amended("Pay Kabir first"))
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(#"{"said":{"user":{"_0":"half"#.utf8))
        try handle.close()
        let events = try log.load()
        #expect(events.count == 2)
        #expect(JobState(events: events).amendments == ["Pay Kabir first"])
        // Resuming cuts the torn tail off, so what is written next can be read.
        let journal = try JobJournal(log: log)
        try journal.amend("Then Meera")
        #expect(JobState(events: try log.load()).amendments == ["Pay Kabir first", "Then Meera"])
    }

    @Test("An amendment goes with every later request")
    func amendment() async throws {
        let url = folder().appendingPathComponent("job.jsonl")
        let journal = try JobJournal.start(Self.goal, at: url)
        try journal.amend("Pay Kabir first")
        let backend = ScriptedBackend([])
        let runner = AgentRunner(backend: backend, tools: [])
        runner.journal = journal
        _ = try await runner.send(Self.goal.prompt, system: "s") { _ in }
        guard case .user(let sent)? = backend.seen.last?.last else { Issue.record("no user turn"); return }
        #expect(sent.contains("Changes since the job started:\n- Pay Kabir first"))
    }

    @Test("A Send that ran before a restart is refused after it, even with a new snapshot ref")
    func noRepeatAfterRestart() async throws {
        var state = JobState(events: [.created(goal: Self.goal, at: Date())])
        let before = JobJournal.key(tool: "ui_click", arguments: #"{"ref":"s1ab:e7","label":"Send"}"#, summary: "Click the button “Send”")
        let after = JobJournal.key(tool: "ui_click", arguments: #"{"label":"Send","ref":"s9zz:e7"}"#, summary: "Click the button “Send”")
        #expect(before == after)
        state.apply(.actionStarted(callID: "a", key: before, commit: true))
        state.apply(.actionFinished(callID: "a", ok: true))
        #expect(state.settledCommits.isEmpty, "inside one run a second Send is the model's call, not a crash")
        state.apply(.resumed(at: Date()))
        #expect(state.settledCommits == [before])
    }

    @Test("The job fails safe when its log cannot be written")
    func unwritable() async throws {
        let url = folder().appendingPathComponent("job.jsonl")
        try JobLog(url: url).append(.created(goal: Self.goal, at: Date()))
        let world = World()
        var budget = 3
        let journal = try JobJournal(log: JobLog(url: url)) { event in
            guard budget > 0 else { throw JobKilled() }
            budget -= 1
            try JobLog(url: url).append(event)
        }
        await #expect(throws: JobKilled.self) { _ = try await runner(world, journal).send(Self.goal.prompt, system: "s") { _ in } }
        #expect(world.runs.values.reduce(0, +) == 0, "nothing ran that the log did not announce")
    }

    /// The slice's exit test (Phase 7 plan): 50 forced kills at different points, 50 resumes, no
    /// irreversible action ever run twice, and every approval waiting at the kill asked again.
    @Test("50 kills at different steps: every job resumes, no commit runs twice, waiting approvals are asked again")
    func fiftyKills() async throws {
        // How many events a clean run writes.
        let total: Int = try await {
            let url = folder().appendingPathComponent("job.jsonl")
            _ = try await runner(World(), JobJournal.start(Self.goal, at: url)).send(Self.goal.prompt, system: "s") { _ in }
            return try JobLog(url: url).load().count
        }()
        #expect(total > 30, "a clean run wrote only \(total) events")
        var generator = SystemRandomNumberGenerator()
        var points = Array(2..<total).shuffled(using: &generator)
        while points.count < 50 { points.append(Int.random(in: 2..<total)) }
        var resumed = 0, reasked = 0
        for (round, killAt) in points.prefix(50).enumerated() {
            let url = folder().appendingPathComponent("job.jsonl")
            let world = World()
            let log = JobLog(url: url)
            try log.append(.created(goal: Self.goal, at: Date()))
            var written = 1
            let dying = try JobJournal(log: log) { event in
                guard written < killAt else { throw JobKilled() }
                written += 1
                try log.append(event)
            }
            do {
                _ = try await runner(world, dying).send(Self.goal.prompt, system: "s") { _ in }
                Issue.record("round \(round): the kill at event \(killAt) did not happen")
            } catch is JobKilled {}
            // Half the time the crash also leaves a torn line behind.
            if round.isMultiple(of: 2) {
                let handle = try FileHandle(forWritingTo: url)
                try handle.seekToEnd()
                try handle.write(contentsOf: Data(#"{"result":{"callID":"#.utf8))
                try handle.close()
            }

            let journal = try JobJournal(log: JobLog(url: url))
            let waiting = journal.state.pendingApprovals
            let askedBefore = world.asked.count
            let answer = try await runner(world, journal).resume(system: "s") { _ in }
            #expect(answer == "Done.", "round \(round), kill at \(killAt)")
            resumed += 1
            for label in Self.commits {
                #expect(world.runs[label] == 1, "round \(round), kill at \(killAt): \(label) ran \(world.runs[label] ?? 0) times")
            }
            let askedAfter = Array(world.asked.dropFirst(askedBefore))
            for approval in waiting {
                #expect(askedAfter.contains(approval.detail), "round \(round): \(approval.detail) was not asked again")
                reasked += 1
            }
            let final = JobState(events: try JobLog(url: url).load())
            #expect(final.stoppedBy == .finished)
            #expect(final.resumes == 1)
        }
        #expect(resumed == 50)
        #expect(reasked > 0, "some kill should land while an approval was waiting")
    }
}
