import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation

// Accessibility actions (docs/ASSISTANT-PLAN.md step D), after vercel-labs/agent-desktop's model
// (Apache-2.0; ideas only, written from scratch): look first (`ui_snapshot` lists interactive
// elements with refs), then act on a ref. Actions are headless: AX actions and attribute writes,
// no cursor movement. A ref is acted on only if exactly that element is found again; secure
// text fields are never listed, read or typed into. Every action is approved in the notch.

/// The app the user is working in. While they type in Chirkut's chat, Chirkut itself is in
/// front, so this remembers the last other app that was.
@MainActor
public enum TargetApp {
    private static var last: NSRunningApplication?
    private static var observer: NSObjectProtocol?

    /// Starts following app switches. Call once at launch.
    public static func start() {
        guard observer == nil else { return }
        remember(NSWorkspace.shared.frontmostApplication)
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { remember(app) }
        }
    }

    private static func remember(_ app: NSRunningApplication?) {
        guard let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        last = app
    }

    /// The front app, or the one the user left to talk to Chirkut.
    public static var current: NSRunningApplication? {
        let front = NSWorkspace.shared.frontmostApplication
        if let front, front.processIdentifier != ProcessInfo.processInfo.processIdentifier { return front }
        if let last, !last.isTerminated { return last }
        return front
    }

    /// An open app by name (case-insensitive), or the current one when no name is given.
    static func named(_ name: String?) throws -> NSRunningApplication {
        let wanted = (name ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        if wanted.isEmpty {
            guard let app = current else { throw ToolFailure("No app is in front.") }
            return app
        }
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        guard let app = apps.first(where: { $0.localizedName?.lowercased() == wanted }) else {
            throw ToolFailure("\(name ?? "") is not open. Open it first with open_app.")
        }
        return app
    }
}

/// Permission to read and press other apps' controls. Until macOS 27.2 this is the Accessibility list. macOS 27.3
/// split it: Accessibility is for assistive apps such as screen readers and cannot be added to by hand; everything
/// else, Chirkut included, is under System & App Protection Override, for all apps or for chosen ones.
@MainActor
public enum AccessibilityAccess {
    public enum Level: Equatable, Sendable { case none, someApps, allApps }

    /// The same address opens the right list on every version: macOS 27.3 kept it for the new one
    /// (Privacy_AccessibilityApps is the assistive apps' list).
    public nonisolated static let settingsAnchor = "Privacy_Accessibility"
    private static var guided = false
    /// Apps macOS was asked about since launch: one question each, not one per step.
    private static var asked: Set<String> = []

    /// On macOS 27.3 this is also true when only some apps are allowed; `level` tells the two apart.
    public static var isGranted: Bool { AXIsProcessTrusted() }

    public static var level: Level {
        guard AXIsProcessTrusted() else { return .none }
        guard let all = constant("kAXTrustedCheckTargetAllApplications") else { return .allApps }
        return trusted(for: all, prompt: false) ? .allApps : .someApps
    }

    public nonisolated static func hasSplitList(_ version: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> Bool {
        (version.majorVersion, version.minorVersion) >= (27, 3)
    }

    /// What System Settings calls the list Chirkut is in.
    public nonisolated static func listName(split: Bool = hasSplitList()) -> String {
        split ? "System & App Protection Override" : "Accessibility"
    }

    /// Shown while the permission is off. The second half is for an entry saved for a copy signed with another
    /// certificate: the list shows it as allowed and macOS still refuses (seen on 27.3, 2026-12-28).
    public nonisolated static func howToAllow(split: Bool = hasSplitList()) -> String {
        (split ? "Add Chirkut with + under \(listName(split: true)), then choose the apps it may use."
               : "Turn on Chirkut under \(listName(split: false)) (add it with + if it is not listed).")
            + " If it is already there, remove it with \u{2212} and add it again."
    }

    /// Asks macOS, which may show its own dialog, then opens the list too: macOS 27.3 can stay silent.
    public static func request() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        if AXIsProcessTrustedWithOptions(options) { return }
        openSettings()
    }

    public static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(settingsAnchor)") { NSWorkspace.shared.open(url) }
    }

    public static func require() throws {
        if AXIsProcessTrusted() { return }
        if !guided {
            guided = true
            openSettings()
        }
        throw ToolFailure("Chirkut needs permission to see and use other apps' controls. I opened System Settings, Privacy & Security, \(listName()). \(howToAllow()) Then ask again.")
    }

    /// For work in one app: with only some apps allowed, says which one is missing instead of finding an empty
    /// window, and has macOS ask about that app once.
    static func require(_ app: NSRunningApplication) throws {
        try require()
        guard let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier else { return }
        if trusted(for: id, prompt: false) { return }
        if asked.insert(id).inserted { _ = trusted(for: id, prompt: true) }
        throw ToolFailure(notAllowed(app.localizedName ?? id))
    }

    nonisolated static func notAllowed(_ name: String) -> String {
        "macOS does not let Chirkut use \(name) yet. In System Settings, Privacy & Security, \(listName(split: true)), open Chirkut and add \(name), then ask again."
    }

    /// Before macOS 27.3 there is no per-app answer, so the general one counts.
    private static func trusted(for target: String, prompt: Bool) -> Bool {
        guard let key = constant("kAXTrustedCheckOptionTargetBundleIdentifier") else { return AXIsProcessTrusted() }
        return AXIsProcessTrustedWithOptions([key: target, "AXTrustedCheckOptionPrompt": prompt] as CFDictionary)
    }

    /// A string constant new in macOS 27.3, looked up while running so Chirkut still builds with older SDKs.
    nonisolated static func constant(_ name: String) -> String? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { $0.assumingMemoryBound(to: CFString.self).pointee as String }
    }
}

