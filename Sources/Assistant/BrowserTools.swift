import Foundation

// Browser tools (docs/ASSISTANT-PLAN.md step F). The Chirkut extension takes page snapshots in
// the same shape as step D: interactive elements with refs scoped to one snapshot, found again
// only by role and name (never value or position), lookalikes by order only while their count is
// unchanged. Password, card-number and one-time-code fields are never listed, read or typed
// into (the extension skips them). Clicks and typing are approved in the notch.

/// Sends one request to the browser extension and returns the result as JSON.
public typealias BrowserCall = @MainActor (_ method: String, _ params: [String: any Sendable]) async throws -> Data

public enum BrowserTools {
    @MainActor
    public static func all(call: @escaping BrowserCall, log: AssistantUndoLog) -> [AgentTool] {
        let store = BrowserSnapshotStore()
        return [BrowserTabsTool(call: call), BrowserSnapshotTool(call: call, store: store),
                BrowserReadTool(call: call), BrowserClickTool(call: call, store: store, log: log),
                BrowserTypeTool(call: call, store: store, log: log)]
    }

    static func decode(_ data: Data) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ToolFailure("The browser sent an unexpected reply.")
        }
        return object
    }

    static func host(_ url: String) -> String { URL(string: url)?.host() ?? url }
}

/// The latest page snapshot.
@MainActor
final class BrowserSnapshotStore {
    struct Snapshot {
        let id: String
        let tabID: Int
        let url: String
        let entries: [UIEntry]
    }

    static let textRoles: Set<String> = ["textbox", "searchbox", "combobox"]

    private(set) var current: Snapshot?

    func save(tabID: Int, url: String, entries: [UIEntry]) -> Snapshot {
        let alphabet = Array("abcdefghjkmnpqrstuvwxyz23456789")
        var id: String
        repeat { id = "w" + String((0..<3).map { _ in alphabet.randomElement()! }) } while id == current?.id
        let snapshot = Snapshot(id: id, tabID: tabID, url: url, entries: entries)
        current = snapshot
        return snapshot
    }

    func entry(_ text: String?) -> Result<(Snapshot, UIEntry), ToolFailure> {
        guard let text, let ref = UIRef(text) else { return .failure(ToolFailure("That is not a ref; use one like w7k2:e3 from browser_snapshot.")) }
        guard let current, current.id == ref.snapshot else {
            return .failure(ToolFailure("\(ref.text) is from an older snapshot. Take a new browser_snapshot and use its refs."))
        }
        guard ref.index <= current.entries.count else { return .failure(ToolFailure("\(ref.text) is not in the snapshot.")) }
        return .success((current, current.entries[ref.index - 1]))
    }

    func describe(_ text: String?) -> String {
        guard case .success(let (snapshot, entry)) = entry(text) else { return "an element (\(text ?? "no ref"))" }
        let label = entry.identity.label.isEmpty ? "" : " \u{201C}\(entry.identity.label)\u{201D}"
        return "the \(entry.identity.role)\(label) on \(BrowserTools.host(snapshot.url))"
    }

    /// What the page needs to find the element again.
    static func target(_ snapshot: Snapshot, _ entry: UIEntry) -> [String: any Sendable] {
        ["tabId": snapshot.tabID, "url": snapshot.url,
         "target": ["role": entry.identity.role, "name": entry.identity.label, "identifier": entry.identity.identifier,
                    "occurrence": entry.occurrence, "total": entry.total] as [String: any Sendable]]
    }
}

@MainActor
final class BrowserTabsTool: AgentTool {
    let spec = ToolSpec(name: "browser_tabs", description: "The tabs open in the browser's front window (title, address, tab id).")
    let call: BrowserCall
    init(call: @escaping BrowserCall) { self.call = call }

    func run(_ arguments: [String: Any]) async throws -> String {
        let object = try BrowserTools.decode(try await call("tabs", [:]))
        let tabs = object["tabs"] as? [[String: Any]] ?? []
        let lines = tabs.map { tab in
            let marker = (tab["active"] as? Bool) == true ? "[front] " : ""
            return "\(marker)\(tab["title"] as? String ?? "") \u{2014} \(tab["url"] as? String ?? "") (tab \(tab["id"] as? Int ?? 0))"
        }
        return lines.isEmpty ? "No tabs." : "\(object["browser"] as? String ?? "Browser") tabs:\n" + lines.joined(separator: "\n")
    }
}

@MainActor
final class BrowserSnapshotTool: AgentTool {
    let spec = ToolSpec(name: "browser_snapshot",
                        description: "Lists the links, buttons, fields, checkboxes and menus on a web page, each with a ref (like w7k2:e3) for browser_click and browser_type. Refs work until the next snapshot or until the page changes address.",
                        parameters: [ToolParameter("tab", .integer, "A tab id from browser_tabs; leave out for the front tab", required: false)])
    let call: BrowserCall
    let store: BrowserSnapshotStore
    static let maxListed = 250
    init(call: @escaping BrowserCall, store: BrowserSnapshotStore) { self.call = call; self.store = store }

