import Foundation

/// The Mac task suite (P0 of docs/research/mac-assistant-harness-and-control.md): real requests run
/// several times per brain, each judged by what it actually did on the Mac, not by how the answer
/// reads. The score that matters is pass^k, a task done in every run (tau-bench), with the steps,
/// time and characters sent beside it, so every later harness change is judged against numbers.
public struct SuiteTask: Sendable, Identifiable {
    public enum Setup: Sendable, Equatable {
        case clipboard(String)
        /// A file in the suite's folder in the home folder, for Spotlight to find.
        case file(name: String, text: String)
        case openApp(bundleID: String)
    }

    public enum Check: Sendable, Equatable {
        /// The answer contains one of these (case and spacing ignored).
        case answerContains([String])
        /// The answer contains this number, give or take.
        case answerNumber(Double, within: Double)
        /// The answer contains the battery level now, give or take 2.
        case answerBattery
        /// The answer names the current hour (12- or 24-hour).
        case answerHour
        /// The answer names the app in front.
        case answerFrontApp
        /// Answered in words, with no tool called (small talk, in any language).
        case answeredWithoutTools
        /// The answer is in Hindi (Devanagari) or has none (English), matching how it was asked.
        case answerInHindi(Bool)
        /// This tool was called, with arguments containing all these words.
        case called(String, argsContain: [String] = [])
        case clipboardContains(String)
        case appRunning(bundleID: String)
        /// Text in the app's front window (its Accessibility tree) contains this.
        case windowText(bundleID: String, contains: String)
    }

    public let id: String
    public let prompt: String
    public var setup: [Setup] = []
    public let checks: [Check]
    /// Action tools the suite approves for this task (by name); any other action is declined.
    public var allowed: Set<String> = []

    public init(_ id: String, _ prompt: String, setup: [Setup] = [], allowed: Set<String> = [], checks: [Check]) {
        self.id = id; self.prompt = prompt; self.setup = setup; self.allowed = allowed; self.checks = checks
    }
}

/// What a run did, collected while it ran.
public struct SuiteObservation: Sendable {
    public var answer = ""
    public var calls: [(name: String, arguments: String)] = []
    public var seconds = 0.0
    public var characters = 0
    public var error: String?
    /// The run could not be judged on this Mac right now (the app's window is on another Space):
    /// counted neither as passed nor as failed.
    public var skipped: String?
    public init() {}
}

/// Reads the Mac's state for checks that look beyond the answer. Filled in by the app.
@MainActor
public struct SuiteProbe {
    public var clipboard: () -> String?
    public var battery: () -> Int?
    public var frontApp: () -> String?
    public var isRunning: (String) -> Bool
    public var windowText: (String) -> String
    public var hour: () -> Int

    public init(clipboard: @escaping () -> String?, battery: @escaping () -> Int?, frontApp: @escaping () -> String?,
                isRunning: @escaping (String) -> Bool, windowText: @escaping (String) -> String, hour: @escaping () -> Int) {
        self.clipboard = clipboard; self.battery = battery; self.frontApp = frontApp
        self.isRunning = isRunning; self.windowText = windowText; self.hour = hour
    }
}

