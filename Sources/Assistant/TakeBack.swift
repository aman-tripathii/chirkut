// Bringing back what the user did themselves: an app they closed, or a file they moved, renamed or
// put in the Trash in Finder. Pairing a file's old and new place by its ID, the folders left out and
// asking Finder for what is in the Trash are adapted from Veylit (MIT, see THIRD_PARTY.md).
//
// Only names and places are kept, in memory: nothing is written to disk, and quitting Chirkut forgets it.

import AppKit
import CoreServices
import Observation

/// One thing the user did that can be taken back.
public struct TakeBackStep: Identifiable, Equatable, Sendable {
    public enum Kind: Sendable { case quit, move, rename, trash }
    public struct Move: Equatable, Sendable {
        public let from: String, to: String
        public init(from: String, to: String) { self.from = from; self.to = to }
        var reversed: Move { Move(from: to, to: from) }
    }

    public let id = UUID()
    public let kind: Kind
    public var name: String
    /// The app that was closed.
    public var app: URL?
    public var moves: [Move] = []
    public var date: Date

    public var what: String {
        switch kind {
        case .quit: "Closed"
        case .move: "Moved"
        case .rename: "Renamed"
        case .trash: "In the Trash"
        }
    }

    public var verb: String {
        switch kind {
        case .quit: "Reopen"
        case .rename: "Rename back"
        case .move, .trash: "Put back"
        }
    }
}

/// Finds moves in the file system's events. A move is two events with the same file ID: the old
/// path, then the new one.
struct MoveSpotter {
    struct Event { var id: UInt64, path: String, created = false, renamed = true, own = false }

    let home: String
    private var waiting: [UInt64: (path: String, isSave: Bool, at: Date)] = [:]
    private var born: [UInt64: Date] = [:]

    init(home: String = NSHomeDirectory()) { self.home = home }

    mutating func add(_ event: Event, at now: Date = Date()) -> TakeBackStep.Move? {
        waiting = waiting.filter { now.timeIntervalSince($0.value.at) < 3 }
        born = born.filter { now.timeIntervalSince($0.value) < 120 }
        // Chirkut's own moves have their own undo, and putting something back is not a new move.
        guard !event.own else { waiting[event.id] = nil; return nil }
        // Apps save by writing a new file and renaming it over the old one: born and renamed in one event.
        let isSave = event.created && born[event.id] == nil
        if event.created, born[event.id] == nil { born[event.id] = now }
        guard event.renamed else { return nil }
        guard let old = waiting.removeValue(forKey: event.id), old.path != event.path else {
            waiting[event.id] = (event.path, isSave, now)
            return nil
        }
        guard !old.isSave, isPersonal(old.path), isPersonal(event.path) else { return nil }
        return .init(from: old.path, to: event.path)
    }

    func isInTrash(_ path: String) -> Bool { path.hasPrefix(home + "/.Trash/") }

    func kind(of move: TakeBackStep.Move) -> TakeBackStep.Kind {
        if isInTrash(move.to) { return .trash }
        return move.from.folder == move.to.folder ? .rename : .move
    }

    /// Not hidden files, unfinished downloads, or the insides of apps, libraries and build folders.
    func isPersonal(_ path: String) -> Bool {
        guard path.hasPrefix(home + "/") else { return false }
        var parts = path.dropFirst(home.count).split(separator: "/").map(String.init)
        if parts.first == ".Trash" { parts.removeFirst() }
        guard let last = parts.last, !last.hasPrefix("~$"), !last.contains(".sb-") else { return false }
        guard !["download", "crdownload", "part", "partial", "tmp"].contains(last.fileExtension) else { return false }
        guard !parts.contains(where: { $0.hasPrefix(".") || $0 == "node_modules" || $0 == "DerivedData" }) else { return false }
        return !parts.dropLast().contains {
            ["app", "bundle", "framework", "photoslibrary", "xcodeproj", "fcpbundle", "band"].contains($0.fileExtension)
        }
    }
}

private extension String {
    var folder: String { (self as NSString).deletingLastPathComponent }
    var lastPart: String { (self as NSString).lastPathComponent }
    var fileExtension: String { (self as NSString).pathExtension.lowercased() }
}

/// Puts one file back. It never replaces anything.
enum PutBack {
    enum Problem: Error, Equatable {
        case gone, taken, noFolder, blocked
        var text: String {
            switch self {
            case .gone: "It has been moved or deleted since"
            case .taken: "Something with that name is already there"
            case .noFolder: "The folder it came from is gone"
            case .blocked: "macOS did not allow it. Move it back in Finder"
            }
        }
    }

