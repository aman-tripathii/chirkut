import Foundation

// Phase 7, slice 7.7, part 4: what Chirkut tidies while the user is away and the Mac is on power (Letta's sleep-time
// consolidation, at a 4B model's size). Nothing here changes what a job will see without the user:
// - the past-jobs index catches up with job logs it missed (deterministic, no model);
// - skills that keep failing are counted (shown on the Jobs page; never removed by themselves);
// - when job memory is nearly full, the model on this Mac writes a shorter version of it. That version waits on the
//   Jobs page for Approve, like a skill. It is written from the lessons alone, so no page, mail or screen text can
//   enter memory this way, and it is never sent to a cloud model.
// It runs at most once a day, after `idleAfter` without input, on the power adapter, with nothing else running.

@MainActor
public final class IdleWork {
    public var now: () -> Date = { Date() }
    public var idleSeconds: () -> TimeInterval = { 0 }
    public var onPower: () -> Bool = { false }
    /// A reply, a job or a scheduled run is going: tidying waits.
    public var isBusy: () -> Bool = { true }
    /// One request to the model on this Mac, without tools; nil when there is none (the memory step is skipped).
    public var ask: ((_ system: String, _ user: String) async throws -> String)?

    public let index: RunIndex
    public let jobs: JobStore
    public let book: SkillBook
    public let memory: JobMemory
    let defaults: UserDefaults

    public static let idleAfter: TimeInterval = 600
    public static let interval: TimeInterval = 86_400
    /// Memory this full is worth shortening.
    public static let fullEnough = 0.8
    static let lastKey = "jobs.idleWork.last"

    public struct Report: Equatable, Sendable {
        public var indexed = 0
        public var struggling: [String] = []
        public var proposed = false
    }

    public private(set) var lastReport: Report?
    private var loop: Task<Void, Never>?
    private var working = false

    public init(index: RunIndex, jobs: JobStore, book: SkillBook, memory: JobMemory, defaults: UserDefaults = .standard) {
        self.index = index; self.jobs = jobs; self.book = book; self.memory = memory; self.defaults = defaults
    }

    public var lastRun: Date? { defaults.object(forKey: Self.lastKey) as? Date }

    /// Whether it may run now, and why not.
    public func blocked() -> String? {
        if working { return "already working" }
        if let last = lastRun, now().timeIntervalSince(last) < Self.interval { return "ran less than a day ago" }
        if !onPower() { return "on battery" }
        if idleSeconds() < Self.idleAfter { return "the user is at the Mac" }
        if isBusy() { return "something is running" }
        return nil
    }

    public func start(every interval: Duration = .seconds(300)) {
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                _ = await self?.tick()
                try? await Task.sleep(for: interval)
            }
        }
    }

    public func stop() { loop?.cancel(); loop = nil }

    /// One pass, when allowed; nil when it did not run.
    @discardableResult
    public func tick() async -> Report? {
        guard blocked() == nil else { return nil }
        working = true
        defer { working = false }
        var report = Report()
        let index = index, jobs = jobs
        report.indexed = (try? await Task.detached(priority: .background) { try index.catchUp(jobs) }.value) ?? 0
        report.struggling = book.skills.filter(\.struggling).map(\.name)
        if let ask, memory.proposal == nil, Double(memory.used) >= Double(JobMemory.limit) * Self.fullEnough {
            // The user came back, or something started: the rewrite can wait for the next quiet spell.
            if let shorter = try? await Self.shorten(memory.lessons.map(\.text), ask: ask), !isBusy(), idleSeconds() >= Self.idleAfter {
                report.proposed = memory.propose(shorter)
            }
        }
        defaults.set(now(), forKey: Self.lastKey)
        lastReport = report
        return report
    }

    static let instructions = """
    You tidy an assistant's notes. Each line is a lesson an earlier job learned about apps on a Mac. Rewrite them \
    shorter: merge lessons that say the same thing, and where two disagree keep the later one (lower in the list). \
    Keep every distinct fact, app name, button name and value exactly as written. Add nothing new. \
    Answer with one lesson per line, each starting with "- ", and nothing else.
    """

    /// The lessons rewritten by the model; nil when the answer is no shorter, empty, or longer in lessons.
    static func shorten(_ lessons: [String], ask: (String, String) async throws -> String) async throws -> [String]? {
        let answer = try await ask(instructions, lessons.map { "- " + $0 }.joined(separator: "\n"))
        let rewritten = answer.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("- ") || $0.hasPrefix("* ") }
            .map { String($0.dropFirst(2)).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let before = lessons.reduce(0) { $0 + $1.count }, after = rewritten.reduce(0) { $0 + $1.count }
        guard !rewritten.isEmpty, rewritten.count <= lessons.count, after < before else { return nil }
        return rewritten
    }
}

extension Skill {
    /// Used at least three times and confirmed done in fewer than half: the Jobs page says so; the user decides.
    public var struggling: Bool { status == .approved && uses >= 3 && successes * 2 < uses }
}