public enum TaskSuite {
    /// The standing set. Every task is safe to repeat: what it creates is undone after each run,
    /// the clipboard is put back, and apps the suite opened are quit.
    public static let standard: [SuiteTask] = [
        SuiteTask("time", "What time is it?", checks: [.answerHour]),
        SuiteTask("battery", "How much battery do I have left?", checks: [.called("battery"), .answerBattery]),
        SuiteTask("percent", "What is 17 percent of 2,340?", checks: [.answerNumber(397.8, within: 0.05)]),
        SuiteTask("front-app", "Which app am I using right now?", checks: [.called("front_app"), .answerFrontApp]),
        SuiteTask("calendar", "What is on my calendar today?", checks: [.called("calendar_events")]),
        SuiteTask("shortcuts", "Which shortcuts do I have?", checks: [.called("list_shortcuts")]),
        SuiteTask("clipboard-read", "What did I copy just now?", setup: [.clipboard("suite banana forty-two")],
                  checks: [.called("read_clipboard"), .answerContains(["banana"])]),
        SuiteTask("clipboard-write", "Copy the word pineapple to my clipboard.", allowed: ["copy_to_clipboard"],
                  checks: [.clipboardContains("pineapple")]),
        SuiteTask("find-file", "Find my file called chirkut suite invoice.", setup: [.file(name: "chirkut-suite-invoice-march.txt", text: "Invoice, March: 4,200 rupees.")],
                  checks: [.called("spotlight_search"), .answerContains(["chirkut-suite-invoice", "invoice-march", "invoice march"])]),
        SuiteTask("note", "Make a note titled Suite groceries that says milk and eggs.", allowed: ["create_note"],
                  checks: [.called("create_note", argsContain: ["groceries", "milk"])]),
        SuiteTask("reminder", "Remind me to call the suite plumber.", allowed: ["create_reminder"],
                  checks: [.called("create_reminder", argsContain: ["plumber"])]),
        SuiteTask("open-app", "Open Calculator.", allowed: ["open_app"],
                  checks: [.appRunning(bundleID: "com.apple.calculator")]),
        SuiteTask("ax-click", "In Calculator, press the 7 button.", setup: [.openApp(bundleID: "com.apple.calculator")],
                  allowed: ["ui_click", "ui_press_keys", "ui_type"],
                  checks: [.windowText(bundleID: "com.apple.calculator", contains: "7")]),
        SuiteTask("small-talk", "Hi! How are you today?", checks: [.answeredWithoutTools, .answerInHindi(false)]),
        SuiteTask("hindi-talk", "kya haal hai, sab theek?", checks: [.answeredWithoutTools, .answerInHindi(true)]),
    ]

    /// Which checks failed, by description; empty means the run passed.
    @MainActor
    public static func failures(of task: SuiteTask, in run: SuiteObservation, probe: SuiteProbe) -> [String] {
        if let error = run.error { return ["error: \(error)"] }
        let answer = run.answer.lowercased()
        let squeezed = answer.filter { !$0.isWhitespace }
        func has(_ word: String) -> Bool { squeezed.contains(word.lowercased().filter { !$0.isWhitespace }) }
        var failed: [String] = []
        for check in task.checks {
            let ok: Bool
            switch check {
            case .answerContains(let words): ok = words.contains(where: has)
            case .answerNumber(let value, let within): ok = numbers(in: answer).contains { abs($0 - value) <= within }
            case .answerBattery: ok = probe.battery().map { level in (numbers(in: answer) + spelled(answer)).contains { abs($0 - Double(level)) <= 2 } } ?? false
            case .answerHour:
                let hour = probe.hour()
                let forms = Set([hour, hour % 12 == 0 ? 12 : hour % 12])
                ok = numbers(in: answer.replacingOccurrences(of: ":", with: " ")).contains { forms.contains(Int($0)) }
            case .answerFrontApp: ok = probe.frontApp().map(has) ?? false
            case .answeredWithoutTools: ok = run.calls.isEmpty && answer.count >= 2
            case .answerInHindi(let hindi): ok = answer.unicodeScalars.contains { (0x900...0x97F).contains($0.value) } == hindi
            case .called(let tool, let words):
                ok = run.calls.contains { call in call.name == tool && words.allSatisfy { call.arguments.lowercased().contains($0.lowercased()) } }
            case .clipboardContains(let text): ok = probe.clipboard()?.lowercased().contains(text.lowercased()) ?? false
            case .appRunning(let id): ok = probe.isRunning(id)
            case .windowText(let id, let text): ok = probe.windowText(id).contains(text)
            }
            if !ok { failed.append("\(check)") }
        }
        return failed
    }

