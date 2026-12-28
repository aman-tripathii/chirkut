import AppKit
import ApplicationServices
import Foundation

/// An app's menu bar through Accessibility: what it offers, and choosing an item without moving the pointer.
/// The window snapshot does not include the menu bar, so a model asked to "choose Archive All from the Desk
/// menu" could not see it (the task suite's desk-menu task, 0 of 3 brains, 2026-12-15).
enum MenuBar {
    struct Item: Equatable {
        let path: [String]
        let enabled: Bool
        let shortcut: String
    }

    /// Never offered or chosen: these end the session or the app, and Chirkut does not do that.
    static let refused = ["quit", "log out", "shut down", "restart", "force quit", "sleep", "lock screen", "empty trash", "erase"]

    static func isRefused(_ title: String) -> Bool {
        let lower = title.lowercased()
        return refused.contains { lower.hasPrefix($0) }
    }

    /// The menu bar's items, two levels deep (a menu and its items, and one level of submenu), the Apple menu left out.
    static func items(of pid: pid_t, limit: Int = 250) -> [Item] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, AX.timeout)
        guard let bar = AX.element(app, kAXMenuBarAttribute) else { return [] }
        var out: [Item] = []
        func walk(_ menu: AXUIElement, path: [String], depth: Int) {
            for item in AX.children(menu) where out.count < limit {
                let title = AX.string(item, kAXTitleAttribute)?.trimmingCharacters(in: .whitespaces) ?? ""
                guard !title.isEmpty, !isRefused(title) else { continue }
                let submenu = AX.children(item).first { AX.string($0, kAXRoleAttribute) == kAXMenuRole }
                if let submenu, depth < 2 {
                    walk(submenu, path: path + [title], depth: depth + 1)
                } else {
                    out.append(Item(path: path + [title], enabled: AX.bool(item, kAXEnabledAttribute) ?? true, shortcut: shortcut(item)))
                }
            }
        }
        for (index, top) in AX.children(bar).enumerated() where index > 0 {   // 0 is the Apple menu
            let title = AX.string(top, kAXTitleAttribute) ?? ""
            guard !title.isEmpty, let menu = AX.children(top).first else { continue }
            walk(menu, path: [title], depth: 1)
        }
        return out
    }

    /// "⇧⌘A" from the item's command character and modifiers, as the menu shows it.
    static func shortcut(_ item: AXUIElement) -> String {
        guard let key = AX.string(item, "AXMenuItemCmdChar"), !key.isEmpty else { return "" }
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(item, "AXMenuItemCmdModifiers" as CFString, &value)
        let modifiers = (value as? Int) ?? 0
        return glyphs(modifiers: modifiers) + key.uppercased()
    }

    /// AXMenuItemCmdModifiers: bit 0 shift, 1 option, 2 control, 3 no command.
    static func glyphs(modifiers: Int) -> String {
        var out = ""
        if modifiers & 4 != 0 { out += "⌃" }
        if modifiers & 2 != 0 { out += "⌥" }
        if modifiers & 1 != 0 { out += "⇧" }
        if modifiers & 8 == 0 { out += "⌘" }
        return out
    }

    /// The live item at this path (titles compared without case), or why not.
    static func find(_ path: [String], in pid: pid_t) throws -> AXUIElement {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, AX.timeout)
        guard let bar = AX.element(app, kAXMenuBarAttribute) else { throw ToolFailure("That app has no menu bar Chirkut can read.") }
        var level = AX.children(bar)
        var found: AXUIElement?
        for (depth, wanted) in path.enumerated() {
            guard let match = level.first(where: { (AX.string($0, kAXTitleAttribute) ?? "").caseInsensitiveCompare(wanted) == .orderedSame }) else {
                let have = level.compactMap { AX.string($0, kAXTitleAttribute) }.filter { !$0.isEmpty }.prefix(30).joined(separator: ", ")
                throw ToolFailure("No \u{201C}\(wanted)\u{201D} there. \(depth == 0 ? "Menus" : "Items"): \(have).")
            }
            found = match
            if depth < path.count - 1 {
                let menu = AX.children(match).first { AX.string($0, kAXRoleAttribute) == kAXMenuRole } ?? AX.children(match).first
                level = menu.map(AX.children) ?? []
            }
        }
        guard let found else { throw ToolFailure("Name a menu and an item, like Edit > Copy.") }
        return found
    }

    static func path(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == ">" || $0 == "›" || $0 == "→" }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

