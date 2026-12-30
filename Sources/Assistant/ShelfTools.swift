import Foundation

/// Tools for the files on the shelf, and only for those: the model names a file by its number or name, never by a
/// path, so it cannot reach one the user did not drop. Each change records how to take it back.
public enum ShelfTools {
    @MainActor
    public static func all(shelf: Shelf, log: AssistantUndoLog) -> [AgentTool] {
        [ShelfReadTool(shelf: shelf), ShelfMoveTool(shelf: shelf, log: log), ShelfRenameTool(shelf: shelf, log: log),
         ShelfZipTool(shelf: shelf, log: log), ShelfConvertTool(shelf: shelf, log: log), ShelfTrashTool(shelf: shelf, log: log)]
    }

    static let names = ["shelf_read", "shelf_move", "shelf_rename", "shelf_zip", "shelf_convert", "shelf_trash"]

    /// Whether a request is about the shelf's files: they came with it, or it goes on about them ("now zip them").
    static func isWanted(for prompt: String, offeredBefore: Bool) -> Bool {
        prompt.hasPrefix(ShelfFile.opening) || offeredBefore && ToolPicker.pointsBack(prompt)
    }

    static let files = ToolParameter("files", .string, "Numbers or names of files on the shelf, separated by commas, or \"all\"")