/// Thin wrappers over the AX C API.
enum AX {
    /// Every call to an app gives up after this, so a hung app cannot hang the assistant.
    static let timeout: Float = 1.0

    static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        if let text = value as? String { return text }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    static func bool(_ element: AXUIElement, _ attribute: String) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return (value as? NSNumber)?.boolValue
    }

    static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    static func children(_ element: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success else { return [] }
        return value as? [AXUIElement] ?? []
    }

    static func actions(_ element: AXUIElement) -> [String] {
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success else { return [] }
        return names as? [String] ?? []
    }

    static func settable(_ element: AXUIElement, _ attribute: String) -> Bool {
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(element, attribute as CFString, &settable) == .success && settable.boolValue
    }

    /// The window the user is looking at in that app.
    /// The element's frame in global top-left points.
    static func frame(_ element: AXUIElement) -> CGRect? {
        var value: CFTypeRef?
        var rect = CGRect.zero
        guard AXUIElementCopyAttributeValue(element, "AXFrame" as CFString, &value) == .success, let value,
              CFGetTypeID(value) == AXValueGetTypeID(), AXValueGetValue(value as! AXValue, .cgRect, &rect) else { return nil }
        return rect
    }

    static func window(of pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        // Chromium and Electron build their tree only when asked.
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        return element(app, kAXFocusedWindowAttribute) ?? element(app, kAXMainWindowAttribute)
    }

    static func failure(_ error: AXError, doing action: String) -> ToolFailure {
        switch error {
        case .invalidUIElement: ToolFailure("The element is gone (the window changed). Take a new ui_snapshot.")
        case .cannotComplete: ToolFailure("The app did not answer in time while trying to \(action).")
        case .actionUnsupported, .attributeUnsupported: ToolFailure("That element does not support \(action).")
        case .apiDisabled: ToolFailure("macOS does not let Chirkut use that app. Allow it under Privacy & Security, \(AccessibilityAccess.listName()).")
        default: ToolFailure("Could not \(action) (accessibility error \(error.rawValue)).")
        }
    }
}

/// One walk of a window: every interactive element with its live handle.
@MainActor
struct UIWalk {
    static let maxDepth = 24, maxChildren = 150, maxNodes = 5000

    let identities: [UIIdentity]
    let elements: [AXUIElement]
    let values: [String?]
    let enabled: [Bool]
    /// Each element's frame, when `frames` was asked for (one more call per element).
    let frames: [CGRect?]

    init(window: AXUIElement, frames wantFrames: Bool = false) {
        var identities: [UIIdentity] = [], elements: [AXUIElement] = [], values: [String?] = [], enabled: [Bool] = [], frames: [CGRect?] = []
        var budget = Self.maxNodes
        func visit(_ element: AXUIElement, depth: Int) {
            guard depth <= Self.maxDepth, budget > 0 else { return }
            budget -= 1
            let role = AX.string(element, kAXRoleAttribute) ?? ""
            let subrole = AX.string(element, kAXSubroleAttribute) ?? ""
            if UIRoles.isSecure(role: role, subrole: subrole) { return }   // never a password field
            if UIRoles.interactive.contains(role) {
                identities.append(UIIdentity(role: role, subrole: subrole, label: Self.label(element, role: role),
                                             identifier: AX.string(element, "AXIdentifier") ?? ""))
                elements.append(element)
                values.append(Self.value(element, role: role))
                enabled.append(AX.bool(element, kAXEnabledAttribute) ?? true)
                if wantFrames { frames.append(AX.frame(element)) }
            }
            for child in AX.children(element).prefix(Self.maxChildren) { visit(child, depth: depth + 1) }
        }
        visit(window, depth: 0)
        self.identities = identities; self.elements = elements; self.values = values; self.enabled = enabled; self.frames = frames
    }

    /// The element's name: its title, description, placeholder or help, else its first child text.
    static func label(_ element: AXUIElement, role: String) -> String {
        for attribute in [kAXTitleAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute, kAXHelpAttribute] {
            if let text = AX.string(element, attribute)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                return String(text.prefix(80))
            }
        }
        if UIRoles.namedByChildren.contains(role), let text = childText(element, depth: 0) { return String(text.prefix(80)) }
        return ""
    }

    private static func childText(_ element: AXUIElement, depth: Int) -> String? {
        guard depth < 3 else { return nil }
        for child in AX.children(element).prefix(8) {
            if AX.string(child, kAXRoleAttribute) == "AXStaticText",
               let text = AX.string(child, kAXValueAttribute)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                return text
            }
            if let text = childText(child, depth: depth + 1) { return text }
        }
        return nil
    }

    /// Short texts the window shows that are not a control's name: a calculator's display, a total, a status line.
    /// The listing had only controls, so Gemma never saw Calculator's result and wrote down 61470 (2026-12-16).
    static func shownText(_ window: AXUIElement, besides labels: Set<String>, limit: Int = 8) -> [String] {
        var out: [String] = [], budget = 2000
        func visit(_ element: AXUIElement, depth: Int) {
            guard depth <= 16, budget > 0, out.count < limit else { return }
            budget -= 1
            let role = AX.string(element, kAXRoleAttribute) ?? ""
            if UIRoles.isSecure(role: role, subrole: AX.string(element, kAXSubroleAttribute) ?? "") { return }
            if role == "AXStaticText", let text = AX.string(element, kAXValueAttribute)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !text.isEmpty, text.count <= 60, !labels.contains(text), !out.contains(text) {
                out.append(text)
            }
            for child in AX.children(element).prefix(Self.maxChildren) { visit(child, depth: depth + 1) }
        }
        visit(window, depth: 0)
        return out
    }

    /// What the element holds, for the model to read (never used to find it again).
    static func value(_ element: AXUIElement, role: String) -> String? {
        // A row says when it is selected: Gemma typed the new name and pressed Rename with no row selected, 3 runs
        // in 3, with nothing in the listing to show that none was (2026-12-16).
        if role == "AXRow" { return AX.bool(element, kAXSelectedAttribute) == true ? "selected" : nil }
        guard ["AXTextField", "AXTextArea", "AXComboBox", "AXCheckBox", "AXRadioButton", "AXSlider", "AXPopUpButton", "AXIncrementor"].contains(role),
              let text = AX.string(element, kAXValueAttribute) else { return nil }
        if role == "AXCheckBox" || role == "AXRadioButton" { return text == "1" ? "on" : "off" }
        return text
    }
}

