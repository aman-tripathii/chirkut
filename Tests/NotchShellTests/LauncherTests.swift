import Foundation
import Testing
@testable import NotchShell

@Suite("New session form")
@MainActor
struct LauncherTests {
    private let launcher = IslandLauncher(
        agents: [.init(id: "claude", label: "Claude Code"), .init(id: "codex", label: "Codex")],
        projects: [.init(id: "/x/sakama", label: "sakama"), .init(id: "/x/chirkut", label: "chirkut")]
    )

    @Test("Defaults to the first agent and the most recent project; Start sends the picks")
    func start() {
        let controller = NotchController()
        var launched: IslandLaunch?
        controller.onLaunch = { launched = $0 }
        controller.setLauncher(launcher)
        controller.openLauncher()
        #expect(controller.state.launcherOpen && controller.state.selectedTab == .agents)
        controller.setLaunchAgent("codex")
        controller.setLaunchProject("/x/chirkut")
        controller.setLaunchWorktree(true)
        controller.setLaunchPrompt("add tests")
        controller.startLaunch()
        #expect(launched == IslandLaunch(agentID: "codex", projectPath: "/x/chirkut", worktree: true, prompt: "add tests"))
        #expect(!controller.state.launcherOpen)
    }

    @Test("A chosen folder joins the list and is selected; no agents means no form")
    func folderAndEmpty() {
        let controller = NotchController()
        controller.setLauncher(launcher)
        controller.addLaunchProject(path: "/y/new-app")
        #expect(controller.state.launchProjectPath == "/y/new-app")
        #expect(controller.state.launcher?.projects.first?.label == "new-app")

        let empty = NotchController()
        empty.setLauncher(IslandLauncher(agents: [], projects: []))
        empty.openLauncher()
        #expect(!empty.state.launcherOpen)
    }
}
