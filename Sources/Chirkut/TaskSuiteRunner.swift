import AppKit
import ApplicationServices
import Assistant
import Foundation

/// Development: runs the Mac task suite inside the app, with its permissions, and writes a report.
///
///   CHIRKUT_TASK_SUITE=<report path>       where the Markdown report goes (and <path>.jsonl, the runs)
///   CHIRKUT_TASK_RUNS=5                    runs per task and brain
///   CHIRKUT_TASK_BRAINS=apple-intelligence,local-…   brain ids (Settings' ids); default Apple's
///   CHIRKUT_TASK_ONLY=time,note            some tasks only
///   CHIRKUT_TASK_SET=jobs                  the long-job bench (TaskSuite.jobs) instead of the standing set
///   CHIRKUT_TASK_CLOUD=1                   allow cloud brains (they cost money; off by default)
///   CHIRKUT_TASK_AS_JOBS=1                 run each task as a job ("job: …"), checked on screen at the end
///   CHIRKUT_TASK_PLANNER=off|local|cloud-anthropic|…   who plans those jobs (cloud needs CHIRKUT_TASK_CLOUD=1)
///   CHIRKUT_TASK_ESCALATION=off|cloud-anthropic|…      who takes a stuck step (needs CHIRKUT_TASK_CLOUD=1)
///   CHIRKUT_TASK_SKILLS=<path>             jobs keep and use skills in this file (never the user's); a skill a
///                                          confirmed job stages is approved at once, so later runs of that task get it.
///                                          A run the bench's checker passed counts as confirmed too: bench tasks have no
///                                          "done when:" check, so the screen check never confirms one (run 7: 0 of 90)
///   CHIRKUT_TASK_TRACES=<folder>           jobs keep training rows there (slice 8.2); a run the bench's checker passed
///                                          keeps its rows in confirmed/, any other run's go to failed/ (for reading,
///                                          never training data)
///   CHIRKUT_TASK_IMPORT_KEY=<service>:<file>   a bench machine's provider key, imported into the Keychain from this
///                                          logged-in session and the file deleted (the teacher pass, slice 8.2)
///   CHIRKUT_TASK_CHAR_BUDGET=<characters>  stop the suite once the runs have sent this much (a cloud brain's cost cap)
///   CHIRKUT_SUITE_DESK=<path to Suite Desk.app>   the stand-in app for the multi-step tasks
///                                          (scripts/suite-desk.sh builds it); without it they are skipped
///
/// Safe to repeat: actions are approved only when the task allows them, everything the assistant
/// created is undone after each run, the clipboard is put back, and apps the suite opened are quit.
/// Runs answer through the provider directly, so nothing reaches chat history, and the tools that
/// keep things outside the undo log (memory, feedback, settings, Shortcuts) are not offered.
@MainActor
final class TaskSuiteRunner {
    private let app: AppDelegate
    private let environment = ProcessInfo.processInfo.environment
    private let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("ChirkutTaskSuite", isDirectory: true)
    static let runTimeout: Duration = .seconds(150)
    /// The clipboard's change count right after the suite wrote it, or after the assistant may
    /// have (copy_to_clipboard); nil when the suite has not touched it this run.
    private var suiteClipboard: Int?
    /// The suite made ~/ChirkutTaskSuite (so it may remove it), and whether Calculator was open before.
    private var madeFolder = false
    private var calculatorWasOpen = false
    private var runClipboard: [[NSPasteboard.PasteboardType: Data]] = []
    private var deskApp: URL? { environment["CHIRKUT_SUITE_DESK"].map { URL(fileURLWithPath: $0) } }
    private var deskStateFile: URL { folder.appendingPathComponent("desk-state.json") }
    private static let calculator = "com.apple.calculator"

