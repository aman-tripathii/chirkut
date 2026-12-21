import Foundation

// Phase 7, slice 7.1: a job that survives a crash. Everything that happens is appended to one log
// file per job and flushed to disk before the next thing happens, so a job killed at any point can
// be rebuilt from its log and resumed. The shape follows published designs, written from scratch
// here: a goal contract and a checklist only a checker may tick (Hermes Agent, Anthropic's
// long-running-agent notes), step snapshots in a store we choose (Pydantic AI, DBOS), a serialisable
// run state with its pending approvals (OpenAI Agents SDK), and a reason every run stopped (the
// Vercel AI SDK). Desktop actions are not idempotent, so resume never redoes an action that cannot be
// taken back: LangGraph and ADK both warn that a resumed step runs again.

/// What the job is for, agreed before it starts.
public struct GoalContract: Codable, Equatable, Sendable {
    /// The end state, in one sentence ("Both invoices are paid in Suite Desk").
    public var outcome: String
    /// Checks of the end state. Each becomes a checklist line that starts unticked.
    public var verification: [String]
    /// Rules for how to get there ("Use only Suite Desk").
    public var constraints: [String]
    /// What is out of bounds ("Do not delete anything").
    public var boundaries: [String]
    /// When to stop and hand back even if the outcome is not reached.
    public var stopWhen: [String]

    public init(outcome: String, verification: [String] = [], constraints: [String] = [], boundaries: [String] = [], stopWhen: [String] = []) {
        self.outcome = outcome; self.verification = verification; self.constraints = constraints
        self.boundaries = boundaries; self.stopWhen = stopWhen
    }

    /// A job typed in the chat: "job: <outcome>" on the first line, then optional lines starting
    /// "done when:", "rule:", "never:" or "stop if:" (several items on one line split at ";").
    /// Nil for anything else, so ordinary questions stay ordinary.
    public static func parse(_ text: String) -> GoalContract? {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let first = lines.first, let outcome = Self.after(["job:", "/job"], in: first), !outcome.isEmpty else { return nil }
        var goal = GoalContract(outcome: outcome)
        var rest: [String] = []
        for line in lines.dropFirst() {
            func items(_ value: String) -> [String] {
                value.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            }
            if let value = Self.after(["done when:", "check:"], in: line) { goal.verification += items(value) }
            else if let value = Self.after(["rule:", "rules:"], in: line) { goal.constraints += items(value) }
            else if let value = Self.after(["never:"], in: line) { goal.boundaries += items(value) }
            else if let value = Self.after(["stop if:", "stop when:"], in: line) { goal.stopWhen += items(value) }
            // What the job may reach (slice 7.5) is kept with its label, so JobScope can read it back.
            else if let label = ["allow:", "db write:", "db:"].first(where: { line.lowercased().hasPrefix($0) }) {
                goal.constraints.append(label + " " + line.dropFirst(label.count).trimmingCharacters(in: .whitespaces))
            }
            else { rest.append(line) }
        }
        if !rest.isEmpty { goal.outcome += "\n" + rest.joined(separator: "\n") }
        return goal
    }

