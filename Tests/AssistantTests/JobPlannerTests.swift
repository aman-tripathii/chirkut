import Foundation
import Testing
@testable import Assistant

@Suite("Planning jobs")
@MainActor
struct JobPlannerTests {
    static let reply = """
    Here is the plan.
    **STEPS:**
    1. Open the Inbox tab in Suite Desk and read both invoices.
    2) Type the total into the Amount field.
    - Press Save Amount.
    **CHECKS:**
    - Suite Desk shows "4,650"
    Suite Desk does not show "Unsaved"
    """

    @Test("Steps and checks are read whatever the numbering, bullets or bold; prose is skipped")
    func parse() {
        let plan = JobPlanner.parse(Self.reply)
        #expect(plan.steps == ["Open the Inbox tab in Suite Desk and read both invoices.", "Type the total into the Amount field.", "Press Save Amount."])
        #expect(plan.checks == [#"Suite Desk shows "4,650""#, #"Suite Desk does not show "Unsaved""#])
        #expect(plan.text == "Plan:\n1. Open the Inbox tab in Suite Desk and read both invoices.\n2. Type the total into the Amount field.\n3. Press Save Amount.")
        let long = "STEPS:\n" + (1...15).map { "\($0). step \($0)" }.joined(separator: "\n")
        #expect(JobPlanner.parse(long).steps.count == JobPlanner.maxSteps)
    }

    @Test("The user's own checks are never replaced, and a re-plan writes no checks")
    func frozenChecks() async throws {
        var asked: [String] = []
        let planner = JobPlanner(name: "test", isCloud: true) { _, user in asked.append(user); return Self.reply }
        let mine = GoalContract(outcome: "Pay both", verification: ["INV-31 is paid"])
        #expect(try await planner.plan(mine).checks.isEmpty)
        #expect(asked[0].contains("The user's own checks (do not write others): INV-31 is paid"))
        let open = GoalContract(outcome: "Pay both")
        #expect(try await planner.plan(open).checks.count == 2)
        let again = try await planner.replan(open, done: ["Looked with ui_snapshot (worked)"], stillFalse: [#"Suite Desk shows "4,650""#])
        #expect(again.checks.isEmpty)
        #expect(asked[2].contains("Steps taken so far:\n1. Looked with ui_snapshot (worked)"))
        #expect(asked[2].contains("still false:\n- Suite Desk shows \"4,650\""))
        #expect(!asked[2].contains("Window"), "the planner never sees the screen")
        #expect(planner.characters > 0)
    }

    @Test("A plan's checks fill an empty checklist once; later plans count as re-plans and leave it alone")
    func state() {
        var state = JobState(events: [.created(goal: GoalContract(outcome: "Pay both"), at: Date())])
        state.apply(.planned(JobPlan(steps: ["a"], checks: ["X shows \"1\""]), by: "p"))
        state.apply(.planned(JobPlan(steps: ["b", "c"], checks: ["Y shows \"2\""]), by: "p"))
        #expect(state.checklist.map(\.check) == ["X shows \"1\""])
        #expect(state.plan == ["b", "c"])
        #expect(state.replans == 1)
        var mine = JobState(events: [.created(goal: GoalContract(outcome: "Pay", verification: ["mine"]), at: Date())])
        mine.apply(.planned(JobPlan(steps: ["a"], checks: ["theirs"]), by: "p"))
        #expect(mine.checklist.map(\.check) == ["mine"])
    }

    @Test("Without a planner nothing changes; with one, the job opens with its plan and checks against the plan's checks")
    func planned() async throws {
        let jobs = JobStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-jobs-\(UUID().uuidString)", isDirectory: true))
        let screen = ScreenTool("Suite Desk\nAmount: 4650")
        let backend = ScriptedBackend([AgentTurn(text: "Saved.", calls: [], rawAnthropic: nil, stopReason: "end_turn")])
        let provider = AgentChatProvider(id: "t", displayName: "t", isOnDevice: false, tools: [screen], status: { .ready }) { backend }
        provider.jobs = jobs
        provider.planner = JobPlanner(name: "Claude in the cloud", isCloud: true) { _, _ in Self.reply }
        var shown: [String] = []
        for try await text in provider.reply(to: "job: Save the invoice total") { shown.append(text) }
        #expect(shown.contains { $0.contains("› Planning with Claude in the cloud…") }, "the cloud call is named while it runs")
        guard case .user(let opening)? = backend.seen.first?.first else { Issue.record("no request"); return }
        #expect(opening.hasPrefix("Save the invoice total\n\nPlan:\n1. Open the Inbox tab"))
        let files = try FileManager.default.contentsOfDirectory(at: jobs.folder, includingPropertiesForKeys: nil)
        let state = JobState(events: try JobLog(url: files[0]).load())
        #expect(state.checklist.map(\.passes) == [true, true])
        #expect(provider.lastVerdict == .done)
    }

    @Test("A failed check brings a new plan with the send-back")
    func replanOnFailure() async throws {
        let jobs = JobStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-jobs-\(UUID().uuidString)", isDirectory: true))
        let screen = ScreenTool("Suite Desk\nAmount: 0")
        let backend = ScriptedBackend((0..<3).map { _ in AgentTurn(text: "Done.", calls: [], rawAnthropic: nil, stopReason: "end_turn") })
        let provider = AgentChatProvider(id: "t", displayName: "t", isOnDevice: false, tools: [screen], status: { .ready }) { backend }
        provider.jobs = jobs
        var asks = 0
        provider.planner = JobPlanner(name: "p", isCloud: false) { _, _ in asks += 1; return "STEPS:\n1. Step from plan \(asks)" }
        for try await _ in provider.reply(to: "job: Save the total\ndone when: Suite Desk shows \"4,650\"") {}
        #expect(asks == 3, "one plan, then one re-plan per send-back")
        guard case .user(let sentBack)? = backend.seen[1].last else { Issue.record("no send-back"); return }
        #expect(sentBack.hasSuffix("Plan:\n1. Step from plan 2"))
        let files = try FileManager.default.contentsOfDirectory(at: jobs.folder, includingPropertiesForKeys: nil)
        #expect(JobState(events: try JobLog(url: files[0]).load()).replans == 2)
    }

    @Test("A planner that fails leaves the job to run without a plan")
    func plannerFails() async throws {
        let jobs = JobStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-jobs-\(UUID().uuidString)", isDirectory: true))
        let backend = ScriptedBackend([AgentTurn(text: "Saved.", calls: [], rawAnthropic: nil, stopReason: "end_turn")])
        let provider = AgentChatProvider(id: "t", displayName: "t", isOnDevice: false, tools: [ScreenTool("x")], status: { .ready }) { backend }
        provider.jobs = jobs
        provider.planner = JobPlanner(name: "p", isCloud: true) { _, _ in throw ProviderError.badResponse }
        for try await _ in provider.reply(to: "job: Save the total") {}
        #expect(backend.seen.first?.first == .user("Save the total"))
    }
}
