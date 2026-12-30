import SwiftUI

/// The tabs of the open island (docs/ISLAND-V2.md).
public enum IslandTab: String, CaseIterable, Identifiable, Sendable {
    case home, agents, chat, music, calendar, clipboard, shelf, prompter, settings

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .home: "Home"
        case .agents: "Agents"
        case .chat: "Chat"
        case .music: "Music"
        case .calendar: "Calendar"
        case .clipboard: "Clipboard"
        case .shelf: "Shelf"
        case .prompter: "Prompter"
        case .settings: "Settings"
        }
    }

    public var symbol: String {
        switch self {
        case .home: "house.fill"
        case .agents: "sparkles"
        case .chat: "bubble.left.and.text.bubble.right"
        case .music: "play.fill"
        case .calendar: "calendar"
        case .clipboard: "list.clipboard"
        case .shelf: "tray.full"
        case .prompter: "text.line.first.and.arrowtriangle.forward"
        case .settings: "gearshape"
        }
    }

    /// Plan usage and New session sit beside the notch only where agents are the subject.
    public var showsAgentStrip: Bool { self == .agents || self == .home }

    /// Tabs the user can hide; Agents and Settings always stay.
    public var canHide: Bool { self != .agents && self != .settings }
}