    /// Training rows (CHIRKUT_TASK_TRACES), kept for runs the bench's checker passed. The steps of a failed run go to
    /// `failed/` beside them, for reading only.
    private lazy var traces: TraceRecorder? = environment["CHIRKUT_TASK_TRACES"].map { TraceRecorder(folder: URL(fileURLWithPath: $0, isDirectory: true), decidesItself: false, keepsFailed: true) }

    /// The bench's own skill book (CHIRKUT_TASK_SKILLS), shared by every run.
    private lazy var skillBook: SkillBook? = environment["CHIRKUT_TASK_SKILLS"].map { SkillBook(url: URL(fileURLWithPath: $0)) }

    init(app: AppDelegate) { self.app = app }

    /// Bench only: a run the checker passed, with no skill given, leaves its steps as an approved skill, as a
    /// confirmed job would in the app (after the user's Approve). True when one was saved.
    private func saveSkill(from observation: SuiteObservation) -> Bool {
        guard let book = skillBook, !observation.skill, let url = observation.jobLog,
              let events = try? JobLog(url: url).load(), let goal = JobState(events: events).goal,
              let steps = SkillDraft.steps(from: events), let skill = book.stage(goal: goal.outcome, steps: steps, source: nil) else { return false }
        book.approve(skill.id)
        return true
    }

