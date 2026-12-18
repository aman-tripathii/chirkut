import Foundation

/// Phase 7, slice 7.6, part 2: runs scheduled jobs when they are due, one at a time, each in a fresh session.
/// The rules it applies live in JobSchedule.swift; what it needs from the app (the clock, idle time, a busy
/// check, the run itself, a way to tell the user) is passed in, so it is tested without a timer or a model.
@MainActor
public final class JobScheduler {
    public let store: ScheduleStore
    public let notepad: JobNotepad
    public var calendar: Calendar = .current
    public var now: () -> Date = { Date() }
    /// Seconds since the user last touched a key, the mouse or the trackpad.
    public var idleSeconds: () -> TimeInterval = { .infinity }
    /// A reply or another job is running: a scheduled run waits for the next tick.
    public var isBusy: () -> Bool = { false }
    /// Runs one job in a fresh session with the notes from its earlier runs; gives back how it ended and the notes
    /// worth keeping.
    public var run: (_ job: ScheduledJob, _ notes: [String], _ missed: Int) async -> ScheduledRunReport = { _, notes, _ in
        ScheduledRunReport(end: .error("Scheduled jobs are not set up.", temporary: false), notes: notes)
    }
    /// Energy used so far by Chirkut and its model server, in joules; read before and after each run.
    public var energy: () -> Double? = { nil }
    /// Every run and skip, for the Jobs page and the 7-day trial.
    public let log: RunLog
    /// Tells the user something about a job (a result, a failure, missed runs).
    public var tell: (_ job: ScheduledJob, _ text: String, _ isProblem: Bool) -> Void = { _, _, _ in }

    /// Away this long counts as idle, for jobs marked idle-only.
    public static let idleAfter: TimeInterval = 120

    public private(set) var running: UUID?
    private var loop: Task<Void, Never>?

    public init(store: ScheduleStore = .standard, notepad: JobNotepad = .standard, log: RunLog? = nil) {
        self.store = store
        self.notepad = notepad
        self.log = log ?? RunLog(url: notepad.folder.appendingPathComponent("runs.jsonl"))
    }

    /// Checks every minute until stopped. A wake from sleep should call `tick()` at once as well.
    public func start(every interval: Duration = .seconds(60)) {
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                try? await Task.sleep(for: interval)
            }
        }
    }

    public func stop() {
        loop?.cancel()
        loop = nil
    }

    /// One pass: plans jobs that have no next run, tells missed runs once, and runs at most one due job.
    public func tick() async {
        guard running == nil, var jobs = try? store.load() else { return }
        let now = now()
        var changed = false
        var due: (index: Int, missed: Int)?
        for index in jobs.indices where jobs[index].enabled {
            let job = jobs[index]
            guard let planned = job.nextRun else {
                jobs[index].nextRun = job.schedule.next(after: now, calendar: calendar)
                changed = true
                continue
            }
            switch job.schedule.due(planned: planned, now: now, calendar: calendar) {
            case .wait:
                break
            case .skip(let missed, let next):
                jobs[index].nextRun = next
                changed = true
                tell(job, "\(job.name) missed \(missed) run\(missed == 1 ? "" : "s") while the Mac was asleep or in use. Next: \(Self.clock(next)).", true)
                log.append(RunRecord(job: job.id, name: job.name, started: now, seconds: 0, result: "skipped", told: true, missed: missed))
            case .run(let missed, _):
                guard due == nil, !job.schedule.idleOnly || idleSeconds() >= Self.idleAfter, !isBusy() else { break }
                due = (index, missed)
            }
        }
        if changed { try? store.save(jobs) }
        guard let (index, missed) = due else { return }
        let job = jobs[index]
        running = job.id
        defer { running = nil }
        let began = self.now(), before = energy()
        let report = await run(job, notepad.load(job.id), missed)
        let end = report.end
        try? notepad.save(report.notes, for: job.id)
        let outcome = RunPolicy.after(end, job: job, now: self.now(), calendar: calendar)
        let after = energy()
        let used = before.flatMap { start in after.map { max(0, $0 - start) } }
        log.append(RunRecord(job: job.id, name: job.name, started: began, seconds: self.now().timeIntervalSince(began), result: RunRecord.result(end),
                             told: outcome.notice != nil, missed: missed, refused: report.refused, joules: used, journal: report.journal))
        // The list may have changed while the job ran (the user turned a job off or removed it): write only this one.
        if var fresh = try? store.load(), let at = fresh.firstIndex(where: { $0.id == job.id }) {
            var updated = outcome.job
            updated.enabled = fresh[at].enabled
            updated.name = fresh[at].name
            updated.schedule = fresh[at].schedule
            updated.goal = fresh[at].goal
            fresh[at] = updated
            try? store.save(fresh)
        }
        if let notice = outcome.notice {
            let isProblem = outcome.job.incident != nil || { if case .finished(.done, _) = end { false } else { true } }()
            tell(job, notice, isProblem)
        }
    }

    static func clock(_ date: Date) -> String {
        let format = DateFormatter()
        format.dateStyle = .short
        format.timeStyle = .short
        format.doesRelativeDateFormatting = true
        return format.string(from: date)
    }
}