    private static func after(_ labels: [String], in line: String) -> String? {
        for label in labels where line.lowercased().hasPrefix(label) {
            return String(line.dropFirst(label.count)).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    /// The outcome's first line, for a card.
    public var headline: String {
        let line = outcome.split(whereSeparator: \.isNewline).first.map(String.init) ?? outcome
        return line.count > 80 ? String(line.prefix(79)) + "…" : line
    }

    /// The request the model is given.
    public var prompt: String {
        var lines = [outcome]
        func section(_ title: String, _ items: [String]) {
            guard !items.isEmpty else { return }
            lines.append(title + "\n" + items.map { "- " + $0 }.joined(separator: "\n"))
        }
        section("Done means:", verification)
        section("Rules:", constraints)
        section("Never:", boundaries)
        section("Stop and tell me if:", stopWhen)
        return lines.joined(separator: "\n\n")
    }
}

/// One line of the checklist. Only a verdict event ticks it: the model's words never do.
public struct ChecklistItem: Codable, Equatable, Sendable {
    public let check: String
    public internal(set) var passes: Bool
}

/// Why a run ended.
public enum StoppedBy: String, Codable, Sendable {
    /// The model answered without asking for a tool.
    case finished
    /// The step cap was reached.
    case stepLimit
    /// Tools kept failing or being declined.
    case failures
    /// The user stopped it.
    case userStop
}

public struct JobCall: Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let arguments: String
}

/// A conversation turn, as logged.
public enum JobMessage: Codable, Equatable, Sendable {
    case user(String)
    case assistant(text: String, calls: [JobCall], rawAnthropic: Data?)
}

public struct JobResult: Codable, Equatable, Sendable {
    public let callID: String
    public let name: String
    public let content: String
    public let isError: Bool
}

/// Everything that can happen to a job. The log is these, in order, one JSON object per line.
public enum JobEvent: Codable, Equatable, Sendable {
    case created(goal: GoalContract, at: Date)
    /// The user changed the job while it ran (typed or said mid-task).
    case amended(String)
    case said(JobMessage)
    case result(JobResult)
    /// An action is about to run. `key` names it across restarts; `commit` means it cannot be taken back.
    case actionStarted(callID: String, key: String, commit: Bool)
    case actionFinished(callID: String, ok: Bool)
    case approvalAsked(callID: String, title: String, detail: String)
    case approvalAnswered(callID: String, allow: Bool)
    /// A plan, from the planner named `by` (slice 7.4). Its checks fill an empty checklist, once.
    case planned(JobPlan, by: String)
    /// A checker's verdict on one checklist line (slice 7.3).
    case verdict(index: Int, passes: Bool)
    case resumed(at: Date)
    case stopped(StoppedBy)
    /// The screen check's verdict on the whole job, written once it ends (slice 7.7). A job with `.done` here is a
    /// checked run: its log is a trace worth keeping. Always the last line of its run, so a build that does not know
    /// this event reads everything before it.
    case checked(Verdict)
}

/// A job rebuilt from its log.
public struct JobState: Sendable {
    public struct Approval: Equatable, Sendable {
        public let callID: String
        public let title: String
        public let detail: String
    }

    public private(set) var goal: GoalContract?
    public private(set) var checklist: [ChecklistItem] = []
    public private(set) var amendments: [String] = []
    /// The latest plan's steps, and how many times the job was planned again after a failed check.
    public private(set) var plan: [String] = []
    public private(set) var replans = 0
    public private(set) var transcript: [JobMessage] = []
    public private(set) var results: [JobResult] = []
    public private(set) var stoppedBy: StoppedBy?
    /// The screen check's verdict on the job as it last ended; nil while it runs or when it was never checked.
    public private(set) var checked: Verdict?
    public private(set) var resumes = 0
    /// Approvals asked and not answered.
    public private(set) var pendingApprovals: [Approval] = []
    /// Actions started and not finished, by call id: whether they happened is unknown.
    public private(set) var inFlight: [String: (key: String, commit: Bool)] = [:]
    /// Irreversible actions that ran, or may have run, before the last restart. Never repeated.
    public private(set) var settledCommits: Set<String> = []
    /// Irreversible actions that ran since the last restart.
    private var commitsThisRun: Set<String> = []

    public init(events: [JobEvent] = []) { events.forEach { apply($0) } }

    public var isFinished: Bool { stoppedBy != nil }

    /// The job's first request (the goal, with its plan when it had one): what every step's view opens with.
    public var opening: String? {
        for case .user(let text) in transcript { return text }
        return nil
    }

