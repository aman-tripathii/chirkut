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

    public func isInstalled(_ agent: AgentKind) -> Bool {
        switch agent {
        case .claude: hasClaudeCode
        case .codex: hasCodex
        }
    }

    private func exists(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}