    static func run(_ move: TakeBackStep.Move, home: String = NSHomeDirectory()) async throws(Problem) {
        let files = FileManager.default
        // A change of capitals only looks taken: it is the same file.
        let sameFile = move.from.lowercased() == move.to.lowercased()
        guard sameFile || !files.fileExists(atPath: move.from) else { throw .taken }
        guard files.fileExists(atPath: move.from.folder) else { throw .noFolder }
        do {
            try files.moveItem(atPath: move.to, toPath: move.from)
        } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile {
            throw .gone
        } catch CocoaError.fileWriteFileExists {
            throw .taken
        } catch {
            guard move.to.folder == home + "/.Trash" else { throw .blocked }
            try await throughFinder(move)
        }
    }

    /// macOS keeps the Trash from other apps, so Finder is asked. The first time, macOS asks the user.
    private static func throughFinder(_ move: TakeBackStep.Move) async throws(Problem) {
        let files = FileManager.default, name = move.to.lastPart
        // In the Trash a clashing name gets a time added, and the file comes back under that name first.
        let landed = move.from.folder + "/" + name
        guard !files.fileExists(atPath: landed) else { throw .taken }
        let script = """
            with timeout of 120 seconds
            tell application "Finder" to move item \(appleScriptString(name.replacingOccurrences(of: ":", with: "/"))) of trash to folder ((POSIX file \(appleScriptString(move.from.folder))) as text)
            end timeout
            """
        guard (try? await runAppleScript(script, app: "Finder")) != nil, files.fileExists(atPath: landed) else { throw .blocked }
        if landed != move.from { try? files.moveItem(atPath: landed, toPath: move.from) }
    }
}

/// Watches the user's folders for moves, on its own queue.
private final class FolderWatch {
    /// Touched only on the stream's queue, which also keeps it alive until the stream is gone.
    private final class Box {
        var spotter: MoveSpotter
        let onMoves: @Sendable ([TakeBackStep.Move]) -> Void
        init(spotter: MoveSpotter, onMoves: @escaping @Sendable ([TakeBackStep.Move]) -> Void) { self.spotter = spotter; self.onMoves = onMoves }
    }

    private let stream: FSEventStreamRef

    init?(folders: [String], home: String, onMoves: @escaping @Sendable ([TakeBackStep.Move]) -> Void) {
        let box = Unmanaged.passRetained(Box(spotter: MoveSpotter(home: home), onMoves: onMoves))
        var context = FSEventStreamContext(version: 0, info: box.toOpaque(), retain: nil,
                                           release: { $0.map { Unmanaged<Box>.fromOpaque($0).release() } }, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let box = Unmanaged<Box>.fromOpaque(info).takeUnretainedValue()
            let list = unsafeBitCast(paths, to: CFArray.self) as NSArray
            var moves: [TakeBackStep.Move] = []
            for index in 0..<count {
                guard let entry = list[index] as? [String: Any],
                      let path = entry[kFSEventStreamEventExtendedDataPathKey as String] as? String,
                      let id = (entry[kFSEventStreamEventExtendedFileIDKey as String] as? NSNumber)?.uint64Value else { continue }
                func has(_ flag: Int) -> Bool { flags[index] & UInt32(flag) != 0 }
                if let move = box.spotter.add(.init(id: id, path: path, created: has(kFSEventStreamEventFlagItemCreated),
                                                    renamed: has(kFSEventStreamEventFlagItemRenamed), own: has(kFSEventStreamEventFlagOwnEvent))) { moves.append(move) }
            }
            if !moves.isEmpty { box.onMoves(moves) }
        }
        let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagUseExtendedData | kFSEventStreamCreateFlagMarkSelf
        guard let stream = FSEventStreamCreate(nil, callback, &context, folders as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                                               0.3, UInt32(flags)) else { box.release(); return nil }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, DispatchQueue(label: "app.chirkut.takeback", qos: .utility))
        FSEventStreamStart(stream)
    }

    deinit {
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}

@MainActor
@Observable
public final class TakeBack {
    public static let key = "takeBack.on"
    static let limit = 50
    static let hours = 24.0

    /// Newest first.
    public private(set) var steps: [TakeBackStep] = []
    public private(set) var isOn: Bool