/// The latest snapshot. Refs from any earlier one are refused.
@MainActor
final class UISnapshotStore {
    struct Snapshot {
        let id: String
        let pid: pid_t
        let appName: String
        let entries: [UIEntry]
        var window: CGRect? = nil
    }

    private(set) var current: Snapshot?

    func save(pid: pid_t, appName: String, entries: [UIEntry], window: CGRect? = nil) -> Snapshot {
        let alphabet = Array("abcdefghjkmnpqrstuvwxyz23456789")
        let id = "s" + String((0..<3).map { _ in alphabet.randomElement()! })
        let snapshot = Snapshot(id: id, pid: pid, appName: appName, entries: entries, window: window)
        current = snapshot
        return snapshot
    }

    /// The entry a ref names, or why it cannot be used.
    /// `refresh`: on a bad ref, take a fresh snapshot and list it in the failure. Only a real action may: describing a
    /// step must never snapshot, or it invalidates the refs the model was just given (every click of a job failed as
    /// "from an older snapshot" because the job view described earlier clicks each step, 2026-12-17).
    func entry(_ text: String?, refresh: Bool = true) -> Result<(Snapshot, UIEntry), ToolFailure> {
        // A made-up ref ("name:recipient", "Suite Desk:to", Gemma 2026-12-16) or an old one: the answer brings a fresh
        // snapshot along, so the next try has real refs instead of giving up and asking the user for one.
        let fresh = { refresh ? self.freshListing() : "" }
        guard let text, let ref = UIRef(text) else { return .failure(ToolFailure("That is not a ref; refs look like s7k2:e3." + fresh())) }
        guard let current, current.id == ref.snapshot else {
            return .failure(ToolFailure("\(ref.text) is from an older snapshot." + fresh()))
        }
        guard ref.index <= current.entries.count else { return .failure(ToolFailure("\(ref.text) is not in the snapshot.")) }
        return .success((current, current.entries[ref.index - 1]))
    }

    /// The close or minimize button already asked about, so a second click on it goes through.
    private var warned: String?

    /// The first click on a window's close or minimize button is refused once, naming the control listed just before it.
    /// macOS lists these buttons after the window's own controls, so a click one line too low on the last of them
    /// (Submit, Save Amount, Rename) closed the window, and the job ended with "the app is not open"
    /// (11 of 360 bench runs, 2026-12-22 to 24). Asked again, it is meant.
    func windowButtonWarning(_ snapshot: Snapshot, _ entry: UIEntry) -> String? {
        let hides = switch entry.identity.subrole {
        case "AXCloseButton": "closes"
        case "AXMinimizeButton": "minimizes"
        default: ""
        }
        guard !hides.isEmpty, let index = snapshot.entries.firstIndex(where: { $0.identity == entry.identity && $0.occurrence == entry.occurrence }) else { return nil }
        let ref = UIRef(snapshot: snapshot.id, index: index + 1).text
        guard warned != ref else { return nil }
        warned = ref
        var text = "Not clicked: \(ref) is the window's \(entry.kind), which \(hides) the whole \(snapshot.appName) window."
        let own = snapshot.entries[..<index].lastIndex { !["AXCloseButton", "AXMinimizeButton", "AXZoomButton", "AXFullScreenButton"].contains($0.identity.subrole) }
        if let own {
            let meant = snapshot.entries[own]
            text += " If you meant the \(meant.kind)\(meant.identity.label.isEmpty ? "" : " \u{201C}\(meant.identity.label)\u{201D}"), its ref is \(UIRef(snapshot: snapshot.id, index: own + 1).text)."
        }
        return text + " Only if the user asked for the window to go away, click \(ref) again."
    }

    /// The window of the app last looked at, or the one in front, listed now with new refs.
    private func freshListing() -> String {
        let (pid, name): (pid_t?, String) = current.map { ($0.pid, $0.appName) } ?? (TargetApp.current?.processIdentifier, TargetApp.current?.localizedName ?? "the app")
        guard let pid, AccessibilityAccess.isGranted, let lines = try? UISnapshotTool.listing(pid: pid, name: name, store: self) else {
            return " Take a ui_snapshot first and use its refs."
        }
        return " Here is the window now; use these refs:\n" + lines
    }

