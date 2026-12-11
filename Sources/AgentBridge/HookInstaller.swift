import Darwin
import Foundation

/// Adds and removes Chirkut's hooks in a Claude Code settings file (CLAUDE.md rule 5).
///
/// - Refuses to write a file that does not parse, or whose `hooks` has an unexpected shape.
/// - Backs the file up (timestamped, next to it) before every change.
/// - Writes atomically, keeps the file's permissions, and writes through a symlinked
///   settings file instead of replacing the link.
/// - Keeps the user's key order and number text (`OrderedJSON`); only whitespace may change.
/// - Touches only entries whose command contains `marker`, so install is idempotent and
///   uninstall removes exactly what install added.
public struct HookInstaller: Sendable {
    /// Every command Chirkut installs runs `chirkut-hook`; that substring identifies our entries.
    public static let marker = "chirkut-hook"

    public struct Registration: Equatable, Sendable {
        public let event: String
        public let matcher: String?
        /// Seconds. Decision events wait for the user; the rest are answered at once.
        public let timeout: Int
        /// Shown by the agent while the hook waits (its own prompt or question is held back meanwhile).
        public var statusMessage: String? = nil
    }

    /// Codex holds its own approval prompt back while a PermissionRequest hook runs (v0.169
    /// core/src/tools/approvals.rs: hooks first, then the user), so it says where to answer.
    public static let codexWaitingMessage = "Waiting for your answer in Chirkut (notch)"
    /// Claude Code shows nothing of a question while Chirkut holds it for the notch (2026-12-11).
    public static let questionWaitingMessage = "Question is in Chirkut's notch (Use terminal there to answer here)"

    /// The hooks Chirkut needs (docs/research/claude-code-hooks.md).
    public static let registrations: [Registration] = [
        Registration(event: "PermissionRequest", matcher: "*", timeout: 600),
        // While this waits, Claude Code draws nothing of the question, so it says where it is.
        Registration(event: "PreToolUse", matcher: "AskUserQuestion|ExitPlanMode", timeout: 600, statusMessage: questionWaitingMessage),
        Registration(event: "UserPromptSubmit", matcher: nil, timeout: 10),
        // After any tool runs: flips a session back to "working" once the user approved in the
        // terminal, which no other event reports.
        Registration(event: "PostToolUse", matcher: "*", timeout: 10),
        Registration(event: "Notification", matcher: nil, timeout: 10),
        Registration(event: "Stop", matcher: nil, timeout: 10),
        // Instead of Stop when an API error ends the turn; without it the session looks busy forever.
        Registration(event: "StopFailure", matcher: nil, timeout: 10),
        // Claude's helpers inside a session: who is running, and when each is done.
        Registration(event: "SubagentStart", matcher: nil, timeout: 5),
        Registration(event: "SubagentStop", matcher: nil, timeout: 5),
        Registration(event: "SessionStart", matcher: nil, timeout: 10),
        Registration(event: "SessionEnd", matcher: nil, timeout: 5),
    ]

    /// Codex's hooks (v0.169: same event names and file shape, read from ~/.codex/hooks.json).
    /// Codex has no Notification event and no question tool to answer, and caps SessionEnd hooks
    /// at a short timeout, so only the events the island needs.
    public static let codexRegistrations: [Registration] = [
        Registration(event: "PermissionRequest", matcher: "*", timeout: 600, statusMessage: codexWaitingMessage),
        Registration(event: "UserPromptSubmit", matcher: nil, timeout: 10),
        Registration(event: "PostToolUse", matcher: "*", timeout: 10),
        Registration(event: "Stop", matcher: nil, timeout: 10),
        Registration(event: "SessionStart", matcher: nil, timeout: 10),
    ]

    public static func registrations(for agent: AgentKind) -> [Registration] {
        agent == .codex ? codexRegistrations : registrations
    }

    public enum InstallerError: Error, Equatable, CustomStringConvertible {
        case unparseable(String)
        case rootNotAnObject
        case hooksNotAnObject
        case eventNotAnArray(String)
        case io(String)

        public var description: String {
            switch self {
            case .unparseable(let reason): "settings file is not valid JSON (\(reason)); not touching it"
            case .rootNotAnObject: "settings file is not a JSON object; not touching it"
            case .hooksNotAnObject: "\"hooks\" is not an object; not touching it"
            case .eventNotAnArray(let event): "\"hooks.\(event)\" is not an array; not touching it"
            case .io(let reason): reason
            }
        }
    }

    public enum Status: Equatable, Sendable {
        case notInstalled
        case installed
        case partial(missing: [String])
        case unreadable(String)
    }