/// What one scheduled run gives back.
public struct ScheduledRunReport: Sendable {
    public var end: RunEnd
    /// The notes to keep for the next run.
    public var notes: [String]
    /// Actions refused because nobody was there to allow them.
    public var refused: [String]
    /// The run's job log (JobStore), where every action it started is written with whether it commits.
    public var journal: UUID?

    public init(end: RunEnd, notes: [String], refused: [String] = [], journal: UUID? = nil) {
        self.end = end; self.notes = notes; self.refused = refused; self.journal = journal
    }
}

/// One line per scheduled run or skip: the evidence slice 7.6's 7-day trial reads (every failure told once, no
/// irreversible action taken unattended, the energy used).
public struct RunRecord: Codable, Equatable, Sendable {
    public var job: UUID
    public var name: String
    public var started: Date
    public var seconds: TimeInterval
    /// done, needsUser, blocked, continue, error, temporary error, stopped or skipped.
    public var result: String
    /// Whether the user was told.
    public var told: Bool
    public var missed: Int = 0
    public var refused: [String] = []
    /// Chirkut's and the model server's energy during the run; nil where macOS did not say.
    public var joules: Double?
    /// The run's job log, for the trial's audit of what it did.
    public var journal: UUID?

    static func result(_ end: RunEnd) -> String {
        switch end {
        case .finished(let verdict, _): verdict.rawValue
        case .error(_, let temporary): temporary ? "temporary error" : "error"
        case .stopped: "stopped"
        }
    }
}

public struct RunLog: Sendable {
    public let url: URL

    public init(url: URL) { self.url = url }

    public func append(_ record: RunRecord) {
        guard let line = try? JSONEncoder().encode(record) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: line + Data("\n".utf8))
    }

    /// Every record, a broken line skipped.
    public func load() -> [RunRecord] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(whereSeparator: \.isNewline).compactMap { try? JSONDecoder().decode(RunRecord.self, from: Data($0.utf8)) }
    }

    /// The last week in one line, for the Jobs page.
    public static func summary(_ records: [RunRecord], since: Date) -> String? {
        let recent = records.filter { $0.started >= since }
        guard !recent.isEmpty else { return nil }
        let runs = recent.filter { $0.result != "skipped" }
        let done = runs.filter { $0.result == "done" }.count
        let refused = recent.reduce(0) { $0 + $1.refused.count }
        let joules = runs.compactMap(\.joules)
        var parts = ["\(runs.count) run\(runs.count == 1 ? "" : "s")", "\(done) done"]
        let skipped = recent.count - runs.count
        if skipped > 0 { parts.append("\(skipped) skipped") }
        parts.append("\(refused) action\(refused == 1 ? "" : "s") refused")
        if !joules.isEmpty { parts.append(String(format: "%.0f J a run on average", joules.reduce(0, +) / Double(joules.count))) }
        return "Last 7 days: " + parts.joined(separator: ", ") + "."
    }
}