    /// Finds the element again in the live window, strictly.
    func live(_ text: String?) throws -> (Snapshot, UIEntry, AXUIElement) {
        let (snapshot, entry) = try entry(text).get()
        guard let app = NSRunningApplication(processIdentifier: snapshot.pid), !app.isTerminated else {
            throw ToolFailure("\(snapshot.appName) has quit.")
        }
        try AccessibilityAccess.require(app)
        guard let window = AX.window(of: snapshot.pid) else { throw ToolFailure("\(snapshot.appName) has no window open.") }
        let walk = UIWalk(window: window)
        switch UIMatching.resolve(entry, in: walk.identities) {
        case .found(let index):
            let element = walk.elements[index]
            AXUIElementSetMessagingTimeout(element, AX.timeout)
            return (snapshot, entry, element)
        case .stale:
            throw ToolFailure("That \(entry.kind) is no longer on screen. Take a new ui_snapshot.")
        case .changed:
            throw ToolFailure("The window changed, so which \(entry.kind) that was is unclear. Take a new ui_snapshot.")
        }
    }

    /// Where the element is now (global top-left points), read live, else where the snapshot saw it. For the
    /// pointer and the overlay (Phases 2 and 3), which need a place, not just a ref.
    func frame(_ text: String?) -> CGRect? {
        guard case .success(let (_, entry)) = entry(text) else { return nil }
        if let (_, _, element) = try? live(text), let now = AX.frame(element) { return now }
        return entry.frame
    }

    /// "the button "Send" in Mail", for approval cards.
    func describe(_ text: String?) -> String {
        guard case .success(let (snapshot, entry)) = entry(text, refresh: false) else { return "an element (\(text ?? "no ref"))" }
        let label = entry.identity.label.isEmpty ? "" : " \u{201C}\(entry.identity.label)\u{201D}"
        return "the \(entry.kind)\(label) in \(snapshot.appName)"
    }
}

extension UIWalk {
    /// Kind, label and value of each control, for UIDiff.
    var seen: [UIDiff.Seen] {
        identities.indices.map { UIDiff.Seen(kind: UIRoles.name(role: identities[$0].role, subrole: identities[$0].subrole), label: identities[$0].label, value: values[$0]) }
    }

    /// The window's controls a moment after an action, described against `before`; nil when nothing visible changed.
    @MainActor
    static func change(in pid: pid_t, since before: [UIDiff.Seen]) async -> String? {
        try? await Task.sleep(for: .milliseconds(250))
        guard let window = AX.window(of: pid) else { return "The window closed." }
        return UIDiff.describe(before: before, after: UIWalk(window: window).seen)
    }
}

public enum UITools {
    /// For the eyes bench: milliseconds for one snapshot walk of the app's window without and with frames
    /// (best of `tries`), the controls found, and how many of them are off screen.
    @MainActor
    public static func measureWalk(pid: pid_t, tries: Int = 10) -> (plain: Double, framed: Double, controls: Int, offScreen: Int)? {
        guard let window = AX.window(of: pid) else { return nil }
        func best(_ frames: Bool) -> (Double, UIWalk) {
            var fastest = Double.infinity, last = UIWalk(window: window, frames: frames)
            for _ in 0..<tries {
                let began = Date()
                last = UIWalk(window: window, frames: frames)
                fastest = min(fastest, Date().timeIntervalSince(began) * 1000)
            }
            return (fastest, last)
        }
        let (plain, _) = best(false), (framed, walk) = best(true)
        let windowFrame = AX.frame(window)
        return (plain, framed, walk.identities.count, walk.frames.filter { UIMatching.isOffScreen($0, in: windowFrame) }.count)
    }

    @MainActor
    /// With `vision`, also look_at_window and click_at (VisionTools.swift).
    public static func all(log: AssistantUndoLog, vision: Bool = false) -> [AgentTool] {
        let store = UISnapshotStore(), seen = VisionStore()
        return [UISnapshotTool(store: store), UIClickTool(store: store, log: log),
                UITypeTool(store: store, log: log), UIKeysTool(log: log), MenuListTool(), MenuChooseTool(log: log), ClickTextTool(log: log),
                DragTool(store: store, log: log), HoverTool(store: store)]
            + (vision ? [LookTool(store: seen), ClickAtTool(store: seen)] : [])
    }
}

@MainActor
final class UISnapshotTool: AgentTool {
    let spec = ToolSpec(name: "ui_snapshot",
                        description: "Lists the buttons, fields, checkboxes, menus, rows and links in an app's front window, each with a ref (like s7k2:e3) for ui_click and ui_type. Refs work until the next snapshot. Values shown are for reading only.",
                        parameters: [ToolParameter("app", .string, "An open app's name; leave out for the app the user is in", required: false)])
    let store: UISnapshotStore
    static let maxListed = 200
    init(store: UISnapshotStore) { self.store = store }

    func run(_ arguments: [String: Any]) async throws -> String {
        try AccessibilityAccess.require()
        let app = try TargetApp.named(arguments["app"] as? String)
        try AccessibilityAccess.require(app)
        return try Self.listing(pid: app.processIdentifier, name: app.localizedName ?? "the app", store: store)
    }

