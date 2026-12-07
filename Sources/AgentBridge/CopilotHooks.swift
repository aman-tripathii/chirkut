import Foundation

/// GitHub Copilot: Chirkut's own file, `~/.copilot/hooks/chirkut.json`. Copilot CLI and VS Code's
/// Copilot agent both read every .json there (docs/research/more-agents.md).
///
/// Observation only. `preToolUse` is left out because a hook that errors there denies the tool, and
/// `permissionRequest` because it fires before Copilot's own rules, for every request.
public struct CopilotHookInstaller: AgentHookInstalling {
    public let settingsURL: URL

    /// PascalCase on purpose: the name's casing selects the payload with Claude-like fields.
    static let events = ["SessionStart", "UserPromptSubmit", "PostToolUse", "Stop", "SessionEnd"]

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        settingsURL = home.appendingPathComponent(".copilot/hooks/chirkut.json")
    }

    func contents(hookCommand: String) -> String {
        let entry = OrderedJSON.object([
            .init("type", .string("command")),
            .init("command", .string("\(hookCommand) --agent copilot")),
            .init("timeoutSec", .number("5")),
        ])
        return OrderedJSON.object([
            .init("version", .number("1")),
            .init("hooks", .object(Self.events.map { .init($0, .array([entry])) })),
        ]).serialized() + "\n"
    }

    public func status() -> HookInstaller.Status {
        guard FileManager.default.fileExists(atPath: settingsURL.path) else { return .notInstalled }
        guard let data = try? Data(contentsOf: settingsURL), let root = try? OrderedJSON.parse(data) else {
            return .unreadable("could not read \(settingsURL.path)")
        }
        let missing = Self.events.filter { event in
            guard case .array(let entries)? = root["hooks"]?[event] else { return true }
            return !entries.contains { $0["command"]?.stringValue?.contains(HookInstaller.marker) == true }
        }
        if missing.isEmpty { return .installed }
        return missing.count == Self.events.count ? .notInstalled : .partial(missing: missing)
    }

    @discardableResult
    public func install(hookCommand: String) throws -> URL? {
        let io = HookInstaller(settingsURL: settingsURL, agent: .copilot)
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