    public mutating func apply(_ event: JobEvent) {
        switch event {
        case .created(let goal, _):
            self.goal = goal
            checklist = goal.verification.map { ChecklistItem(check: $0, passes: false) }
        case .amended(let text): amendments.append(text)
        case .said(let message):
            transcript.append(message)
            // A follow-up asked within the job (a nudge to finish) reopens it until its own stop.
            if case .user = message { stoppedBy = nil; checked = nil }
        case .result(let result): results.append(result)
        case .actionStarted(let callID, let key, let commit): inFlight[callID] = (key, commit)
        case .actionFinished(let callID, let ok):
            if let started = inFlight.removeValue(forKey: callID), started.commit, ok { commitsThisRun.insert(started.key) }
        case .approvalAsked(let callID, let title, let detail):
            pendingApprovals.append(Approval(callID: callID, title: title, detail: detail))
        case .approvalAnswered(let callID, _): pendingApprovals.removeAll { $0.callID == callID }
        case .planned(let plan, _):
            if !self.plan.isEmpty { replans += 1 }
            self.plan = plan.steps
            // Frozen once set: the user's checks, or the first plan's, are the finish line for good.
            if checklist.isEmpty { checklist = plan.checks.map { ChecklistItem(check: $0, passes: false) } }
        case .verdict(let index, let passes): if checklist.indices.contains(index) { checklist[index].passes = passes }
        case .resumed:
            resumes += 1
            // What ran, and what was running when the job died, is settled: a crash mid-action
            // leaves no way to know whether a Send went out.
            settledCommits.formUnion(commitsThisRun)
            settledCommits.formUnion(inFlight.values.filter(\.commit).map(\.key))
            commitsThisRun = []
            pendingApprovals = []
            stoppedBy = nil
            checked = nil
        case .stopped(let reason): stoppedBy = reason
        case .checked(let verdict): checked = verdict
        }
    }

    /// The conversation for the model: results grouped after the turn that asked for them.
    public var messages: [AgentMessage] {
        let byCall = Dictionary(results.map { ($0.callID, $0) }, uniquingKeysWith: { first, _ in first })
        var messages: [AgentMessage] = []
        for message in transcript {
            switch message {
            case .user(let text): messages.append(.user(text))
            case .assistant(let text, let calls, let raw):
                messages.append(.assistant(text: text, calls: calls.map { ToolCall(id: $0.id, name: $0.name, arguments: $0.arguments) }, rawAnthropic: raw))
                let answered = calls.compactMap { byCall[$0.id] }
                    .map { ToolResult(callID: $0.callID, name: $0.name, content: $0.content, isError: $0.isError) }
                if !answered.isEmpty { messages.append(.results(answered)) }
            }
        }
        return messages
    }

    /// Calls of the last turn that have no result yet: the job died before they finished.
    public var unansweredCalls: [ToolCall] {
        guard case .assistant(_, let calls, _)? = transcript.last else { return [] }
        let answered = Set(results.map(\.callID))
        return calls.filter { !answered.contains($0.id) }.map { ToolCall(id: $0.id, name: $0.name, arguments: $0.arguments) }
    }
}

/// One job's log file: append-only, one event per line, flushed to disk after every append.
public final class JobLog: @unchecked Sendable {
    public let url: URL
    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()
    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    public init(url: URL) { self.url = url }

    public func append(_ event: JobEvent) throws {
        var line = try Self.encoder.encode(event)
        line.append(0x0A)
        let files = FileManager.default
        if !files.fileExists(atPath: url.path) {
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            guard files.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: line)
        // On disk before the action it announces runs.
        try handle.synchronize()
    }

    /// The events in order. A line cut short by a crash mid-write, and anything after it, is dropped.
    public func load() throws -> [JobEvent] { try read().events }

    /// Cuts off a tail a crash left half-written, so the next append starts on a clean line. Without
    /// this, every event after the torn line would be unreadable.
    public func repair() throws -> [JobEvent] {
        let (events, valid, size) = try read()
        guard valid < size else { return events }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.truncate(atOffset: UInt64(valid))
        try handle.synchronize()
        return events
    }