    /// A fresh snapshot saved in the store, as the lines the model reads. Synchronous: Accessibility reads are.
    static func listing(pid: pid_t, name: String, store: UISnapshotStore) throws -> String {
        guard let window = AX.window(of: pid) else { throw ToolFailure("\(name) has no window open.") }
        let walk = UIWalk(window: window, frames: true)
        let entries = UIMatching.entries(walk.identities, values: walk.values, enabled: walk.enabled, frames: walk.frames)
        let windowFrame = AX.frame(window)
        let snapshot = store.save(pid: pid, appName: name, entries: entries, window: windowFrame)
        let title = AX.string(window, kAXTitleAttribute).flatMap { $0.isEmpty ? nil : " \u{201C}\($0)\u{201D}" } ?? ""
        var lines = ["Snapshot \(snapshot.id) of \(name), window\(title): \(entries.count) controls."]
        for (index, entry) in entries.prefix(Self.maxListed).enumerated() {
            var line = "\(snapshot.id):e\(index + 1) \(entry.kind)"
            if !entry.identity.label.isEmpty { line += " \u{201C}\(entry.identity.label)\u{201D}" }
            if let value = entry.value, !value.isEmpty, value != entry.identity.label { line += " = \u{201C}\(UIDiff.shown(value))\u{201D}" }
            if !entry.enabled { line += " (disabled)" }
            // Positions stay out of the text (about 15 characters a line); only what cannot be seen is said.
            if UIMatching.isOffScreen(entry.frame, in: windowFrame) { line += " (off screen)" }
            lines.append(line)
        }
        if entries.count > Self.maxListed { lines.append("(\(entries.count - Self.maxListed) more not listed)") }
        let shown = UIWalk.shownText(window, besides: Set(entries.map(\.identity.label)))
        if !shown.isEmpty { lines.append("Text shown: " + shown.map { "\u{201C}\($0)\u{201D}" }.joined(separator: ", ")) }
        // Gemma looked at the first tab, did not find the Files list, and asked the user (2026-12-15).
        if entries.contains(where: { $0.kind == "tab" }) {
            lines.append("Only the open tab's controls are listed. To reach controls on another tab, click that tab, then take a new ui_snapshot.")
        }
        return lines.joined(separator: "\n")
    }
}

@MainActor
final class UIClickTool: AgentTool {
    /// After a click that changed nothing: what such a click usually lacked. "It should be done now" followed the
    /// bare "Nothing visible changed" in every failed rename run (2026-12-16).
    /// Rows and none selected, after a click that did nothing: the likely reason, said outright. With only the general
    /// hint, Gemma clicked Rename again and again with no row selected (5 of 8 runs, 2026-12-16).
    nonisolated static func noneSelected(_ seen: [UIDiff.Seen]) -> String {
        let rows = seen.filter { $0.kind == "row" }
        guard !rows.isEmpty, !rows.contains(where: { $0.value == "selected" }) else { return "" }
        let names = rows.prefix(6).map { "\u{201C}\($0.label)\u{201D}" }.joined(separator: ", ")
        return " No row is selected (rows: \(names)): click the row it is for first, then click this again."
    }

    /// After a button was pressed (the app accepted the press) and nothing visible changed: usually it worked. Every
    /// "Save Amount", "Submit", "Save Draft" and "Star" click of a 90-run bench (42 of 42) got "probably did not
    /// work… click again", though those buttons save without changing the window; Gemma pressed again after 4 and
    /// told the user the save failed after 4 more. Replayed with this text, the snapshots taken right after fell
    /// from 15 to 8 of 48 (2026-12-18). A button with rows and none selected keeps the other text and its hint.
    nonisolated static let pressedNoChange = "Nothing visible changed in the window. For a button that saves, sends or submits that is normal: it was pressed, do not press it again. If it was meant to open or change something on screen, it needs something first (a row or item selected, a field filled)."

    /// A tab that was already open when it was clicked: 58 of the 59 tab clicks that changed nothing in the same bench.
    nonisolated static let alreadyOpen = "That tab was already open, so nothing changed. Its controls are the ones in the newest snapshot; do not click it again."

    /// What to say after a click that changed nothing visible. `wasOn`: the control was listed as "on" before the click.
    nonisolated static func noChangeText(kind: String, pressed: Bool, rowHint: String, wasOn: Bool = false) -> String {
        if kind == "tab", wasOn { return alreadyOpen }
        return (kind == "button" && pressed && rowHint.isEmpty ? pressedNoChange : nothingChanged) + rowHint
    }

    nonisolated static let nothingChanged = "Nothing visible changed in the window, so it probably did not work. If it needs something first (a row or item selected, a field filled), do that, then click again."

    let spec = ToolSpec(name: "ui_click", description: "Clicks an element from ui_snapshot by its ref (presses a button, toggles a checkbox, selects a row or tab).",
                        parameters: [ToolParameter("ref", .string, "The ref from ui_snapshot")], effect: .action)
    let store: UISnapshotStore
    let log: AssistantUndoLog
    let poster: InputPoster
    init(store: UISnapshotStore, log: AssistantUndoLog, poster: InputPoster = ArbitratedPoster()) { self.store = store; self.log = log; self.poster = poster }

    func precheck(_ arguments: [String: Any]) -> String? {
        switch store.entry(arguments["ref"] as? String) {
        case .failure(let failure): failure.message
        case .success(let (snapshot, entry)): store.windowButtonWarning(snapshot, entry)
        }
    }

    func summary(_ arguments: [String: Any]) -> String { "Click \(store.describe(arguments["ref"] as? String))" }

    /// A fresh snapshot of the window, listing the controls that were not there before with their refs.
    static func refs(newSince before: [UIDiff.Seen], pid: pid_t, appName: String, store: UISnapshotStore) -> String? {
        guard let window = AX.window(of: pid) else { return nil }
        let walk = UIWalk(window: window, frames: true)
        let entries = UIMatching.entries(walk.identities, values: walk.values, enabled: walk.enabled, frames: walk.frames)
        let snapshot = store.save(pid: pid, appName: appName, entries: entries, window: AX.frame(window))
        let old = Set(before.map { $0.kind + "|" + $0.label })
        let fresh = entries.enumerated().filter { !old.contains($0.element.kind + "|" + $0.element.identity.label) }.prefix(15)
        guard !fresh.isEmpty else { return nil }
        let lines = fresh.map { index, entry in
            "\(snapshot.id):e\(index + 1) \(entry.kind)" + (entry.identity.label.isEmpty ? "" : " \u{201C}\(entry.identity.label)\u{201D}")
                + (entry.value.map { $0.isEmpty || $0 == entry.identity.label ? "" : " = \u{201C}\(UIDiff.shown($0))\u{201D}" } ?? "")
        }
        return "Now showing, with refs from snapshot \(snapshot.id) (earlier refs no longer work):\n" + lines.joined(separator: "\n")
    }