/// A scheduled job's notes, carried from one run to the next: the "Note:" lines the model wrote (JobView), capped,
/// newest last. A run starts in a fresh session, so this is all it knows of earlier runs.
public struct JobNotepad: Sendable {
    public let folder: URL
    public static let limit = 12

    public init(folder: URL) { self.folder = folder }

    public static var standard: JobNotepad {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return JobNotepad(folder: support.appendingPathComponent("Chirkut/Schedules", isDirectory: true))
    }

    func url(_ id: UUID) -> URL { folder.appendingPathComponent("\(id.uuidString).notes.json") }

    public func load(_ id: UUID) -> [String] {
        (try? JSONDecoder().decode([String].self, from: Data(contentsOf: url(id)))) ?? []
    }

    public func save(_ notes: [String], for id: UUID) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(notes).write(to: url(id), options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url(id).path)
    }

    /// Old notes and this run's, without repeats, the newest kept when over the limit.
    public static func merge(_ old: [String], _ new: [String]) -> [String] {
        var out: [String] = []
        for note in old + new {
            let trimmed = String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(JobView.noteLength))
            guard !trimmed.isEmpty else { continue }
            out.removeAll { $0 == trimmed }
            out.append(trimmed)
        }
        return Array(out.suffix(limit))
    }
}

/// How a scheduled run is set up.
public enum ScheduledRun {
    /// Tools that capture the screen's pixels. A run nobody watches gets none until there is a list of windows
    /// never to capture (the blueprint's rule for unattended jobs). The Accessibility tools stay: they read controls.
    public static let noCapture: Set<String> = ["look_at_window", "click_at", "read_screen_text", "read_front_window"]

    /// What the model is told about this run, besides its goal.
    public static func context(notes: [String], missed: Int) -> String {
        var parts = ["This job runs on a schedule and nobody is watching. Actions that cannot be undone (send, delete, pay, submit) "
            + "will be refused: if one is needed, stop and say so. If there is nothing to report, end your answer with \(RunPolicy.silent)."]
        if missed > 0 { parts.append("\(missed) earlier planned run\(missed == 1 ? " was" : "s were") missed while the Mac was asleep; this run covers them.") }
        if !notes.isEmpty { parts.append("Your notes from earlier runs of this job:\n" + notes.map { "- " + $0 }.joined(separator: "\n")) }
        return parts.joined(separator: "\n")
    }

    /// The step a reply is on, for the job's card: the last "› …" or "✓ …" line the provider showed.
    public static func currentStep(from shown: String) -> String? {
        shown.split(whereSeparator: \.isNewline).map(String.init).last { $0.hasPrefix("› ") || $0.hasPrefix("✓ ") || $0.hasPrefix("✗ ") }
            .map { String($0.dropFirst(2)).trimmingCharacters(in: CharacterSet(charactersIn: "… ")) }
    }

    /// A failure worth trying again in a few minutes: the network or the model server, not the job itself.
    public static func isTemporary(_ error: Error) -> Bool {
        let error = error as NSError
        if error.domain == NSURLErrorDomain { return true }
        if error.domain == NSPOSIXErrorDomain, [ECONNREFUSED, ECONNRESET, ETIMEDOUT, ENETDOWN, ENETUNREACH].contains(Int32(error.code)) { return true }
        if let provider = error as Error as? ProviderError, case .http(let status, _) = provider { return status == 429 || status >= 500 }
        return false
    }
}

extension JobStore {
    /// Actions a job started that commit something (send, delete, pay …), from its log. For a scheduled run this
    /// must be empty: the unattended approver refuses them before they start.
    public func committed(for id: UUID) -> [String] {
        guard let events = try? JobLog(url: url(for: id)).load() else { return [] }
        return events.compactMap { if case .actionStarted(_, let key, true) = $0 { key } else { nil } }
    }

    /// The "Note:" lines a job's model wrote, from its log.
    public func notes(for id: UUID) -> [String] {
        guard let events = try? JobLog(url: url(for: id)).load() else { return [] }
        return JobView.notes(JobState(events: events).messages)
    }
}
