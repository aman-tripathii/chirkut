import AgentBridge
import AppKit
import Assistant
import NotchShell
import SwiftUI

/// The Settings tab: general switches and the Claude Code connection, then providers and models.
struct IslandSettingsView: View {
    let app: AppDelegate

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GroupBox {
                    VStack(alignment: .leading, spacing: 8) {
                        connectionRow
                        Divider()
                        toggle("Sounds", key: AttentionPresenter.soundsKey)
                        toggle("Keyboard shortcuts (⌃⌥)", key: AppDelegate.shortcutsKey) { app.applyShortcuts() }
                        toggle("Answer questions in the notch", key: AppDelegate.answerQuestionsKey)
                    }
                    .padding(4)
                } label: {
                    Text("General").font(.headline)
                }
                SettingsView(settings: app.providers)
                    .padding(-20) // SettingsView carries its own padding for the old window
            }
            .padding(.vertical, 4)
        }
        .scrollIndicators(.never)
    }

    private var connectionRow: some View {
        let claude = app.claudeCode
        return HStack {
            Text(claude.statusText).font(.system(size: 12))
            Spacer()
            switch claude.status {
            case .installed:
                Button("Disconnect") { claude.disconnect() }
            case .partial:
                Button("Update") { claude.connect() }
            case .notInstalled, .unreadable:
                Button("Connect Claude Code") { claude.connect() }
            }
        }
        .accessibilityIdentifier("settings-claude-connection")
    }

    private func toggle(_ title: String, key: String, onChange: @escaping () -> Void = {}) -> some View {
        Toggle(title, isOn: Binding(
            get: { UserDefaults.standard.bool(forKey: key) },
            set: { UserDefaults.standard.set($0, forKey: key); onChange() }
        ))
        .font(.system(size: 12))
    }
}

/// Calendar comes next (EventKit, with the Calendar permission explained first).
struct CalendarPlaceholder: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "calendar").font(.system(size: 22)).foregroundStyle(.white.opacity(0.4))
            Text("Your upcoming events will show here.")
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
