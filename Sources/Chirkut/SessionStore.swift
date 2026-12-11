import AgentBridge
import Foundation
import NotchShell
import Observation

/// Holds the live agent sessions and publishes them to the island as generic items and gauges.
@MainActor
@Observable
final class SessionStore {
    private(set) var tracker = SessionTracker()
    /// Called with the island items whenever the sessions change.
    var onChange: (([IslandItem]) -> Void)?
    /// Called with the plan meters whenever they change.
    var onGaugesChange: (([IslandGauge]) -> Void)?

    /// The plan meters survive a restart: Claude Code reports them only with its status line, so
    /// the last numbers are kept until their window resets.
    static let ratesKey = "usage.rateWindows"

    init() {
        guard let saved = UserDefaults.standard.dictionary(forKey: Self.ratesKey) else { return }
        func window(_ name: String) -> RateWindow? {
            guard let used = saved["\(name).used"] as? Double, let resets = saved["\(name).resets"] as? Double else { return nil }
            return RateWindow(usedPercent: used, resetsAt: Date(timeIntervalSince1970: resets))
        }
        tracker.restoreRates(fiveHour: window("fiveHour"), sevenDay: window("sevenDay"),
                             updatedAt: (saved["updated"] as? Double).map(Date.init(timeIntervalSince1970:)), now: .now)
    }

    /// Publishes the restored meters once the island is listening.
    func publishGauges() {
        if Demo.isOn { return onGaugesChange?(Self.gauges(fiveHour: Demo.fiveHour, sevenDay: Demo.sevenDay, updatedAt: .now)) ?? () }
        onGaugesChange?(Self.gauges(fiveHour: tracker.fiveHour, sevenDay: tracker.sevenDay, updatedAt: tracker.ratesUpdatedAt))
    }

    private func saveRates() {
        var saved: [String: Double] = [:]
        if let w = tracker.fiveHour { saved["fiveHour.used"] = w.usedPercent; saved["fiveHour.resets"] = w.resetsAt.timeIntervalSince1970 }
        if let w = tracker.sevenDay { saved["sevenDay.used"] = w.usedPercent; saved["sevenDay.resets"] = w.resetsAt.timeIntervalSince1970 }
        if let updated = tracker.ratesUpdatedAt { saved["updated"] = updated.timeIntervalSince1970 }
        UserDefaults.standard.set(saved, forKey: Self.ratesKey)
    }

    /// Where a session runs, for jumping to its window.
    func origin(of sessionID: String) -> HookOrigin? {
        tracker.sessions[sessionID]?.origin
    }

    /// Project folders seen in sessions, newest first, for "New session". Paths only.
    static let recentProjectsKey = "launcher.recentProjects"
    static let maxRecentProjects = 8
    var onRecentProjectsChange: (() -> Void)?

    static var recentProjects: [String] {
        UserDefaults.standard.stringArray(forKey: recentProjectsKey) ?? []
    }

    static func remember(project path: String) {
        var list = recentProjects.filter { $0 != path }
        list.insert(path, at: 0)
        UserDefaults.standard.set(Array(list.prefix(maxRecentProjects)), forKey: recentProjectsKey)
    }

    func apply(_ event: HookEnvelope) {
        if event.hookEventName == "UserPromptSubmit" || event.hookEventName == "SessionStart",
           let cwd = event.cwd, Self.recentProjects.first != cwd {
            Self.remember(project: cwd)
            onRecentProjectsChange?()
        }
        let before = tracker
        tracker.apply(event, at: .now)
        if tracker != before { publish() }
        readContext(after: event)
    }

    @ObservationIgnored private var contextReadAt: [String: Date] = [:]

