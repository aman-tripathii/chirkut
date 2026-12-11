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
/// Runs answer through the provider directly, so nothing reaches chat history or memory.
@MainActor
final class TaskSuiteRunner {
    private let app: AppDelegate
    private let environment = ProcessInfo.processInfo.environment
    private let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("ChirkutTaskSuite", isDirectory: true)
    static let runTimeout: Duration = .seconds(150)
    /// The clipboard's change count right after the suite wrote it, or after the assistant may
    /// have (copy_to_clipboard); nil when the suite has not touched it this run.
    private var suiteClipboard: Int?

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
        if isRunning("com.apple.calculator") { tasks.removeAll { $0.id == "open-app" || $0.id == "ax-click" } }
        let savedClipboard = NSPasteboard.general.string(forType: .string)
        await prepareFixtures(for: tasks)

        var scores: [TaskSuite.Score] = []
        var log: [String] = []
        for brain in brains {
            for task in tasks {
                var observations: [SuiteObservation] = []
                var failures: [[String]] = []
                for _ in 0..<runs {
                    let before = app.undoLog.entries.count
                    let observation = await runOnce(task, brain: brain)
                    let failed = TaskSuite.failures(of: task, in: observation, probe: probe)
                    // Checked first, then undone: what the assistant made is removed again.
                    let notUndone = await app.undoLog.undoAll(after: before)
                    observations.append(observation)
                    failures.append(failed)
                    log.append(Self.json(["brain": brain, "task": task.id, "answer": observation.answer, "calls": observation.calls.map { "\($0.name) \($0.arguments)" },
                                          "seconds": observation.seconds, "characters": observation.characters, "failed": failed, "notUndone": notUndone]))
                    await cleanUp(after: task, clipboard: savedClipboard)
                    try? log.joined(separator: "\n").write(toFile: reportPath + ".jsonl", atomically: true, encoding: .utf8)
                }
                scores.append(TaskSuite.score(task: task.id, brain: brain, runs: observations, failures: failures))
                try? TaskSuite.report(scores).write(toFile: reportPath, atomically: true, encoding: .utf8)
            }
        }
        try? FileManager.default.removeItem(at: folder)
        try? (TaskSuite.report(scores) + "\nDONE\n").write(toFile: reportPath, atomically: true, encoding: .utf8)
    }

    private func runOnce(_ task: SuiteTask, brain: String) async -> SuiteObservation {
        var observation = SuiteObservation()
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
            // The assistant's own copy_to_clipboard is the suite's to undo too.
            if task.allowed.contains("copy_to_clipboard"), NSPasteboard.general.changeCount == clipboardBefore + 1 { suiteClipboard = NSPasteboard.general.changeCount }
        }
        let provider = app.providers.makeProvider(brain)
        var calls: [(String, String)] = []
        let allowedTitles = Set(task.allowed.map { AgentRunner.title(for: ToolSpec(name: $0, description: "")) })
        let approve: ActionApprover = { title, _ in allowedTitles.contains(title) }
        if let agent = provider as? AgentChatProvider {
            agent.approve = approve
            agent.observeCall = { calls.append(($0, $1)) }
        } else if let apple = provider as? AppleIntelligenceProvider {
            apple.approve = approve
            apple.observeCall = { calls.append(($0, $1)) }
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
    private func cleanUp(after task: SuiteTask, clipboard: String?) async {
        // Put back only what the suite itself replaced: if the user copied something meanwhile,
        // theirs stays (a run overwrote a newer copy, 2026-12-11).
        if NSPasteboard.general.changeCount == suiteClipboard {
            NSPasteboard.general.clearContents()
            if let clipboard { NSPasteboard.general.setString(clipboard, forType: .string) }
        }
        suiteClipboard = nil
        for running in NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.calculator") { running.terminate() }
        try? await Task.sleep(for: .seconds(1))
    }

    private func prepareFixtures(for tasks: [SuiteTask]) async {
        var made = false
        for case .file(let name, let text) in tasks.flatMap(\.setup) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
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
            for attribute in [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute] {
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

    private static func json(_ object: [String: Any]) -> String {
        String(decoding: (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data(), as: UTF8.self)
    }
}