    func run(_ arguments: [String: Any]) async throws -> String {
        var params: [String: any Sendable] = [:]
        if let tab = arguments["tab"] as? Int { params["tabId"] = tab }
        let page = try BrowserTools.decode(try await call("snapshot", params))
        let raw = page["elements"] as? [[String: Any]] ?? []
        let identities = raw.map {
            UIIdentity(role: $0["role"] as? String ?? "", subrole: "", label: $0["name"] as? String ?? "",
                       identifier: $0["identifier"] as? String ?? "")
        }
        let entries = UIMatching.entries(identities, values: raw.map { $0["value"] as? String },
                                         enabled: raw.map { ($0["enabled"] as? Bool) ?? true })
        let url = page["url"] as? String ?? ""
        let snapshot = store.save(tabID: page["tabId"] as? Int ?? 0, url: url, entries: entries)
        var lines = ["Snapshot \(snapshot.id) of \u{201C}\(page["title"] as? String ?? "")\u{201D} (\(url)): \(entries.count) controls."]
        for (index, entry) in entries.prefix(Self.maxListed).enumerated() {
            var line = "\(snapshot.id):e\(index + 1) \(entry.identity.role)"
            if !entry.identity.label.isEmpty { line += " \u{201C}\(entry.identity.label)\u{201D}" }
            if let value = entry.value, !value.isEmpty, value != entry.identity.label { line += " = \u{201C}\(value.prefix(80))\u{201D}" }
            if !entry.enabled { line += " (disabled)" }
            lines.append(line)
        }
        if entries.count > Self.maxListed { lines.append("(\(entries.count - Self.maxListed) more not listed)") }
        return lines.joined(separator: "\n")
    }
}

@MainActor
final class BrowserReadTool: AgentTool {
    let spec = ToolSpec(name: "browser_read_page", description: "Reads the visible text of a web page (the front tab by default).",
                        parameters: [ToolParameter("tab", .integer, "A tab id from browser_tabs; leave out for the front tab", required: false)])
    let call: BrowserCall
    init(call: @escaping BrowserCall) { self.call = call }

    func run(_ arguments: [String: Any]) async throws -> String {
        var params: [String: any Sendable] = [:]
        if let tab = arguments["tab"] as? Int { params["tabId"] = tab }
        let page = try BrowserTools.decode(try await call("read", params))
        return "\u{201C}\(page["title"] as? String ?? "")\u{201D} (\(page["url"] as? String ?? "")):\n\(page["text"] as? String ?? "")"
    }
}

@MainActor
final class BrowserClickTool: AgentTool {
    let spec = ToolSpec(name: "browser_click", description: "Clicks a link, button, checkbox, tab or menu item from browser_snapshot by its ref.",
                        parameters: [ToolParameter("ref", .string, "The ref from browser_snapshot")], effect: .action)
    let call: BrowserCall
    let store: BrowserSnapshotStore
    let log: AssistantUndoLog
    init(call: @escaping BrowserCall, store: BrowserSnapshotStore, log: AssistantUndoLog) { self.call = call; self.store = store; self.log = log }

    func precheck(_ arguments: [String: Any]) -> String? {
        if case .failure(let failure) = store.entry(arguments["ref"] as? String) { return failure.message }
        return nil
    }

    func summary(_ arguments: [String: Any]) -> String { "Click \(store.describe(arguments["ref"] as? String))" }

    func run(_ arguments: [String: Any]) async throws -> String {
        let ref = arguments["ref"] as? String
        let (snapshot, entry) = try store.entry(ref).get()
        guard entry.enabled else { throw ToolFailure("That \(entry.identity.role) is disabled; nothing was clicked.") }
        _ = try await call("click", BrowserSnapshotStore.target(snapshot, entry))
        log.record("clicked \(store.describe(ref))", undo: nil)
        return "Clicked \(store.describe(ref)). Take a new browser_snapshot to see the result."
    }
}

@MainActor
final class BrowserTypeTool: AgentTool {
    let spec = ToolSpec(name: "browser_type", description: "Types into a text field, search box or drop-down from browser_snapshot by its ref. replace=true replaces the field's text (for a drop-down, picks the option with that text). Never works on password or card fields.",
                        parameters: [ToolParameter("ref", .string, "The field's ref"),
                                     ToolParameter("text", .string, "The text to type"),
                                     ToolParameter("replace", .boolean, "Replace the field's text instead of inserting", required: false)],
                        effect: .action)
    let call: BrowserCall
    let store: BrowserSnapshotStore
    let log: AssistantUndoLog
    init(call: @escaping BrowserCall, store: BrowserSnapshotStore, log: AssistantUndoLog) { self.call = call; self.store = store; self.log = log }

    func precheck(_ arguments: [String: Any]) -> String? {
        switch store.entry(arguments["ref"] as? String) {
        case .failure(let failure): return failure.message
        case .success(let (_, entry)):
            return BrowserSnapshotStore.textRoles.contains(entry.identity.role) ? nil : "That is a \(entry.identity.role), not a text field."
        }
    }

    func summary(_ arguments: [String: Any]) -> String {
        let verb = (arguments["replace"] as? Bool) == true ? "Replace the text of" : "Type into"
        return "\(verb) \(store.describe(arguments["ref"] as? String)): \u{201C}\((arguments["text"] as? String ?? "").prefix(200))\u{201D}"
    }

    func run(_ arguments: [String: Any]) async throws -> String {
        let ref = arguments["ref"] as? String
        let text = arguments["text"] as? String ?? ""
        let replace = (arguments["replace"] as? Bool) == true
        let (snapshot, entry) = try store.entry(ref).get()
        var params = BrowserSnapshotStore.target(snapshot, entry)
        params["text"] = text
        params["replace"] = replace
        let reply = try BrowserTools.decode(try await call("type", params))
        let description = store.describe(ref)
        if let before = reply["before"] as? String {
            let target = BrowserSnapshotStore.target(snapshot, entry)
            log.record("typed into \(description)") { [call] in
                var restore = target
                restore["text"] = before
                restore["replace"] = true
                _ = try await call("type", restore)
            }
        } else {
            log.record("typed into \(description)", undo: nil)
        }
        return "Typed \(text.count) characters into \(description)."
    }
}
