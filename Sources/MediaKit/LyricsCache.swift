import CryptoKit
import Foundation

/// Timed lyrics found before, kept in this Mac's Caches folder, so a song heard once has its lyrics
/// offline or when LRCLIB is down. File names are hashes, not song titles.
struct LyricsCache: Sendable {
    /// After this a copy is used only when LRCLIB cannot be reached: people improve lyrics there.
    static let fresh: TimeInterval = 30 * 86400
    static let limit = 400

    let folder: URL

    private func file(_ key: String) -> URL {
        let hash = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent("\(hash).json")
    }

    func read(_ key: String, evenOld: Bool = false, now: Date = .now) -> SyncedLyrics? {
        let file = file(key)
        guard let saved = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date,
              evenOld || now.timeIntervalSince(saved) < Self.fresh, let data = try? Data(contentsOf: file) else { return nil }
        guard let lyrics = try? JSONDecoder().decode(SyncedLyrics.self, from: data) else { return nil }
        // Saved before enhanced LRC was read: its word stamps are in the text ("<03:02.128>kaise").
        return Self.hasRawStamps(lyrics) ? nil : lyrics
    }

    static func hasRawStamps(_ lyrics: SyncedLyrics) -> Bool {
        lyrics.lines.contains { $0.text.range(of: #"<\d+:\d+"#, options: .regularExpression) != nil }
    }

    func write(_ lyrics: SyncedLyrics, for key: String) {
        let files = FileManager.default
        guard let data = try? JSONEncoder().encode(lyrics) else { return }
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file(key), options: .atomic)
        guard let all = try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]),
              all.count > Self.limit else { return }
        func date(_ url: URL) -> Date { (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast }
        for old in all.sorted(by: { date($0) < date($1) }).prefix(all.count - Self.limit) { try? files.removeItem(at: old) }
    }
}
