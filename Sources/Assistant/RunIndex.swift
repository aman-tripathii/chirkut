import Foundation
import SQLite3

// Phase 7, slice 7.7, part 3: past jobs, searchable. Every finished job is one row in a SQLite FTS5 table (the
// full-text search macOS's own SQLite has built in): its goal, how it ended, the steps that worked, its last answer
// and its notes. A job asks with the search_past_jobs tool ("how did the invoice total go last time?"), the way
// Hermes searches its past sessions. One file on this Mac, readable only by this user; nothing leaves it.

public struct PastRun: Equatable, Sendable {
    public var job: UUID
    public var goal: String
    public var verdict: String
    public var steps: [String]
    public var answer: String
    public var notes: [String]
    public var ended: Date
}

extension PastRun {
    /// A finished job's row, from its log; nil for a job that never stopped or has no goal.
    /// `checked`: the screen check's verdict when the job has just ended (a request without a checklist leaves none
    /// in the log).
    public static func from(_ events: [JobEvent], job: UUID, checked verdict: Verdict? = nil) -> PastRun? {
        let state = JobState(events: events)
        guard let goal = state.goal, state.isFinished else { return nil }
        var ended = Date.distantPast
        var verdicts: [Int: Bool] = [:]
        for event in events {
            switch event {
            case .created(_, let at), .resumed(let at): ended = max(ended, at)
            case .verdict(let index, let passes): verdicts[index] = passes
            default: break
            }
        }
        let answer = state.transcript.reversed().compactMap { message -> String? in
            if case .assistant(let text, let calls, _) = message, calls.isEmpty, !text.isEmpty { text } else { nil }
        }.first ?? ""
        let checked: String
        switch verdict ?? state.checked {
        case .done?: checked = "confirmed done on screen"
        case .needsUser?: checked = "not confirmed on screen"
        case .continue?: checked = "not done on screen"
        case .blocked?: checked = "handed back to the user"
        case nil: checked = state.checklist.isEmpty ? "unchecked" : (verdicts.count == state.checklist.count && verdicts.values.allSatisfy { $0 } ? "checks met" : "checks not all met")
        }
        let how: String
        switch state.stoppedBy {
        case .finished?: how = "finished, " + checked
        case .userStop?: how = "stopped by the user"
        case .stepLimit?: how = "ran out of steps, " + checked
        case .failures?: how = "stopped after repeated failures, " + checked
        case let other?: how = "stopped (\(other.rawValue))"
        case nil: how = "unfinished"
        }
        return PastRun(job: job, goal: goal.outcome, verdict: how, steps: SkillDraft.allSteps(from: events),
                       answer: answer, notes: JobView.notes(state.messages), ended: ended)
    }
}

extension SkillDraft {
    /// Every action that worked, repeats in a row folded, without the skill's length limit.
    static func allSteps(from events: [JobEvent]) -> [String] {
        var asked: [String: String] = [:], steps: [String] = []
        for event in events {
            if case .approvalAsked(let id, _, let detail) = event { asked[id] = detail }
            if case .actionFinished(let id, true) = event, let detail = asked[id], steps.last != detail { steps.append(detail) }
        }
        return steps
    }
}

/// The index. Opened per use: it is small, and a scheduled run and a chat may touch it at different times.
public struct RunIndex: Sendable {
    public let url: URL

    public init(url: URL) { self.url = url }