    public struct Change: Equatable, Sendable {
        /// The file's text before, or nil when it did not exist.
        public let before: String?
        public let after: String
        public var isNoOp: Bool { before == after }
    }

    public let settingsURL: URL
    /// Which agent's file this is. Claude Code also gets Chirkut's status line; Codex does not.
    public let agent: AgentKind
    /// Where the user's own status line is kept while Chirkut's replaces it.
    public let statusLineBackupURL: URL
    private let now: @Sendable () -> Date

    public init(
        settingsURL: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/settings.json"),
        statusLineBackupURL: URL = StatusLineChain.savedURL(),
        agent: AgentKind = .claude,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.agent = agent
        self.settingsURL = settingsURL
        self.statusLineBackupURL = statusLineBackupURL
        self.now = now
    }

    /// The installer for Codex's `~/.codex/hooks.json` (honours `CODEX_HOME`).
    public static func codex(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> HookInstaller {
        let codexHome = ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
            ?? home.appendingPathComponent(".codex")
        return HookInstaller(settingsURL: codexHome.appendingPathComponent("hooks.json"), agent: .codex)
    }

    /// The command written into the file: Codex's events are tagged so the app can tell them apart.
    func agentCommand(_ hookCommand: String) -> String {
        agent == .codex ? "\(hookCommand) --agent codex" : hookCommand
    }

    // MARK: - Public API

    /// What `install` would write, without writing.
    public func previewInstall(hookCommand: String) throws -> Change {
        try plannedInstall(hookCommand: hookCommand).change
    }

    /// The install change, plus the user's own status line to save first (if Chirkut's is about
    /// to replace it).
    private func plannedInstall(hookCommand: String) throws -> (change: Change, originalStatusLine: OrderedJSON?) {
        let (before, root) = try load()
        var updated = try Self.removingOurs(from: root)
        updated = try Self.addingOurs(to: updated, hookCommand: agentCommand(hookCommand),
                                      registrations: Self.registrations(for: agent))
        guard agent == .claude else { return (Change(before: before, after: Self.text(updated, like: before)), nil) }
        let (withStatusLine, original) = Self.settingStatusLine(in: updated, hookCommand: hookCommand)
        return (Change(before: before, after: Self.text(withStatusLine, like: before)), original)
    }

    /// What `uninstall` would write, without writing.
    public func previewUninstall() throws -> Change {
        let (before, root) = try load()
        guard before != nil else { return Change(before: nil, after: "") }
        var updated = try Self.removingOurs(from: root)
        updated = Self.restoringStatusLine(in: updated, original: StatusLineChain.savedOriginal(at: statusLineBackupURL))
        return Change(before: before, after: Self.text(updated, like: before))
    }

    /// Installs (or refreshes) Chirkut's hooks. Returns the backup's URL, or nil when nothing
    /// changed or there was no file to back up.
    @discardableResult
    public func install(hookCommand: String) throws -> URL? {
        let plan = try plannedInstall(hookCommand: hookCommand)
        if let original = plan.originalStatusLine {
            // Saved before settings change, so the user's status line can never be lost.
            try saveOriginalStatusLine(original)
        }
        return try apply(plan.change)
    }

    private func saveOriginalStatusLine(_ original: OrderedJSON) throws {
        do {
            try FileManager.default.createDirectory(
                at: statusLineBackupURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try Data((original.serialized() + "\n").utf8).write(to: statusLineBackupURL, options: .atomic)
        } catch {
            throw InstallerError.io("could not save the existing status line: \(error.localizedDescription)")
        }
    }

    /// Removes Chirkut's hooks and nothing else. Returns the backup's URL, or nil when nothing
    /// changed.
    @discardableResult
    public func uninstall() throws -> URL? {
        let change = try previewUninstall()
        guard change.before != nil else { return nil }
        let backup = try apply(change)
        // The saved status line belongs to Claude Code's file; never drop it for another agent.
        if agent == .claude { try? FileManager.default.removeItem(at: statusLineBackupURL) }
        return backup
    }

    public func status() -> Status {
        let root: OrderedJSON
        do {
            root = try load().root
        } catch {
            return .unreadable(String(describing: error))
        }
        let wanted = Self.registrations(for: agent)
        var missing = wanted.filter { !Self.contains($0, in: root) }.map(\.event)
        let checksStatusLine = agent == .claude
        if checksStatusLine && !Self.statusLineIsOurs(in: root) { missing.append("statusLine") }
        if missing.isEmpty { return .installed }
        if missing.count == wanted.count + (checksStatusLine ? 1 : 0) { return .notInstalled }
        return .partial(missing: missing)
    }

    /// A shell-safe command for `executable` (single-quoted; Claude Code runs it through a shell).
    public static func command(for executable: URL) -> String {
        "'" + executable.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Copies the hook binary to a stable location so settings never point at a build folder or
    /// an app bundle that moves. Atomic replace, mode 0755.
    public static func installBinary(from source: URL, to destination: URL) throws {
        let fileManager = FileManager.default
        let directory = destination.deletingLastPathComponent()
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            let staging = directory.appendingPathComponent(".\(destination.lastPathComponent).\(UUID().uuidString)")
            try fileManager.copyItem(at: source, to: staging)
            // A copy from a downloaded app keeps macOS's quarantine flag, and Gatekeeper then
            // blocks the helper when an agent runs it ("chirkut-hook Not Opened"), although the
            // user approved Chirkut itself. The helper is part of the approved app: drop the flag.
            removexattr(staging.path, Self.quarantineAttribute, 0)
            guard chmod(staging.path, 0o755) == 0, rename(staging.path, destination.path) == 0 else {
                let code = errno
                try? fileManager.removeItem(at: staging)
                throw InstallerError.io("could not install hook binary (errno \(code))")
            }
        } catch let error as InstallerError {
            throw error
        } catch {
            throw InstallerError.io("could not install hook binary: \(error.localizedDescription)")
        }
    }

    public static let quarantineAttribute = "com.apple.quarantine"

    /// `~/Library/Application Support/Chirkut/bin/chirkut-hook`.
    public static func defaultBinaryURL(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent("Library/Application Support/Chirkut/bin/chirkut-hook")
    }

    // MARK: - Load and write

    /// The settings file's text (nil if absent) and its parsed root (empty object if absent).
    func load() throws -> (before: String?, root: OrderedJSON) {
        let target = settingsURL.resolvingSymlinksInPath()
        guard FileManager.default.fileExists(atPath: target.path) else { return (nil, .object([])) }
        let data: Data
        do {
            data = try Data(contentsOf: target)
        } catch {
            throw InstallerError.io("could not read \(target.path): \(error.localizedDescription)")
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw InstallerError.unparseable("not UTF-8")
        }
        let root: OrderedJSON
        do {
            root = try OrderedJSON.parse(data)
        } catch {
            throw InstallerError.unparseable(String(describing: error))
        }
        guard case .object = root else { throw InstallerError.rootNotAnObject }
        return (text, root)
    }

    func apply(_ change: Change) throws -> URL? {
        guard !change.isNoOp else { return nil }
        let target = settingsURL.resolvingSymlinksInPath()
        let fileManager = FileManager.default
        var backup: URL?
        var mode: mode_t = 0o644

        do {
            if change.before != nil {
                var info = stat()
                if stat(target.path, &info) == 0 { mode = info.st_mode & 0o777 }
                let backupURL = Self.freeBackupURL(for: target, at: now())
                try fileManager.copyItem(at: target, to: backupURL)
                backup = backupURL
            } else {
                try fileManager.createDirectory(
                    at: target.deletingLastPathComponent(), withIntermediateDirectories: true
                )
            }

            let staging = target.deletingLastPathComponent()
                .appendingPathComponent(".\(target.lastPathComponent).chirkut-\(UUID().uuidString)")
            try Data(change.after.utf8).write(to: staging)
            guard chmod(staging.path, mode) == 0, rename(staging.path, target.path) == 0 else {
                let code = errno
                try? fileManager.removeItem(at: staging)
                throw InstallerError.io("could not replace \(target.path) (errno \(code))")
            }
        } catch let error as InstallerError {
            throw error
        } catch {
            throw InstallerError.io(error.localizedDescription)
        }
        return backup
    }

    /// `<name>.chirkut-backup-<UTC timestamp>`, with `-2`, `-3`, ... when two changes land in the
    /// same second (install then uninstall). Never overwrites an earlier backup.
    static func freeBackupURL(for target: URL, at date: Date) -> URL {
        let directory = target.deletingLastPathComponent()
        let base = "\(target.lastPathComponent).chirkut-backup-\(timestamp(date))"
        var candidate = directory.appendingPathComponent(base)
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(base)-\(counter)")
            counter += 1
        }
        return candidate
    }

    static func timestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return formatter.string(from: date)
    }

