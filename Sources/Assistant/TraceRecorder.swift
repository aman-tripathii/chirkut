import Foundation

/// Phase 8, slice 8.2: training rows from jobs that were confirmed done. Each step of a job writes one row as it is
/// sent: exactly what the model saw (the system prompt, the job's view, the tools offered) and the call it made, in the
/// chat format fine-tuning tools read ({"messages": [...], "tools": [...]}). Rows wait in `pending/` and move to
/// `confirmed/` only when the job is confirmed done; otherwise they are deleted. Never a picture.
///
/// Who confirms: in the app, the screen check (`decidesItself`). In the task suite, the bench's own end-state checker,
/// because bench jobs carry no done-when check and the screen check never confirms one (run 7: 0 of 90).
@MainActor
public final class TraceRecorder {
    public let folder: URL
    /// True: the job's screen-check verdict decides. False: someone else calls `finish` (the task suite).
    public let decidesItself: Bool
    /// True only in the task suite: a job that was not confirmed moves to `failed/` instead of being deleted, so a
    /// failed bench run can be read afterwards. Never training data, and never on in the app.
    public let keepsFailed: Bool

    /// Whether to record now (the app: Settings' switch, read every job).
    public var enabled: () -> Bool = { true }

    public init(folder: URL, decidesItself: Bool = true, keepsFailed: Bool = false) {
        self.folder = folder
        self.decidesItself = decidesItself
        self.keepsFailed = keepsFailed
    }

    /// Where Settings' switch keeps them: Application Support/Chirkut/Traces.
    public static var standardFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Chirkut/Traces", isDirectory: true)
    }
    /// Settings' switch, off until the user turns it on.
    nonisolated public static let key = "jobs.keepTraces"
    public static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    private var pending: URL { folder.appendingPathComponent("pending", isDirectory: true) }
    private var confirmed: URL { folder.appendingPathComponent("confirmed", isDirectory: true) }
    private var failed: URL { folder.appendingPathComponent("failed", isDirectory: true) }

    /// One step: what was sent and the call that came back. `teacher` names a stronger model that answered instead.
    public func record(job: UUID, step: Int, system: String, messages: [AgentMessage], tools: [ToolSpec], turn: AgentTurn, teacher: String? = nil) {
        guard !turn.calls.isEmpty else { return }
        var chat = AgentWire.openAIMessages(AgentRunner.withoutPictures(messages), system: system)
        chat.append(["role": "assistant", "content": turn.text,
                     "tool_calls": turn.calls.map { ["id": $0.id, "type": "function", "function": ["name": $0.name, "arguments": $0.arguments.isEmpty ? "{}" : $0.arguments]] }])
        var row: [String: Any] = ["job": job.uuidString, "step": step, "messages": chat, "tools": AgentWire.openAITools(tools)]
        if let teacher { row["teacher"] = teacher }
        guard let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) else { return }
        do {
            try FileManager.default.createDirectory(at: pending, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let url = pending.appendingPathComponent(job.uuidString + ".jsonl")
            if !FileManager.default.fileExists(atPath: url.path) {
                FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: data + Data("\n".utf8))
        } catch {
            NSLog("Chirkut: could not keep a training row: \(error)")
        }
    }

    /// The job ended: its rows are kept when it was confirmed done, deleted otherwise (the task suite moves them to
    /// `failed/`). `source` says who confirmed.
    public func finish(job: UUID, confirmed done: Bool, source: String) {
        let from = pending.appendingPathComponent(job.uuidString + ".jsonl")
        guard FileManager.default.fileExists(atPath: from.path) else { return }
        guard done || keepsFailed else { try? FileManager.default.removeItem(at: from); return }
        let kept = done ? confirmed : failed
        do {
            try FileManager.default.createDirectory(at: kept, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let to = kept.appendingPathComponent(job.uuidString + ".jsonl")
            try? FileManager.default.removeItem(at: to)
            try FileManager.default.moveItem(at: from, to: to)
            if done { try? Data((source + "\n").utf8).write(to: confirmed.appendingPathComponent(job.uuidString + ".source")) }
        } catch {
            NSLog("Chirkut: could not keep a job's rows: \(error)")
        }
    }

    /// Rows of jobs that never ended (a crash, a quit): gone after a day.
    public func discardStale(olderThan age: TimeInterval = 86_400, now: Date = Date()) {
        let files = (try? FileManager.default.contentsOfDirectory(at: pending, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files {
            let changed = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? now
            if now.timeIntervalSince(changed) > age { try? FileManager.default.removeItem(at: file) }
        }
    }

    /// What has been kept: confirmed jobs, their steps, and how many different goals (slice 8.2 closes at 1,000 steps
    /// across 25 jobs).
    public func summary() -> (jobs: Int, steps: Int, goals: Int) {
        let files = (try? FileManager.default.contentsOfDirectory(at: confirmed, includingPropertiesForKeys: nil)) ?? []
        var steps = 0, goals: Set<String> = []
        for file in files where file.pathExtension == "jsonl" {
            let lines = ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(whereSeparator: \.isNewline)
            steps += lines.count
            // The job's goal is its first user message.
            if let first = lines.first, let row = try? JSONSerialization.jsonObject(with: Data(first.utf8)) as? [String: Any],
               let messages = row["messages"] as? [[String: Any]],
               let goal = messages.first(where: { $0["role"] as? String == "user" })?["content"] as? String {
                goals.insert(String(goal.prefix(200)))
            }
        }
        return (files.filter { $0.pathExtension == "jsonl" }.count, steps, goals.count)
    }
}
