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
///   CHIRKUT_TASK_CLOUD=1                   allow cloud brains (they cost money; off by default)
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

    init(app: AppDelegate) { self.app = app }

    func start(reportPath: String) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(8)) // the app settles, models list themselves
            await run(reportPath: reportPath)
        }
    }

    private func run(reportPath: String) async {
        let runs = Int(environment["CHIRKUT_TASK_RUNS"] ?? "") ?? 5
        let only = environment["CHIRKUT_TASK_ONLY"].map { Set($0.split(separator: ",").map(String.init)) }
        let allowCloud = environment["CHIRKUT_TASK_CLOUD"] == "1"
        let brains = (environment["CHIRKUT_TASK_BRAINS"] ?? "apple-intelligence").split(separator: ",").map(String.init)
            .filter { allowCloud || !$0.hasPrefix("cloud-") }
        var tasks = TaskSuite.standard.filter { only?.contains($0.id) ?? true }
        // Never disturb a Calculator the user has open.
        calculatorWasOpen = isRunning("com.apple.calculator")
        if calculatorWasOpen { tasks.removeAll { $0.id == "open-app" || $0.id == "ax-click" } }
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
                for _ in 0..<runs {
                    let before = app.undoLog.entries.count
                    var observation = await runOnce(task, brain: brain)
                    // A window on another Space (a full-screen app in front) cannot be read through
                    // Accessibility: such a run says nothing either way.
                    // Only when the app is running: an app that did not open is a failure, not a skip.
                    for case .windowText(let id, _) in task.checks where Self.windowCount(bundleID: id) == 0 && isRunning(id) {
                        observation.skipped = "its window is on another Space (a full-screen app is in front)"
                    }
                    let failed = TaskSuite.failures(of: task, in: observation, probe: probe)
                    // Checked first, then undone: what the assistant made is removed again.
                    let notUndone = await app.undoLog.undoAll(after: before)
                    observations.append(observation)
                    failures.append(failed)
                    let windowDump = task.checks.compactMap { if case .windowText(let id, _) = $0 { Self.windowDump(bundleID: id) } else { nil } }.first ?? ""
                    log.append(Self.json(["brain": brain, "task": task.id, "window": windowDump, "answer": observation.answer, "calls": observation.calls.map { "\($0.name) \($0.arguments)" },
                                          "seconds": observation.seconds, "characters": observation.characters, "failed": failed, "notUndone": notUndone]))
                    await cleanUp(after: task, clipboard: runClipboard)
                    try? log.joined(separator: "\n").write(toFile: reportPath + ".jsonl", atomically: true, encoding: .utf8)
                }
                scores.append(TaskSuite.score(task: task.id, brain: brain, runs: observations, failures: failures))
                try? TaskSuite.report(scores).write(toFile: reportPath, atomically: true, encoding: .utf8)
            }
        }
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
                }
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
        var calls: [(String, String)] = []
        let allowedTitles = Set(task.allowed.map { AgentRunner.title(for: ToolSpec(name: $0, description: "")) })
        // UI actions only in the app the task is about: a weak model aiming at the front app must not
        // type into whatever the user has open.
        let app = task.setup.compactMap { if case .openApp(let id) = $0 { id } else { nil } }.first
        let approve: ActionApprover = { title, detail in
            guard allowedTitles.contains(title) else { return false }
            guard title.hasPrefix("Ui "), app == "com.apple.calculator" else { return true }
            return detail.localizedCaseInsensitiveContains("calculator") || NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.calculator"
        }
        // Tools that keep something outside the undo log stay out of the suite.
        // (run_shortcut is an action, so the approver declines it; hiding it also hid list_shortcuts,
        // which the picker offers only with it.)
        let blocked: Set<String> = ["remember", "forget", "write_feedback", "chirkut_setting", "undo_last_action"]
        if let agent = provider as? AgentChatProvider {
            agent.approve = approve
            agent.observeCall = { calls.append(($0, $1)) }
            let hidden = agent.hidden
            agent.hidden = { hidden().union(blocked) }
        } else if let apple = provider as? AppleIntelligenceProvider {
            apple.approve = approve
            apple.observeCall = { calls.append(($0, $1)) }
            let hidden = apple.hidden
            apple.hidden = { hidden().union(blocked) }
        }
        provider.reset()
        let began = Date()
        var last = ""
        let work = Task { @MainActor in
            for try await chunk in provider.reply(to: task.prompt) { last = chunk }
        }
        let timer = Task { @MainActor in
            try? await Task.sleep(for: Self.runTimeout)
            work.cancel()
        }
        do { try await work.value } catch { observation.error = Task.isCancelled || work.isCancelled ? "timed out" : "\(error)" }
        timer.cancel()
        observation.seconds = Date().timeIntervalSince(began)
        // The answer without the steps shown above it.
        observation.answer = last.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !($0.hasPrefix("› ") || $0.hasPrefix("✓ ") || $0.hasPrefix("✗ ")) }
            .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        observation.calls = calls.map { (name: $0.0, arguments: $0.1) }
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
        if task.id == "open-app" || task.id == "ax-click", !calculatorWasOpen {
            for running in NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.calculator") { running.terminate() }
        }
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

    private var probe: SuiteProbe {
        SuiteProbe(clipboard: { NSPasteboard.general.string(forType: .string) },
                   battery: { PowerMonitor.read().percent },
                   frontApp: { NSWorkspace.shared.frontmostApplication?.localizedName },
                   isRunning: { [weak self] in self?.isRunning($0) ?? false },
                   windowText: { Self.windowText(bundleID: $0) },
                   hour: { Calendar.current.component(.hour, from: .now) })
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
