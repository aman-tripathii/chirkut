import Foundation

// Phase 7, slice 7.6: jobs that run on their own, on a schedule, with nobody watching. This file holds the rules
// only (no timer, no UI), so every one of them is tested on its own:
// - a schedule is data, stored as JSON, never code (Hermes' scheduler stores jobs the same way);
// - a run missed while the Mac slept runs once on wake, or is skipped, by a written policy (`due`);
// - a run nobody watches may never take an action that cannot be taken back (`UnattendedApproval`);
// - a scheduled run may not create a schedule (`ScheduleStore.add`);
// - failures always reach the user, repeats of one failure become one incident, and a temporary error is
//   tried again at 5, 15 and 30 minutes (`RunPolicy`), the retry steps Hermes uses;
// - a run that ends with "[SILENT]" and is confirmed done tells nobody (Hermes' [SILENT], OpenClaw's NO_REPLY).

/// When a scheduled job runs.
public struct JobSchedule: Codable, Equatable, Sendable {
    public enum Rule: Codable, Equatable, Sendable {
        /// Every so many minutes, at least `minimumInterval`.
        case every(minutes: Int)
        /// Every day at a time of day.
        case daily(hour: Int, minute: Int)
        /// On some weekdays (1 Sunday … 7 Saturday, as `Calendar` counts) at a time of day.
        case weekly(days: [Int], hour: Int, minute: Int)
    }

    public var rule: Rule
    /// Only between these times of day (minutes after midnight; the window may run past midnight). For `every`
    /// only: a daily or weekly time already says when. Nil runs at any hour.
    public var activeFrom: Int?
    public var activeUntil: Int?
    /// Only while the user is away from the keyboard: a job that clicks must not fight them for the pointer.
    public var idleOnly: Bool

    /// Shorter intervals would keep a 4B model warm all day for little gain.
    public static let minimumInterval = 15

    public init(rule: Rule, activeFrom: Int? = nil, activeUntil: Int? = nil, idleOnly: Bool = false) {
        self.rule = rule; self.activeFrom = activeFrom; self.activeUntil = activeUntil; self.idleOnly = idleOnly
    }

    /// Why the schedule cannot be used, or nil.
    public var problem: String? {
        func time(_ hour: Int, _ minute: Int) -> Bool { (0..<24).contains(hour) && (0..<60).contains(minute) }
        switch rule {
        case .every(let minutes) where minutes < Self.minimumInterval:
            return "A job can run at most every \(Self.minimumInterval) minutes."
        case .daily(let hour, let minute) where !time(hour, minute), .weekly(_, let hour, let minute) where !time(hour, minute):
            return "That is not a time of day."
        case .weekly(let days, _, _) where days.isEmpty || !days.allSatisfy((1...7).contains):
            return "Choose at least one day of the week."
        default:
            break
        }
        if (activeFrom == nil) != (activeUntil == nil) { return "Active hours need a start and an end." }
        if let from = activeFrom, let until = activeUntil, !(0..<1440).contains(from) || !(0..<1440).contains(until) || from == until {
            return "Active hours need a start and an end that differ."
        }
        return nil
    }

    /// Whether a moment falls inside the active hours.
    public func isActive(at date: Date, calendar: Calendar) -> Bool {
        guard case .every = rule, let from = activeFrom, let until = activeUntil else { return true }
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let now = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        return from < until ? (from..<until).contains(now) : now >= from || now < until
    }

    /// The first planned run after `date`.
    public func next(after date: Date, calendar: Calendar) -> Date? {
        switch rule {
        case .every(let minutes):
            let candidate = date.addingTimeInterval(TimeInterval(max(minutes, Self.minimumInterval) * 60))
            if isActive(at: candidate, calendar: calendar) { return candidate }
            // Outside the window: the window's next opening.
            guard let from = activeFrom else { return candidate }
            return calendar.nextDate(after: candidate, matching: DateComponents(hour: from / 60, minute: from % 60), matchingPolicy: .nextTime)
        case .daily(let hour, let minute):
            return calendar.nextDate(after: date, matching: DateComponents(hour: hour, minute: minute), matchingPolicy: .nextTime)
        case .weekly(let days, let hour, let minute):
            return days.compactMap {
                calendar.nextDate(after: date, matching: DateComponents(hour: hour, minute: minute, weekday: $0), matchingPolicy: .nextTime)
            }.min()
        }
    }

