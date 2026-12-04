import AppKit
import ApplicationServices

/// A notification banner macOS is showing (or keeps in Notification Center), read through
/// Accessibility. Layout verified on macOS 27.3 (docs/research/message-reply.md): an
/// `AXNotificationCenterBanner` group whose description is "App, title, subtitle, body" and whose
/// children carry the identifiers `title`, `subtitle` and `body`.
///
/// The text is held in memory only to show it in the island. It is never written to disk,
/// logged, or sent anywhere.
public struct SystemBanner: Equatable, Sendable, Identifiable {
    public let id: String
    public let app: String
    public let title: String
    public let subtitle: String
    public let body: String
    /// The banner's own actions ("Show Details", "Close", and "Reply" for apps that offer it).
    public let actions: [String]

    public init(id: String, app: String, title: String, subtitle: String, body: String, actions: [String]) {
        self.id = id; self.app = app; self.title = title; self.subtitle = subtitle; self.body = body; self.actions = actions
    }

    /// The name of the banner's reply action, when it has one.
    public var replyAction: String? { actions.first { $0.localizedCaseInsensitiveContains("reply") } }

    /// Builds a banner from what Accessibility reports. The app is the description's first item;
    /// nil when there is no id or nothing to show.
    public static func make(id: String?, description: String?, fields: [String: String], actions: [String]) -> SystemBanner? {
        guard let id, !id.isEmpty else { return nil }
        let title = fields["title"] ?? ""
        let body = fields["body"] ?? ""
        guard !title.isEmpty || !body.isEmpty else { return nil }
        var app = description?.components(separatedBy: ", ").first?.trimmingCharacters(in: .whitespaces) ?? ""
        if app == title || app.isEmpty { app = "" }
        return SystemBanner(id: id, app: app, title: title, subtitle: fields["subtitle"] ?? "", body: body, actions: actions)
    }

    /// AX action names arrive either plain ("AXPress") or as a multi-line "Name:Show Details
    /// Target:… Selector:…" record for custom actions. Returns the readable name.
    public static func actionName(_ raw: String) -> String {
        guard raw.hasPrefix("Name:") else { return raw }
        let firstLine = raw.split(whereSeparator: \.isNewline).first.map(String.init) ?? raw
        return String(firstLine.dropFirst("Name:".count))
    }
}

/// Which banners the island mirrors.
public enum BannerFilter: String, Codable, CaseIterable, Identifiable, Sendable {
    case off
    /// Messages, WhatsApp, Telegram, Signal, Slack, Discord.
    case messages
    case all
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .off: "Off"
        case .messages: "Messaging apps"
        case .all: "All apps"
        }
    }
    /// For tight spots (the notch's quick settings).
    public var shortTitle: String {
        switch self {
        case .off: "Off"
        case .messages: "Chat apps"
        case .all: "All apps"
        }
    }

    static let messagingApps: Set<String> = ["Messages", "WhatsApp", "Telegram", "Signal", "Slack", "Discord", "Microsoft Teams"]

    public func allows(_ banner: SystemBanner) -> Bool {
        switch self {
        case .off: false
        case .all: banner.app != "Chirkut"
        case .messages: Self.messagingApps.contains(banner.app)
        }
    }
}

/// Watches Notification Center for new banners while the setting is on: one Accessibility read of
/// its small window tree a second. Banners already on screen when it starts are not reported.
@MainActor
public final class SystemBannerWatcher {
    public var onBanner: ((SystemBanner) -> Void)?
    private var task: Task<Void, Never>?
    private var seen: Set<String> = []
    private var elements: [String: AXUIElement] = [:]

    public init() {}

    public var isRunning: Bool { task != nil }

    public func start() {
        guard task == nil else { return }
        seen = Set(scan().map(\.banner.id))
        task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                self?.poll()
            }
        }
    }

    public func stop() {
        task?.cancel()
        task = nil
        seen = []
        elements = [:]
    }

    /// Opens what the banner is about (the conversation), like clicking it.
    public func open(_ banner: SystemBanner) {
        if let element = elements[banner.id], AXUIElementPerformAction(element, kAXPressAction as CFString) == .success { return }
        NSWorkspace.shared.runningApplications.first { $0.localizedName == banner.app }?.activate()
    }

    /// Presses the banner's own Reply, so macOS shows its reply field. Chirkut types nothing.
    @discardableResult
    public func reply(_ banner: SystemBanner) -> Bool {
        guard let element = elements[banner.id], let name = banner.replyAction else { return false }
        return perform(named: name, on: element)
    }

    /// Closes macOS's banner too.
    public func close(_ banner: SystemBanner) {
        guard let element = elements[banner.id] else { return }
        perform(named: "Close", on: element)
        elements[banner.id] = nil
    }

    private func poll() {
        guard AXIsProcessTrusted() else { return }
        for found in scan() where !seen.contains(found.banner.id) {
            seen.insert(found.banner.id)
            elements[found.banner.id] = found.element
            onBanner?(found.banner)
        }
        if seen.count > 500 { seen = Set(seen.suffix(200)) }
        if elements.count > 20 { elements = [:] }
    }

    private func perform(named name: String, on element: AXUIElement) -> Bool {
        var names: CFArray?
        AXUIElementCopyActionNames(element, &names)
        guard let raw = (names as? [String])?.first(where: { SystemBanner.actionName($0) == name }) else { return false }
        return AXUIElementPerformAction(element, raw as CFString) == .success
    }

    private func scan() -> [(banner: SystemBanner, element: AXUIElement)] {
        guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.apple.notificationcenterui" })
        else { return [] }
        var out: [(SystemBanner, AXUIElement)] = []
        collect(AXUIElementCreateApplication(app.processIdentifier), depth: 0, into: &out)
        return out
    }

    private func collect(_ element: AXUIElement, depth: Int, into out: inout [(SystemBanner, AXUIElement)]) {
        guard depth < 8 else { return }
        let role = string(element, kAXRoleAttribute)
        // Skip the menu bar (its menus are large and never hold banners).
        if role == kAXMenuBarRole { return }
        if string(element, kAXSubroleAttribute) == "AXNotificationCenterBanner" {
            var fields: [String: String] = [:]
            for child in children(element) {
                if let key = string(child, kAXIdentifierAttribute), let value = string(child, kAXValueAttribute) {
                    fields[key] = value
                }
            }
            var names: CFArray?
            AXUIElementCopyActionNames(element, &names)
            let actions = ((names as? [String]) ?? []).map(SystemBanner.actionName)
            if let banner = SystemBanner.make(id: string(element, kAXIdentifierAttribute),
                                              description: string(element, kAXDescriptionAttribute),
                                              fields: fields, actions: actions) {
                out.append((banner, element))
            }
            return
        }
        for child in children(element).prefix(40) { collect(child, depth: depth + 1, into: &out) }
    }

    private func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private func children(_ element: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success else { return [] }
        return value as? [AXUIElement] ?? []
    }
}