    private func read() throws -> (events: [JobEvent], valid: Int, size: Int) {
        guard FileManager.default.fileExists(atPath: url.path) else { return ([], 0, 0) }
        let data = try Data(contentsOf: url)
        var events: [JobEvent] = []
        var valid = 0
        var start = data.startIndex
        while let end = data[start...].firstIndex(of: 0x0A) {
            let line = data[start..<end]
            start = end + 1
            if line.isEmpty { valid = start - data.startIndex; continue }
            guard let event = try? Self.decoder.decode(JobEvent.self, from: Data(line)) else { break }
            events.append(event)
            valid = start - data.startIndex
        }
        return (events, valid, data.count)
    }
}

/// Writes a job's events and keeps its state current. The runner calls it; a write that fails
/// stops the job, because a job that cannot remember cannot be resumed honestly.
@MainActor
public final class JobJournal {
    public let log: JobLog
    public private(set) var state: JobState
    private let appendEvent: (JobEvent) throws -> Void

    public init(log: JobLog) throws {
        self.log = log
        self.state = JobState(events: try log.repair())
        self.appendEvent = { try log.append($0) }
    }

    /// For tests: `append` decides what reaches the file.
    init(log: JobLog, append: @escaping (JobEvent) throws -> Void) throws {
        self.log = log
        self.state = JobState(events: try log.repair())
        self.appendEvent = append
    }

    public func record(_ event: JobEvent) throws {
        try appendEvent(event)
        state.apply(event)
    }

    /// Starts a job.
    public static func start(_ goal: GoalContract, at url: URL) throws -> JobJournal {
        let journal = try JobJournal(log: JobLog(url: url))
        try journal.record(.created(goal: goal, at: Date()))
        return journal
    }

    /// The user changes a running job. The runner reads amendments before every step.
    public func amend(_ text: String) throws { try record(.amended(text)) }

    /// Names an action across restarts. Snapshot refs change on every look; their element number
    /// and the action's own words do not.
    static func key(tool: String, arguments: String, summary: String) -> String {
        tool + "|" + LoopGuard.normalized(arguments) + "|" + summary
    }

    /// Why this action must not run, or nil. An irreversible action that ran, or was running, before
    /// a restart is refused: the model has to look and, if it truly did not happen, hand it to the user.
    func refusal(forKey key: String) -> String? {
        guard state.settledCommits.contains(key) else { return nil }
        return "This was already done, or may have been, before Chirkut restarted. Do not do it again. Look at the screen to check; if it did not happen, tell the user so they can do it themselves."
    }
}

/// Jobs on disk, one log each, readable only by this user.
public struct JobStore: Sendable {
    public let folder: URL

    public init(folder: URL) { self.folder = folder }

    public static var standard: JobStore {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return JobStore(folder: support.appendingPathComponent("Chirkut/Jobs", isDirectory: true))
    }

    public func url(for id: UUID) -> URL { folder.appendingPathComponent("\(id.uuidString).jsonl") }

    /// Ends a job's log if it has no stop yet; true when it wrote one. For a scheduled run that was stopped or broke
    /// off mid-request: the scheduler runs the job again by itself, so its log must not come back as an
    /// "Unfinished job" card with Resume (one card per failed run, for a job that fails every hour).
    @discardableResult
    public func closeIfOpen(_ id: UUID) -> Bool {
        let log = JobLog(url: url(for: id))
        guard let events = try? log.repair(), !events.isEmpty, !JobState(events: events).isFinished else { return false }
        return (try? log.append(.stopped(.userStop))) != nil
    }

    /// Closes a job the user chose not to resume. The log stays, ended by their stop.
    public func discard(_ id: UUID) throws {
        try JobLog(url: url(for: id)).repair()
        try JobLog(url: url(for: id)).append(.stopped(.userStop))
    }

    /// Jobs the screen check confirmed done: the checked runs, whose logs are the traces kept for later training.
    public func verified() -> [UUID] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "jsonl" }.compactMap { url in
            guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent), let events = try? JobLog(url: url).load(),
                  JobState(events: events).checked == .done else { return nil }
            return id
        }
    }

    /// Jobs whose log has no stop: they were running when Chirkut quit or crashed.
    public func unfinished() -> [(id: UUID, state: JobState)] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "jsonl" }.compactMap { url in
            guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                  let events = try? JobLog(url: url).load() else { return nil }
            let state = JobState(events: events)
            return state.isFinished || state.goal == nil ? nil : (id, state)
        }
    }
}
