import Foundation

/// Claude Code's own session registry: `~/.claude/sessions/<pid>.json`, one file per running
/// session, with its id, status and name (checked on Claude Code v2.1.326).
///
/// Only `<pid>.json` files are read. The `.key` files beside them are never opened.
public enum ClaudeSessionRegistry {
    public struct Entry: Equatable, Sendable {
        public let sessionID: String
        public let pid: Int32?
        /// "idle", "busy", "waiting", "shell" as Claude Code writes them.
        public let status: String?
        /// The session's name (set by /rename or generated), if any.
        public let name: String?

        public var isWaiting: Bool { status == "waiting" }
    }

    public static var defaultDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/sessions", isDirectory: true)
    }

    /// Every readable entry, keyed by session id.
    public static func read(directory: URL = defaultDirectory) -> [String: Entry] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return [:] }
        var entries: [String: Entry] = [:]
        for name in names where isRegistryFile(name) {
            let url = directory.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: url), data.count < 256_000,
                  let entry = parse(data)
            else { continue }
            entries[entry.sessionID] = entry
        }
        return entries
    }

    /// `<digits>.json` only: never the `.key` files or anything else in the folder.
    static func isRegistryFile(_ name: String) -> Bool {
        guard name.hasSuffix(".json") else { return false }
        let stem = name.dropLast(5)
        return !stem.isEmpty && stem.allSatisfy(\.isNumber)
    }

    static func parse(_ data: Data) -> Entry? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = object["sessionId"] as? String, !id.isEmpty
        else { return nil }
        let name = (object["name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return Entry(
            sessionID: id,
            pid: (object["pid"] as? NSNumber)?.int32Value,
            status: object["status"] as? String,
            name: name
        )
    }
}

/// Remembers which sessions were seen waiting, so "waiting ended" can be detected: the user
/// answered in the terminal.
public struct RegistryWatch: Sendable {
    private var wasWaiting: Set<String> = []

    public init() {}

    /// Feeds the latest registry. Returns the sessions whose waiting just ended.
    public mutating func update(_ entries: [String: ClaudeSessionRegistry.Entry]) -> Set<String> {
        let waitingNow = Set(entries.values.filter(\.isWaiting).map(\.sessionID))
        // Ended: seen waiting before, present now and no longer waiting. A session that vanished
        // from the registry is handled by SessionEnd and the pid check instead.
        let ended = wasWaiting.subtracting(waitingNow).filter { entries[$0] != nil }
        wasWaiting = waitingNow
        return ended
    }
}
