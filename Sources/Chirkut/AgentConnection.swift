import AppKit
import AgentBridge
import Foundation
import Observation

/// Whether Chirkut's hooks are installed in one agent (Claude Code or Codex), and the actions to
/// change that.
@MainActor
@Observable
final class AgentConnection {
    let agent: AgentKind
    private(set) var status: HookInstaller.Status = .notInstalled
    private(set) var lastError: String?
    /// Codex only: whether Codex will actually run the hooks (the user trusts them in Codex).
    private(set) var codexTrust: CodexHookTrust.Status?
    /// Called after every refresh, so the app can react to trust arriving.
    @ObservationIgnored var onRefresh: (() -> Void)?

    private let installer: HookInstaller
    private let binaryURL = HookInstaller.defaultBinaryURL()

    init(agent: AgentKind) {
        self.agent = agent
        installer = agent == .codex ? HookInstaller.codex() : HookInstaller()
        refresh()
    }

    var isConnected: Bool {
        if case .installed = status { return true }
        return false
    }

    /// Installed but Codex will not run the hooks until the user trusts them.
    var needsCodexTrust: Bool {
        guard isConnected, let codexTrust else { return false }
        if case .needsReview = codexTrust { return true }
        return false
    }

    /// Codex's desktop app (installed as ChatGPT.app, bundle id verified on this Mac).
    static let codexBundleID = "com.openai.codex"

    /// Opens Codex so the user can trust the hooks (Settings > Hooks > Trust all).
    func openCodex() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.codexBundleID) {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    var statusText: String {
        let name = agent.displayName
        if needsCodexTrust { return "\(name): trust the hooks in Codex" }
        return switch status {
        case .installed: "\(name): connected"
        case .notInstalled: "\(name): not connected"
        case .partial: "\(name): partly connected"
        case .unreadable: "\(name): settings unreadable"
        }
    }

    func refresh() {
        status = installer.status()
        if agent == .codex {
            let codexHome = installer.settingsURL.deletingLastPathComponent()
            codexTrust = CodexHookTrust.status(hooksURL: installer.settingsURL,
                                               configURL: codexHome.appendingPathComponent("config.toml"))
        }
        onRefresh?()
    }

    /// Copies the hook binary to its stable location, then adds Chirkut's hooks to the agent's
    /// file (`~/.claude/settings.json` or `~/.codex/hooks.json`), backed up first.
    func connect() {
        do {
            try refreshBinary()
            try installer.install(hookCommand: HookInstaller.command(for: binaryURL))
            lastError = nil
        } catch {
            lastError = String(describing: error)
        }
        refresh()
    }

    /// Removes Chirkut's hooks and nothing else (backed up first). The binary stays; with no app
    /// running it fails open, so leftover copies are harmless.
    func disconnect() {
        do {
            try installer.uninstall()
            lastError = nil
        } catch {
            lastError = String(describing: error)
        }
        refresh()
    }

    /// When connected, keep the installed hook binary in step with this build.
    func refreshBinaryIfConnected() {
        guard isConnected else { return }
        try? refreshBinary()
    }

    private func refreshBinary() throws {
        guard let executable = Bundle.main.executableURL else {
            throw HookInstaller.InstallerError.io("cannot locate the app executable")
        }
        let built = executable.deletingLastPathComponent().appendingPathComponent("chirkut-hook")
        try HookInstaller.installBinary(from: built, to: binaryURL)
    }
}