    /// "“Save Draft”", or the kind when it has no name: for the overlay's label.
    static func named(_ entry: UIEntry) -> String {
        entry.identity.label.isEmpty ? "the \(entry.kind)" : "\u{201C}\(entry.identity.label.prefix(40))\u{201D}"
    }

    /// Whether Accessibility offers any way to click it; when not, a real pointer click is the fallback.
    static func pressable(_ element: AXUIElement) -> Bool {
        !Set(AX.actions(element)).isDisjoint(with: [kAXPressAction, kAXConfirmAction, kAXPickAction]) || AX.settable(element, kAXSelectedAttribute)
    }

    func run(_ arguments: [String: Any]) async throws -> String {
        try AccessibilityAccess.require()
        // Not posted input, but still acting in the person's app: it yields the same way.
        try InputArbiter.shared.mayPost()
        let (snapshot, entry, element) = try store.live(arguments["ref"] as? String)
        guard AX.bool(element, kAXEnabledAttribute) ?? true else { throw ToolFailure("That \(entry.kind) is disabled; nothing was clicked.") }
        let before = AX.window(of: snapshot.pid).map { UIWalk(window: $0).seen } ?? []
        try await ActionStage.preview(AX.frame(element), "Click " + Self.named(entry))
        let how: String
        let pressed = Self.pressable(element)
        if pressed {
            how = try Self.click(element)
        } else if let frame = AX.frame(element), frame.width >= 2, frame.height >= 2 {
            // A custom control with no press action: a tagged pointer click on it, after checking nothing covers it.
            let point = try await Pointer.click(frame, pid: snapshot.pid, expected: element, poster: poster)
            how = "pointer at \(Int(point.x)), \(Int(point.y))"
        } else {
            throw ToolFailure("That \(entry.kind) can be neither pressed nor located on screen; nothing was clicked.")
        }
        log.record("clicked \(store.describe(arguments["ref"] as? String))", undo: nil)
        let change = await UIWalk.change(in: snapshot.pid, since: before)
        // No change after a press the app accepted is not a failure (Save often shows nothing): unknown, no shrug.
        ActionStage.done(change != nil ? true : pressed ? nil : false)
        let clicked = "Clicked the \(entry.kind)\(entry.identity.label.isEmpty ? "" : " \u{201C}\(entry.identity.label)\u{201D}") in \(snapshot.appName) (\(how)). "
        guard let change else {
            let rowHint = AX.window(of: snapshot.pid).map { Self.noneSelected(UIWalk(window: $0).seen) } ?? ""
            let wasOn = before.contains { $0.kind == entry.kind && $0.label == entry.identity.label && $0.value == "on" }
            return clicked + Self.noChangeText(kind: entry.kind, pressed: pressed, rowHint: rowHint, wasOn: wasOn)
        }
        // New controls appeared (a tab opened): a fresh snapshot now, with their refs, so the next step needs no extra
        // call and no guessed ref ("text field “Name”" was used as a ref, 2026-12-16).
        if change.contains("Now showing:"), let fresh = Self.refs(newSince: before, pid: snapshot.pid, appName: snapshot.appName, store: store) {
            return clicked + change.components(separatedBy: " Now showing:").first! .replacingOccurrences(of: "Now showing:", with: "") + "\n" + fresh
        }
        return clicked + change + " Take a new ui_snapshot for refs."
    }

    /// agent-desktop's ladder without the pointer: press, confirm, pick, then select.
    static func click(_ element: AXUIElement) throws -> String {
        let available = AX.actions(element)
        var lastError: AXError = .actionUnsupported
        for action in [kAXPressAction, kAXConfirmAction, kAXPickAction] where available.contains(action) {
            let result = AXUIElementPerformAction(element, action as CFString)
            if result == .success { return action }
            lastError = result
            if result == .invalidUIElement || result == .cannotComplete { break }
        }
        if lastError != .invalidUIElement, lastError != .cannotComplete, AX.settable(element, kAXSelectedAttribute) {
            let result = AXUIElementSetAttributeValue(element, kAXSelectedAttribute as CFString, kCFBooleanTrue)
            if result == .success { return "selected" }
            lastError = result
        }
        throw AX.failure(lastError, doing: "click it")
    }
}

@MainActor
final class UITypeTool: AgentTool {
    let spec = ToolSpec(name: "ui_type", description: "Types text into a text field from ui_snapshot by its ref. By default inserts at the cursor; replace=true replaces the whole field. Never works on password fields.",
                        parameters: [ToolParameter("ref", .string, "The text field's ref"),
                                     ToolParameter("text", .string, "The text to type"),
                                     ToolParameter("replace", .boolean, "Replace the field's text instead of inserting", required: false)],
                        effect: .action)
    let store: UISnapshotStore
    let log: AssistantUndoLog
    let poster: InputPoster
    init(store: UISnapshotStore, log: AssistantUndoLog, poster: InputPoster = ArbitratedPoster()) { self.store = store; self.log = log; self.poster = poster }

    func precheck(_ arguments: [String: Any]) -> String? {
        switch store.entry(arguments["ref"] as? String) {
        case .failure(let failure): return failure.message
        case .success(let (_, entry)):
            return UIRoles.textRoles.contains(entry.identity.role) ? nil : "That is a \(entry.kind), not a text field."
        }
    }

