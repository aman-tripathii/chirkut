import AppKit
import Foundation

// Clipboard history: what a copy is, what is never kept, and how it is searched. The app decides when to
// look at the clipboard (Sources/Chirkut/ClipStore.swift).

/// One thing the user copied.
public struct Clip: Codable, Identifiable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case text, link, file, image }

    public let id: UUID
    public let kind: Kind
    /// The text or the address; for files, their names; for a picture, its size.
    public let text: String
    /// Full paths, for files only.
    public let paths: [String]
    /// Bundle id of the app in front when it was copied.
    public var app: String?
    public var date: Date
    public var pinned: Bool
    /// The picture's file (ClipImages), and the words found in it.
    public let image: String?
    public var words: String?

    public init(id: UUID = UUID(), kind: Kind, text: String, paths: [String] = [], app: String? = nil, date: Date = Date(), pinned: Bool = false,
                image: String? = nil, words: String? = nil) {
        self.id = id; self.kind = kind; self.text = text; self.paths = paths; self.app = app; self.date = date; self.pinned = pinned
        self.image = image; self.words = words
    }

    public init(picture: ClipImages.Ready, app: String?, date: Date = Date()) {
        self.init(kind: .image, text: "Image \(picture.width) × \(picture.height)", app: app, date: date, image: picture.name)
    }

    /// One line for a list: the first line with something on it.
    public var line: String {
        let first = ((words ?? "") + "\n" + text).split(whereSeparator: \.isNewline).lazy.map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
        return String((first ?? "").prefix(200))
    }
}

/// The copies kept, newest first. Pinned ones stay until the user deletes them.
public struct ClipHistory: Equatable, Sendable {
    public static let limit = 200
    /// Pictures take room on the disk, so fewer of them stay.
    public static let imageLimit = 40
    public private(set) var clips: [Clip]

    public init(_ clips: [Clip] = []) { self.clips = clips.sorted { $0.date > $1.date } }

    /// Copying the same thing again moves it to the top instead of listing it twice.
    public mutating func add(_ clip: Clip) {
        var clip = clip
        if let index = clips.firstIndex(where: { $0.kind == clip.kind && $0.text == clip.text && $0.paths == clip.paths && $0.image == clip.image }) {
            let old = clips.remove(at: index)
            clip = Clip(id: old.id, kind: clip.kind, text: clip.text, paths: clip.paths, app: clip.app ?? old.app, date: clip.date, pinned: old.pinned,
                        image: clip.image, words: clip.words ?? old.words)
        }
        clips.insert(clip, at: 0)
        var others = 0, images = 0
        clips.removeAll { clip in
            guard !clip.pinned else { return false }
            if clip.kind == .image {
                images += 1
                if images > Self.imageLimit { return true }
            }
            others += 1
            return others > Self.limit
        }
    }

    public mutating func remove(_ id: UUID) { clips.removeAll { $0.id == id } }
    public mutating func togglePin(_ id: UUID) {
        if let index = clips.firstIndex(where: { $0.id == id }) { clips[index].pinned.toggle() }
    }

    /// The words found in a picture. A picture that shows a key goes, like a copied key.
    public mutating func setWords(_ words: String, for image: String) {
        if ClipReader.holdsKey(words) { clips.removeAll { $0.image == image } }
        for index in clips.indices where clips[index].image == image { clips[index].words = words }
    }

    public var imageNames: Set<String> { Set(clips.compactMap(\.image)) }

    /// Drops copies older than `days`, except pinned ones.
    public mutating func expire(days: Int, now: Date) {
        let oldest = now.addingTimeInterval(-Double(days) * 86_400)
        clips.removeAll { !$0.pinned && $0.date < oldest }
    }

    /// Copies holding every word of the search, in any order; capitals and accents do not matter. Pinned first.
    public func search(_ query: String) -> [Clip] {
        let words = Self.plain(query).split(whereSeparator: \.isWhitespace)
        let hits = words.isEmpty ? clips : clips.filter { clip in
            let text = Self.plain(clip.text + " " + clip.paths.joined(separator: " ") + " " + (clip.words ?? ""))
            return words.allSatisfy { text.contains($0) }
        }
        return hits.filter(\.pinned) + hits.filter { !$0.pinned }
    }

    private static func plain(_ text: String) -> String { text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
}

/// Reads the clipboard for the history, and says what must never be kept.
public enum ClipReader {
    /// Longer copies are cut, so one huge copy cannot fill the file.
    static let longest = 20_000

    /// Password managers and other apps mark copies nobody should record (nspasteboard.org). Chirkut marks its own
    /// short-lived ones too.
    public static let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    static let marks: Set<String> = [transient.rawValue, "org.nspasteboard.ConcealedType", "org.nspasteboard.AutoGeneratedType", "com.agilebits.onepassword"]

    /// Not every password manager marks its copies.
    static let passwordApps: Set<String> = ["com.apple.Passwords", "com.apple.keychainaccess", "com.1password.1password", "com.agilebits.onepassword7",
                                            "com.bitwarden.desktop", "com.lastpass.LastPass", "com.dashlane.dashlanephonefinal", "org.keepassxc.keepassxc"]