    @ObservationIgnored private let home: String
    @ObservationIgnored private let folders: [String]
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let open: @MainActor (URL) async throws -> Void
    /// Whether a move seen now was made in Finder. Other apps move files all the time.
    @ObservationIgnored private let inFinder: (@MainActor () -> Bool)?
    @ObservationIgnored private var watch: FolderWatch?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    /// The apps with a Dock icon that run now, by process.
    @ObservationIgnored private var running: [pid_t: (name: String, url: URL)] = [:]
    @ObservationIgnored private var finderLeft = Date.distantPast
    @ObservationIgnored private var last: Task<Void, Never>?

    public convenience init() {
        self.init(home: NSHomeDirectory(), folders: ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", ".Trash", "Library/Mobile Documents/com~apple~CloudDocs"],
                  defaults: .standard, open: { _ = try await NSWorkspace.shared.openApplication(at: $0, configuration: .init()) }, inFinder: nil)
    }

    init(home: String, folders: [String], defaults: UserDefaults, open: @escaping @MainActor (URL) async throws -> Void, inFinder: (@MainActor () -> Bool)?) {
        self.home = home
        self.folders = folders.map { home + "/" + $0 }
        self.defaults = defaults
        self.open = open
        self.inFinder = inFinder
        isOn = defaults.object(forKey: Self.key) as? Bool ?? true
    }

    public func start() {
        guard isOn, watch == nil else { return }
        watch = FolderWatch(folders: folders, home: home) { [weak self] moves in Task { @MainActor in self?.moved(moves) } }
        watchApps()
    }

    public func stop() {
        watch = nil
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers = []
        running = [:]
        steps = []
    }

    public func setOn(_ on: Bool) {
        isOn = on
        defaults.set(on, forKey: Self.key)
        if on { start() } else { stop() }
    }

    public func forget(_ id: UUID) { steps.removeAll { $0.id == id } }

    // MARK: Noticing

