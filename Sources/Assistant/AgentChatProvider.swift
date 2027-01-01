import AppKit
import Foundation

extension AssistantInstructions {
    /// The assistant with tools (docs/ASSISTANT-PLAN.md steps B to D).
    public static let agent = """
    You are Chirkut, an assistant that lives in the Mac's notch. You can look at this Mac with \
    tools: the front app and its window, text on screen, the clipboard, files via Spotlight and \
    recently used files, the calendar and the time. Use a tool whenever the answer depends on \
    what is on this Mac; never guess file names, paths or window contents. Prefer \
    read_front_window; use read_screen_text only when it finds no text. You can also act: open \
    apps, links and files, copy text, create notes and reminders, run the user's Shortcuts, and \
    undo your last action. You can check the weather, scroll what is under the pointer, and move \
    your own character on the screen with move_character when the user tells you to go somewhere \
    or do something yourself. music_control pauses, plays and skips what is playing. chirkut_status tells what the user's coding agents are doing and what \
    waits for them; chirkut_setting changes your own app's settings (your size, colours, lyrics, \
    quiet, reading aloud). Prefer those over clicking. When something can only be done inside an \
    app's window, call ui_snapshot, then ui_click or ui_type with a ref from that snapshot (refs \
    expire at the next snapshot; take a new one after each change), or ui_press_keys for a \
    shortcut. For web pages in the user's browser, use browser_tabs, browser_read_page and \
    browser_snapshot, then browser_click or browser_type with refs from that snapshot. Each action is shown to the user to approve first; if they decline, \
    stop and ask what they want. Do only what was asked. Answer concisely.
    """
}

/// Chat with tools for any provider that supports them: wraps the agent loop in the
/// `ChatProvider` interface the chat tab already drives. The streamed text shows each step as a
/// line, then the answer.
public final class AgentChatProvider: ChatProvider, JudgingProvider {
    public let id: String
    public let displayName: String
    public let isOnDevice: Bool
    private let statusCheck: () -> ProviderStatus
    private let makeBackend: () async throws -> AgentBackend
    private let tools: [AgentTool]
    private var runner: AgentRunner?
    /// Asked before every action (the island's approval card).
    public var approve: ActionApprover?
    private var backendKey: ObjectIdentifier?
    /// What the last request was offered, for short follow-ups.
    private var offered: [String] = []
    /// The model is able enough to decide for itself what a request needs (`Mind`). Gives its address.
    public var mind: (() async throws -> (baseURL: URL, key: String))?
    /// What was decided about the latest sentence, so answering it does not decide again.
    /// How many more answers stay gentle after something serious was said.
    private var gentle = 0
    /// Not told yet.
    private var jokes: [String] = []
    /// The mood the jokes above were dealt for: a new mood gets its own deck.
    private var jokesFor: Personality?
    var judged: (heard: String, decision: Mind.Decision)?
    /// Tools not to offer now (the browser's, while no browser is connected).
    public var hidden: () -> Set<String> = { [] }
    /// A model on this Mac to answer with when this (cloud) model keeps failing, and its name.
    /// Never set for a local model: falling back to the cloud would send what was meant to stay here.
    public var fallback: ResilientBackend.Fallback?
    /// Turns a raw error into one that says what to do (a closed Ollama).
    public var explainError: ((Error) -> Error)?
    /// Said to the model with every request, not by the user: a scheduled run's situation and notes (slice 7.6).
    public var context = ""
    /// The last job this provider ran, and its final answer with the check's line: what a scheduled run reports.
    public private(set) var lastJob: UUID?
    public private(set) var lastAnswer: String?

    /// Finished jobs, searchable by later ones (slice 7.7). Nil: not indexed.
    public var pastJobs: RunIndex?

    /// What jobs learned, shown to each job as it starts and frozen for that job (slice 7.7). Nil: none.
    public var jobMemory: JobMemory?

    /// Approved skills offered to jobs like the ones they came from, and drafts of new ones (slice 7.7). Nil: none.
    public var skills: SkillBook?
    /// Told when a confirmed job leaves a new skill waiting for approval.
    public var onSkillStaged: ((Skill) -> Void)?
    /// The skill the last job was given, if any.
    public private(set) var lastSkill: UUID?

    /// Where a job with an "every:" line is saved instead of run (slice 7.6). Nil: such a job is refused.
    public var schedules: ScheduleStore?
    /// Who is asking: a provider made for a scheduled run is `.scheduledRun`, and may not schedule anything.
    public var scheduleOrigin: ScheduleOrigin = .user
    /// Told after a schedule is saved, so a list on screen can show it.
    public var onScheduled: (() -> Void)?

    /// Where jobs are logged (Phase 7). Without it, "job:" is an ordinary request.
    public var jobs: JobStore?
    /// The job the next request picks up instead of starting anew (the island's Resume).
    private var resuming: UUID?
    /// The job running now, if any.
    public private(set) var activeJob: UUID?
    /// Keeps confirmed jobs' steps for training (slice 8.2). Nil, or switched off: nothing is kept.
    public var traces: TraceRecorder?

    /// The user changes the running job, said or typed while it runs (slice 8.1). It goes in the job's log, and the
    /// runner sends it with every later step. False when no job is running.
    @discardableResult
    public func amend(_ text: String) -> Bool {
        guard activeJob != nil, let journal = runner?.journal else { return false }
        do { try journal.amend(text); return true } catch { return false }
    }

