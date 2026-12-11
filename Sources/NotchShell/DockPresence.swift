import Foundation

/// Settings › General › "Show in Dock". Off, Chirkut is a menu-bar app that appears in the Dock
/// only while its Settings window is open; on, it stays in the Dock and ⌘-Tab like any app.
public enum DockPresence {
    public static let key = "app.showInDock"

    /// Whether Chirkut should be a regular app (Dock icon, ⌘-Tab) right now.
    public static func isRegular(showInDock: Bool, settingsOpen: Bool) -> Bool {
        showInDock || settingsOpen
    }
}
