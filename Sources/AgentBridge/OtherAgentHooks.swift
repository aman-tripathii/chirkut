import Foundation

/// What the app needs from any agent's installer (Claude Code and Codex share `HookInstaller`;
/// Kiro, Cursor and Copilot keep their hooks in other formats).
public protocol AgentHookInstalling: Sendable {
    var settingsURL: URL { get }
    func status() -> HookInstaller.Status
    @discardableResult func install(hookCommand: String) throws -> URL?
    @discardableResult func uninstall() throws -> URL?
}

extension HookInstaller: AgentHookInstalling {}

extension AgentKind {
    /// The installer for this agent's hook file.
    public func installer(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> any AgentHookInstalling {
        switch self {
        case .claude: HookInstaller(settingsURL: home.appendingPathComponent(".claude/settings.json"))
        case .codex: HookInstaller.codex(home: home)
        case .kiro: KiroHookInstaller(home: home)
        case .cursor: CursorHookInstaller(home: home)
        case .copilot: CopilotHookInstaller(home: home)
        }
    }
}

/// Kiro: Chirkut's own file, `~/.kiro/hooks/chirkut.json` (Kiro CLI's global hooks folder; Kiro
/// reads every .json there). Only triggers confirmed in kiro.dev/docs/hooks (Nov 2026), so an
/// unknown name can never make Kiro reject the file. PermissionRequest has no timeout (0), so a
/// card can wait for the user; Kiro falls back to its own prompt on anything but allow or deny.
public struct KiroHookInstaller: AgentHookInstalling {
    public let settingsURL: URL

    /// (trigger, timeout in seconds; 0 = none).
    static let triggers: [(String, Int)] = [
        ("SessionStart", 5), ("PermissionRequest", 0), ("Stop", 5), ("SessionEnd", 5),
    ]

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        settingsURL = home.appendingPathComponent(".kiro/hooks/chirkut.json")
    }

    func contents(hookCommand: String) -> String {
        let command = "\(hookCommand) --agent kiro"
        let hooks: [OrderedJSON] = Self.triggers.map { trigger, timeout in
            .object([
                .init("name", .string("chirkut-\(trigger)")),
                .init("trigger", .string(trigger)),
                .init("action", .object([.init("type", .string("command")), .init("command", .string(command))])),
                .init("timeout", .number(String(timeout))),
                .init("description", .string("Chirkut: shows this in the Mac's notch. Remove with Disconnect in Chirkut.")),
            ])
        }
        return OrderedJSON.object([.init("version", .string("v1")), .init("hooks", .array(hooks))]).serialized() + "\n"
    }

    public func status() -> HookInstaller.Status {
        guard FileManager.default.fileExists(atPath: settingsURL.path) else { return .notInstalled }
        guard let data = try? Data(contentsOf: settingsURL), let root = try? OrderedJSON.parse(data) else {
            return .unreadable("could not read \(settingsURL.path)")
        }
        guard case .array(let hooks)? = root["hooks"] else { return .unreadable("no hooks list") }
        let present = Set(hooks.compactMap { hook -> String? in
            guard hook["action"]?["command"]?.stringValue?.contains(HookInstaller.marker) == true else { return nil }
            return hook["trigger"]?.stringValue
        })
        let missing = Self.triggers.map(\.0).filter { !present.contains($0) }
        if missing.isEmpty { return .installed }
        return missing.count == Self.triggers.count ? .notInstalled : .partial(missing: missing)
    }

    @discardableResult
    public func install(hookCommand: String) throws -> URL? {
        let io = HookInstaller(settingsURL: settingsURL, agent: .kiro)
        let before = try? io.load().before
        return try io.apply(.init(before: before, after: contents(hookCommand: hookCommand)))
    }

    /// The file is Chirkut's alone, so uninstalling deletes it.
    @discardableResult
    public func uninstall() throws -> URL? {
        guard FileManager.default.fileExists(atPath: settingsURL.path) else { return nil }
        do { try FileManager.default.removeItem(at: settingsURL) } catch {
            throw HookInstaller.InstallerError.io("could not remove \(settingsURL.path): \(error.localizedDescription)")
        }
        return nil
    }
}

/// Cursor: `~/.cursor/hooks.json` (version 1), shared with the user's own hooks, so Chirkut adds
/// and removes only its entries (any command containing `chirkut-hook`) and backs the file up
/// first. Only events that report what happened: none of them can allow or block anything.
public struct CursorHookInstaller: AgentHookInstalling {
    public let settingsURL: URL

    static let events = ["sessionStart", "beforeSubmitPrompt", "afterShellExecution", "afterFileEdit", "stop", "sessionEnd"]

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        settingsURL = home.appendingPathComponent(".cursor/hooks.json")
    }

    private var io: HookInstaller { HookInstaller(settingsURL: settingsURL, agent: .cursor) }

    func updated(_ root: OrderedJSON, hookCommand: String?) -> OrderedJSON {
        var root = root
        if root["version"] == nil, hookCommand != nil { root.set("version", .number("1")) }
        var hooks: [OrderedJSON.Member] = {
            if case .object(let members)? = root["hooks"] { return members }
            return []
        }()
        // Drop Chirkut's entries everywhere; keep everything else as it was.
        hooks = hooks.compactMap { member in
            guard case .array(let entries) = member.value else { return member }
            let kept = entries.filter { $0["command"]?.stringValue?.contains(HookInstaller.marker) != true }
            return kept.isEmpty && entries.count != kept.count ? nil : .init(member.key, .array(kept))
        }
        if let hookCommand {
            let entry = OrderedJSON.object([
                .init("command", .string("\(hookCommand) --agent cursor")),
                .init("timeout", .number("5")),
            ])
            for event in Self.events {
                if let index = hooks.firstIndex(where: { $0.key == event }), case .array(let entries) = hooks[index].value {
                    hooks[index].value = .array(entries + [entry])
                } else {
                    hooks.append(.init(event, .array([entry])))
                }
            }
        }
        root.set("hooks", .object(hooks))
        return root
    }

    public func status() -> HookInstaller.Status {
        let root: OrderedJSON
        do { root = try io.load().root } catch { return .unreadable(String(describing: error)) }
        let missing = Self.events.filter { event in
            guard case .array(let entries)? = root["hooks"]?[event] else { return true }
            return !entries.contains { $0["command"]?.stringValue?.contains(HookInstaller.marker) == true }
        }
        if missing.isEmpty { return .installed }
        return missing.count == Self.events.count ? .notInstalled : .partial(missing: missing)
    }

    @discardableResult
    public func install(hookCommand: String) throws -> URL? {
        let (before, root) = try io.load()
        return try io.apply(.init(before: before, after: updated(root, hookCommand: hookCommand).serialized() + "\n"))
    }

    @discardableResult
    public func uninstall() throws -> URL? {
        let (before, root) = try io.load()
        guard before != nil else { return nil }
        return try io.apply(.init(before: before, after: updated(root, hookCommand: nil).serialized() + "\n"))
    }
}