    /// Claude sessions without a status line (VS Code, Cursor): the context size comes from the
    /// transcript, off the main thread, at most every 15 s while working and when a turn ends.
    private func readContext(after event: HookEnvelope) {
        let id = event.sessionID
        if event.hookEventName == "SessionEnd" { contextReadAt[id] = nil; return }
        guard event.agent == .claude, let path = event.transcriptPath, tracker.sessions[id]?.contextPercent == nil,
              event.hookEventName == "Stop" || Date().timeIntervalSince(contextReadAt[id] ?? .distantPast) > 15 else { return }
        contextReadAt[id] = .now
        Task { [weak self] in
            let tokens = await Task.detached(priority: .utility) { TranscriptContext.tokens(transcript: path) }.value
            guard let self else { return }
            let before = self.tracker
            self.tracker.applyContext(tokens: tokens, sessionID: id)
            if self.tracker != before { self.publish() }
        }
    }

    /// "62%" when Claude reports the share, otherwise the tokens in use ("272k").
    static func contextLabel(percent: Double?, tokens: Int?) -> String? {
        if let percent { return "\(Int(percent.rounded()))%" }
        return tokens.map { $0 < 1000 ? "<1k" : "\($0 / 1000)k" }
    }

    func markApprovalAnswered(sessionID: String) {
        let before = tracker
        tracker.markApprovalAnswered(sessionID: sessionID, at: .now)
        if tracker != before { publish() }
    }

    func applyRegistry(_ entries: [String: ClaudeSessionRegistry.Entry]) {
        let before = tracker
        tracker.applyRegistry(entries)
        if tracker != before { publish() }
    }

    func applyUsage(_ reading: ClaudeUsage.Reading) {
        let before = tracker
        tracker.applyUsage(reading, at: .now)
        if tracker != before { publish() }
    }

    /// True when no reading arrived recently (the status line only comes from terminal sessions).
    func usageIsStale(olderThan age: TimeInterval) -> Bool {
        tracker.ratesUpdatedAt.map { Date().timeIntervalSince($0) > age } ?? true
    }

    func prune() {
        let before = tracker
        tracker.prune(at: .now)
        if tracker != before { publish() }
    }

    /// Muted project folders, remembered between launches.
    static let mutedKey = "attention.mutedProjects"

    static func isMuted(_ session: AgentSession?) -> Bool {
        guard let session else { return false }
        return (UserDefaults.standard.stringArray(forKey: mutedKey) ?? []).contains(session.cwd ?? session.id)
    }

    /// Mutes or unmutes the session's project, every session in that folder included. Returns the
    /// project's name and whether it is muted now.
    func toggleMute(_ sessionID: String) -> (name: String, muted: Bool)? {
        guard let session = tracker.sessions[sessionID] else { return nil }
        let key = session.cwd ?? session.id, muted = !Self.isMuted(session)
        let others = (UserDefaults.standard.stringArray(forKey: Self.mutedKey) ?? []).filter { $0 != key }
        UserDefaults.standard.set(muted ? others + [key] : others, forKey: Self.mutedKey)
        publish()
        return (session.projectName ?? session.agent.displayName, muted)
    }

    private func publish() {
        // Demo: the real sessions stay off screen; the demo hooks set their own.
        if Demo.isOn { return publishGauges() }
        onChange?(tracker.ordered.map(Self.item))
        publishGauges()
        saveRates()
    }

    // MARK: - Mapping