    /// The files meant by "all", "2", "1, 3" or "report.pdf, photo".
    @MainActor
    static func find(_ text: String?, on shelf: Shelf) throws -> [URL] {
        shelf.refresh()
        let all = shelf.urls
        guard !all.isEmpty else { throw ToolFailure("The shelf is empty. The user can drop files on the notch.") }
        let text = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty || text.lowercased() == "all" { return all }
        // A whole name first: names can hold commas.
        if let one = match(text, in: all) { return [one] }
        var found: [URL] = []
        for part in text.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) where !part.isEmpty {
            guard let url = match(part, in: all) else {
                throw ToolFailure("No file \u{201C}\(part)\u{201D} on the shelf. There: " + all.enumerated().map { "\($0 + 1). \($1.lastPathComponent)" }.joined(separator: ", "))
            }
            if !found.contains(url) { found.append(url) }
        }
        return found
    }

    /// A number, the name, the name without its ending, or a part only one file has.
    private static func match(_ text: String, in files: [URL]) -> URL? {
        if let exact = files.first(where: { $0.lastPathComponent.caseInsensitiveCompare(text) == .orderedSame }) { return exact }
        if let number = Int(text) { return files.indices.contains(number - 1) ? files[number - 1] : nil }
        let stems = files.filter { $0.deletingPathExtension().lastPathComponent.caseInsensitiveCompare(text) == .orderedSame }
        if stems.count == 1 { return stems[0] }
        let parts = files.filter { $0.lastPathComponent.range(of: text, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        return parts.count == 1 ? parts[0] : nil
    }

    /// "Report.pdf", "3 files".
    static func named(_ files: [URL]) -> String { files.count == 1 ? files[0].lastPathComponent : "\(files.count) files" }

    @MainActor
    static func summary(_ arguments: [String: Any], _ shelf: Shelf) -> String {
        let said = arguments["files"] as? String ?? ""
        guard let files = try? find(said, on: shelf) else { return said.isEmpty ? "files" : said }
        // An approval card has to show how many, and stay readable.
        return files.count > 4 ? "\(files.count) files (" + files.prefix(3).map(\.lastPathComponent).joined(separator: ", ") + ", …)" : files.map(\.lastPathComponent).joined(separator: ", ")
    }

    /// Where a new file goes: beside the one it was made from, or Downloads when that is the shelf's own folder.
    @MainActor
    static func place(for source: URL, _ shelf: Shelf) -> URL {
        let folder = source.deletingLastPathComponent()
        return shelf.isOwn(source) || !FileManager.default.isWritableFile(atPath: folder.path)
            ? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads") : folder
    }

    /// Puts new files on the shelf, and records that undoing means the Trash.
    @MainActor
    static func keep(_ made: [URL], as title: String, _ shelf: Shelf, _ log: AssistantUndoLog) {
        shelf.add(made)
        log.record(title) {
            for url in made { try FileManager.default.trashItem(at: url, resultingItemURL: nil); shelf.forget(url) }
        }
    }

    static func place(_ url: URL) -> String { (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath }
}

@MainActor
final class ShelfReadTool: AgentTool {
    let spec = ToolSpec(name: "shelf_read", description: "Reads files on the user's shelf: text, PDF, Word, the words in a picture, or a folder's list. Read a file before answering about it.", parameters: [ShelfTools.files])
    let shelf: Shelf
    init(shelf: Shelf) { self.shelf = shelf }

    func run(_ arguments: [String: Any]) async throws -> String {
        let files = try ShelfTools.find(arguments["files"] as? String, on: shelf)
        // Several share the room, so the last is not cut away whole.
        let room = max(FileWork.readLimit / files.count, 500)
        var out: [String] = []
        for url in files {
            let text: String
            do { text = try await Task.detached { try await FileWork.text(of: url) }.value }
            catch where files.count > 1 { out.append("\(url.lastPathComponent): \((error as? ToolFailure)?.message ?? "could not be read")"); continue }
            out.append(Untrusted.wrap(text.count > room ? text.prefix(room) + "\n(Cut here.)" : text, from: url.lastPathComponent))
        }
        return out.joined(separator: "\n\n")
    }
}

@MainActor
final class ShelfMoveTool: AgentTool {
    let spec = ToolSpec(name: "shelf_move", description: "Moves files on the shelf to a folder of the user's. Makes the folder when it is not there.",
                        parameters: [ShelfTools.files, ToolParameter("folder", .string, "For example Documents, Desktop/Invoices or ~/Work")], effect: .action)
    let shelf: Shelf, log: AssistantUndoLog
    init(shelf: Shelf, log: AssistantUndoLog) { self.shelf = shelf; self.log = log }

    func summary(_ arguments: [String: Any]) -> String { "Move \(ShelfTools.summary(arguments, shelf)) to \(arguments["folder"] as? String ?? "a folder")" }

    func run(_ arguments: [String: Any]) async throws -> String {
        let files = try ShelfTools.find(arguments["files"] as? String, on: shelf)
        let folder = try FileWork.folder(arguments["folder"] as? String ?? "")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var moves: [(from: URL, to: URL)] = []
        // What did move can be taken back, also when a later one fails.
        defer { if !moves.isEmpty { record(moves) } }
        for url in files where url.deletingLastPathComponent().resolvingSymlinksInPath().path != folder.path {
            let target = FileWork.free(url.lastPathComponent, in: folder)
            try await Task.detached { try FileManager.default.moveItem(at: url, to: target) }.value
            moves.append((url, target))
            shelf.moved(url, to: target)
        }
        let shown = (folder.path as NSString).abbreviatingWithTildeInPath
        return moves.isEmpty ? "Already in \(shown)." : "Moved to \(shown): " + moves.map(\.to.lastPathComponent).joined(separator: ", ")
    }

    private func record(_ moves: [(from: URL, to: URL)]) {
        log.record("moved \(ShelfTools.named(moves.map(\.from)))") { [shelf] in
            for move in moves.reversed() {
                try FileManager.default.moveItem(at: move.to, to: move.from)
                shelf.moved(move.to, to: move.from)
            }
        }
    }
}

@MainActor
final class ShelfRenameTool: AgentTool {
    let spec = ToolSpec(name: "shelf_rename", description: "Renames one file on the shelf. Its ending (.pdf) stays.",
                        parameters: [ToolParameter("file", .string, "The file's number or name"), ToolParameter("name", .string, "The new name")], effect: .action)
    let shelf: Shelf, log: AssistantUndoLog
    init(shelf: Shelf, log: AssistantUndoLog) { self.shelf = shelf; self.log = log }

    func summary(_ arguments: [String: Any]) -> String { "Rename \(ShelfTools.summary(["files": arguments["file"] ?? ""], shelf)) to \(arguments["name"] as? String ?? "")" }

    func run(_ arguments: [String: Any]) async throws -> String {
        let files = try ShelfTools.find(arguments["file"] as? String, on: shelf)
        guard files.count == 1, let url = files.first else { throw ToolFailure("Rename one file at a time.") }
        let target = url.deletingLastPathComponent().appendingPathComponent(try Self.name(arguments["name"] as? String ?? "", for: url))
        guard target.lastPathComponent != url.lastPathComponent else { return "It has that name already." }
        // On most disks "a.pdf" and "A.pdf" are the same file: changing only the case is fine.
        guard target.path.lowercased() == url.path.lowercased() || !FileManager.default.fileExists(atPath: target.path) else { throw ToolFailure("There is already a \(target.lastPathComponent) in that folder.") }
        try FileManager.default.moveItem(at: url, to: target)
        shelf.moved(url, to: target)
        log.record("renamed \(url.lastPathComponent)") { [shelf] in
            try FileManager.default.moveItem(at: target, to: url)
            shelf.moved(target, to: url)
        }
        return "Renamed to \(target.lastPathComponent)."
    }

    static func name(_ text: String, for url: URL) throws -> String {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains(where: { "/:\n".contains($0) }) else { throw ToolFailure("That is not a name for a file.") }
        let ending = url.pathExtension
        return ending.isEmpty || (name as NSString).pathExtension.caseInsensitiveCompare(ending) == .orderedSame ? name : name + "." + ending
    }
}

@MainActor
final class ShelfZipTool: AgentTool {
    let spec = ToolSpec(name: "shelf_zip", description: "Puts files on the shelf into one zip file, beside them. The files stay.",
                        parameters: [ShelfTools.files, ToolParameter("name", .string, "The zip's name", required: false)], effect: .action)
    let shelf: Shelf, log: AssistantUndoLog
    init(shelf: Shelf, log: AssistantUndoLog) { self.shelf = shelf; self.log = log }

    func summary(_ arguments: [String: Any]) -> String { "Zip \(ShelfTools.summary(arguments, shelf))" }

    func run(_ arguments: [String: Any]) async throws -> String {
        let made = try await Self.zip(try ShelfTools.find(arguments["files"] as? String, on: shelf), named: arguments["name"] as? String, shelf, log)
        return "Made \(made.lastPathComponent) in \(ShelfTools.place(made)). It is on the shelf too."
    }

    static func zip(_ files: [URL], named name: String?, _ shelf: Shelf, _ log: AssistantUndoLog) async throws -> URL {
        guard let first = files.first else { throw ToolFailure("Nothing to zip.") }
        let given = try name.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }.map { try ShelfRenameTool.name($0, for: URL(fileURLWithPath: "/a.zip")) }
        let made = try await FileWork.zip(files, named: given ?? (files.count == 1 ? first.deletingPathExtension().lastPathComponent : "Archive") + ".zip", in: ShelfTools.place(for: first, shelf))
        ShelfTools.keep([made], as: "made \(made.lastPathComponent)", shelf, log)
        return made
    }
}

@MainActor
final class ShelfConvertTool: AgentTool {
    let spec = ToolSpec(name: "shelf_convert", description: "Makes copies of pictures on the shelf in another format, or smaller. The originals stay.",
                        parameters: [ShelfTools.files, ToolParameter("format", .string, "jpeg, png or heic"),
                                     ToolParameter("longest_side", .integer, "Largest width or height in pixels, to make it smaller", required: false)], effect: .action)
    let shelf: Shelf, log: AssistantUndoLog
    init(shelf: Shelf, log: AssistantUndoLog) { self.shelf = shelf; self.log = log }

    func summary(_ arguments: [String: Any]) -> String { "Copy \(ShelfTools.summary(arguments, shelf)) as \((arguments["format"] as? String ?? "").uppercased())" }

    func run(_ arguments: [String: Any]) async throws -> String {
        let longest = (arguments["longest_side"] as? NSNumber)?.intValue
        if let longest, longest < 16 { throw ToolFailure("The longest side must be at least 16 pixels.") }
        let made = try await Self.convert(try ShelfTools.find(arguments["files"] as? String, on: shelf), to: arguments["format"] as? String ?? "jpeg", longest: longest, shelf, log)
        return "Made " + made.map { "\($0.lastPathComponent) in \(ShelfTools.place($0))" }.joined(separator: ", ") + "."
    }

    static func convert(_ files: [URL], to format: String, longest: Int?, _ shelf: Shelf, _ log: AssistantUndoLog) async throws -> [URL] {
        var made: [URL] = []
        defer { if !made.isEmpty { ShelfTools.keep(made, as: "made \(ShelfTools.named(made))", shelf, log) } }
        for url in files {
            let folder = ShelfTools.place(for: url, shelf)
            made.append(try await Task.detached { try FileWork.convert(url, to: format, longest: longest, in: folder) }.value)
        }
        return made
    }
}

/// Always asked first (CommitGate does not list it as low risk), though the Trash gives it back.
@MainActor
final class ShelfTrashTool: AgentTool {
    let spec = ToolSpec(name: "shelf_trash", description: "Moves files on the shelf to the Trash. Asked first.", parameters: [ShelfTools.files], effect: .action)
    let shelf: Shelf, log: AssistantUndoLog
    init(shelf: Shelf, log: AssistantUndoLog) { self.shelf = shelf; self.log = log }

    func summary(_ arguments: [String: Any]) -> String { "Move \(ShelfTools.summary(arguments, shelf)) to the Trash" }

    func precheck(_ arguments: [String: Any]) -> String? {
        // "All" by leaving it out is too easy to say by accident here.
        (arguments["files"] as? String ?? "").trimmingCharacters(in: .whitespaces).isEmpty ? "Say which files, or \"all\"." : nil
    }

    func run(_ arguments: [String: Any]) async throws -> String {
        let files = try ShelfTools.find(arguments["files"] as? String, on: shelf)
        var gone: [(from: URL, to: URL)] = []
        defer {
            if !gone.isEmpty {
                log.record("moved \(ShelfTools.named(gone.map(\.from))) to the Trash") { [shelf, gone] in
                    for item in gone { try FileManager.default.moveItem(at: item.to, to: item.from); shelf.add([item.from]) }
                }
            }
        }
        for url in files {
            var place: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &place)
            if let place = place as URL? { gone.append((url, place)) }
            shelf.forget(url)
        }
        return "Moved to the Trash: " + files.map(\.lastPathComponent).joined(separator: ", ")
    }
}

/// The shelf's own buttons, which need no model.
extension Shelf {
    public func zipAll(log: AssistantUndoLog) async throws -> URL { try await ShelfZipTool.zip(urls, named: nil, self, log) }
    public func convertAll(to format: String, log: AssistantUndoLog) async throws -> [URL] { try await ShelfConvertTool.convert(urls, to: format, longest: nil, self, log) }
}