    func summary(_ arguments: [String: Any]) -> String {
        let role = if case .success(let (_, entry)) = store.entry(arguments["ref"] as? String, refresh: false) { entry.identity.role } else { "" }
        let text = Self.lines(arguments["text"] as? String ?? "", role: role).prefix(200)
        let verb = (arguments["replace"] as? Bool) == true ? "Replace the text of" : "Type into"
        return "\(verb) \(store.describe(arguments["ref"] as? String)): \u{201C}\(text)\u{201D}"
    }

    /// "\\nbuy bread" with a backslash and an n, as Gemma sometimes writes a line break, as a real one. Only in a text area,
    /// and only when no other backslash or a drive letter says it is a path or code.
    nonisolated static func lines(_ text: String, role: String) -> String {
        guard role == kAXTextAreaRole, text.contains("\\n"), !text.replacingOccurrences(of: "\\n", with: "").contains("\\"),
              text.range(of: #"[A-Za-z]:\\"#, options: .regularExpression) == nil else { return text }
        return text.replacingOccurrences(of: "\\n", with: "\n")
    }

    /// What the field holds after typing, so the next step does not guess; with a word when inserted text ran into the
    /// text before it ("call the plumberbuy bread").
    nonisolated static func holds(_ value: String?, typed: String, inserted: Bool, isArea: Bool) -> String {
        guard let value, !value.isEmpty else { return "" }
        let shown = value.count <= 240 ? value : "\(value.prefix(120)) \u{2026} \(value.suffix(120))"
        var out = " The field now holds: \u{201C}\(shown)\u{201D}."
        if inserted, isArea, let first = typed.first, !first.isWhitespace, let range = value.range(of: typed, options: .backwards),
           range.lowerBound > value.startIndex, !value[value.index(before: range.lowerBound)].isWhitespace {
            out += " It joined the words before it. If it belongs on a line of its own, type the whole text again with replace=true."
        }
        return out
    }

    /// Text the field already held when it was to be inserted, refused once; asked again, it is meant.
    private var refused: String?

    func run(_ arguments: [String: Any]) async throws -> String {
        try AccessibilityAccess.require()
        let ref = arguments["ref"] as? String
        var text = arguments["text"] as? String ?? ""
        let replace = (arguments["replace"] as? Bool) == true
        try InputArbiter.shared.mayPost()
        let (snapshot, entry, element) = try store.live(ref)
        let role = AX.string(element, kAXRoleAttribute) ?? ""
        let subrole = AX.string(element, kAXSubroleAttribute) ?? ""
        guard !UIRoles.isSecure(role: role, subrole: subrole) else { throw ToolFailure("Chirkut never types into password fields.") }
        guard UIRoles.textRoles.contains(role) else { throw ToolFailure("That is not a text field.") }

        text = Self.lines(text, role: role)
        let before = AX.string(element, kAXValueAttribute)
        let wanted = text.trimmingCharacters(in: .whitespacesAndNewlines), key = "\(snapshot.pid)|\(entry.identity.label)|\(wanted)"
        if !replace, wanted.count >= 4, let before, before.contains(wanted), refused != key {
            refused = key
            return "Nothing typed: the \(entry.kind) already holds \u{201C}\(UIDiff.shown(wanted, limit: 80))\u{201D}." + Self.holds(before, typed: text, inserted: false, isArea: false)
                + " If that part is done, go on with the next one. Only if it must be there twice, type it again."
        }
        try await ActionStage.preview(AX.frame(element), "Type into " + UIClickTool.named(entry))
        let result: AXError
        if replace {
            result = AXUIElementSetAttributeValue(element, kAXValueAttribute as CFString, text as CFString)
        } else {
            AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            result = AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFString)
        }
        func confirmed() -> Bool { AX.string(element, kAXValueAttribute).map { replace ? $0 == text : $0.contains(text) } ?? false }
        var landed = result == .success && confirmed()
        var how = "set through Accessibility"
        // Web views and custom fields refuse the value or ignore it: then real typing, tagged as Chirkut's.
        if !landed, result != .invalidUIElement, result != .cannotComplete {
            AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            if replace { try poster.post(.key(CGKeyCode(kVK_ANSI_A), flags: .maskCommand), to: .process(snapshot.pid)) }
            how = try await Typing.type(text, into: snapshot.pid, poster: poster)
            try await Task.sleep(for: .milliseconds(150))
            landed = confirmed()
            // An app without a working ⌘V (no Edit menu, a field that ignores paste): the slow way, as keys.
            if !landed, how == "pasted" {
                try poster.post(.text(text), to: .process(snapshot.pid))
                try await Task.sleep(for: .milliseconds(300))
                how = "typed as keys after the paste did not land"
                landed = confirmed()
            }
        } else if result != .success {
            throw AX.failure(result, doing: "type into it")
        }

        if let before {
            log.record("typed into \(store.describe(ref))") { [store] in
                let (_, _, live) = try store.live(ref)
                let result = AXUIElementSetAttributeValue(live, kAXValueAttribute as CFString, before as CFString)
                guard result == .success else { throw AX.failure(result, doing: "restore the text") }
            }
        } else {
            log.record("typed into \(store.describe(ref))", undo: nil)
        }
        let label = entry.identity.label.isEmpty ? "" : " \u{201C}\(entry.identity.label)\u{201D}"
        ActionStage.done(nil)
        return "Typed \(text.count) characters into the \(entry.kind)\(label) in \(snapshot.appName) (\(how))"
            + (landed ? "." + Self.holds(AX.string(element, kAXValueAttribute), typed: text, inserted: !replace, isArea: role == kAXTextAreaRole)
                      : "; the field did not confirm the text, check with a new ui_snapshot.")
    }
}