@MainActor
final class MenuListTool: AgentTool {
    let spec = ToolSpec(name: "ui_menus",
                        description: "Lists an app's menu bar commands (menu > item, with shortcuts). Use for commands that are not buttons in the window, like Archive All in a menu.",
                        parameters: [ToolParameter("app", .string, "An open app's name; leave out for the app the user is in", required: false)])

    func run(_ arguments: [String: Any]) async throws -> String {
        try AccessibilityAccess.require()
        let app = try TargetApp.named(arguments["app"] as? String)
        try AccessibilityAccess.require(app)
        let items = MenuBar.items(of: app.processIdentifier)
        guard !items.isEmpty else { throw ToolFailure("\(app.localizedName ?? "That app") shows no menu items Chirkut can read.") }
        return "Menu commands of \(app.localizedName ?? "the app") (choose one with ui_menu_choose and its path):\n"
            + items.map { item in
                item.path.joined(separator: " > ") + (item.shortcut.isEmpty ? "" : "  \(item.shortcut)") + (item.enabled ? "" : " (disabled)")
            }.joined(separator: "\n")
    }
}

@MainActor
final class MenuChooseTool: AgentTool {
    let spec = ToolSpec(name: "ui_menu_choose",
                        description: "Chooses a menu bar command in an app, by its path from ui_menus, like Desk > Archive All. The pointer does not move.",
                        parameters: [ToolParameter("path", .string, "Menu and item joined by >, like File > Export as PDF"),
                                     ToolParameter("app", .string, "An open app's name; leave out for the app the user is in", required: false)],
                        effect: .action)
    let log: AssistantUndoLog
    init(log: AssistantUndoLog) { self.log = log }

    func precheck(_ arguments: [String: Any]) -> String? {
        let path = MenuBar.path(arguments["path"] as? String ?? "")
        if path.count < 2 { return "Give the menu and the item, like Edit > Copy (see ui_menus)." }
        if let last = path.last, MenuBar.isRefused(last) { return "Chirkut never chooses \u{201C}\(last)\u{201D}." }
        do { _ = try TargetApp.named(arguments["app"] as? String) } catch { return (error as? ToolFailure)?.message }
        return nil
    }

    func summary(_ arguments: [String: Any]) -> String {
        let app = (try? TargetApp.named(arguments["app"] as? String))?.localizedName ?? "the front app"
        return "Choose \(MenuBar.path(arguments["path"] as? String ?? "").joined(separator: " > ")) in \(app)"
    }

    func run(_ arguments: [String: Any]) async throws -> String {
        try AccessibilityAccess.require()
        try InputArbiter.shared.mayPost()
        let path = MenuBar.path(arguments["path"] as? String ?? "")
        guard path.count >= 2, let last = path.last, !MenuBar.isRefused(last) else { throw ToolFailure("Give the menu and the item, like Edit > Copy.") }
        let app = try TargetApp.named(arguments["app"] as? String)
        try AccessibilityAccess.require(app)
        let item = try MenuBar.find(path, in: app.processIdentifier)
        let before = AX.window(of: app.processIdentifier).map { UIWalk(window: $0).seen } ?? []
        guard AX.bool(item, kAXEnabledAttribute) ?? true else { throw ToolFailure("\(path.joined(separator: " > ")) is disabled right now; nothing was chosen.") }
        let result = AXUIElementPerformAction(item, kAXPressAction as CFString)
        guard result == .success else { throw AX.failure(result, doing: "choose that menu item") }
        log.record("chose \(path.joined(separator: " > ")) in \(app.localizedName ?? "an app")", undo: nil)
        let change = await UIWalk.change(in: app.processIdentifier, since: before)
        return "Chose \(path.joined(separator: " > ")) in \(app.localizedName ?? "the app"). " + (change.map { $0 + " Take a ui_snapshot for refs." } ?? "Nothing visible changed in the window.")
    }
}
