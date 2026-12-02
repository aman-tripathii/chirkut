import AgentBridge
import Foundation
import Observation

/// Whether Chirkut's hooks are installed in Claude Code, and the actions to change that.
@MainActor
@Observable
final class ClaudeCodeConnection {
    private(set) var status: HookInstaller.Status = .notInstalled
    private(set) var lastError: String?

    private let installer = HookInstaller()
    private let binaryURL = HookInstaller.defaultBinaryURL()

    init() {
        refresh()
    }

    var isConnected: Bool {
        if case .installed = status { return true }
        return false
    }

    var statusText: String {
        switch status {
        case .installed: "Claude Code: connected"
        case .notInstalled: "Claude Code: not connected"
        case .partial: "Claude Code: partly connected"
        case .unreadable: "Claude Code: settings unreadable"
        }
    }

    func refresh() {
        status = installer.status()
    }

    /// Copies the hook binary to its stable location, then adds Chirkut's hooks to
    /// `~/.claude/settings.json` (backed up first).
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
