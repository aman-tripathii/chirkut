import AppKit
import ApplicationServices
import Assistant

/// Development only (CHIRKUT_AX_PROBE=1): writes how macOS's notification banners look in the
/// Accessibility tree to ~/Library/Application Support/Chirkut/ax-probe.txt, for the message
/// reply research (docs/research/message-reply.md). Text is replaced by its length unless it
/// contains the probe's own marker, so real messages are never written down.
@MainActor
enum NotificationProbe {
    static let marker = "ChirkutProbe"

    static func run() {
        var out = "trusted: \(AXIsProcessTrusted())\nlevel: \(AccessibilityAccess.level)\n"
        let candidates = NSWorkspace.shared.runningApplications.filter {
            let id = $0.bundleIdentifier ?? ""
            return id.contains("notificationcenter") || id.contains("usernoted") || $0.localizedName == "Notification Center"
        }
        out += "processes: " + candidates.map { "\($0.bundleIdentifier ?? "?") pid \($0.processIdentifier)" }.joined(separator: ", ") + "\n"
        for app in candidates {
            out += "\n== \(app.bundleIdentifier ?? "?")\n"
            dump(AXUIElementCreateApplication(app.processIdentifier), depth: 0, into: &out)
        }
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Chirkut")
        try? out.write(to: folder.appendingPathComponent("ax-probe.txt"), atomically: true, encoding: .utf8)
    }

    private static func dump(_ element: AXUIElement, depth: Int, into out: inout String) {
        guard depth < 14 else { return }
        func string(_ attribute: String) -> String? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
            return value as? String
        }
        func safe(_ text: String?) -> String {
            guard let text, !text.isEmpty else { return "" }
            return text.contains(marker) ? "\"\(text)\"" : "<\(text.count) chars>"
        }
        var actions: CFArray?
        AXUIElementCopyActionNames(element, &actions)
        let names = (actions as? [String]) ?? []
        let role = string(kAXRoleAttribute) ?? "?"
        let line = [role, string(kAXSubroleAttribute) ?? "", "id=\(string(kAXIdentifierAttribute) ?? "")",
                    "title=\(safe(string(kAXTitleAttribute)))", "desc=\(safe(string(kAXDescriptionAttribute)))",
                    "value=\(safe(string(kAXValueAttribute)))", "actions=\(names.joined(separator: ","))"]
        out += String(repeating: "  ", count: depth) + line.joined(separator: " ") + "\n"
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children) == .success,
              let list = children as? [AXUIElement] else { return }
        for child in list.prefix(40) { dump(child, depth: depth + 1, into: &out) }
    }
}
