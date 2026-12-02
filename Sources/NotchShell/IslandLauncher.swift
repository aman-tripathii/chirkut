import Foundation

/// The "New session" form's choices, supplied by the app (NotchShell knows no agents).
public struct IslandLauncher: Equatable, Sendable {
    public struct Option: Equatable, Sendable, Identifiable {
        public let id: String
        public let label: String
        public init(id: String, label: String) { self.id = id; self.label = label }
    }

    public let agents: [Option]
    /// Recent project folders: id is the path, label the folder name.
    public let projects: [Option]

    public init(agents: [Option], projects: [Option]) {
        self.agents = agents
        self.projects = projects
    }
}

/// What the user asked to start.
public struct IslandLaunch: Equatable, Sendable {
    public let agentID: String
    public let projectPath: String
    public let worktree: Bool
    public let prompt: String
}
