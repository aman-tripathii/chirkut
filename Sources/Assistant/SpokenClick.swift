import AppKit

/// "Click on Sign in": the things in the front window with those words on them.
///
/// The user asked for this very press, but speech is misheard and a page can put anything on a
/// button, so only plain links and tabs are pressed at once. Every button, and anything that sounds
/// like sending, paying, deleting or agreeing, is asked about first (`needsAsking`).
@MainActor
public struct SpokenClick {
    public let label: String
    public let role: String
    public let place: String
    public let press: () async throws -> Void

    public var needsAsking: Bool { Self.needsAsking(role: role, label: label) }

    nonisolated static func needsAsking(role: String, label: String) -> Bool {
        guard ["AXLink", "link", "tab"].contains(role) else { return true }
        let risky = #"\b(buy|pay|order|purchase|checkout|subscribe|unsubscribe|send|submit|post|publish|share|reply|delete|remove|discard|clear|reset|revoke|cancel|confirm|accept|agree|approve|allow|authori[sz]e|merge|deploy|transfer|withdraw|sign ?out|log ?out|install|download|deactivate|close account|place|donate|book|block|leave|end)\b"#
        return label.range(of: risky, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Up to four matches, best first: the same words, then starting with them, then containing them.
    /// `browser` is the extension, used when it is connected and a browser is in front.
    public static func find(_ words: String, browser: BrowserCall?) async throws -> [SpokenClick] {
        let app = try TargetApp.named(nil), name = app.localizedName ?? "the app"
        let browsers = ["com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac", "company.thebrowser.Browser"]
        if let browser, browsers.contains(app.bundleIdentifier ?? ""), let data = try? await browser("snapshot", [:]), let page = try? BrowserTools.decode(data) {
            let raw = (page["elements"] as? [[String: Any]] ?? []).filter { ($0["enabled"] as? Bool) ?? true }
            let ids = raw.map { UIIdentity(role: $0["role"] as? String ?? "", subrole: "", label: $0["name"] as? String ?? "", identifier: $0["identifier"] as? String ?? "") }
            let url = page["url"] as? String ?? "", entries = UIMatching.entries(ids, values: ids.map { _ in nil }, enabled: ids.map { _ in true })
            let snapshot = BrowserSnapshotStore().save(tabID: page["tabId"] as? Int ?? 0, url: url, entries: entries)
            return best(words, ids.map(\.label)).filter { !BrowserSnapshotStore.textRoles.contains(ids[$0].role) }.prefix(4).map { index in
                SpokenClick(label: ids[index].label, role: ids[index].role, place: BrowserTools.host(url)) { _ = try await browser("click", BrowserSnapshotStore.target(snapshot, entries[index])) }
            }
        }
        try AccessibilityAccess.require(app)
        guard let window = AX.window(of: app.processIdentifier) else { throw ToolFailure("\(name) has no window open.") }
        let walk = UIWalk(window: window), entries = UIMatching.entries(walk.identities, values: walk.values, enabled: walk.enabled), store = UISnapshotStore()
        let snapshot = store.save(pid: app.processIdentifier, appName: name, entries: entries)
        return best(words, walk.identities.map(\.label)).filter { walk.enabled[$0] && !UIRoles.textRoles.contains(walk.identities[$0].role) }.prefix(4).map { index in
            SpokenClick(label: walk.identities[index].label, role: walk.identities[index].role, place: name) {
                // Found again in the live window, strictly: it may have changed while the user decided.
                let (_, _, element) = try store.live("\(snapshot.id):e\(index + 1)")
                _ = try UIClickTool.click(element)
            }
        }
    }

    /// Indexes of the labels that fit, best first. Only the best kind of fit counts, and the same
    /// label twice is one choice.
    nonisolated static func best(_ words: String, _ labels: [String]) -> [Int] {
        func plain(_ text: String) -> String { text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ") }
        let wanted = plain(words), joined = wanted.replacingOccurrences(of: " ", with: "")
        guard !wanted.isEmpty else { return [] }
        let all = labels.map(plain)
        let tests: [(String) -> Bool] = [{ $0 == wanted || $0.replacingOccurrences(of: " ", with: "") == joined }, { $0.hasPrefix(wanted + " ") }, { (" " + $0 + " ").contains(" " + wanted + " ") }]
        for test in tests {
            var seen: Set<String> = []
            let hits = all.indices.filter { test(all[$0]) && seen.insert(all[$0]).inserted }
            if !hits.isEmpty { return hits }
        }
        return []
    }
}
