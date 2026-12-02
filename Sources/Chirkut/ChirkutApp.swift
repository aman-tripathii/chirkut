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
            Toggle("Answer questions in the notch", isOn: Binding(
                get: { UserDefaults.standard.bool(forKey: AppDelegate.answerQuestionsKey) },
                set: { UserDefaults.standard.set($0, forKey: AppDelegate.answerQuestionsKey) }
            ))
            .help("Off: Claude's questions and plans appear in your terminal or editor, and the notch only tells you one is waiting.")
            .accessibilityIdentifier("menu-answer-questions")
            Toggle("Sounds", isOn: Binding(
                get: { appDelegate.attention.soundsEnabled },
                set: { appDelegate.attention.soundsEnabled = $0 }
            ))
            .accessibilityIdentifier("menu-sounds")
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
    /// Off by default: Claude Code waits for a PreToolUse hook before showing a question or plan,
    /// so holding it in the notch hides it from the terminal. Permissions are unaffected: Claude
    /// Code shows its own dialog alongside the card.
    nonisolated static let answerQuestionsKey = "prompts.answerQuestionsInNotch"

    private let notch = NotchController()
    private let sessions = SessionStore()
    lazy var attention = AttentionPresenter(notch: notch)
    private let approvals = ApprovalQueue()
    let claudeCode = ClaudeCodeConnection()
    private var pruneTask: Task<Void, Never>?

    /// Every event updates the session list and clears approval cards the session has moved past.
    /// Permission requests wait for a click on the island's card; anything else (timeout, "use
    /// terminal", the session moving on) is "no decision", so the agent shows its own dialog.
    /// Only the event type is logged: never tool input, paths or prompts.
    private lazy var hookServer = HookServer { [sessions, approvals] envelope in
        AppDelegate.log.debug("hook event \(envelope.hookEventName, privacy: .public)")
        await MainActor.run {
            sessions.apply(envelope)
            approvals.dismissResolved(by: envelope)
        }
        let isQuestionOrPlan = envelope.hookEventName == "PreToolUse"
            && ["AskUserQuestion", "ExitPlanMode"].contains(envelope.toolName ?? "")
        let asksUser = envelope.hookEventName == "PermissionRequest"
            || (isQuestionOrPlan && UserDefaults.standard.bool(forKey: AppDelegate.answerQuestionsKey))
        guard asksUser else { return nil }
        return await approvals.request(envelope)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu-bar only: no Dock icon, no app switcher entry.
        NSApp.setActivationPolicy(.accessory)
        notch.start()
        claudeCode.refreshBinaryIfConnected()

        sessions.onChange = { [notch, attention] items in
            let previous = notch.state.items
            notch.setItems(items)
            attention.update(from: previous, to: items)
        }
        sessions.onGaugesChange = { [notch] gauges in notch.setGauges(gauges) }
        notch.onItemTap = { [sessions] sessionID in
            AttentionPresenter.focus(sessions.origin(of: sessionID))
        }
        approvals.onChange = { [notch, approvals] in
            notch.setPrompts(approvals.pending.map(ApprovalPresenter.prompt))
        }
        notch.onPromptAction = { [approvals, sessions] promptID, actionID, selections in
            guard let id = UUID(uuidString: promptID),
                  let pending = approvals.pending.first(where: { $0.id == id }),
                  case .decide(let decision) = ApprovalPresenter.resolution(
                      for: actionID, selections: selections, pending: pending
                  )
            else { return }
            approvals.resolve(id, with: decision)
            if decision != nil { sessions.markApprovalAnswered(sessionID: pending.envelope.sessionID) }
        }
        // Every 10 s: cheap (one kill(pid, 0) per session) and makes a closed terminal's session
        // disappear quickly.
        pruneTask = Task { [sessions] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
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
