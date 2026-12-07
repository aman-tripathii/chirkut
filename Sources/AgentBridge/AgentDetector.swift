import Foundation

/// Which coding agents look installed on this Mac, for onboarding. Read only and cheap: it checks
/// for the agents' own folders and apps, never runs them.
public struct AgentDetector: Sendable {
    public let home: URL
    public let applications: [URL]

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                applications: [URL] = [URL(fileURLWithPath: "/Applications"),
                                       FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]) {
        self.home = home
        self.applications = applications
    }

    /// Claude Code keeps `~/.claude` once it has run.
    public var hasClaudeCode: Bool { exists(home.appendingPathComponent(".claude")) }

    /// Codex keeps `~/.codex` (or `$CODEX_HOME`) once it has run, CLI or desktop app.
    public var hasCodex: Bool {
        if let custom = ProcessInfo.processInfo.environment["CODEX_HOME"], exists(URL(fileURLWithPath: custom)) { return true }
        return exists(home.appendingPathComponent(".codex"))
    }

    /// Kiro keeps `~/.kiro` (CLI and IDE); the IDE is Kiro.app.
    public var hasKiro: Bool { exists(home.appendingPathComponent(".kiro")) || hasApp("Kiro") }

    /// Cursor keeps `~/.cursor` once it has run.
    public var hasCursor: Bool { exists(home.appendingPathComponent(".cursor")) || hasApp("Cursor") }

    /// Copilot CLI keeps `~/.copilot`; VS Code carries Copilot's agent.
    public var hasCopilot: Bool { exists(home.appendingPathComponent(".copilot")) || hasApp("Visual Studio Code") }

    public func isInstalled(_ agent: AgentKind) -> Bool {
        switch agent {
        case .claude: hasClaudeCode
        case .codex: hasCodex
        case .kiro: hasKiro
        case .cursor: hasCursor
        case .copilot: hasCopilot
        }
    }

    private func hasApp(_ name: String) -> Bool {
        applications.contains { exists($0.appendingPathComponent("\(name).app")) }
    }

    private func exists(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}
