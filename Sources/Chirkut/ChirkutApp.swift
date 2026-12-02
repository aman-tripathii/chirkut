import AgentBridge
import AppKit
import NotchShell
import os
import SwiftUI

@main
struct ChirkutApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("Chirkut", systemImage: "bird.fill") {
            let claude = appDelegate.claudeCode
            Text(claude.statusText)
            if let error = claude.lastError {
                Text(error)
            }
            switch claude.status {
            case .installed:
                Button("Disconnect Claude Code") { claude.disconnect() }
                    .accessibilityIdentifier("menu-disconnect-claude-code")
            case .partial:
                Button("Update Claude Code connection") { claude.connect() }
                    .accessibilityIdentifier("menu-update-claude-code")
                Button("Disconnect Claude Code") { claude.disconnect() }
                    .accessibilityIdentifier("menu-disconnect-claude-code")
            case .notInstalled, .unreadable:
                Button("Connect Claude Code") { claude.connect() }
                    .accessibilityIdentifier("menu-connect-claude-code")
            }
            Divider()
            Button("Quit Chirkut") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
                .accessibilityIdentifier("menu-quit")
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    nonisolated private static let log = Logger(subsystem: "app.chirkut", category: "hooks")

    private let notch = NotchController()
    private let sessions = SessionStore()
    let claudeCode = ClaudeCodeConnection()
    private var pruneTask: Task<Void, Never>?

    /// Every event updates the session list. Until the approval cards land (roadmap 1.8) the answer
    /// is always "no decision", so agents keep showing their own prompts. Only the event type is
    /// logged: never tool input, paths or prompts.
    private lazy var hookServer = HookServer { [sessions] envelope in
        AppDelegate.log.debug("hook event \(envelope.hookEventName, privacy: .public)")
        await MainActor.run { sessions.apply(envelope) }
        return nil
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu-bar only: no Dock icon, no app switcher entry.
        NSApp.setActivationPolicy(.accessory)
        notch.start()
        claudeCode.refreshBinaryIfConnected()

        sessions.onChange = { [notch] items in notch.setItems(items) }
        pruneTask = Task { [sessions] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                sessions.prune()
            }
        }

        do {
            try hookServer.start()
        } catch {
            // Agents fall back to their own prompts when the socket is missing, so this degrades
            // gracefully. Surfacing it in the island comes with the attention work (roadmap 1.10).
            Self.log.error("hook server failed to start: \(String(describing: error), privacy: .public)")
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        pruneTask?.cancel()
        hookServer.stop()
        notch.stop()
    }
}
