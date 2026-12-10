import AppKit
import ServiceManagement
import SwiftUI

/// Settings › General: start Chirkut when you log in, through macOS's own login items
/// (SMAppService.mainApp, public since macOS 13). Nothing is installed besides that entry; turning
/// it off removes it. macOS may ask you to approve it in System Settings › General › Login Items.
enum LaunchAtLogin {
    @MainActor
    static func set(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSSound.beep()
        }
    }
}
