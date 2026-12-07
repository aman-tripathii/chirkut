import AgentBridge
import CalendarKit
import NotchShell
import SwiftUI

/// The "Get started" pane: opened on first launch, always reachable from the sidebar. A short
/// checklist whose rows turn green from live state, not from clicks.
struct OnboardingView: View {
    let app: AppDelegate
    private let detector = AgentDetector()

    static let completedKey = "onboarding.completed"
    /// Set the first time the pane opens by itself, so it never opens by itself again.
    static let shownKey = "onboarding.shownOnce"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 18) {
            if let image = CharacterPose.waving.image { CharacterCard(image: image, size: 110) }
            Text("Chirkut lives in your notch. Move the pointer onto it to open the island: your coding agents, chat, music and calendar are tabs inside. When an agent needs you, the island opens by itself.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            step(1, "Connect your coding agents", done: anyAgentReady) {
                VStack(alignment: .leading, spacing: 8) {
                    agentRow(app.claudeCode)
                    agentRow(app.codex)
                    Text("Chirkut adds its hooks to each agent's settings and keeps a backup. If Chirkut is not running, the agents simply ask in the terminal as before.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            step(2, "Optional: calendar and music", done: app.calendar.access == .granted) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(calendarText).font(.callout)
                        Spacer()
                        if app.calendar.access == .notDetermined {
                            Button("Allow Calendar") { app.calendar.requestAccess() }
                                .accessibilityIdentifier("onboarding-calendar")
                        }
                    }
                    Text("Music and Spotify need no setup. macOS asks once to let Chirkut control them, the first time something plays.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            step(3, "See it work", done: false) {
                HStack {
                    Text("Opens the island with a sample notice.").font(.callout)
                    Spacer()
                    Button("Show me") { app.showOnboardingSample() }
                        .accessibilityIdentifier("onboarding-show-me")
                }
            }

            HStack {
                Spacer()
                Button("Done") {
                    UserDefaults.standard.set(true, forKey: Self.completedKey)
                    app.closeSettingsWindow()
                }
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("onboarding-done")
            }
        }
    }

    private var anyAgentReady: Bool {
        app.claudeCode.isConnected || (app.codex.isConnected && !app.codex.needsCodexTrust)
    }

    private var calendarText: String {
        switch app.calendar.access {
        case .granted: "Calendar: allowed"
        case .notDetermined: "Calendar: shows events and meeting reminders"
        case .denied: "Calendar: off (turn on in System Settings, Privacy, Calendars)"
        case .unavailable: "Calendar: needs the packaged app"
        }
    }

    @ViewBuilder
    private func agentRow(_ connection: AgentConnection) -> some View {
        if detector.isInstalled(connection.agent) || connection.isConnected {
            VStack(alignment: .leading, spacing: 4) {
                AgentConnectionRow(connection: connection)
                if connection.needsCodexTrust {
                    Text("Then in Codex: Settings, Hooks, User config, Trust all.")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
        } else {
            Text("\(connection.agent.displayName): not found on this Mac").font(.callout).foregroundStyle(.secondary)
        }
    }

    private func step<Content: View>(_ number: Int, _ title: String, done: Bool,
                                     @ViewBuilder content: () -> Content) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: done ? "checkmark.circle.fill" : "\(number).circle")
                        .foregroundStyle(done ? .green : .secondary)
                        .font(.system(size: 16))
                    Text(title).font(.headline)
                }
                content()
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