    /// Serialized text, keeping a trailing newline if the original had one (or the file is new).
    private static func text(_ root: OrderedJSON, like before: String?) -> String {
        let body = root.serialized()
        let wantsNewline = before.map { $0.hasSuffix("\n") } ?? true
        return wantsNewline ? body + "\n" : body
    }

    // MARK: - Pure transforms

    static func isOurs(_ hook: OrderedJSON) -> Bool {
        hook["command"]?.stringValue?.contains(marker) == true
    }

    /// Removes every hook entry that is ours. Groups emptied by that removal go, events left with
    /// no groups go, and `hooks` goes if we emptied it. Anything we do not recognise is left as is.
    static func removingOurs(from root: OrderedJSON) throws -> OrderedJSON {
        guard let hooksValue = root["hooks"] else { return root }
        guard case .object(let events) = hooksValue else { throw InstallerError.hooksNotAnObject }

        var keptEvents: [OrderedJSON.Member] = []
        for event in events {
            guard case .array(let groups) = event.value else {
                throw InstallerError.eventNotAnArray(event.key)
            }
            var keptGroups: [OrderedJSON] = []
            for group in groups {
                guard case .array(let entries)? = group["hooks"] else {
                    keptGroups.append(group)
                    continue
                }
                let keptEntries = entries.filter { !isOurs($0) }
                if keptEntries.count == entries.count {
                    keptGroups.append(group)
                } else if !keptEntries.isEmpty {
                    var trimmed = group
                    trimmed.set("hooks", .array(keptEntries))
                    keptGroups.append(trimmed)
                }
            }
            if !keptGroups.isEmpty || groups.isEmpty {
                keptEvents.append(.init(event.key, .array(keptGroups)))
            }
        }

        var updated = root
        if keptEvents.isEmpty && !events.isEmpty {
            updated.remove("hooks")
        } else {
            updated.set("hooks", .object(keptEvents))
        }
        return updated
    }

