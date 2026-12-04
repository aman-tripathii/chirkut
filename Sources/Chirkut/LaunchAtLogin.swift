import AppKit
import ServiceManagement
import SwiftUI

/// Settings › General: start Chirkut when you log in, through macOS's own login items
/// (SMAppService.mainApp, public since macOS 13). Nothing is installed besides that entry; turning
/// it off removes it. macOS may ask you to approve it in System Settings › General › Login Items.
struct LaunchAtLoginRow: View {
    @MainActor
    private var status: SMAppService.Status { SMAppService.mainApp.status }

    var body: some View {
        // Re-read every 2 s: approving in System Settings does not notify the app.
        TimelineView(.periodic(from: .now, by: 2)) { _ in
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Open Chirkut when you log in", isOn: Binding(
                    get: { status == .enabled || status == .requiresApproval },
                    set: { Self.set($0) }
                ))
                .accessibilityIdentifier("launch-at-login")
                if status == .requiresApproval {
                    HStack(spacing: 6) {
                        Text("macOS needs your approval in Login Items.").font(.caption).foregroundStyle(.orange)
                        Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                            .controlSize(.small)
                    }
                }
                if Bundle.main.bundleURL.pathExtension != "app" {
                    Text("Only the packaged app can open at login.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    @MainActor
    static func set(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSSound.beep()
        }
    }
}