@MainActor
final class UIKeysTool: AgentTool {
    let spec = ToolSpec(name: "ui_press_keys", description: "Presses a key or shortcut in an app, e.g. return, esc, tab, cmd+s, cmd+shift+n, or types a run of digits and symbols into an app with no text field, e.g. 1234*5= in Calculator. Brings that app to the front first. Quitting, logging out and force-quit shortcuts are refused.",
                        parameters: [ToolParameter("keys", .string, "The key or shortcut, like cmd+s, or digits and symbols, like 1234*5="),
                                     // Required: left out, digits meant for Calculator went to Suite Desk in front (2026-12-16).
                                     ToolParameter("app", .string, "The open app to press them in, like Calculator")],
                        effect: .action)
    let log: AssistantUndoLog
    /// Tagged as Chirkut's, so the person's own typing can always be told apart.
    let poster: InputPoster
    init(log: AssistantUndoLog, poster: InputPoster = ArbitratedPoster()) { self.log = log; self.poster = poster }

    /// Digits and arithmetic, typed one character at a time: how a calculator or keypad takes input. Gemma tried
    /// ui_type into Calculator's buttons and clicked its keys out of order, 3 runs in 3 (2026-12-16).
    /// After typing: what the window now shows, so the result is read, not guessed.
    static func shown(in pid: pid_t) -> String {
        guard let window = AX.window(of: pid) else { return "" }
        let walk = UIWalk(window: window)
        let shown = UIWalk.shownText(window, besides: Set(walk.identities.map(\.label)))
        return shown.isEmpty ? "" : " The window now shows: " + shown.map { "\u{201C}\($0)\u{201D}" }.joined(separator: ", ") + "."
    }

    nonisolated static func keypad(_ keys: String) -> String? {
        let text = keys.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\u{00D7}", with: "*").replacingOccurrences(of: "\u{00F7}", with: "/")
        guard (2...40).contains(text.count), KeyCombo(text) == nil || text.allSatisfy(\.isNumber),
              text.allSatisfy({ "0123456789.+-*/=%() ".contains($0) }), text.contains(where: \.isNumber) else { return nil }
        return text
    }

    func precheck(_ arguments: [String: Any]) -> String? {
        if let keys = arguments["keys"] as? String, Self.keypad(keys) != nil {
            // Digits typed into whatever is in front went to Suite Desk instead of Calculator, 8 runs in 8 (2026-12-16).
            guard let app = arguments["app"] as? String, !app.trimmingCharacters(in: .whitespaces).isEmpty else {
                return "Say which app to type \(keys) into, with app, like app: Calculator."
            }
            do { _ = try TargetApp.named(arguments["app"] as? String) } catch { return (error as? ToolFailure)?.message }
            return nil
        }
        guard let combo = KeyCombo(arguments["keys"] as? String ?? "") else {
            return "Unknown keys. Use names like return, esc, tab, space, delete, up, f5, with cmd, ctrl, alt, shift joined by +."
        }
        if combo.isBlocked { return "\(combo.symbol) quits, logs out or force-quits, so Chirkut never presses it." }
        do { _ = try TargetApp.named(arguments["app"] as? String) } catch { return (error as? ToolFailure)?.message }
        return nil
    }

    func summary(_ arguments: [String: Any]) -> String {
        if let typed = Self.keypad(arguments["keys"] as? String ?? "") {
            return "Type \(typed) in " + ((try? TargetApp.named(arguments["app"] as? String))?.localizedName ?? "the front app")
        }
        let keys = KeyCombo(arguments["keys"] as? String ?? "")?.symbol ?? (arguments["keys"] as? String ?? "")
        let app = (try? TargetApp.named(arguments["app"] as? String))?.localizedName ?? "the front app"
        return "Press \(keys) in \(app)"
    }

    func run(_ arguments: [String: Any]) async throws -> String {
        try AccessibilityAccess.require()
        let typed = Self.keypad(arguments["keys"] as? String ?? "")
        let combo = KeyCombo(arguments["keys"] as? String ?? "")
        guard typed != nil || combo.map({ !$0.isBlocked }) == true else { throw ToolFailure("Those keys are not allowed.") }
        let app = try TargetApp.named(arguments["app"] as? String)
        try AccessibilityAccess.require(app)
        if NSWorkspace.shared.frontmostApplication != app {
            NSApp.yieldActivation(to: app)
            app.activate()
            try await Task.sleep(for: .milliseconds(250))
        }
        if let typed {
            for character in typed where character != " " {
                // "=" as a typed character left Calculator showing "1,234, × 5"; Return gives the result.
                if character == "=", let enter = KeyCombo("return") { try poster.post(.key(enter.keyCode, flags: enter.flags), to: .process(app.processIdentifier)) }
                else { try poster.post(.text(String(character)), to: .process(app.processIdentifier)) }
                try await Task.sleep(for: .milliseconds(40))
            }
            log.record("typed \(typed) in \(app.localizedName ?? "an app")", undo: nil)
            try await Task.sleep(for: .milliseconds(250))
            return "Typed \(typed) in \(app.localizedName ?? "the app")." + Self.shown(in: app.processIdentifier)
        }
        guard let combo else { throw ToolFailure("Those keys are not allowed.") }
        try poster.post(.key(combo.keyCode, flags: combo.flags), to: .process(app.processIdentifier))
        log.record("pressed \(combo.symbol) in \(app.localizedName ?? "an app")", undo: nil)
        return "Pressed \(combo.symbol) in \(app.localizedName ?? "the app")."
    }
}