    /// Appends one group per registration. Assumes ours were removed first.
    static func addingOurs(to root: OrderedJSON, hookCommand: String,
                           registrations: [Registration] = registrations) throws -> OrderedJSON {
        var hooks = root["hooks"] ?? .object([])
        guard case .object = hooks else { throw InstallerError.hooksNotAnObject }

        for registration in registrations {
            var groups: [OrderedJSON] = []
            if let existing = hooks[registration.event] {
                guard case .array(let items) = existing else {
                    throw InstallerError.eventNotAnArray(registration.event)
                }
                groups = items
            }
            var group: [OrderedJSON.Member] = []
            if let matcher = registration.matcher {
                group.append(.init("matcher", .string(matcher)))
            }
            var entry: [OrderedJSON.Member] = [
                .init("type", .string("command")),
                .init("command", .string(hookCommand)),
                .init("timeout", .number(String(registration.timeout))),
            ]
            if let message = registration.statusMessage { entry.append(.init("statusMessage", .string(message))) }
            group.append(.init("hooks", .array([.object(entry)])))
            groups.append(.object(group))
            hooks.set(registration.event, .array(groups))
        }

        var updated = root
        updated.set("hooks", hooks)
        return updated
    }

    // MARK: - Status line

    static func statusLineIsOurs(in root: OrderedJSON) -> Bool {
        root["statusLine"]?["command"]?.stringValue?.contains(marker) == true
    }

    /// Points `statusLine` at `chirkut-hook statusline`. Returns the user's own status line when
    /// it is being replaced, so the caller can save it first.
    static func settingStatusLine(in root: OrderedJSON, hookCommand: String) -> (OrderedJSON, OrderedJSON?) {
        let original = (root["statusLine"] != nil && !statusLineIsOurs(in: root)) ? root["statusLine"] : nil
        var updated = root
        updated.set("statusLine", .object([
            .init("type", .string("command")),
            .init("command", .string("\(hookCommand) statusline")),
            .init("padding", .number("0")),
        ]))
        return (updated, original)
    }

    /// Puts the user's own status line back (in place), or removes Chirkut's if there was none.
    static func restoringStatusLine(in root: OrderedJSON, original: OrderedJSON?) -> OrderedJSON {
        guard statusLineIsOurs(in: root) else { return root }
        var updated = root
        if let original {
            updated.set("statusLine", original)
        } else {
            updated.remove("statusLine")
        }
        return updated
    }

    static func contains(_ registration: Registration, in root: OrderedJSON) -> Bool {
        guard case .array(let groups)? = root["hooks"]?[registration.event] else { return false }
        return groups.contains { group in
            guard group["matcher"]?.stringValue == registration.matcher,
                  case .array(let entries)? = group["hooks"]
            else { return false }
            // An entry from an older Chirkut without the current status message needs an update.
            return entries.contains { isOurs($0) && $0["statusMessage"]?.stringValue == registration.statusMessage }
        }
    }
}
