import AppKit
import ApplicationServices
import Assistant
import os

/// Reads the text selected in the front app, through Accessibility (which Chirkut already has for
/// the talk key). Nothing is copied: the clipboard and the app are left as they were.
@MainActor
enum SelectionReader {
    /// What was tried, for `log show --predicate 'subsystem == "app.chirkut"'`. Never the text.
    private static let log = Logger(subsystem: "app.chirkut", category: "selection")

    /// The front app's selected text, or nil when there is none or the app does not say.
    static func read() async -> Selection? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            log.info("no other app in front")
            return nil
        }
        let name = app.localizedName ?? app.bundleIdentifier ?? "?"
        let element = AXUIElementCreateApplication(app.processIdentifier)
        if let text = selectedText(in: element, app: name) { return Selection(text: text, app: app.localizedName) }
        // Chrome and Electron apps (VS Code, Slack, Claude...) describe their web content only once
        // asked to. Asking is harmless and lasts while the app runs; they need a moment to build it.
        let manual = AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        let enhanced = AXUIElementSetAttributeValue(element, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        log.info("\(name, privacy: .public): nothing yet; asked for web content (manual \(manual.rawValue), enhanced \(enhanced.rawValue))")
        try? await Task.sleep(for: .milliseconds(250))
        let text = selectedText(in: element, app: name)
        if text == nil { log.info("\(name, privacy: .public): no selection found") }
        return text.flatMap { Selection(text: $0, app: app.localizedName) }
    }

    private static func selectedText(in app: AXUIElement, app name: String) -> String? {
        var tried: [String] = []
        for (label, focused) in [("app", focusedElement(of: app)), ("system", focusedElement(of: AXUIElementCreateSystemWide()))] {
            guard let focused else { tried.append("\(label): no focus"); continue }
            if let text = string(focused, kAXSelectedTextAttribute) { return found(text, "\(label) selected text", name) }
            if let text = fromRange(focused) { return found(text, "\(label) range", name) }
            if let text = fromTextMarkers(focused) { return found(text, "\(label) web markers", name) }
            tried.append("\(label): \(role(of: focused))")
        }
        log.info("\(name, privacy: .public): \(tried.joined(separator: ", "), privacy: .public)")
        return nil
    }

    private static func found(_ text: String, _ how: String, _ name: String) -> String {
        log.info("\(name, privacy: .public): \(how, privacy: .public), \(text.count) characters")
        return text
    }

    private static func focusedElement(of element: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXFocusedUIElementAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let text = value as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }

    /// Text fields that report a selected range but no selected text: cut it from the value.
    private static func fromRange(_ element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range), range.length > 0 else { return nil }
        var piece: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, kAXStringForRangeParameterizedAttribute as CFString, value, &piece) == .success,
              let text = piece as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }

    /// Web pages (Safari, Chrome): the selection as text markers, then the string between them.
    private static func fromTextMarkers(_ element: AXUIElement) -> String? {
        var range: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, "AXSelectedTextMarkerRange" as CFString, &range) == .success, let range else { return nil }
        var piece: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, "AXStringForTextMarkerRange" as CFString, range, &piece) == .success,
              let text = piece as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }

    private static func role(of element: AXUIElement) -> String {
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &value)
        return value as? String ?? "unknown role"
    }
}
