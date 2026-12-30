import Foundation
import Testing
@testable import Assistant

@Suite("Bringing back closed apps and moved files")
@MainActor
struct TakeBackTests {
    /// A home folder of its own, by its real path, as the file system's events give it.
    private final class Home {
        let path: String
        init() throws {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("take-back-\(UUID().uuidString)")
            for folder in ["Desktop", "Documents", ".Trash"] { try FileManager.default.createDirectory(at: url.appendingPathComponent(folder), withIntermediateDirectories: true) }
            path = realpath(url.path, nil).map { defer { free($0) }; return String(cString: $0) } ?? url.path
        }
        deinit { try? FileManager.default.removeItem(atPath: path) }
        func callAsFunction(_ name: String) -> String { path + "/" + name }
        func write(_ name: String, _ text: String = "x") throws { try text.write(toFile: self(name), atomically: false, encoding: .utf8) }
        func has(_ name: String) -> Bool { FileManager.default.fileExists(atPath: self(name)) }
        func text(_ name: String) -> String? { try? String(contentsOfFile: self(name), encoding: .utf8) }
        /// Moves as another app would: Chirkut's own moves are not watched.
        func mv(_ from: String, _ to: String) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/mv")
            process.arguments = [self(from), self(to)]
            try process.run()
            process.waitUntilExit()
        }
    }

    private final class Opened { var urls: [URL] = [] }

    private func store(_ home: Home, opened: Opened = Opened(), inFinder: Bool = true) -> TakeBack {
        let name = "take-back-tests"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return TakeBack(home: home.path, folders: ["Desktop", "Documents", ".Trash"], defaults: defaults, open: { opened.urls.append($0) }, inFinder: { inFinder })
    }

    private func move(_ home: Home, _ from: String, _ to: String) -> TakeBackStep.Move { .init(from: home(from), to: home(to)) }

    /// What the user is told when it cannot be done.
    private func failure(_ work: () async throws -> String) async -> String? {
        do { _ = try await work(); return nil } catch { return (error as? ToolFailure)?.message }
    }

    // MARK: Spotting

    @Test("A move is the old path and the new one with the same file ID")
    func spots() {
        var spotter = MoveSpotter(home: "/Users/x")
        let now = Date()
        #expect(spotter.add(.init(id: 1, path: "/Users/x/Desktop/a.txt"), at: now) == nil)
        let move = spotter.add(.init(id: 1, path: "/Users/x/Documents/a.txt"), at: now)
        #expect(move == .init(from: "/Users/x/Desktop/a.txt", to: "/Users/x/Documents/a.txt"))
        #expect(spotter.kind(of: .init(from: "/Users/x/Desktop/a", to: "/Users/x/Documents/a")) == .move)
        #expect(spotter.kind(of: .init(from: "/Users/x/Desktop/a", to: "/Users/x/Desktop/b")) == .rename)
        #expect(spotter.kind(of: .init(from: "/Users/x/Desktop/a", to: "/Users/x/.Trash/a")) == .trash)
        _ = spotter.add(.init(id: 2, path: "/Users/x/Desktop/a.txt"), at: now)
        #expect(spotter.add(.init(id: 2, path: "/Users/x/Desktop/b.txt"), at: now + 5) == nil, "too far apart")
    }

    @Test("Saving is not a move, but moving a file made a moment ago is; Chirkut's own moves are left out")
    func saves() {
        var spotter = MoveSpotter(home: "/Users/x")
        let now = Date()
        // Written under one name and renamed at once.
        #expect(spotter.add(.init(id: 1, path: "/Users/x/Desktop/new", created: true), at: now) == nil)
        #expect(spotter.add(.init(id: 1, path: "/Users/x/Desktop/letter.txt"), at: now) == nil)
        // Seen on its own first; macOS still marks it as created when it moves.
        _ = spotter.add(.init(id: 2, path: "/Users/x/Desktop/shot.png", created: true, renamed: false), at: now)
        _ = spotter.add(.init(id: 2, path: "/Users/x/Desktop/shot.png", created: true), at: now + 3)
        #expect(spotter.add(.init(id: 2, path: "/Users/x/Documents/shot.png"), at: now + 3) != nil)
        _ = spotter.add(.init(id: 3, path: "/Users/x/Desktop/c", own: true), at: now)
        #expect(spotter.add(.init(id: 3, path: "/Users/x/Documents/c", own: true), at: now) == nil)
    }

    @Test("Leaves out what is not the user's own file", arguments: [
        "Desktop/.hidden", "Desktop/~$report.docx", "Downloads/film.mp4.crdownload", "Documents/x/node_modules/y.js",
        "Desktop/App.app/Contents/z", "Documents/repo/.git/HEAD", "Documents/repo/.build/a.o",
    ])
    func impersonal(path: String) { #expect(!MoveSpotter(home: "/Users/x").isPersonal("/Users/x/" + path)) }

    @Test("Keeps files, whole apps and the Trash")
    func personal() {
        let spotter = MoveSpotter(home: "/Users/x")
        #expect(spotter.isPersonal("/Users/x/Desktop/App.app") && spotter.isPersonal("/Users/x/.Trash/a.txt") && !spotter.isPersonal("/tmp/a"))
    }

    // MARK: Putting back

    @Test("Goes back, newest first, one per press")
    func back() async throws {
        let home = try Home(), store = store(home)
        try home.write("Documents/new.txt", "one")
        store.moved([move(home, "Desktop/old.txt", "Documents/old.txt")])
        store.moved([move(home, "Documents/old.txt", "Documents/new.txt")], date: Date() + 5)
        #expect(store.steps.map(\.kind) == [.rename, .move])
        async let first = store.run()
        async let second = store.run()
        _ = try await (first, second)
        #expect(home.text("Desktop/old.txt") == "one" && !home.has("Documents/new.txt") && store.steps.isEmpty)
        await #expect(throws: ToolFailure.self) { try await store.run() }
    }

    @Test("Never replaces a file, and keeps the step for later")
    func taken() async throws {
        let home = try Home(), store = store(home)
        try home.write("Desktop/a.txt", "original")
        try home.write("Documents/a.txt", "moved")
        store.moved([move(home, "Desktop/a.txt", "Documents/a.txt")])
        #expect(await failure { try await store.run() } == "Something with that name is already there")
        #expect(home.text("Desktop/a.txt") == "original" && home.text("Documents/a.txt") == "moved" && store.steps.count == 1)
    }

    @Test("Says when the file or its folder is gone; a file that is gone is forgotten")
    func gone() async throws {
        let home = try Home(), store = store(home)
        store.moved([move(home, "Desktop/a.txt", "Documents/a.txt")])
        #expect(await failure { try await store.run() } == "It has been moved or deleted since")
        #expect(store.steps.isEmpty)
        try home.write("Documents/b.txt")
        await #expect(throws: PutBack.Problem.noFolder) { try await PutBack.run(self.move(home, "Desktop/none/b.txt", "Documents/b.txt"), home: home.path) }
        #expect(home.has("Documents/b.txt"))
    }

    @Test("A change of capitals goes back")
    func capitals() async throws {
        let home = try Home()
        try home.write("Desktop/Photo.txt")
        try await PutBack.run(move(home, "Desktop/photo.txt", "Desktop/Photo.txt"), home: home.path)
        #expect(try FileManager.default.contentsOfDirectory(atPath: home("Desktop")) == ["photo.txt"])
    }

    @Test("Files moved together come back together; what cannot come back stays listed")
    func together() async throws {
        let home = try Home(), store = store(home)
        for name in ["a", "b", "c"] { try home.write(".Trash/\(name)") }
        store.moved(["a", "b", "c"].map { move(home, "Desktop/\($0)", ".Trash/\($0)") })
        #expect(store.steps.count == 1 && store.steps[0].name == "3 files" && store.steps[0].kind == .trash)
        try home.write("Desktop/b", "in the way")
        await #expect(throws: ToolFailure.self) { try await store.run() }
        #expect(home.has("Desktop/a") && home.has("Desktop/c") && home.text("Desktop/b") == "in the way" && home.has(".Trash/b"))
        #expect(store.steps.count == 1 && store.steps[0].name == "b")
    }

    @Test("Put back in Finder: nothing left to undo. Moves outside Finder are not listed")
    func byHand() throws {
        let home = try Home(), here = store(home), elsewhere = store(home, inFinder: false)
        here.moved([move(home, "Desktop/a", ".Trash/a")])
        here.moved([move(home, ".Trash/a", "Desktop/a")])
        #expect(here.steps.isEmpty)
        elsewhere.moved([move(home, "Desktop/a", "Documents/a")])
        #expect(elsewhere.steps.isEmpty)
    }

    // MARK: Apps

    @Test("A closed app opens again; opened by hand, it leaves the list")
    func apps() async throws {
        let home = try Home(), opened = Opened(), store = store(home, opened: opened)
        let calculator = URL(fileURLWithPath: "/System/Applications/Calculator.app"), notes = URL(fileURLWithPath: "/System/Applications/Notes.app")
        store.closed("Calculator", at: calculator)
        store.closed("Notes", at: notes)
        store.closed("Calculator", at: calculator)
        #expect(store.steps.map(\.name) == ["Calculator", "Notes"])
        #expect(try await store.run() == "Calculator is open again")
        #expect(opened.urls == [calculator])
        store.opened(notes)
        #expect(store.steps.isEmpty)
        store.closed("Gone", at: URL(fileURLWithPath: home("Gone.app")))
        #expect(await failure { try await store.run() } == "Gone is no longer on this Mac")
    }

    @Test("Kept for a day, fifty at most, and nothing once it is off")
    func limits() async throws {
        let home = try Home(), store = store(home)
        store.closed("Old", at: URL(fileURLWithPath: "/Old.app"), date: Date() - 25 * 3600)
        #expect(await failure { try await store.run() } == "Nothing to bring back")
        for number in 0..<60 { store.closed("\(number)", at: URL(fileURLWithPath: "/\(number).app")) }
        #expect(store.steps.count == TakeBack.limit && store.steps[0].name == "59")
        store.setOn(false)
        store.moved([move(home, "Desktop/a", "Documents/a")])
        #expect(store.steps.isEmpty)
    }

    // MARK: The assistant

    @Test("The assistant brings back what was named, asks nothing, and says what it knows")
    func tool() async throws {
        let home = try Home(), opened = Opened(), store = store(home, opened: opened), tool = TakeBackTool(store: store)
        store.closed("Notes", at: URL(fileURLWithPath: "/System/Applications/Notes.app"))
        store.closed("Calculator", at: URL(fileURLWithPath: "/System/Applications/Calculator.app"))
        #expect(tool.summary(["name": "notes"]) == "Reopen: Notes")
        #expect(!CommitGate.needsAsking(tool: "bring_back", detail: tool.summary(["name": "notes"])))
        #expect(try await tool.run(["name": "notes"]) == "Notes is open again.")
        #expect(await failure { try await tool.run(["name": "Safari"]) } == "Nothing by that name was closed or moved. Known: Closed: Calculator")
        #expect(opened.urls.map(\.lastPathComponent) == ["Notes.app"])
        #expect(ToolPicker.pick(for: "I closed Notes by mistake, open it again", from: ["bring_back", "weather", "open_app"]).contains("bring_back"))
    }

    // MARK: The real file system

    @Test("Real moves are noticed and undone, and the undo is not taken for a new move")
    func live() async throws {
        let home = try Home()
        try home.write("Desktop/letter.txt", "hello")
        let store = store(home)
        store.start()
        defer { store.stop() }
        func wait(_ done: () -> Bool) async { for _ in 0..<100 where !done() { try? await Task.sleep(for: .milliseconds(100)) } }
        // Longer than an event is held back, so writing the file is not in the same batch.
        try await Task.sleep(for: .seconds(1))
        try home.mv("Desktop/letter.txt", ".Trash/letter.txt")
        await wait { !store.steps.isEmpty }
        #expect(store.steps.map(\.kind) == [.trash] && store.steps.first?.name == "letter.txt")
        try await store.run()
        #expect(home.text("Desktop/letter.txt") == "hello")
        try await Task.sleep(for: .seconds(1))
        #expect(store.steps.isEmpty)
    }
}