    static func item(for session: AgentSession) -> IslandItem {
        let status: IslandItem.Status
        let state: String
        switch session.state {
        case .idle:
            status = .idle
            state = "Ready"
        case .working:
            status = .working
            state = "Working"
        case .needsApproval(let summary):
            status = .needsYou
            state = summary.map { "Needs approval: \($0)" } ?? "Needs approval"
        case .needsAnswer:
            status = .needsYou
            state = "Waiting for your answer"
        case .needsInput(let message):
            status = .needsYou
            state = message ?? "Needs your input"
        case .failed(let reason):
            status = .failed
            state = reason
        case .done:
            status = .done
            state = "Done"
        }
        // The label (title or last prompt) tells apart several sessions in one project. A pending
        // approval already names its command, so it does not need the prompt too.
        // Working shows the latest step, done shows the answer's first line; otherwise the label
        // (title or prompt) tells sessions in one project apart. A pending approval already names
        // its command.
        let detail: String
        if status.isApprovalLike(session.state) {
            detail = state
        } else if case .working = session.state, let step = session.lastStep {
            detail = "\(state) · \(step)"
        } else if case .done = session.state, let answer = session.lastAnswer {
            detail = "\(state) · \(answer)"
        } else if let label = session.label {
            detail = "\(state) · \u{201C}\(label)\u{201D}"
        } else {
            detail = state
        }
        // Replies go in only while no dialog is waiting: typed keys would answer the dialog.
        let target = TerminalController.target(for: session.origin)
        return IslandItem(
            id: session.id,
            title: session.projectName ?? session.agent.displayName,
            // Claude Code is the default; other agents are named so a Codex row is never mistaken.
            detail: session.agent == .claude ? detail : "\(session.agent.displayName) · \(detail)",
            status: status,
            since: session.stateSince,
            trailing: session.costUSD.map(formatCost),
            iconBundleID: AttentionPresenter.app(for: session.origin)?.bundleIdentifier,
            canReply: target.acceptsReplies && !session.state.needsUser,
            diff: session.lastDiff.map(islandDiff),
            steps: session.steps,
            answer: session.state == .done ? session.lastAnswer : nil,
            // Stop only mid-turn (Escape during a dialog would answer it); Compact only between
            // turns, where typed text cannot land in a dialog.
            canStop: session.state == .working && target.acceptsInterrupt,
            canCompact: target.acceptsReplies && (session.state == .idle || session.state == .done),
            context: contextLabel(percent: session.contextPercent, tokens: session.contextTokens),
            contextHigh: (session.contextPercent ?? 0) >= 80,
            helpers: session.subagents.map { "\(helperName($0.type)) · \($0.lastStep ?? "Starting")" },
            muted: isMuted(session)
        )
    }

    /// "general-purpose" as "General purpose"; a plugin's "tools:reviewer" as "Reviewer".
    static func helperName(_ type: String) -> String {
        let name = (type.split(separator: ":").last.map(String.init) ?? "").replacingOccurrences(of: "-", with: " ")
        return name.isEmpty ? "Helper" : name.prefix(1).uppercased() + name.dropFirst()
    }

    /// The agent's edit as the island's diff, capped so a huge Write stays light to draw.
    static func islandDiff(_ diff: LineDiff) -> IslandDiff {
        IslandDiff(path: diff.path, lines: diff.lines.prefix(400).map { line in
            let kind: IslandDiff.Kind = switch line.kind {
            case .added: .added
            case .removed: .removed
            case .context: .context
            }
            return (kind, line.text)
        })
    }

    static func formatCost(_ usd: Double) -> String {
        if usd > 0, usd < 0.01 { return "<$0.01" }
        return String(format: "$%.2f", usd)
    }

    static func gauges(fiveHour: RateWindow?, sevenDay: RateWindow?, updatedAt: Date? = nil,
                       now: Date = .now) -> [IslandGauge] {
        var gauges: [IslandGauge] = []
        // Older than 10 minutes: say so, since usage may have grown since.
        let age = updatedAt.flatMap { now.timeIntervalSince($0) > 600 ? " · " + Self.ago.localizedString(for: $0, relativeTo: now) : nil } ?? ""
        if let fiveHour {
            gauges.append(IslandGauge(
                id: "five-hour", label: "5h", fraction: fiveHour.usedPercent / 100,
                caption: "\(Int(fiveHour.usedPercent.rounded()))% · resets \(time.string(from: fiveHour.resetsAt))\(age)"
            ))
        }
        if let sevenDay {
            gauges.append(IslandGauge(
                id: "seven-day", label: "7d", fraction: sevenDay.usedPercent / 100,
                caption: "\(Int(sevenDay.usedPercent.rounded()))% · resets \(day.string(from: sevenDay.resetsAt))\(age)"
            ))
        }
        return gauges
    }

    private static let ago: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter
    }()

    private static let time: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter
    }()

    private static let day: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("EEE")
        return formatter
    }()
}

private extension IslandItem.Status {
    func isApprovalLike(_ state: AgentSession.State) -> Bool {
        if case .needsApproval = state { return true }
        return false
    }
}