    private func watchApps() {
        NSWorkspace.shared.runningApplications.forEach(note)
        func on(_ name: Notification.Name, _ act: @escaping @MainActor (NSRunningApplication) -> Void) {
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { news in
                guard let app = news.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                MainActor.assumeIsolated { act(app) }
            })
        }
        on(NSWorkspace.didActivateApplicationNotification) { [weak self] in self?.note($0) }
        on(NSWorkspace.didLaunchApplicationNotification) { [weak self] in
            self?.note($0)
            if let url = $0.bundleURL { self?.opened(url) }
        }
        on(NSWorkspace.didDeactivateApplicationNotification) { [weak self] in
            if $0.bundleIdentifier == "com.apple.finder" { self?.finderLeft = Date() }
        }
        on(NSWorkspace.didTerminateApplicationNotification) { [weak self] in self?.ended($0.processIdentifier) }
    }

    private func note(_ app: NSRunningApplication) {
        guard app.activationPolicy == .regular, let url = app.bundleURL, app.bundleIdentifier != "com.apple.finder",
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        running[app.processIdentifier] = (app.localizedName ?? url.deletingPathExtension().lastPathComponent, url)
    }

    private func ended(_ pid: pid_t) {
        guard let app = running.removeValue(forKey: pid) else { return }
        closed(app.name, at: app.url)
    }

    func closed(_ name: String, at url: URL, date: Date = Date()) {
        opened(url)
        add(TakeBackStep(kind: .quit, name: name, app: url, date: date))
    }

    /// Open again, by whatever way: nothing to bring back.
    func opened(_ url: URL) { steps.removeAll { $0.kind == .quit && $0.app == url } }

    private var isFinderInFront: Bool {
        if let inFinder { return inFinder() }
        return NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder" || Date().timeIntervalSince(finderLeft) < 1.5
    }

    func moved(_ moves: [TakeBackStep.Move], date: Date = Date()) {
        let spotter = MoveSpotter(home: home)
        for move in moves {
            // The user put it back themselves, with ⌘Z in Finder for one.
            if let index = steps.firstIndex(where: { $0.moves.contains(move.reversed) }) {
                steps[index].moves.removeAll { $0 == move.reversed }
                if steps[index].moves.isEmpty { steps.remove(at: index) } else { rename(index) }
                continue
            }
            guard isOn, isFinderInFront, !spotter.isInTrash(move.from) else { continue }
            let kind = spotter.kind(of: move)
            // Files moved together come back together.
            if kind != .rename, let first = steps.first, first.kind == kind, date.timeIntervalSince(first.date) < 1.5,
               let other = first.moves.first, other.to.folder == move.to.folder, other.from.folder == move.from.folder {
                steps[0].moves.append(move)
                rename(0)
            } else {
                add(TakeBackStep(kind: kind, name: (kind == .rename ? move.to : move.from).lastPart, moves: [move], date: date))
            }
        }
    }

    private func rename(_ index: Int) {
        let moves = steps[index].moves
        guard steps[index].kind != .rename else { return }
        steps[index].name = moves.count == 1 ? moves[0].from.lastPart : "\(moves.count) files"
    }

    private func add(_ step: TakeBackStep) {
        steps.insert(step, at: 0)
        steps = Array(fresh(at: step.date).prefix(Self.limit))
    }

    private func fresh(at now: Date) -> [TakeBackStep] { steps.filter { now.timeIntervalSince($0.date) < Self.hours * 3600 } }

    /// The newest step whose name has these words.
    func find(_ words: String) -> TakeBackStep? {
        steps.first { $0.name.localizedCaseInsensitiveContains(words) || $0.moves.contains { $0.from.lastPart.localizedCaseInsensitiveContains(words) } }
    }

    // MARK: Taking back

    /// Takes back one step, or the newest. Pressing twice takes back two, one after the other.
    /// Returns what to tell the user; throws a `ToolFailure` when it could not.
    @discardableResult
    public func run(_ id: UUID? = nil) async throws -> String {
        let before = last
        let work = Task { await before?.value; return try await self.takeBack(id) }
        last = Task { _ = try? await work.value }
        return try await work.value
    }

    private func takeBack(_ id: UUID?) async throws -> String {
        guard isOn else { throw ToolFailure("Undo is off. Turn it on in Settings, Tools") }
        steps = fresh(at: Date())
        guard let step = id.map({ id in steps.first { $0.id == id } }) ?? steps.first else { throw ToolFailure("Nothing to bring back") }
        if let app = step.app {
            guard FileManager.default.fileExists(atPath: app.path) else { forget(step.id); throw ToolFailure("\(step.name) is no longer on this Mac") }
            do { try await open(app) } catch { throw ToolFailure("\(step.name) did not open") }
            forget(step.id)
            return "\(step.name) is open again"
        }
        var left: [TakeBackStep.Move] = [], why: PutBack.Problem?
        let home = home
        for move in step.moves.reversed() {
            let problem = await Task.detached { () -> PutBack.Problem? in
                do throws(PutBack.Problem) { try await PutBack.run(move, home: home); return nil } catch { return error }
            }.value
            guard let problem else { continue }
            why = why ?? problem
            // One that is gone is not worth trying again, unless a newer step moved it on.
            if problem != .gone || steps.first?.id != step.id { left.insert(move, at: 0) }
        }
        if let index = steps.firstIndex(where: { $0.id == step.id }) {
            if left.isEmpty { steps.remove(at: index) } else { steps[index].moves = left; rename(index) }
        }
        if let why { throw ToolFailure(step.moves.count > 1 ? "Not all came back. \(why.text)" : why.text) }
        return step.kind == .rename ? "\(step.moves[0].from.lastPart) has its old name" : "\(step.name) \(step.moves.count == 1 ? "is" : "are") back"
    }
}

/// "I closed Safari by mistake", "put that file back".
@MainActor
public final class TakeBackTool: AgentTool {
    public let spec = ToolSpec(name: "bring_back", description: "Reopens an app the user closed, or puts back a file the user moved, renamed or put in the Trash in Finder. For what the user did themselves; undo_last_action is for what you did.",
                               parameters: [ToolParameter("name", .string, "The app or file they named; leave it out for the latest", required: false)], effect: .action)
    private let store: TakeBack
    public init(store: TakeBack) { self.store = store }

    public func summary(_ arguments: [String: Any]) -> String {
        step(arguments).map { "\($0.verb): \($0.name)" } ?? "Bring back the last thing"
    }

    public func run(_ arguments: [String: Any]) async throws -> String {
        guard name(arguments) == nil || step(arguments) != nil else {
            let known = store.steps.prefix(8).map { "\($0.what): \($0.name)" }.joined(separator: "; ")
            throw ToolFailure("Nothing by that name was closed or moved. " + (known.isEmpty ? "Nothing can be brought back." : "Known: \(known)"))
        }
        return try await store.run(step(arguments)?.id) + "."
    }

    private func name(_ arguments: [String: Any]) -> String? {
        (arguments["name"] as? String)?.trimmingCharacters(in: .whitespaces).nilIfEmpty
    }

    private func step(_ arguments: [String: Any]) -> TakeBackStep? { name(arguments).map(store.find) ?? store.steps.first }
}

private extension String { var nilIfEmpty: String? { isEmpty ? nil : self } }