    /// What is on the clipboard now, or nil when there is nothing to keep.
    @MainActor
    public static func read(_ board: NSPasteboard, app: String?, now: Date = Date()) -> Clip? {
        guard mayKeep(board, app: app) else { return nil }
        if let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !files.isEmpty {
            return Clip(kind: .file, text: files.map(\.lastPathComponent).joined(separator: ", "), paths: files.map(\.path), app: app, date: now)
        }
        guard let text = board.string(forType: .string), text.contains(where: { !$0.isWhitespace }), !holdsKey(text) else { return nil }
        let bare = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if isLink(bare) { return Clip(kind: .link, text: bare, app: app, date: now) }
        return Clip(kind: .text, text: String(text.prefix(longest)), app: app, date: now)
    }

    @MainActor
    private static func mayKeep(_ board: NSPasteboard, app: String?) -> Bool {
        marks.isDisjoint(with: (board.types ?? []).map(\.rawValue)) && !(app.map(passwordApps.contains) ?? false)
    }

    /// The picture on the clipboard, as copied, when there is no text or file: a spreadsheet copies both, and there
    /// the text is what was meant.
    @MainActor
    public static func readImage(_ board: NSPasteboard, app: String?) -> Data? {
        guard mayKeep(board, app: app), let types = board.types, !types.contains(.string), !types.contains(.fileURL) else { return nil }
        return board.data(forType: .png) ?? board.data(forType: .tiff)
    }

    /// Puts a copy back on the clipboard. False, and the clipboard is left alone, when its picture is gone.
    @MainActor
    @discardableResult
    public static func write(_ clip: Clip, to board: NSPasteboard, images: ClipImages? = nil) -> Bool {
        if let name = clip.image {
            guard let png = images?.data(name) else { return false }
            board.clearContents()
            return board.setData(png, forType: .png)
        }
        board.clearContents()
        return clip.kind == .file ? board.writeObjects(clip.paths.map { URL(fileURLWithPath: $0) as NSURL }) : board.setString(clip.text, forType: .string)
    }

    static func isLink(_ text: String) -> Bool {
        guard !text.contains(where: \.isWhitespace), let url = URL(string: text), let scheme = url.scheme?.lowercased() else { return false }
        return ["http", "https"].contains(scheme) && url.host() != nil
    }

    /// Keys copied from a web page or a terminal carry no mark, but their makers give them a known shape. A plain
    /// password has none, so it cannot be told from a word.
    static func holdsKey(_ text: String) -> Bool { text.range(of: keyShapes, options: .regularExpression) != nil }

    private static let keyShapes = [
        #"-----BEGIN [A-Z ]*PRIVATE KEY"#,
        #"(?<![A-Za-z0-9])("# + [
            #"sk-[A-Za-z0-9_-]{16,}"#, #"[rsp]k_(live|test)_[A-Za-z0-9]{16,}"#, #"gh[pousr]_[A-Za-z0-9]{30,}"#, #"github_pat_[A-Za-z0-9_]{30,}"#,
            #"glpat-[A-Za-z0-9_-]{16,}"#, #"xox[abeoprs]-[A-Za-z0-9-]{10,}"#, #"A(KIA|SIA)[A-Z0-9]{16}"#, #"AIza[A-Za-z0-9_-]{30,}"#, #"hf_[A-Za-z0-9]{30,}"#,
            #"fw_[A-Za-z0-9]{16,}"#, #"npm_[A-Za-z0-9]{30,}"#, #"eyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]+"#,
        ].joined(separator: "|") + ")",
    ].joined(separator: "|")
}

/// Lets the assistant answer "what was that link I copied this morning?".
@MainActor
public final class ClipHistoryTool: AgentTool {
    public let spec = ToolSpec(name: "clipboard_history",
                               description: "Things the user copied earlier (text, links, files, pictures by the words in them), newest first, with the time and the app. For what is on the clipboard now, use read_clipboard.",
                               parameters: [ToolParameter("query", .string, "Words the copy contains. Leave out to list the latest", required: false),
                                            ToolParameter("links_only", .boolean, "Only web links", required: false)])
    /// nil while the history is off.
    private let history: () -> ClipHistory?
    private let appName: (String) -> String?

    public init(history: @escaping () -> ClipHistory?, appName: @escaping (String) -> String?) { self.history = history; self.appName = appName }

    public func run(_ arguments: [String: Any]) async throws -> String {
        guard let history = history() else { throw ToolFailure("Clipboard history is off. The user can turn it on in the notch's Clipboard tab.") }
        let query = arguments["query"] as? String ?? "", links = arguments["links_only"] as? Bool ?? false
        let hits = history.search(query).filter { !links || $0.kind == .link }.sorted { $0.date > $1.date }.prefix(10)
        guard !hits.isEmpty else { return query.isEmpty ? "Nothing was copied lately." : "No copy contains \"\(query)\"." }
        return hits.map { clip in
            let when = clip.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
            let what = switch clip.kind {
            case .file: clip.paths.joined(separator: ", ")
            case .image: clip.text + (clip.words.map { $0.isEmpty ? "" : ", words in it: \($0.prefix(500))" } ?? "")
            case .text, .link: String(clip.text.prefix(500))
            }
            return "[\(when)\(clip.app.flatMap(appName).map { ", from \($0)" } ?? "")] \(what)"
        }.joined(separator: "\n")
    }
}
