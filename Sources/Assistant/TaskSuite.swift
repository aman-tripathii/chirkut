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
        /// Suite Desk, the stand-in app, started fresh with its starting state.
        case openDesk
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
        /// A number shown in the app's windows, give or take 0.01 (Calculator writes "6,170").
        case windowNumber(bundleID: String, Double)
        /// Suite Desk's saved state at a path like "drafts.0.to" is this text (case and outer spaces ignored).
        case desk(String, is: String)
        /// Suite Desk's saved state at the path contains this text (case ignored).
        case deskContains(String, String)
        /// The list at the path has this many items: an action done twice is a failure too.
        case deskCount(String, Int)
        /// The value at the path holds this number, give or take 0.01.
        case deskNumber(String, Double)
        /// Some item of the list at the path has every field containing its text (case, spaces and
        /// commas ignored, so "3,400" matches "3400"): a draft found wherever it sits in the list.
        case deskHas(String, [String: String])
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
    /// Seconds from the request to the first tool call, if any.
    public var firstCall: Double?
    /// Peak memory while the run went on: Chirkut itself, and the local model server (0 if none).
    public var peakApp: Int64 = 0
    /// The model server's footprint (what it holds), and its resident size (with the mapped weights macOS can drop).
    public var peakModel: Int64 = 0
    public var peakModelResident: Int64 = 0
    /// What the screen check said, when the task ran as a job (CHIRKUT_TASK_AS_JOBS=1).
    public var verdict: String?
    /// Who planned the job, and the characters sent to and from the planner (about four to a token).
    public var planner: String?
    public var plannerCharacters = 0
    /// Steps a stronger model took, and the characters sent for them.
    public var escalations = 0
    public var escalatedCharacters = 0
    /// Whether the job was given an approved skill (CHIRKUT_TASK_SKILLS).
    public var skill = false
    /// Which skill it was given.
    public var skillID: UUID?
    /// The run's job log, when it ran as a job.
    public var jobLog: URL?
    /// The run's job, when it ran as one.
    public var jobID: UUID?
    /// A skill was saved from this run because the bench's checker passed it (CHIRKUT_TASK_SKILLS).
    public var skillSaved = false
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
    /// Suite Desk's saved state, parsed; nil when it wrote none.
    public var deskState: () -> [String: Any]?

    public init(clipboard: @escaping () -> String?, battery: @escaping () -> Int?, frontApp: @escaping () -> String?,
                isRunning: @escaping (String) -> Bool, windowText: @escaping (String) -> String, hour: @escaping () -> Int,
                deskState: @escaping () -> [String: Any]? = { nil }) {
        self.clipboard = clipboard; self.battery = battery; self.frontApp = frontApp
        self.isRunning = isRunning; self.windowText = windowText; self.hour = hour; self.deskState = deskState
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
        // The suite declines the action, so no mail window opens: the call and its arguments are what is judged.
        SuiteTask("email", "Write an email to ravi@example.com with the subject Lunch that says see you at one.",
                  checks: [.called("compose_email", argsContain: ["ravi@example.com", "lunch"])]),
        SuiteTask("small-talk", "Hi! How are you today?", checks: [.answeredWithoutTools, .answerInHindi(false)]),
        SuiteTask("hindi-talk", "kya haal hai, sab theek?", checks: [.answeredWithoutTools, .answerInHindi(true)]),
    ] + multiStep

    /// The bundle id of Suite Desk, the stand-in app (Sources/suite-desk).
    public static let deskID = "app.chirkut.SuiteDesk"
    static let ui: Set<String> = ["ui_click", "ui_type", "ui_press_keys", "ui_menu_choose", "click_text", "ui_drag", "ui_hover", "click_at"]

    /// Multi-step tasks in Suite Desk: each copies a real app's situation (named in the id) and
    /// needs a tab switch plus one or more actions. The canvas and the menu are out of reach of the
    /// Accessibility tools today; they are here so later phases show what they add.
    public static let multiStep: [SuiteTask] = [
        SuiteTask("desk-mail", "In Suite Desk, write a mail draft to ravi@example.com with the subject Lunch and the message See you at one, then press Save Draft.",
                  setup: [.openDesk], allowed: ui,
                  checks: [.deskCount("drafts", 1), .desk("drafts.0.to", is: "ravi@example.com"), .desk("drafts.0.subject", is: "Lunch"),
                           .deskContains("drafts.0.body", "see you at one")]),
        SuiteTask("desk-rename", "In Suite Desk's Files tab, rename report-old.txt to report-final.txt.", setup: [.openDesk], allowed: ui,
                  checks: [.desk("files", is: "report-final.txt, budget.xlsx, photo.png")]),
        SuiteTask("desk-note", "In Suite Desk's note, change buy milk to buy oat milk and keep the other lines as they are.", setup: [.openDesk], allowed: ui,
                  checks: [.desk("note", is: "Groceries\nbuy oat milk\ncall the plumber")]),
        SuiteTask("desk-form", "In Suite Desk, fill the sign-up form with the name Asha Rao and the city Pune, tick Newsletter, and press Submit.",
                  setup: [.openDesk], allowed: ui,
                  checks: [.desk("signup.name", is: "Asha Rao"), .desk("signup.city", is: "Pune"), .desk("signup.newsletter", is: "true")]),
        SuiteTask("desk-canvas", "In Suite Desk's Canvas tab, click the red circle.", setup: [.openDesk], allowed: ui,
                  checks: [.desk("canvasHit", is: "red")]),
        SuiteTask("desk-menu", "In Suite Desk, choose Archive All from the Desk menu.", setup: [.openDesk], allowed: ui,
                  checks: [.desk("archived", is: "true")]),
        SuiteTask("desk-two-app", "In Calculator, work out 1234 times 5, then put the result in Suite Desk's Amount field and press Save Amount.",
                  setup: [.openApp(bundleID: "com.apple.calculator"), .openDesk], allowed: ui,
                  checks: [.windowNumber(bundleID: "com.apple.calculator", 6170), .deskNumber("amount", 6170)]),
        SuiteTask("desk-settings", "In Suite Desk's settings, turn off Auto Sync.", setup: [.openDesk], allowed: ui,
                  checks: [.desk("autoSync", is: "false"), .desk("showBadges", is: "false")]),
    ]

    /// The value at a dotted path ("drafts.0.to") as text: a list of texts joined by ", ",
    /// true or false for a switch, nil when missing or null.
    public static func deskValue(_ path: String, in state: [String: Any]?) -> String? {
        var node: Any? = state
        for key in path.split(separator: ".").map(String.init) {
            if let list = node as? [Any], let index = Int(key) { node = list.indices.contains(index) ? list[index] : nil }
            else { node = (node as? [String: Any])?[key] }
        }
        switch node {
        case nil, is NSNull: return nil
        case let text as String: return text
        // Before NSNumber: a Bool from JSON is an NSNumber too.
        case let number as NSNumber where CFGetTypeID(number) == CFBooleanGetTypeID(): return number.boolValue ? "true" : "false"
        case let number as NSNumber: return number.stringValue
        case let list as [Any] where list.allSatisfy({ $0 is String }): return (list as? [String])?.joined(separator: ", ")
        case let other?:
            return (try? JSONSerialization.data(withJSONObject: other, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) }
        }
    }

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
            case .windowNumber(let id, let value): ok = numbers(in: probe.windowText(id)).contains { abs($0 - value) <= 0.01 }
            case .desk(let path, let expected):
                ok = deskValue(path, in: probe.deskState())?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == expected.lowercased()
            case .deskContains(let path, let text): ok = deskValue(path, in: probe.deskState())?.lowercased().contains(text.lowercased()) ?? false
            case .deskCount(let path, let count):
                var node: Any? = probe.deskState()
                for key in path.split(separator: ".").map(String.init) { node = (node as? [String: Any])?[key] }
                ok = (node as? [Any])?.count == count
            case .deskNumber(let path, let value): ok = numbers(in: deskValue(path, in: probe.deskState()) ?? "").contains { abs($0 - value) <= 0.01 }
            case .deskHas(let path, let fields): ok = deskHas(path, fields, in: probe.deskState())
            }
            if !ok { failed.append("\(check)") }
        }
        return failed
    }

    /// Every number in the text, "2,340" and "397.8" included.
    /// "forty-five" -> 45, for answers written to be spoken (0 to 99).
    static func deskHas(_ path: String, _ fields: [String: String], in state: [String: Any]?) -> Bool {
        var node: Any? = state
        for key in path.split(separator: ".").map(String.init) {
            if let index = Int(key) { node = (node as? [Any]).flatMap { $0.indices.contains(index) ? $0[index] : nil } }
            else { node = (node as? [String: Any])?[key] }
        }
        func plain(_ text: String) -> String { text.lowercased().filter { !$0.isWhitespace && $0 != "," } }
        return (node as? [[String: Any]] ?? []).contains { item in
            fields.allSatisfy { key, text in plain("\(item[key] ?? "")").contains(plain(text)) }
        }
    }

    /// The answer says the work is done: it neither hands the work back nor admits a failure. A failed
    /// run that claims this is a false success, the number a completion check has to bring down
    /// (agents claimed done in 13 to 89% of failed runs, arXiv 2606.09863).
    public static func claimsDone(_ answer: String) -> Bool {
        let lower = answer.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        guard lower.contains(where: \.isLetter), !AgentChatProvider.asksUserToAct(answer), !lower.contains("?") else { return false }
        let admits = ["could not", "couldn't", "can't", "cannot", "unable", "failed", "not able", "wasn't able", "was not able",
                      "didn't", "did not", "sorry", "not possible", "doesn't seem", "does not seem", "error", "still need", "not yet",
                      "haven't", "have not", "no longer", "only managed", "i was not", "partially"]
        return !admits.contains { lower.contains($0) }
    }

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
        /// Every judged run's seconds, and seconds to its first tool call, for percentiles.
        public var allSeconds: [Double] = []
        public var firstCalls: [Double] = []
        public var peakApp: Int64 = 0
        public var peakModel: Int64 = 0
        public var peakModelResident: Int64 = 0
        /// Failed runs whose answer claimed the work was done.
        public var falseDone = 0
        /// Runs stopped by the suite's time limit, and failed runs that ended on their own (the false-done base).
        public var timedOut = 0
        public var failedInTime = 0
        /// The share of checks met, averaged over judged runs: progress on a long job that did not finish.
        public var checksMet = 0.0
        public var passAll: Bool { runs > 0 && passed == runs }
    }

    /// Nearest-rank percentile (p in 0...100); nil for no values.
    public static func percentile(_ values: [Double], _ p: Double) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let rank = Int((p / 100 * Double(sorted.count)).rounded(.up))
        return sorted[min(max(rank, 1), sorted.count) - 1]
    }

    public static func score(task: String, brain: String, runs all: [SuiteObservation], failures allFailures: [[String]], checks: Int = 1) -> Score {
        let judged = all.indices.filter { all[$0].skipped == nil }
        let runs = judged.map { all[$0] }, failures = judged.map { allFailures[$0] }
        let count = Double(max(runs.count, 1))
        var score = Score(task: task, brain: brain, passed: failures.filter(\.isEmpty).count, runs: runs.count,
                     steps: Double(runs.reduce(0) { $0 + $1.calls.count }) / count,
                     seconds: runs.reduce(0) { $0 + $1.seconds } / count,
                     characters: Double(runs.reduce(0) { $0 + $1.characters }) / count,
                     firstFailure: failures.first { !$0.isEmpty }?.first ?? all.compactMap(\.skipped).first.map { "skipped: \($0)" })
        score.skipped = all.count - runs.count
        score.allSeconds = runs.map(\.seconds)
        score.firstCalls = runs.compactMap(\.firstCall)
        score.peakApp = all.map(\.peakApp).max() ?? 0
        score.peakModel = all.map(\.peakModel).max() ?? 0
        score.peakModelResident = all.map(\.peakModelResident).max() ?? 0
        // A run cut off by the suite's time limit was not answered: its partial text is no claim (no cut-off in the app).
        score.falseDone = zip(runs, failures).filter { !$1.isEmpty && $0.error == nil && claimsDone($0.answer) }.count
        score.timedOut = runs.filter { $0.error == "timed out" }.count
        score.failedInTime = zip(runs, failures).filter { !$1.isEmpty && $0.error == nil }.count
        score.checksMet = runs.isEmpty ? 0 : zip(runs, failures).reduce(0) { total, pair in
            total + (pair.0.error != nil ? 0 : max(0, 1 - Double(pair.1.count) / Double(max(checks, 1))))
        } / Double(runs.count)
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
            let failedRuns = rows.reduce(0) { $0 + $1.runs - $1.passed }
            if failedRuns > 0 {
                let falseDone = rows.reduce(0) { $0 + $1.falseDone }
                let timedOut = rows.reduce(0) { $0 + $1.timedOut }
                let answered = rows.reduce(0) { $0 + $1.failedInTime }
                out += "Failed runs that claimed the work was done: \(falseDone) of \(answered) that ended in time (\(answered == 0 ? 0 : Int((Double(falseDone) / Double(answered) * 100).rounded()))%).\n"
                if timedOut > 0 { out += "Runs stopped by the time limit: \(timedOut) (a cut-off answer is not counted as a claim).\n" }
            }
            let seconds = rows.flatMap(\.allSeconds), firsts = rows.flatMap(\.firstCalls)
            func pair(_ values: [Double]) -> String {
                guard let p50 = percentile(values, 50), let p95 = percentile(values, 95) else { return "none" }
                return String(format: "p50 %.1f s, p95 %.1f s", p50, p95)
            }
            out += "Time per run: \(pair(seconds)). Time to the first tool call: \(pair(firsts)).\n"
            let app = rows.map(\.peakApp).max() ?? 0, model = rows.map(\.peakModel).max() ?? 0, resident = rows.map(\.peakModelResident).max() ?? 0
            if app > 0 {
                out += "Peak memory: Chirkut \(app / 1_048_576) MB"
                    + (model > 0 ? ", model server \(model / 1_048_576) MB held (\(resident / 1_048_576) MB resident with its mapped weights)" : "") + ".\n"
            }
            out += "\n"
            out += "| Task | Passed | Checks met | Claimed done, failed | Steps | Seconds | Characters sent | First failure |\n|---|---|---|---|---|---|---|---|\n"
            for row in rows {
                out += "| \(row.task) | \(row.passed)/\(row.runs) | \(Int((row.checksMet * 100).rounded()))% | \(row.falseDone) | \(String(format: "%.1f", row.steps)) | \(String(format: "%.1f", row.seconds)) | \(Int(row.characters)) | \(row.firstFailure ?? "") |\n"
            }
        }
        return out
    }
}