    /// How late a missed run may still start: an hourly check two hours late is stale, a daily report half a day
    /// late is still wanted.
    public var catchUpLimit: TimeInterval {
        if case .every(let minutes) = rule { return TimeInterval(max(minutes, Self.minimumInterval) * 60) }
        return 12 * 3600
    }

    /// What to do at `now` for a run planned at `planned`. The missed-run policy: however many planned times the
    /// Mac slept through, the job runs at most once on wake, and only if the latest missed time is within
    /// `catchUpLimit`; otherwise those runs are skipped and the user is told once.
    public func due(planned: Date, now: Date, calendar: Calendar) -> Due {
        guard planned <= now else { return .wait(until: planned) }
        // The most recent planned time not after now: the one a wake would catch up on.
        var latest = planned, skipped = 0
        while let following = next(after: latest, calendar: calendar), following <= now, skipped < 10_000 {
            latest = following
            skipped += 1
        }
        let next = self.next(after: now, calendar: calendar) ?? now.addingTimeInterval(86_400)
        if now.timeIntervalSince(latest) <= catchUpLimit { return .run(missed: skipped, next: next) }
        return .skip(missed: skipped + 1, next: next)
    }

    public enum Due: Equatable, Sendable {
        case wait(until: Date)
        /// Run now. `missed`: earlier planned times slept through and folded into this run.
        case run(missed: Int, next: Date)
        /// Too late: none of the `missed` times run; plan `next`.
        case skip(missed: Int, next: Date)
    }
}

/// A job that runs on a schedule. The goal is the same text a typed job takes ("job: …" with its optional lines),
/// so a scheduled job and a typed one are one kind of thing.
public struct ScheduledJob: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public var name: String
    public var goal: String
    public var schedule: JobSchedule
    public var enabled: Bool
    public var created: Date
    /// The next planned run; nil until first planned.
    public var nextRun: Date?
    public var lastRun: Date?
    /// Temporary-error retries used for the current planned run.
    public var retries: Int
    public var incident: Incident?

    public init(id: UUID = UUID(), name: String, goal: String, schedule: JobSchedule, enabled: Bool = true, created: Date = Date()) {
        self.id = id; self.name = name; self.goal = goal; self.schedule = schedule; self.enabled = enabled; self.created = created
        retries = 0
    }

    /// Repeats of one failure, told once and reminded rarely.
    public struct Incident: Codable, Equatable, Sendable {
        public var signature: String
        public var first: Date
        public var count: Int
        public var lastTold: Date
    }
}

/// Who asks for a schedule.
public enum ScheduleOrigin: Sendable { case user, scheduledRun }

/// Scheduled jobs on disk: one JSON file, readable only by this user.
public struct ScheduleStore: Sendable {
    public let url: URL

    public init(url: URL) { self.url = url }

    public static var standard: ScheduleStore {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return ScheduleStore(url: support.appendingPathComponent("Chirkut/Schedules.json"))
    }

    public enum Failure: Error, Equatable, LocalizedError {
        case fromScheduledRun, invalid(String), notAJob
        public var errorDescription: String? {
            switch self {
            case .fromScheduledRun: "A scheduled job cannot create another schedule."
            case .invalid(let why): why
            case .notAJob: "A scheduled job needs a goal written like a job: \"job: …\"."
            }
        }
    }