    /// What the screen check of the last job came to (slice 7.3), for the task suite.
    public private(set) var lastVerdict: Verdict?
    /// A judge for checks no text match can decide. Nil uses the local model (`mind`), when there is one.
    var screenJudge: ((_ check: String, _ screen: String) async -> Bool?)?
    /// Plans a new job before its first step, and again after a failed screen check (slice 7.4). Nil: no plan.
    /// A cloud planner is set only when the user switched it on (Settings, Jobs).
    public var planner: JobPlanner?
    /// A stronger model for one stuck step of a job (AgentRunner.escalation). Set only when the user switched it on.
    public var escalation: (name: String, make: () async throws -> AgentBackend)?
    /// The last job's escalated turns and the characters sent for them, for the task suite.
    public var lastEscalations: (turns: Int, characters: Int) { (runner?.escalations ?? 0, runner?.escalatedCharacters ?? 0) }

    /// Rounds of "could not see these as true yet" a job is sent back with before it is reported unfinished.
    static let verifyRounds = 2
    /// How often a job that named its next step and stopped is told to take it, besides those rounds.
    static let sendOns = 6

    /// The next `reply` resumes this job from its log.
    public func resumeJob(_ id: UUID) { resuming = id }

    public init(id: String, displayName: String, isOnDevice: Bool, tools: [AgentTool],
                status: @escaping () -> ProviderStatus, backend: @escaping () async throws -> AgentBackend) {
        self.id = id
        self.displayName = displayName
        self.isOnDevice = isOnDevice
        self.tools = tools
        self.statusCheck = status
        self.makeBackend = backend
    }

    public func status() -> ProviderStatus { statusCheck() }

    public func reset() {
        restored = []
        offered = []
        gentle = 0
        runner?.reset()
    }

    /// Given to the runner when it is next made.
    private var restored: [AgentMessage] = []

    public func restore(_ messages: [ChatMessage]) {
        runner = nil
        restored = messages.map { $0.role == .user ? .user($0.text) : .assistant(text: $0.text, calls: [], rawAnthropic: nil) }
    }