    func start(reportPath: String) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(8)) // the app settles, models list themselves
            await run(reportPath: reportPath)
        }
    }

    private func run(reportPath: String) async {
        if let spec = environment["CHIRKUT_TASK_IMPORT_KEY"], let colon = spec.firstIndex(of: ":"),
           let service = CloudService(rawValue: String(spec[..<colon])) {
            let imported = app.providers.importKey(service, from: URL(fileURLWithPath: String(spec[spec.index(after: colon)...])))
            NSLog("Chirkut task suite: \(imported ? "imported" : "could not import") the \(service.rawValue) key")
        }
        let budget = Int(environment["CHIRKUT_TASK_CHAR_BUDGET"] ?? "")
        var sentSoFar = 0
        let runs = Int(environment["CHIRKUT_TASK_RUNS"] ?? "") ?? 5
        let only = environment["CHIRKUT_TASK_ONLY"].map { Set($0.split(separator: ",").map(String.init)) }
        let allowCloud = environment["CHIRKUT_TASK_CLOUD"] == "1"
        let brains = (environment["CHIRKUT_TASK_BRAINS"] ?? "apple-intelligence").split(separator: ",").map(String.init)
            .filter { allowCloud || !$0.hasPrefix("cloud-") }
        // jobs: the long-job bench (Phase 7); anything else, the standing set.
        let set = environment["CHIRKUT_TASK_SET"] == "jobs" ? TaskSuite.jobs : TaskSuite.standard
        var tasks = set.filter { only?.contains($0.id) ?? true }
        // Never disturb a Calculator the user has open.
        calculatorWasOpen = isRunning(Self.calculator)
        if calculatorWasOpen { tasks.removeAll(where: Self.touchesCalculator) }
        // Never disturb a Suite Desk someone is looking at either.
        if isRunning(TaskSuite.deskID) { tasks.removeAll(where: Self.needsDesk) }
        // The undo log keeps 20 entries; a fuller one would let a run's actions push old ones out uncounted.
        guard app.undoLog.entries.count <= 10 else {
            try? "The undo log already holds \(app.undoLog.entries.count) entries: run the suite right after launching Chirkut.\nDONE\n".write(toFile: reportPath, atomically: true, encoding: .utf8)
            return
        }
        // An id Settings does not know would silently run on Apple's model under a wrong name.
        let known = Set(app.providers.choices.map(\.id))
        let unknown = brains.filter { !known.contains($0) }
        guard unknown.isEmpty else {
            try? "Unknown brain ids: \(unknown.joined(separator: ", ")). Known: \(known.sorted().joined(separator: ", "))\nDONE\n".write(toFile: reportPath, atomically: true, encoding: .utf8)
            return
        }
        await prepareFixtures(for: tasks)

        var scores: [TaskSuite.Score] = []
        var log: [String] = []
        for brain in brains {
            for task in tasks {
                var observations: [SuiteObservation] = []
                var failures: [[String]] = []
                if Self.needsDesk(task), deskApp.map({ !FileManager.default.fileExists(atPath: $0.path) }) ?? true {
                    var skipped = SuiteObservation()
                    skipped.skipped = "Suite Desk is not built: run scripts/suite-desk.sh and set CHIRKUT_SUITE_DESK"
                    scores.append(TaskSuite.score(task: task.id, brain: brain, runs: [skipped], failures: [[]]))
                    continue
                }
                for _ in 0..<runs {
                    // The cost cap: past the budget, no more runs (what is done so far is reported).
                    if let budget, sentSoFar >= budget { break }
                    let before = app.undoLog.entries.count
                    var observation = await runOnce(task, brain: brain)
                    // A window on another Space (a full-screen app in front) cannot be read through
                    // Accessibility: such a run says nothing either way.
                    // Only when the app is running: an app that did not open is a failure, not a skip.
                    for id in Self.windowChecks(task) where Self.windowCount(bundleID: id) == 0 && isRunning(id) {
                        observation.skipped = "its window is on another Space (a full-screen app is in front)"
                    }
                    let failed = TaskSuite.failures(of: task, in: observation, probe: probe)
                    sentSoFar += observation.characters + observation.plannerCharacters + observation.escalatedCharacters
                    observation.skillSaved = failed.isEmpty && observation.skipped == nil && saveSkill(from: observation)
                    // The screen check never confirms a bench job (no done-when line), so the checker's pass is what
                    // counts as the skill's success; otherwise every skill would read 0 successes and look broken.
                    if failed.isEmpty, observation.skipped == nil, let id = observation.skillID { skillBook?.confirmed(id) }
                    if let job = observation.jobID { traces?.finish(job: job, confirmed: failed.isEmpty && observation.skipped == nil, source: "bench checker") }
                    // Checked first, then undone: what the assistant made is removed again.
                    let notUndone = await app.undoLog.undoAll(after: before)
                    observations.append(observation)
                    failures.append(failed)
                    let windowDump = Self.windowChecks(task).first.map { Self.windowDump(bundleID: $0) } ?? ""
                    let desk = Self.needsDesk(task) ? (try? String(contentsOf: deskStateFile, encoding: .utf8)) ?? "" : ""
                    log.append(Self.json(["brain": brain, "task": task.id, "window": windowDump, "desk": desk, "answer": observation.answer, "calls": observation.calls.map { "\($0.name) \($0.arguments)" },
                                          "seconds": observation.seconds, "firstCall": observation.firstCall ?? -1,
                                          "peakAppMB": observation.peakApp / 1_048_576, "peakModelMB": observation.peakModel / 1_048_576, "characters": observation.characters, "failed": failed, "notUndone": notUndone, "planner": observation.planner ?? "", "plannerCharacters": observation.plannerCharacters,
                                          "escalations": observation.escalations, "escalatedCharacters": observation.escalatedCharacters,
                                          "claimedDone": observation.error == nil && TaskSuite.claimsDone(observation.answer), "error": observation.error ?? "", "verdict": observation.verdict ?? "", "skill": observation.skill, "skillSaved": observation.skillSaved,
                                          "job": observation.jobID?.uuidString ?? ""]))
                    await cleanUp(after: task, clipboard: runClipboard)
                    try? log.joined(separator: "\n").write(toFile: reportPath + ".jsonl", atomically: true, encoding: .utf8)
                }
                scores.append(TaskSuite.score(task: task.id, brain: brain, runs: observations, failures: failures, checks: task.checks.count))
                try? TaskSuite.report(scores).write(toFile: reportPath, atomically: true, encoding: .utf8)
            }
        }
        try? FileManager.default.removeItem(at: deskStateFile)
        if madeFolder { try? FileManager.default.removeItem(at: folder) }
        try? (TaskSuite.report(scores) + "\nDONE\n").write(toFile: reportPath, atomically: true, encoding: .utf8)
    }

    private func runOnce(_ task: SuiteTask, brain: String) async -> SuiteObservation {
        var observation = SuiteObservation()
        // Saved before this run touches it: a newer copy of the user's must not be replaced by an older one.
        runClipboard = Self.snapshotClipboard()
        for setup in task.setup {
            switch setup {
            case .clipboard(let text):
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                suiteClipboard = NSPasteboard.general.changeCount
            case .openApp(let id):
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                    _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: .init())
                    try? await Task.sleep(for: .seconds(2))
                    // Calculator keeps its display between launches: every run starts from zero, or an earlier task's
                    // 7 (and a model's) is still there and no answer can be right.
                    if id == Self.calculator { Self.pressAll(identifiers: ["AllClear", "Clear"], in: id) }
                }
            case .openDesk: await openDesk()
            case .file: break // made once, before the runs
            }
        }
        let clipboardBefore = NSPasteboard.general.changeCount
        defer {
            // The assistant's own copy_to_clipboard is the suite's to undo too: recognised by the text
            // the task asked for, however many times it copied.
            let wanted = task.checks.compactMap { if case .clipboardContains(let text) = $0 { text } else { nil } }
            if NSPasteboard.general.changeCount != clipboardBefore,
               let now = NSPasteboard.general.string(forType: .string), wanted.contains(where: { now.localizedCaseInsensitiveContains($0) }) {
                suiteClipboard = NSPasteboard.general.changeCount
            }
        }
        let provider = app.providers.makeProvider(brain)
        var planner: JobPlanner?
        var calls: [(String, String)] = []
        var firstCall: Date?
        let allowedTitles = Set(task.allowed.map { AgentRunner.title(for: ToolSpec(name: $0, description: "")) })
        // UI actions only in the apps the task is about: a weak model aiming at the front app must not
        // type into whatever the user has open.
        let apps = Self.uiApps(task)
        let approve: ActionApprover = { title, detail in
            guard allowedTitles.contains(title) else { return false }
            // Every tool that acts inside an app (click_text clicks for real) is held to the task's own apps.
            let inApp = title.hasPrefix("Ui ") || title == AgentRunner.title(for: ToolSpec(name: "click_text", description: ""))
            guard inApp else { return true }
            guard !apps.isEmpty else { return false }
            return apps.contains { detail.localizedCaseInsensitiveContains($0.name) }
                || apps.contains { $0.id == NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
        }
        // Tools that keep something outside the undo log stay out of the suite.
        // (run_shortcut is an action, so the approver declines it; hiding it also hid list_shortcuts,
        // which the picker offers only with it.)
        let blocked: Set<String> = ["remember", "forget", "write_feedback", "chirkut_setting", "undo_last_action"]
        let asJob = environment["CHIRKUT_TASK_AS_JOBS"] == "1"
        if let agent = provider as? AgentChatProvider {
            agent.approve = approve
            // Jobs run in a folder of their own, never among the user's jobs.
            if asJob { agent.jobs = JobStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent("ChirkutSuiteJobs", isDirectory: true)) }
            // The suite decides the planner itself, whatever Settings says; a cloud one only when cloud runs are allowed.
            let choice = environment["CHIRKUT_TASK_PLANNER"] ?? "off"
            agent.planner = asJob && (!choice.hasPrefix("cloud-") || environment["CHIRKUT_TASK_CLOUD"] == "1")
                ? app.providers.jobPlanner(choice, localFile: nil, localModel: nil) : nil
            planner = agent.planner
            let stuck = environment["CHIRKUT_TASK_ESCALATION"] ?? "off"
            agent.escalation = asJob && environment["CHIRKUT_TASK_CLOUD"] == "1" ? app.providers.jobEscalation(stuck) : nil
            if asJob { agent.traces = traces }
            if asJob, let book = skillBook {
                agent.skills = book
                agent.onSkillStaged = { book.approve($0.id) }
            }
            agent.observeCall = { calls.append(($0, $1)); firstCall = firstCall ?? Date() }
            let hidden = agent.hidden
            agent.hidden = { hidden().union(blocked) }
        } else if let apple = provider as? AppleIntelligenceProvider {
            apple.approve = approve
            apple.observeCall = { calls.append(($0, $1)); firstCall = firstCall ?? Date() }
            let hidden = apple.hidden
            apple.hidden = { hidden().union(blocked) }
        }
        provider.reset()
        let began = Date()
        var last = ""
        let work = Task { @MainActor in
            for try await chunk in provider.reply(to: asJob ? "job: " + task.prompt : task.prompt) { last = chunk }
        }
        let timer = Task { @MainActor in
            // A job may be sent back twice by its screen check: it gets twice as long.
            try? await Task.sleep(for: asJob ? Self.runTimeout * 2 : Self.runTimeout)
            work.cancel()
        }
        // Memory twice a second while the run goes on: Chirkut, and the local model server.
        var peakApp: Int64 = 0, peakModel: Int64 = 0, peakResident: Int64 = 0
        let sampler = Task { @MainActor in
            while !Task.isCancelled {
                peakApp = max(peakApp, ProcessMemory.bytes() ?? 0)
                if let server = ProcessMemory.modelServer {
                    peakModel = max(peakModel, ProcessMemory.footprint(pid: server) ?? 0)
                    peakResident = max(peakResident, ProcessMemory.bytes(pid: server) ?? 0)
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
        do { try await work.value } catch { observation.error = Task.isCancelled || work.isCancelled ? "timed out" : "\(error)" }
        timer.cancel()
        sampler.cancel()
        observation.peakApp = peakApp
        observation.peakModel = peakModel
        observation.peakModelResident = peakResident
        observation.firstCall = firstCall.map { $0.timeIntervalSince(began) }
        observation.seconds = Date().timeIntervalSince(began)
        // The answer without the steps shown above it.
        observation.answer = last.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !($0.hasPrefix("› ") || $0.hasPrefix("✓ ") || $0.hasPrefix("✗ ")) }
            .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        observation.calls = calls.map { (name: $0.0, arguments: $0.1) }
        observation.verdict = (provider as? AgentChatProvider)?.lastVerdict?.rawValue
        observation.skill = (provider as? AgentChatProvider)?.lastSkill != nil
        observation.skillID = (provider as? AgentChatProvider)?.lastSkill
        if let agent = provider as? AgentChatProvider, let id = agent.lastJob { observation.jobLog = agent.jobs?.url(for: id); observation.jobID = id }
        observation.planner = planner.map { ($0.isCloud ? "cloud: " : "local: ") + $0.name }
        observation.plannerCharacters = planner?.characters ?? 0
        if let agent = provider as? AgentChatProvider { (observation.escalations, observation.escalatedCharacters) = agent.lastEscalations }
        observation.characters = (provider as? AgentChatProvider)?.lastSentCharacters ?? (provider as? AppleIntelligenceProvider)?.lastSentCharacters ?? 0
        return observation
    }

    /// Puts the clipboard back and quits Calculator (what the run created is undone before this).
    private func cleanUp(after task: SuiteTask, clipboard: [[NSPasteboard.PasteboardType: Data]]) async {
        // Put back only what the suite itself replaced: if the user copied something meanwhile,
        // theirs stays (a run overwrote a newer copy, 2026-12-11).
        if NSPasteboard.general.changeCount == suiteClipboard { Self.restoreClipboard(clipboard) }
        suiteClipboard = nil
        // Only a Calculator this run opened (the user's own is never touched).
        if Self.touchesCalculator(task), !calculatorWasOpen {
            for running in NSRunningApplication.runningApplications(withBundleIdentifier: Self.calculator) { running.terminate() }
        }
        if Self.needsDesk(task) { await quitDesk() }
        try? await Task.sleep(for: .seconds(1))
    }

    /// Every item on the clipboard, every type: an image or a file copied must come back whole.
    static func snapshotClipboard() -> [[NSPasteboard.PasteboardType: Data]] {
        (NSPasteboard.general.pasteboardItems ?? []).map { item in
            Dictionary(uniqueKeysWithValues: item.types.compactMap { type in item.data(forType: type).map { (type, $0) } })
        }
    }

    static func restoreClipboard(_ items: [[NSPasteboard.PasteboardType: Data]]) {
        NSPasteboard.general.clearContents()
        let restored = items.map { saved -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in saved { item.setData(data, forType: type) }
            return item
        }
        if !restored.isEmpty { NSPasteboard.general.writeObjects(restored) }
    }

    private func prepareFixtures(for tasks: [SuiteTask]) async {
        var made = false
        for case .file(let name, let text) in tasks.flatMap(\.setup) {
            if !FileManager.default.fileExists(atPath: folder.path) {
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                madeFolder = true
            }
            try? text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
            made = true
        }
        if made { try? await Task.sleep(for: .seconds(10)) } // Spotlight indexes it
    }

    // MARK: - Suite Desk

    /// Presses the first button found with each identifier, in the app's windows, through Accessibility.
    static func pressAll(identifiers: [String], in bundleID: String) {
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.processIdentifier else { return }
        func find(_ element: AXUIElement, _ id: String, depth: Int) -> AXUIElement? {
            guard depth < 12 else { return nil }
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXIdentifierAttribute as CFString, &value) == .success, value as? String == id { return element }
            var children: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children) == .success, let list = children as? [AXUIElement] else { return nil }
            for child in list { if let hit = find(child, id, depth: depth + 1) { return hit } }
            return nil
        }
        var windows: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXWindowsAttribute as CFString, &windows) == .success,
              let window = (windows as? [AXUIElement])?.first else { return }
        // "Clear" clears the entry, "All Clear" the whole sum; whichever the display shows, twice to be sure.
        for _ in 0..<2 { for id in identifiers { if let button = find(window, id, depth: 0) { AXUIElementPerformAction(button, kAXPressAction as CFString) } } }
    }

    static func needsDesk(_ task: SuiteTask) -> Bool { task.setup.contains(.openDesk) }

    static func touchesCalculator(_ task: SuiteTask) -> Bool {
        task.setup.contains(.openApp(bundleID: calculator)) || task.checks.contains(.appRunning(bundleID: calculator))
    }

    /// Apps whose windows a check reads through Accessibility.
    static func windowChecks(_ task: SuiteTask) -> [String] {
        task.checks.compactMap {
            switch $0 {
            case .windowText(let id, _), .windowNumber(let id, _): id
            default: nil
            }
        }
    }

    /// The apps a task may act in, by bundle id and the name the UI tools show.
    static func uiApps(_ task: SuiteTask) -> [(id: String, name: String)] {
        task.setup.compactMap {
            switch $0 {
            case .openApp(let id): (id, id == calculator ? "Calculator" : id)
            case .openDesk: (TaskSuite.deskID, "Suite Desk")
            default: nil
            }
        }
    }

    /// A fresh Suite Desk: any old one quit, its state removed, a new one started and its window up.
    private func openDesk() async {
        await quitDesk()
        guard let deskApp else { return }
        if !FileManager.default.fileExists(atPath: folder.path) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            madeFolder = true
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = ["--state", deskStateFile.path]
        configuration.createsNewApplicationInstance = true
        _ = try? await NSWorkspace.shared.openApplication(at: deskApp, configuration: configuration)
        for _ in 0..<20 where Self.windowCount(bundleID: TaskSuite.deskID) == 0 { try? await Task.sleep(for: .milliseconds(250)) }
        try? await Task.sleep(for: .milliseconds(500))
    }

    private func quitDesk() async {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: TaskSuite.deskID)
        running.forEach { $0.terminate() }
        for _ in 0..<20 where running.contains(where: { !$0.isTerminated }) { try? await Task.sleep(for: .milliseconds(100)) }
        running.filter { !$0.isTerminated }.forEach { $0.forceTerminate() }
        try? FileManager.default.removeItem(at: deskStateFile)
    }

    private var probe: SuiteProbe {
        SuiteProbe(clipboard: { NSPasteboard.general.string(forType: .string) },
                   battery: { PowerMonitor.read().percent },
                   frontApp: { NSWorkspace.shared.frontmostApplication?.localizedName },
                   isRunning: { [weak self] in self?.isRunning($0) ?? false },
                   windowText: { Self.windowText(bundleID: $0) },
                   hour: { Calendar.current.component(.hour, from: .now) },
                   deskState: { [deskStateFile] in
                       (try? Data(contentsOf: deskStateFile)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                   })
    }

    private func isRunning(_ id: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
    }

    /// Every text value and title in the app's windows, for checks such as Calculator's display.
    static func windowText(bundleID: String) -> String {
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.processIdentifier else { return "" }
        var texts: [String] = []
        func walk(_ element: AXUIElement, depth: Int) {
            guard depth < 12, texts.count < 400 else { return }
            // Text elements only: a button's own label ("7") must not count as the display showing it.
            var role: CFTypeRef?
            AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
            let isText = [kAXStaticTextRole, kAXTextFieldRole, kAXTextAreaRole].contains(role as? String ?? "")
            for attribute in isText ? [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute] : [] {
                var value: CFTypeRef?
                if AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success, let text = value as? String, !text.isEmpty { texts.append(text) }
            }
            var children: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children) == .success,
                  let list = children as? [AXUIElement] else { return }
            for child in list { walk(child, depth: depth + 1) }
        }
        var windows: CFTypeRef?
        let root = AXUIElementCreateApplication(pid)
        if AXUIElementCopyAttributeValue(root, kAXWindowsAttribute as CFString, &windows) == .success, let list = windows as? [AXUIElement] {
            for window in list { walk(window, depth: 0) }
        }
        return texts.joined(separator: "\n")
    }

    static func windowCount(bundleID: String) -> Int {
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.processIdentifier else { return 0 }
        var windows: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXWindowsAttribute as CFString, &windows) == .success else { return 0 }
        return (windows as? [AXUIElement])?.count ?? 0
    }

    /// Every element's role and text, for working out what a window check should read.
    static func windowDump(bundleID: String) -> String {
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.processIdentifier else { return "" }
        var lines: [String] = []
        func walk(_ element: AXUIElement, depth: Int) {
            guard depth < 12, lines.count < 120 else { return }
            var parts: [String] = []
            for attribute in [kAXRoleAttribute, kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXIdentifierAttribute] {
                var value: CFTypeRef?
                if AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success, let text = value as? String, !text.isEmpty { parts.append("\(attribute)=\(text)") }
            }
            if !parts.isEmpty { lines.append(String(repeating: " ", count: depth) + parts.joined(separator: " ")) }
            var children: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children) == .success, let list = children as? [AXUIElement] else { return }
            for child in list { walk(child, depth: depth + 1) }
        }
        var windows: CFTypeRef?
        if AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXWindowsAttribute as CFString, &windows) == .success, let list = windows as? [AXUIElement] {
            for window in list { walk(window, depth: 0) }
        }
        return lines.isEmpty ? "(nothing read; Accessibility trusted: \(AXIsProcessTrusted()), windows: \(String(describing: windows)))" : lines.joined(separator: "\n")
    }

    private static func json(_ object: [String: Any]) -> String {
        String(decoding: (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data(), as: UTF8.self)
    }
}