    public func load() throws -> [ScheduledJob] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let decoder = JSONDecoder()
        return try decoder.decode([ScheduledJob].self, from: Data(contentsOf: url))
    }

    public func save(_ jobs: [ScheduledJob]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(jobs).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Adds a job. Only the user may: a run that schedules runs could multiply without anyone asking (Hermes refuses
    /// the same).
    @discardableResult
    public func add(_ job: ScheduledJob, from origin: ScheduleOrigin, now: Date = Date(), calendar: Calendar = .current) throws -> ScheduledJob {
        guard origin == .user else { throw Failure.fromScheduledRun }
        if let problem = job.schedule.problem { throw Failure.invalid(problem) }
        guard GoalContract.parse(job.goal) != nil else { throw Failure.notAJob }
        var job = job
        job.nextRun = job.schedule.next(after: now, calendar: calendar)
        try save(try load() + [job])
        return job
    }
}

/// What a scheduled run ended with.
public enum RunEnd: Equatable, Sendable {
    /// The job ended with this verdict and answer (slice 7.3's checks).
    case finished(Verdict, answer: String)
    /// It could not run or broke off: the model server down, the network gone, a crash.
    case error(String, temporary: Bool)
    /// The user pressed Stop on its card: their choice, not a failure. Nobody is told, the next run is planned.
    case stopped
}

/// What happens after a scheduled run.
public enum RunPolicy {
    /// Retry steps for a temporary error, in minutes.
    public static let retries = [5, 15, 30]
    /// How often an open incident is told again.
    public static let reminder: TimeInterval = 6 * 3600
    /// The token a job ends with when it has nothing to report.
    public static let silent = "[SILENT]"

    public struct Outcome: Equatable, Sendable {
        /// What to tell the user; nil tells nobody.
        public var notice: String?
        /// When to run next.
        public var next: Date?
        public var job: ScheduledJob
    }

    public static func after(_ end: RunEnd, job: ScheduledJob, now: Date, calendar: Calendar) -> Outcome {
        var job = job
        job.lastRun = now
        let planned = job.schedule.next(after: now, calendar: calendar)
        switch end {
        case .stopped:
            job.retries = 0
            job.nextRun = planned
            return Outcome(notice: nil, next: planned, job: job)
        case .finished(.done, let answer):
            job.retries = 0
            let recovered = job.incident.map { "\(job.name) works again, after failing \($0.count) time\($0.count == 1 ? "" : "s")." }
            job.incident = nil
            job.nextRun = planned
            let said = answer.replacingOccurrences(of: silent, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            let quiet = answer.contains(silent)
            let report = quiet ? nil : (said.isEmpty ? "\(job.name) is done." : "\(job.name): \(said)")
            return Outcome(notice: [recovered, report].compactMap { $0 }.joined(separator: "\n").nilIfEmpty, next: planned, job: job)
        case .error(_, true) where job.retries < retries.count:
            let wait = TimeInterval(retries[job.retries] * 60)
            job.retries += 1
            job.nextRun = now.addingTimeInterval(wait)
            return Outcome(notice: nil, next: job.nextRun, job: job)
        case .error(let message, _):
            job.retries = 0
            job.nextRun = planned
            return failure(signature(message), told: "\(job.name) could not run: \(message)", job: job, now: now, next: planned)
        case .finished(let verdict, let answer):
            // Not confirmed done: needs the user, blocked, or still unfinished. Always told, never silent.
            job.retries = 0
            job.nextRun = planned
            let what: String
            switch verdict {
            case .blocked: what = "stopped and needs you"
            case .needsUser: what = "could not confirm it is done"
            default: what = "did not finish"
            }
            let said = answer.replacingOccurrences(of: silent, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            return failure("\(verdict)", told: "\(job.name) \(what)." + (said.isEmpty ? "" : " " + said), job: job, now: now, next: planned)
        }
    }

    /// One incident per kind of failure: the first is told, repeats only every `reminder`.
    static func failure(_ signature: String, told: String, job: ScheduledJob, now: Date, next: Date?) -> Outcome {
        var job = job
        if var open = job.incident, open.signature == signature {
            open.count += 1
            let remind = now.timeIntervalSince(open.lastTold) >= reminder
            if remind { open.lastTold = now }
            job.incident = open
            return Outcome(notice: remind ? told + " (\(open.count) times since \(Self.clock(open.first)))" : nil, next: next, job: job)
        }
        job.incident = .init(signature: signature, first: now, count: 1, lastTold: now)
        return Outcome(notice: told, next: next, job: job)
    }

    /// The same failure with different numbers in it (a port, a time) is still the same failure.
    static func signature(_ message: String) -> String {
        message.lowercased().replacingOccurrences(of: #"[0-9]+"#, with: "#", options: .regularExpression)
    }

    static func clock(_ date: Date) -> String {
        let format = DateFormatter()
        format.dateStyle = .short
        format.timeStyle = .short
        return format.string(from: date)
    }
}

/// Approvals with nobody there to ask. An action that can be taken back runs, as it would in front of the user
/// with the overlay's Stop; one the commit gate would ask about (send, delete, pay, submit, a Shortcut, any tool it
/// does not know) is refused, never queued: Hermes' cron and unattended modes deny the same way. With "Ask before
/// every action" on, every action is refused.
public enum UnattendedApproval {
    public static func approver(askEvery: @escaping @Sendable () -> Bool = { UserDefaults.standard.bool(forKey: CommitGate.askEveryKey) },
                                refused: @escaping @MainActor (_ title: String, _ detail: String) -> Void = { _, _ in }) -> ActionApprover {
        { title, detail in
            let allowed = !askEvery() && !CommitGate.needsAsking(tool: CommitGate.tool(fromTitle: title), detail: detail)
            if !allowed { refused(title, detail) }
            return allowed
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