    public func reply(to prompt: String) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task { @MainActor [weak self] in
                guard let self else { return }
                var prompt = prompt
                do {
                    // A job with an "every:" line is saved as a schedule and not run now.
                    if self.resuming == nil, GoalContract.parse(prompt) != nil, let reply = self.schedule(prompt) {
                        continuation.yield(reply)
                        continuation.finish()
                        return
                    }
                    // A job: typed as "job: …", or one the island asked to resume. Its log is written as it runs.
                    var journal: JobJournal?
                    var resumes = false
                    if let jobs = self.jobs, let id = self.resuming {
                        self.resuming = nil
                        let opened = try JobJournal(log: JobLog(url: jobs.url(for: id)))
                        guard let goal = opened.state.goal else { throw CocoaError(.fileReadCorruptFile) }
                        journal = opened
                        resumes = true
                        prompt = goal.prompt
                        self.activeJob = id
                        self.lastJob = id
                    } else if let jobs = self.jobs, let goal = GoalContract.parse(prompt) {
                        let id = UUID()
                        journal = try JobJournal.start(goal, at: jobs.url(for: id))
                        prompt = goal.prompt
                        self.activeJob = id
                        self.lastJob = id
                    }
                    if journal != nil { self.lastAnswer = nil }
                    // Where this turn's pictures would go (VisionPrivacy): nowhere for a model on this Mac.
                    VisionPrivacy.destination = self.isOnDevice ? nil : self.displayName
                    let backend = ResilientBackend(primary: try await self.makeBackend(), fallback: self.isOnDevice ? nil : self.fallback, isLocal: self.isOnDevice)
                    backend.explain = self.explainError
                    // A local model may restart on a new port: keep the conversation, swap the link.
                    let runner: AgentRunner
                    if let current = self.runner {
                        runner = current.withBackend(backend)
                    } else {
                        runner = AgentRunner(backend: backend, tools: self.tools)
                        runner.restore(self.restored)
                        self.restored = []
                    }
                    runner.approve = self.approve
                    self.runner = runner
                    runner.journal = journal
                    runner.escalation = journal == nil ? nil : self.escalation
                    if journal != nil, let traces = self.traces, traces.enabled(), let id = self.activeJob { runner.trace = (traces, id) } else { runner.trace = nil }
                    defer { runner.trace = nil }
                    // What the job allows (domains, databases) holds while it runs, and only then.
                    if let journal { JobScope.shared.use(journal.state.goal) }
                    defer { if journal != nil { JobScope.shared.clear() } }
                    defer { runner.journal = nil; if journal != nil { self.activeJob = nil } }
                    var steps: [String] = []
                    var text = ""
                    func show() {
                        let head = steps.joined(separator: "\n"), text = SpeakerLabel.removed(text)
                        continuation.yield(head.isEmpty ? text : text.isEmpty ? head : head + "\n\n" + text)
                    }
                    // A small local model chooses well among a few tools and badly among thirty.
                    var only: [String]?
                    var need: Mind.Need?
                    // The last tool the model called this request: ending right after a look is stopping mid-task.
                    var lastTool: String?
                    // Whether an action tool ran and worked this request: a claim of doing needs one behind it.
                    var acted = false
                    // How many action tools worked: whether a job that was sent on got anywhere.
                    var actionsDone = 0
                    // Actions that failed and were not done again since: "Say which app…" was read and the task
                    // finished in Suite Desk with Calculator never used, 8 runs in 8 (2026-12-16).
                    var failed: [String: String] = [:]
                    // Each step in plain words, for the done check: the action's own summary, or "looked at …".
                    var done: [String] = []
                    let actions = Set(self.tools.filter { $0.spec.effect == .action }.map(\.spec.name))
                    var system = AssistantInstructions.agent, about = AssistantInstructions.aboutUser, note = "", examples: [(String, String)] = []
                    AssistantInstructions.isSerious = false
                    // The shelf's files came along, or it goes on about them: their tools, whatever else it needs.
                    let shelf = ShelfTools.isWanted(for: prompt, offeredBefore: self.offered.contains("shelf_read"))
                        ? ShelfTools.names.filter { name in self.tools.contains { $0.spec.name == name } } : []
                    // What was asked, without the list of files before it.
                    let asked = prompt.hasPrefix(ShelfFile.opening) ? prompt.range(of: "\n\n").map { String(prompt[$0.upperBound...]) } ?? prompt : prompt
                    let known = self.judged?.heard == asked ? self.judged?.decision : nil
                    let made = known == nil ? await self.judge(asked, wasCalled: true) : nil
                    if let decision = known ?? made {
                        need = decision.need
                        let hidden = self.hidden()
                        // Acting in another app on a two-word fragment ("sensitivity laga", misheard, became a ui_type
                        // approval card, 2026-12-15) asks too much of a half-heard sentence: it is answered instead.
                        let needs = decision.need == .control && Self.tooShortToAct(prompt) ? [] : decision.need.tools
                        var names = needs.filter { name in !hidden.contains(name) && self.tools.contains { $0.spec.name == name } }
                        // An email is asked for in any kind of request ("draft an email" was judged chat, "send this
                        // email" files, 2026-12-15), and "send it" right after one means it.
                        // Not for work inside an app: "In Suite Desk, write a mail draft" went to the mail app instead
                        // of Suite Desk's own form (2026-12-16).
                        if decision.need != .control, Self.wantsEmail(asked, offeredBefore: self.offered.contains("compose_email")), !names.contains("compose_email"),
                           !hidden.contains("compose_email"), self.tools.contains(where: { $0.spec.name == "compose_email" }) {
                            names.append("compose_email")
                        }
                        if !shelf.isEmpty { names = shelf + names.filter { decision.need != .control && decision.need != .files && !shelf.contains($0) } + ["undo_last_action"].filter { name in self.tools.contains { $0.spec.name == name } } }
                        self.offered = names
                        only = names
                        // Kept only while the talk is still about it.
                        if !ToolPicker.pointsBack(prompt) { runner.forgetReadings() }
                        // The wrapper (retries, fallback) hid this from the model since 2026-12-11 (#20); the
                        // task suite caught Gemma answering "what did I copy" without looking.
                        backend.mustCall = (decision.need.mustCall || prompt.hasPrefix(ShelfFile.opening) && !shelf.isEmpty) && !names.isEmpty
                        // "I did not sleep all night" after a breakup is judged light; it is not.
                        let isSerious = decision.isSerious || decision.need == .chat && self.gentle > 0
                        self.gentle = decision.isSerious ? 2 : max(0, self.gentle - 1)
                        AssistantInstructions.isSerious = isSerious
                        system = Personality.current.companion(isSerious: isSerious, isHindi: decision.isHindi, hasTools: !names.isEmpty) + (self.isOnDevice ? Personality.aboutSelf : "")
                        var extra = ""
                        if decision.need == .joke, !Personality.current.jokes.isEmpty {
                            if self.jokes.isEmpty || self.jokesFor != Personality.current { self.jokes = Personality.current.jokes.shuffled(); self.jokesFor = Personality.current }
                            extra = " Tell this joke, word for word, with at most one short line of your own: " + self.jokes.removeLast()
                        }
                        if isSerious, Personality.current.isHinglish { extra = " They are hurting. No jokes, no scolding, no slang. Softly: first one kind line about what they feel, then one small question or step. Short." }
                        note = "(Not said by the user: " + AssistantInstructions.now + extra + ")"
                        examples = Personality.current.examples(isSerious: isSerious, isHindi: decision.isHindi)
                        about = AssistantInstructions.facts + (Personality.current.isHinglish ? "" : AssistantInstructions.spoken)
                    } else if self.isOnDevice {
                        let hidden = self.hidden()
                        let names = !shelf.isEmpty ? shelf + ["undo_last_action"].filter { name in self.tools.contains { $0.spec.name == name } }
                            : ToolPicker.pick(for: prompt, from: self.tools.map(\.spec.name).filter { !hidden.contains($0) }, earlier: self.offered)
                        self.offered = names
                        only = names
                        if names.isEmpty { system = AssistantInstructions.base }
                        if prompt.hasPrefix(ShelfFile.opening), !shelf.isEmpty { backend.mustCall = true }
                    }
                    if !self.context.isEmpty {
                        note = [note, "(Not said by the user: " + self.context + ")"].filter { !$0.isEmpty }.joined(separator: "\n")
                    }
                    // A job like one done before, whose steps the user approved: those steps go with every request.
                    var skill: Skill?
                    if journal != nil { self.lastSkill = nil }
                    // Job memory, read once here: lessons written during this job show from the next one on.
                    if let journal, let memory = self.jobMemory {
                        if let snapshot = memory.snapshot() {
                            note = [note, "(Not said by the user: " + snapshot + ")"].filter { !$0.isEmpty }.joined(separator: "\n")
                        }
                        for case let tool as JobMemoryTool in self.tools {
                            tool.seen = { journal.state.results.map(\.content) }
                            tool.job = { [weak self] in self?.lastJob }
                        }
                    }
                    defer { for case let tool as JobMemoryTool in self.tools { tool.seen = { [] }; tool.job = { nil } } }
                    if let journal, let skills = self.skills, let goal = journal.state.goal, let found = skills.match(goal.outcome) {
                        skill = found
                        self.lastSkill = found.id
                    }
                    // Its steps go with every step, the done ones ticked (AgentRunner.skill), not once as a fixed note.
                    runner.skill = skill
                    defer { runner.skill = nil }
                    // Hidden tools stay hidden for every brain, cloud included (only the local paths used
                    // to apply them, so a cloud brain was offered the browser's tools with no browser).
                    if only == nil {
                        let hidden = self.hidden()
                        if !hidden.isEmpty { only = self.tools.map(\.spec.name).filter { !hidden.contains($0) } }
                    }
                    // A job's own tools (an API, a database it names) are offered whatever else was picked.
                    if journal != nil, var names = only {
                        let hidden = self.hidden()
                        // A job that names an open app works in it, whatever the router made of the words.
                        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName)
                        let available = self.tools.map(\.spec.name).filter { !hidden.contains($0) }
                        if let widened = Self.inNamedApp(names, prompt: prompt, running: running, available: available) { names = widened; need = .control }
                        // Approved MCP tools too: the router does not know them, and a job is where they are for.
                        for name in JobScope.shared.toolNames + self.tools.map(\.spec.name).filter({ $0.hasPrefix("mcp_") }) where !names.contains(name) && !hidden.contains(name)
                            && self.tools.contains(where: { $0.spec.name == name }) { names.append(name) }
                        only = names
                    }
                    // Outside a job they would only refuse: not offered at all.
                    if journal == nil, self.tools.contains(where: { JobScope.jobOnly.contains($0.spec.name) }) {
                        only = (only ?? self.tools.map(\.spec.name)).filter { !JobScope.jobOnly.contains($0) }
                    }
                    // With nothing to offer, the prompt must not describe tools, or the model makes calls up.
                    let handle: (AgentEvent) -> Void = { event in
                        switch event {
                        case .text(let turnText):
                            text = turnText
                        case .toolStarted(let name, let arguments):
                            self.observeCall?(name, arguments)
                            lastTool = name
                            let parsed = (try? JSONSerialization.jsonObject(with: Data(arguments.utf8))) as? [String: Any] ?? [:]
                            let tool = self.tools.first { $0.spec.name == name }
                            done.append(tool.map { $0.spec.effect == .action ? $0.summary(parsed) : "Looked with \(name)" } ?? name)
                            text = ""
                            steps.append("› " + Self.label(name) + "…")
                        case .toolFinished(let name, let ok):
                            if !steps.isEmpty { steps[steps.count - 1] = (ok ? "✓ " : "✗ ") + Self.label(name) }
                            if ok, actions.contains(name) { acted = true; actionsDone += 1 }
                            if actions.contains(name) { failed[name] = ok ? nil : done.last }
                            // A job that went on past a failed step got there another way, or the screen check will say so.
                            // Sent back to it, Gemma undid and repeated finished parts: told to do "Click the close
                            // button" again, it typed its line into the note a second time (iMac, 2027-01-01).
                            if journal != nil, ok, actions.contains(name) { failed = [:] }
                            // A job's actions, for the voice that says its progress (slice 8.1).
                            if journal != nil, actions.contains(name), let summary = done.last { JobActivity.onAction?(summary, ok) }
                            if !done.isEmpty { done[done.count - 1] += ok ? " (worked)" : " (failed)" }
                        case .notice(let words):
                            steps.append("› " + words + "…")
                        case .revealed:
                            lastTool = "revealed"
                        }
                        show()
                    }
                    // A new job gets a plan first. Its checks fill an empty checklist; the planner is named while it
                    // works, so a cloud call is never silent. A failed plan is no reason to stop: the job runs without.
                    if let journal, !resumes, let planner = self.planner, let goal = journal.state.goal {
                        steps.append("› Planning with \(planner.name)…")
                        show()
                        if let plan = try? await planner.plan(goal) {
                            try? journal.record(.planned(plan, by: planner.name))
                            prompt = goal.prompt + "\n\n" + plan.text
                        }
                        steps.removeLast()
                    }
                    var answer = resumes
                        ? try await runner.resume(system: system + about, only: only, window: self.isOnDevice ? 14_000 : nil, note: note, examples: examples, onEvent: handle)
                        : try await runner.send(prompt, system: system + about, only: only, window: self.isOnDevice ? 14_000 : nil, note: note, examples: examples, onEvent: handle)
                    // Handed the work back ("can you show me the window?") or stopped after announcing the next step:
                    // sent back, at most twice a request.
                    // A look and then nothing ("now I see the text area.") stopped mid-task too (Gemma, 2026-12-15).
                    // The browser too: "click on that" in Chrome failed without a browser_snapshot and asked the user (2026-12-15).
                    let canLook = only.map { $0.contains("ui_snapshot") || $0.contains("browser_snapshot") || $0.contains("look_at_window") } ?? false
                    for _ in 0..<Self.nudges where need == .control && canLook {
                        // Said it was done with nothing done ("I clicked the Sign-up tab" after four snapshots, 2026-12-16).
                        let claimedOnly = !acted && Self.claimsAction(answer)
                        // Ended right after a look, or right after a click that opened new controls (a tab): mid-task.
                        let handedBack = claimedOnly || Self.asksUserToAct(answer)
                        // A look after acting is often the check that it worked: with a judge, the judge decides. Sent back
                        // regardless, Gemma took two or three more snapshots after a finished task, 5 of 23 passing runs, and
                        // its last words described the check instead of what it did (2026-12-16). A click that opened new
                        // controls (revealed) is mid-task by definition and is not asked about.
                        let checking = Self.isCheckAfterActing(lastTool: lastTool, acted: acted, canJudge: self.canJudge)
                        let stopped = handedBack || (Self.endedOnALook(lastTool) && !checking)
                        // Acted and said nothing amiss: is every part of the request done? ("I typed Asha Rao into the
                        // Name field." and stop, on a form with a city, a box and Submit, 2026-12-16.)
                        // A job is checked against the screen after it ends (slice 7.3), not against its own transcript.
                        let unfinished = !stopped && acted && journal == nil ? await self.isUnfinished(prompt, steps: done, answer: answer) : false
                        let retry = failed.values.sorted().first
                        guard stopped || unfinished || retry != nil else { break }
                        steps.append(claimedOnly || unfinished || retry != nil ? "› Not done yet, doing it…" : "› Doing it myself…")
                        backend.mustCall = true
                        let browser = only?.contains("browser_snapshot") ?? false
                        let nudge: String
                        if let retry { nudge = Self.doItAgain(retry) }
                        else if unfinished { nudge = Self.finishTheRest }
                        else if claimedOnly { nudge = Self.notDoneYet(browser: browser) }
                        else if journal != nil, let step = Self.announcedStep(answer) { nudge = Self.goOn(step) }
                        else if lastTool == "look_at_window" { nudge = Self.openItYourself }
                        else { nudge = Self.actYourself(browser: browser) }
                        answer = try await runner.send(nudge, system: system + about,
                                                       only: only, window: self.isOnDevice ? 14_000 : nil, note: note, examples: [], onEvent: handle)
                    }
                    if let journal {
                        // A job is done when its checks are true on screen. False ones send it back, at most twice.
                        self.lastVerdict = nil
                        let verifier = Verifier(observe: { [weak self] app in await self?.screen(of: app) }, judge: self.judgeForScreen())
                        var outcomes: [CheckOutcome] = []
                        var verdict = Verdict.needsUser
                        var round = 0, sentOn = 0, idle = 0
                        while true {
                            let checklist = journal.state.checklist
                            let checks = checklist.isEmpty ? [journal.state.goal?.outcome ?? prompt] : checklist.map(\.check)
                            steps.append("› Checking the screen…")
                            show()
                            outcomes = await verifier.verify(checks, apps: Verifier.apps(in: runner.messages), requestOnly: checklist.isEmpty)
                            steps.removeLast()
                            if !checklist.isEmpty {
                                for (index, outcome) in outcomes.enumerated() {
                                    if let passes = outcome.passes { try? journal.record(.verdict(index: index, passes: passes)) }
                                }
                            }
                            verdict = Verifier.verdict(outcomes, handedBack: Self.asksUserAQuestion(answer) || runner.stoppedBy == .failures)
                            // It named its next step and stopped: that step is what it is sent, and it costs none of the
                            // rounds below. Still bounded: `sendOns` in all, and never after two that did nothing.
                            if verdict == .continue || verdict == .needsUser, sentOn < Self.sendOns, idle < 2, let step = Self.announcedStep(answer) {
                                sentOn += 1
                                steps.append("› Going on…")
                                backend.mustCall = true
                                let before = actionsDone
                                answer = try await runner.send(Self.goOn(step), system: system + about,
                                                               only: only, window: self.isOnDevice ? 14_000 : nil, note: note, examples: [], onEvent: handle)
                                idle = actionsDone == before ? idle + 1 : 0
                                continue
                            }
                            guard Verifier.sendsBack(verdict, outcomes), round < Self.verifyRounds else { break }
                            round += 1
                            steps.append("› Not true on screen yet, doing it…")
                            backend.mustCall = true
                            // Stopped early: it said what it would do next, or never did anything.
                            let stoppedEarly = !acted || Self.asksUserToAct(answer)
                            var sendBack = Verifier.sendBack(outcomes, stoppedEarly: stoppedEarly)
                            if let planner = self.planner, let goal = journal.state.goal {
                                steps.append("› Planning again with \(planner.name)…")
                                show()
                                let stillFalse = outcomes.filter(\.open).map(\.check)
                                if let plan = try? await planner.replan(goal, done: done, stillFalse: stillFalse) {
                                    try? journal.record(.planned(plan, by: planner.name))
                                    sendBack += "\n\n" + plan.text
                                }
                                steps.removeLast()
                            }
                            answer = try await runner.send(sendBack, system: system + about,
                                                           only: only, window: self.isOnDevice ? 14_000 : nil, note: note, examples: [], onEvent: handle)
                        }
                        self.lastVerdict = verdict
                        if let traces = self.traces, traces.decidesItself, let id = self.lastJob { traces.finish(job: id, confirmed: verdict == .done, source: "screen check") }
                        try? journal.record(.checked(verdict))
                        if let index = self.pastJobs, let id = self.lastJob, let events = try? journal.log.load(),
                           let run = PastRun.from(events, job: id, checked: verdict) {
                            do { try index.add(run) } catch { NSLog("Chirkut: could not index the job: \(error)") }
                        }
                        if let skills = self.skills {
                            if let skill {
                                skills.used(skill.id, done: verdict == .done)
                            } else if verdict == .done, let goal = journal.state.goal, let events = try? journal.log.load(),
                                      let steps = SkillDraft.steps(from: events),
                                      let staged = skills.stage(goal: goal.outcome, steps: steps, source: self.lastJob) {
                                self.onSkillStaged?(staged)
                            }
                        }
                        let line = Verifier.report(verdict, outcomes)
                        text = line.isEmpty ? answer : answer.isEmpty ? line : answer + "\n\n" + line
                        self.lastAnswer = SpeakerLabel.removed(text)
                        show()
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// The last tool only looked: a stop there is mid-task. look_at_window too: Gemma looked at the Mail tab, said
    /// "I need to switch to the Canvas tab first" and stopped, in every failed canvas run (2026-12-16).
    static func endedOnALook(_ lastTool: String?) -> Bool {
        ["ui_snapshot", "browser_snapshot", "look_at_window", "revealed"].contains(lastTool ?? "")
    }

    /// Ended on a plain look after an action worked, with a judge to ask: maybe the check that it is done, so the done
    /// check decides instead of a blind nudge.
    static func isCheckAfterActing(lastTool: String?, acted: Bool, canJudge: Bool) -> Bool {
        acted && canJudge && ["ui_snapshot", "browser_snapshot", "look_at_window"].contains(lastTool ?? "")
    }

    /// After a picture: the way to the right tab or page, which the model otherwise asks the user to open.
    static let openItYourself = "(Not said by the user: you can do this yourself. If it needs another tab or page, open it: click_at its name in the picture, or ui_snapshot then ui_click. Then look_at_window again and do the rest. Then say in one sentence what you did.)"

    /// Three: a form took three (fields, the box, then Submit) and stopped at "ready to submit" after two (2026-12-15).
    static let nudges = 3

    /// A step that failed and was not done again: back to it, reading what the tool said.
    static func doItAgain(_ step: String) -> String {
        "(Not said by the user: this step failed and was not done again: \(step.replacingOccurrences(of: " (failed)", with: "")). Read the error the tool gave, do that step again the right way, then finish the request and say in one sentence what you did.)"
    }

    /// The answer says something was done in an app: "I clicked", "I've filled", "is now off", "kar diya", "कर दिया".
    static func claimsAction(_ text: String) -> Bool {
        let lower = text.lowercased()
        let english = #"\bi(?:'ve| have| just|'ll have)? ?(?:clicked|pressed|typed|filled|entered|ticked|checked|unchecked|turned|switched|submitted|saved|sent|renamed|changed|selected|dragged|chose|chosen|deleted|archived|updated|edited|put)\b"#
        let state = #"\bis now (?:on|off|switched|saved|submitted|done|checked|unchecked|selected|renamed|active|inactive)\b"#
        let hinglish = #"\b(?:kar diya|kar di|kar dia|daal diya|bhar diya|daba diya|click kiya|bhej diya)\b"#
        return [english, state, hinglish].contains { lower.range(of: $0, options: .regularExpression) != nil }
            || ["कर दिया", "कर दी", "दबा दिया", "भर दिया", "भेज दिया"].contains(where: lower.contains)
    }

    static func notDoneYet(browser: Bool) -> String {
        "(Not said by the user: you said it was done, but no action tool has run in this request, so nothing has changed yet. "
            + "Do it now with \(browser ? "browser_click and browser_type" : "ui_click, ui_type and ui_menu_choose"), or say plainly that it is not done.)"
    }

    /// The request mentions an email, or is a short "send it" after a request that offered one.
    static func wantsEmail(_ prompt: String, offeredBefore: Bool) -> Bool {
        let lower = " " + prompt.lowercased() + " "
        if [" email", " e-mail", " mail ", " mail.", " mail?", "ईमेल", "मेल"].contains(where: lower.contains) { return true }
        let words = prompt.split(whereSeparator: { $0.isWhitespace || $0.isPunctuation }).count
        return offeredBefore && words <= 6 && [" send ", " bhej", "भेज"].contains(where: lower.contains)
    }

    /// Fewer than three words: too little to act in another app on. Real short commands ("scroll down") are
    /// handled before the model by the character's fast path and the tool picker.
    static func tooShortToAct(_ prompt: String) -> Bool {
        prompt.split(whereSeparator: { $0.isWhitespace || $0.isPunctuation }).count < 3
    }

    /// Not said by the user: the reminder that sends the model back to work.
    static func actYourself(browser: Bool) -> String {
        let tools = browser ? "browser_snapshot, browser_click and browser_type for the web page, and ui_snapshot and ui_click for apps"
                            : "ui_snapshot, ui_click, ui_type and ui_menu_choose"
        return "(Not said by the user: you have \(tools). Do the steps yourself now, a fresh snapshot included, instead of asking the user. Then say in one sentence what you did.)"
    }

    /// The open apps a request names by name, as whole words: "In Suite Desk's Inbox, how much more is Kabir's invoice
    /// than Meera's? Save the difference in the Amount tab." was routed as a sum and got only run_javascript, so Gemma
    /// said it had no tool to look at Suite Desk and never opened it: 0 of 3 runs in every bench run (2026-12-17/18).
    /// Chirkut itself and names under three letters do not count.
    /// The job's tools with the UI ones added when its request names an open app; nil when nothing changes or no
    /// UI tool is available. The job then counts as control: the nudges that make Gemma act instead of asking apply.
    nonisolated static func inNamedApp(_ names: [String], prompt: String, running: [String], available: [String]) -> [String]? {
        guard !appsNamed(in: prompt, running: running).isEmpty else { return nil }
        let added = ToolPicker.groups[0].filter { available.contains($0) && !names.contains($0) }
        guard !added.isEmpty || names.contains("ui_snapshot"), available.contains("ui_snapshot") else { return nil }
        return names + added
    }

    nonisolated static func appsNamed(in prompt: String, running: [String]) -> [String] {
        let text = " " + prompt.lowercased() + " "
        return running.filter { name in
            let lower = name.lowercased()
            guard lower.count >= 3, lower != "chirkut" else { return false }
            let pattern = "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: lower) + "(?![\\p{L}\\p{N}])"
            return text.range(of: pattern, options: .regularExpression) != nil
        }
    }

    /// The answer hands the work back to the user: what Gemma did in 6 of 8 Suite Desk tasks (2026-12-15),
    /// "Can you give me another snapshot?", "Could you click on the Settings tab for me?".
    nonisolated static func asksUserToAct(_ text: String) -> Bool {
        let lower = text.lowercased()
        let asks = ["can you show", "could you show", "show me the", "give me another snapshot", "another snapshot", "which tab",
                    "can you click", "could you click", "click on the", "can you tell me which", "could you tell me which",
                    "i need to see", "can you give me", "let me know which", "point out where", "can you point",
                    "what is the ref", "which ref", "could you tell me if there", "can you tell me if there", "need a proper reference",
                    // After a picture of the wrong tab (2026-12-16): "Can you select the Canvas tab first?"
                    "can you select", "could you select", "can you open", "could you open", "can you switch", "could you switch", "are you sure it"]
        // It also announces its next step and stops ("I will now click that checkbox to turn it off."), or tells
        // the user to do it ("you'll need to click the Files tab"): no question mark in either.
        let stops = ["i will now", "i'll now", "now i'll", "now i will", "i will click", "i'll click", "i'll select", "i will select",
                     "you'll need to click", "you need to click", "please click", "please tell me what", "what text field should",
                     "ready to submit", "ready for submission", "now i'm ready", "now i am ready",
                     // A progress report after opening a tab, and then stopping ("I switched to the Settings tab, and
                     // now I see the Auto Sync checkbox.", 2026-12-16).
                     "now i see", "now i can see", "i switched to the", "i've switched to the", "to proceed",
                     // It saw the wrong tab and said so instead of opening the right one (2026-12-16).
                     "need to switch to", "i need to open", "first before i", "wrong window", "wrong tab"]
        // "it looks like the Mail tab is open, not the Canvas tab": the place is wrong, and the model can change it.
        let wrongPlace = #"\bnot (?:on |in )?the [\w' -]{1,30} tab\b"#
        return lower.contains("?") && asks.contains { lower.contains($0) } || stops.contains { lower.contains($0) }
            || lower.range(of: wrongPlace, options: .regularExpression) != nil
    }

    /// The answer asks the user something, as opposed to announcing a next step and stopping. Only a question hands
    /// a job back: "I will now switch to the Amount tab to save that total." is an unfinished job that says so, and
    /// the screen check sends it on. Counted as handed back, 26 of 35 blocked runs of a 90-run bench ended on such an
    /// announcement and were never sent back (iMac, 2026-12-18).
    nonisolated static func asksUserAQuestion(_ text: String) -> Bool {
        text.contains("?") && asksUserToAct(text)
    }

    /// The step an answer ends on announcing ("Now I need to switch to the Mail tab."), or nil when it ends any other way,
    /// a question included. Of 960 failed runs with an answer in the iMac's benches, 427 ended like this (2026-12-31);
    /// most had used up their rounds on one look and one more announcement each.
    nonisolated static func announcedStep(_ text: String) -> String? {
        let plain = text.replacingOccurrences(of: "\u{2019}", with: "'").trimmingCharacters(in: .whitespacesAndNewlines)
        var last = ""
        plain.enumerateSubstrings(in: plain.startIndex..., options: .bySentences) { sentence, _, _, _ in
            if let sentence = sentence?.trimmingCharacters(in: .whitespacesAndNewlines), !sentence.isEmpty { last = sentence }
        }
        let pattern = #"\b(?:i will|i'll|i am going to|i'm going to|i am now (?:proceeding|going|looking)|let me(?! know)|let's|i (?:still |just |now )?(?:need|have) to|now i (?:need|have) to|(?:i am|i'm) (?:now )?ready to)\b"#
        guard !last.contains("?"), last.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil else { return nil }
        return String(last.prefix(200))
    }

    nonisolated static func goOn(_ step: String) -> String {
        "(Not said by the user: you said what you would do next and then stopped: \u{201C}\(step)\u{201D} Do it now with a tool call, not in words. "
            + "The refs in the newest snapshot still work. Do not repeat a step that worked. Go on, one tool call after another, until every part of the request is done. Then say in one sentence what you did.)"
    }

    /// Saves a job written with schedule lines and says when it runs; nil for a job without them.
    func schedule(_ text: String) -> String? {
        do {
            guard let parsed = try ScheduleText.parse(text) else { return nil }
            guard let schedules else { return "Scheduled jobs are not available with this brain." }
            let job = try schedules.add(ScheduledJob(name: ScheduleText.name(for: parsed.goal), goal: parsed.goal, schedule: parsed.schedule), from: scheduleOrigin)
            onScheduled?()
            let next = job.nextRun.map { " Next run: \(JobScheduler.clock($0))." } ?? ""
            // Without a check Chirkut can read off the screen, a run is never confirmed: the judge cannot say yes to a
            // bare request (it said no to 9 of 9 screens, 2026-12-18), so every run would end "could not confirm".
            let unchecked = GoalContract.parse(parsed.goal)?.verification.isEmpty ?? true
            let hint = unchecked ? " It has no \u{201C}done when:\u{201D} line, so I cannot confirm a run by myself and will ask you to check each time. Add one like: done when: <App> shows \"<text it shows when finished>\"." : ""
            return "Scheduled \u{201C}\(job.name)\u{201D}: \(ScheduleText.describe(job.schedule)).\(next) With nobody watching, it can click and type, but it will not send, delete, pay or submit anything. Turn it off or remove it in Settings, Jobs." + hint
        } catch {
            return error.localizedDescription
        }
    }

    /// Told of every tool call with its arguments (the task suite).
    public var observeCall: ((_ name: String, _ arguments: String) -> Void)?
    /// Characters the last request sent to the model (the task suite's cost measure).
    public var lastSentCharacters: Int { runner?.sentCharacters ?? 0 }

    public var canJudge: Bool { mind != nil }

    static let finishTheRest = "(Not said by the user: not every part of the request is done yet. Read the request again, do the steps still missing with the tools, then say in one sentence what you did.)"

    /// One small request with one tool, which the model must call: a model that cannot make a working tool call
    /// should not become the brain that acts (slice 7.4; OpenClaw checks the same on a model switch). Nil when it
    /// passed, else what went wrong in a few words.
    public func checkToolCalls(timeout: Duration = .seconds(90)) async -> String? {
        let clock = ToolSpec(name: "current_time", description: "Returns the current date and time.")
        do {
            let backend = try await makeBackend()
            (backend as? ToolChoosing)?.mustCall = true
            let turn = try await AgentRunner.withTimeoutTurn(timeout) {
                try await backend.turn(messages: [.user("What time is it? Use your tool.")], tools: [clock],
                                       system: "You are an assistant that answers by calling tools.") { _ in }
            }
            return Self.toolCallProblem(turn)
        } catch is AgentRunner.TimeoutError {
            return "no answer within \(timeout.components.seconds) seconds"
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? "\(error)"
        }
    }

    /// What is wrong with a test turn that should call current_time, or nil.
    nonisolated static func toolCallProblem(_ turn: AgentTurn) -> String? {
        guard let call = turn.calls.first else { return "it answered in words instead of calling the tool" }
        guard call.name == "current_time" else { return "it called a tool that does not exist (\(call.name))" }
        let text = call.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.isEmpty || (try? JSONSerialization.jsonObject(with: Data(text.utf8))) is [String: Any] else {
            return "its tool call was not valid JSON"
        }
        return nil
    }

    /// The text of an app's front window now, through the reading tool only: checking never acts.
    func screen(of app: String?) async -> String? {
        guard let tool = tools.first(where: { $0.spec.name == "ui_snapshot" && $0.spec.effect == .read }) else { return nil }
        return try? await tool.run(app.map { ["app": $0] } ?? [:])
    }

    /// The fresh-context judge: the one set for tests, else the local model when there is one.
    func judgeForScreen() -> ((String, String) async -> Bool?)? {
        if let screenJudge { return screenJudge }
        guard let mind else { return nil }
        return { check, screen in
            guard let place = try? await mind(),
                  let request = try? ScreenJudge.request(check: check, screen: screen, baseURL: place.baseURL, key: place.key),
                  let (data, _) = try? await URLSession.shared.data(for: request) else { return nil }
            return ScreenJudge.verdict(from: data)
        }
    }

    /// The done check (DoneCheck): true only when the model answered no. Without a local judge, or no answer, it passes.
    func isUnfinished(_ task: String, steps: [String], answer: String) async -> Bool {
        guard let mind, let place = try? await mind(),
              let request = try? DoneCheck.request(task: task, steps: steps, answer: answer, baseURL: place.baseURL, key: place.key),
              let (data, _) = try? await URLSession.shared.data(for: request), let verdict = DoneCheck.verdict(from: data) else { return false }
        return !verdict
    }

    public func judge(_ heard: String, wasCalled: Bool) async -> Mind.Decision? {
        guard let mind else { return nil }
        var turns: [(user: String, answer: String)] = []
        for message in runner?.messages ?? restored {
            switch message {
            case .user(let text): turns.append((text, ""))
            case .assistant(let text, _, _): if !turns.isEmpty, !text.isEmpty { turns[turns.count - 1].answer = text }
            case .results: break
            }
        }
        guard let place = try? await mind(), let request = try? Mind.request(heard, turns: turns.filter { !$0.answer.isEmpty }, wasCalled: wasCalled, baseURL: place.baseURL, key: place.key),
              let (data, _) = try? await URLSession.shared.data(for: request), let decision = Mind.decision(from: data) else { return nil }
        judged = (heard, decision)
        return decision
    }

    public func warm() {
        guard mind != nil else { return }
        Task { _ = await judge("hello", wasCalled: true) }
    }

    static func label(_ tool: String) -> String {
        switch tool {
        case "front_app": "Checking which app is in front"
        case "remember": "Remembering that"
        case "forget": "Forgetting that"
        case "chirkut_status": "Checking your agents"
        case "chirkut_setting": "Changing my settings"
        case "music_control": "Controlling the music"
        case "read_front_window": "Reading the front window"
        case "read_screen_text": "Reading the screen"
        case "read_clipboard": "Reading the clipboard"
        case "clipboard_history": "Looking at what you copied"
        case "shelf_read": "Reading the files"
        case "shelf_move": "Moving the files"
        case "shelf_rename": "Renaming the file"
        case "shelf_zip": "Making the zip"
        case "shelf_convert": "Converting the pictures"
        case "shelf_trash": "Moving to the Trash"
        case "spotlight_search": "Searching files"
        case "recent_files": "Looking at recent files"
        case "current_time": "Checking the time"
        case "calendar_events": "Looking at the calendar"
        case "open_app": "Opening the app"
        case "open_url": "Opening the link"
        case "open_file": "Opening the file"
        case "copy_to_clipboard": "Copying to the clipboard"
        case "create_note": "Creating the note"
        case "create_reminder": "Adding the reminder"
        case "list_shortcuts": "Listing your shortcuts"
        case "run_shortcut": "Running the shortcut"
        case "undo_last_action": "Undoing"
        case "bring_back": "Bringing it back"
        case "battery": "Checking the battery"
        case "write_feedback": "Writing that down"
        case "weather": "Checking the weather"
        case "web_search": "Searching the web"
        case "read_web_page": "Reading the page"
        case "wikipedia": "Looking it up on Wikipedia"
        case "scroll": "Scrolling"
        case "move_character": "Moving"
        default: "Using \(tool)"
        }
    }
}

extension AgentRunner {
    /// The same conversation over a new backend (for example a restarted local model server).
    func withBackend(_ backend: AgentBackend) -> AgentRunner {
        let copy = AgentRunner(backend: backend, tools: Array(toolsByName.values), specs: specs)
        copy.restore(messages)
        return copy
    }
}

extension AgentChatProvider {
    /// The system prompt and the tools as an OpenAI-style request carries them (JSON).
    public static func requestParts(tools: [AgentTool]) -> Data {
        (try? JSONSerialization.data(withJSONObject: ["system": AssistantInstructions.agent + AssistantInstructions.now, "tools": AgentWire.openAITools(tools.map(\.spec))], options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }
}