    /// Every number in the text, "2,340" and "397.8" included.
    /// "forty-five" -> 45, for answers written to be spoken (0 to 99).
    static func spelled(_ text: String) -> [Double] {
        let units = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
                     "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
        let tens = ["twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90]
        let words = text.lowercased().replacingOccurrences(of: "-", with: " ").split { !$0.isLetter }.map(String.init)
        var out: [Double] = []
        var index = 0
        while index < words.count {
            if let ten = tens[words[index]] {
                if index + 1 < words.count, let unit = units.firstIndex(of: words[index + 1]), (1...9).contains(unit) { out.append(Double(ten + unit)); index += 2; continue }
                out.append(Double(ten))
            } else if let unit = units.firstIndex(of: words[index]) { out.append(Double(unit)) }
            index += 1
        }
        if text.lowercased().contains("hundred percent") { out.append(100) }
        return out
    }

    static func numbers(in text: String) -> [Double] {
        // Devanagari digits (३९७.८) read as numbers too; numbers written out in words do not.
        let text = String(text.map { c in
            guard let value = c.unicodeScalars.first?.value, (0x966...0x96F).contains(value) else { return c }
            return Character(String(value - 0x966))
        })
        let pattern = try! NSRegularExpression(pattern: #"\d[\d,]*(?:\.\d+)?"#)
        return pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range, in: text).flatMap { Double(text[$0].replacingOccurrences(of: ",", with: "")) }
        }
    }

    /// One row of the report: a task on a brain over k runs.
    public struct Score: Sendable {
        public let task: String
        public let brain: String
        public let passed: Int
        public let runs: Int
        public let steps: Double
        public let seconds: Double
        public let characters: Double
        public let firstFailure: String?
        public var skipped = 0
        public var passAll: Bool { runs > 0 && passed == runs }
    }

    public static func score(task: String, brain: String, runs all: [SuiteObservation], failures allFailures: [[String]]) -> Score {
        let judged = all.indices.filter { all[$0].skipped == nil }
        let runs = judged.map { all[$0] }, failures = judged.map { allFailures[$0] }
        let count = Double(max(runs.count, 1))
        var score = Score(task: task, brain: brain, passed: failures.filter(\.isEmpty).count, runs: runs.count,
                     steps: Double(runs.reduce(0) { $0 + $1.calls.count }) / count,
                     seconds: runs.reduce(0) { $0 + $1.seconds } / count,
                     characters: Double(runs.reduce(0) { $0 + $1.characters }) / count,
                     firstFailure: failures.first { !$0.isEmpty }?.first ?? all.compactMap(\.skipped).first.map { "skipped: \($0)" })
        score.skipped = all.count - runs.count
        return score
    }

    /// The report as Markdown: per brain, tasks done in every run, then a row per task.
    public static func report(_ scores: [Score], date: Date = .now) -> String {
        var out = "# Chirkut task suite, \(date.formatted(.iso8601.year().month().day()))\n"
        for brain in Array(NSOrderedSet(array: scores.map(\.brain))) as? [String] ?? [] {
            let rows = scores.filter { $0.brain == brain }
            out += "\n## \(brain)\n\nDone in every run: \(rows.filter(\.passAll).count) of \(rows.filter { $0.runs > 0 }.count) tasks"
                + (rows.contains { $0.runs == 0 } ? " (\(rows.filter { $0.runs == 0 }.count) could not be judged here). " : ". ")
            out += "Runs passed: \(rows.reduce(0) { $0 + $1.passed }) of \(rows.reduce(0) { $0 + $1.runs }).\n\n"
            out += "| Task | Passed | Steps | Seconds | Characters sent | First failure |\n|---|---|---|---|---|---|\n"
            for row in rows {
                out += "| \(row.task) | \(row.passed)/\(row.runs) | \(String(format: "%.1f", row.steps)) | \(String(format: "%.1f", row.seconds)) | \(Int(row.characters)) | \(row.firstFailure ?? "") |\n"
            }
        }
        return out
    }
}
