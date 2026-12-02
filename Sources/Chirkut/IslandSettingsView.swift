import AppKit
import SwiftUI

/// The notch's Settings tab: only what you change on the go. Keys, models and customisation live
/// in the Settings window.
struct IslandSettingsView: View {
    let app: AppDelegate

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            AgentConnectionRow(connection: app.claudeCode)
            AgentConnectionRow(connection: app.codex)
            Divider().overlay(.white.opacity(0.1))
            QuickToggles(app: app)
            Spacer(minLength: 0)
            Button {
                app.openSettingsWindow()
            } label: {
                Label("All settings…", systemImage: "gearshape")
            }
            .accessibilityIdentifier("open-settings-window")
        }
        .font(.system(size: 12))
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