    public static var standard: RunIndex {
        RunIndex(url: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Chirkut/PastJobs.sqlite"))
    }

    public enum Failure: Error, LocalizedError {
        case sqlite(String)
        public var errorDescription: String? { if case .sqlite(let why) = self { "The past-jobs index: \(why)" } else { nil } }
    }

    private func open() throws -> OpaquePointer {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK, let db else {
            throw Failure.sqlite("could not open it")
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        try exec(db, "CREATE VIRTUAL TABLE IF NOT EXISTS runs USING fts5(job UNINDEXED, goal, verdict, steps, answer, notes, ended UNINDEXED, tokenize = 'porter unicode61')")
        return db
    }

    private func exec(_ db: OpaquePointer, _ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw Failure.sqlite(String(cString: sqlite3_errmsg(db))) }
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    /// Adds a finished job, replacing an earlier row for the same job (a resumed one ends again).
    public func add(_ run: PastRun) throws {
        let db = try open()
        defer { sqlite3_close(db) }
        var delete: OpaquePointer?
        sqlite3_prepare_v2(db, "DELETE FROM runs WHERE job = ?", -1, &delete, nil)
        sqlite3_bind_text(delete, 1, run.job.uuidString, -1, Self.transient)
        sqlite3_step(delete)
        sqlite3_finalize(delete)
        var insert: OpaquePointer?
        guard sqlite3_prepare_v2(db, "INSERT INTO runs (job, goal, verdict, steps, answer, notes, ended) VALUES (?, ?, ?, ?, ?, ?, ?)", -1, &insert, nil) == SQLITE_OK else {
            throw Failure.sqlite(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(insert) }
        let values = [run.job.uuidString, run.goal, run.verdict, run.steps.joined(separator: "\n"), run.answer, run.notes.joined(separator: "\n"),
                      String(run.ended.timeIntervalSince1970)]
        for (index, value) in values.enumerated() { sqlite3_bind_text(insert, Int32(index + 1), value, -1, Self.transient) }
        guard sqlite3_step(insert) == SQLITE_DONE else { throw Failure.sqlite(String(cString: sqlite3_errmsg(db))) }
    }

    /// Indexes every finished job in `jobs` not yet in the index; returns how many it added.
    @discardableResult
    public func catchUp(_ jobs: JobStore) throws -> Int {
        let known = Set(try all().map(\.job))
        let files = (try? FileManager.default.contentsOfDirectory(at: jobs.folder, includingPropertiesForKeys: nil)) ?? []
        var added = 0
        for file in files where file.pathExtension == "jsonl" {
            guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent), !known.contains(id),
                  let events = try? JobLog(url: file).load(), let run = PastRun.from(events, job: id) else { continue }
            try add(run)
            added += 1
        }
        return added
    }

    /// Jobs matching the words, best first. Each word may match the start of a longer one ("invoice" finds
    /// "invoices"); punctuation is ignored, so the model's query cannot break the search syntax.
    public func search(_ words: String, limit: Int = 5) throws -> [PastRun] {
        // Small words ("in", "the") match nearly everything as prefixes: left out. Short words match whole only.
        let terms = words.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
            .filter { $0.count >= 2 && !SkillBook.common.contains($0) }.prefix(12)
            .map { $0.count >= 4 ? "\"\($0)\"*" : "\"\($0)\"" }
        guard !terms.isEmpty else { return [] }
        return try rows("SELECT job, goal, verdict, steps, answer, notes, ended FROM runs WHERE runs MATCH ? ORDER BY bm25(runs) LIMIT \(max(1, min(limit, 20)))",
                        bind: terms.joined(separator: " OR "))
    }

    func all() throws -> [PastRun] { try rows("SELECT job, goal, verdict, steps, answer, notes, ended FROM runs", bind: nil) }

    private func rows(_ sql: String, bind: String?) throws -> [PastRun] {
        let db = try open()
        defer { sqlite3_close(db) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw Failure.sqlite(String(cString: sqlite3_errmsg(db))) }
        defer { sqlite3_finalize(statement) }
        if let bind { sqlite3_bind_text(statement, 1, bind, -1, Self.transient) }
        var out: [PastRun] = []
        func text(_ column: Int32) -> String { sqlite3_column_text(statement, column).map { String(cString: $0) } ?? "" }
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let id = UUID(uuidString: text(0)) else { continue }
            out.append(PastRun(job: id, goal: text(1), verdict: text(2), steps: text(3).split(separator: "\n").map(String.init),
                               answer: text(4), notes: text(5).split(separator: "\n").map(String.init),
                               ended: Date(timeIntervalSince1970: Double(text(6)) ?? 0)))
        }
        return out
    }
}

/// The tool a job uses to look up how earlier jobs went.
public final class PastJobsTool: AgentTool {
    public let spec = ToolSpec(name: "search_past_jobs",
                               description: "Searches earlier jobs on this Mac by words: their goals, how they ended, the steps that worked, their answers and notes. "
                                   + "Use it when a job looks like one done before.",
                               parameters: [ToolParameter("words", .string, "A few words about the job, for example \"invoice total Suite Desk\"")])
    let index: RunIndex

    public init(index: RunIndex) { self.index = index }

    public func run(_ arguments: [String: Any]) async throws -> String {
        let words = arguments["words"] as? String ?? ""
        let found = try index.search(words)
        guard !found.isEmpty else { return "No earlier job matches \u{201C}\(words)\u{201D}." }
        let format = DateFormatter()
        format.dateStyle = .medium
        format.timeStyle = .short
        return found.map { run in
            var lines = ["\(format.string(from: run.ended)): \(run.goal.split(whereSeparator: \.isNewline).first.map(String.init) ?? run.goal) (\(run.verdict))"]
            if !run.steps.isEmpty { lines.append("Steps that worked: " + run.steps.prefix(10).joined(separator: "; ")) }
            if !run.notes.isEmpty { lines.append("Notes: " + run.notes.prefix(5).joined(separator: "; ")) }
            if !run.answer.isEmpty { lines.append("Answer: " + String(run.answer.prefix(240))) }
            return lines.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }
}
