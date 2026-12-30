import AppKit
import Foundation
import Testing
@testable import Assistant

@Suite("Clipboard history")
@MainActor
struct ClipsTests {
    /// Never the user's own clipboard.
    private func board(_ fill: (NSPasteboard) -> Void) -> NSPasteboard {
        let board = NSPasteboard.withUniqueName()
        board.clearContents()
        fill(board)
        return board
    }

    @Test("Text, links and files are told apart")
    func kinds() {
        #expect(ClipReader.read(board { $0.setString("  buy milk\nand bread", forType: .string) }, app: nil)?.kind == .text)
        #expect(ClipReader.read(board { $0.setString("https://example.org/a?b=1\n", forType: .string) }, app: nil)?.text == "https://example.org/a?b=1")
        #expect(ClipReader.read(board { $0.setString("see https://example.org", forType: .string) }, app: nil)?.kind == .text)
        let file = ClipReader.read(board { $0.writeObjects([URL(fileURLWithPath: "/tmp/a b.txt") as NSURL]) }, app: nil)
        #expect(file?.kind == .file && file?.paths == ["/tmp/a b.txt"] && file?.text == "a b.txt")
        #expect(ClipReader.read(board { $0.setString(" \n ", forType: .string) }, app: nil) == nil)
    }

    @Test("Marked copies, password apps and known keys are never kept")
    func secrets() {
        for mark in ClipReader.marks {
            let marked = board { $0.setString("hunter2", forType: .string); $0.setData(Data(), forType: .init(mark)) }
            #expect(ClipReader.read(marked, app: nil) == nil, "\(mark)")
        }
        let plain = board { $0.setString("hunter2", forType: .string) }
        #expect(ClipReader.read(plain, app: "com.apple.Passwords") == nil)
        #expect(ClipReader.read(plain, app: "com.apple.Safari") != nil)
        let filler = String(repeating: "a1B2", count: 10)
        for key in ["sk-" + filler, "export KEY=ghp_" + filler, "AKIA" + "ABCDEFGHIJKLMNOP", "AIza" + filler, "-----BEGIN OPENSSH PRIVATE KEY-----\nx",
                    "Bearer eyJ" + filler + ".eyJ" + filler + ".x"] {
            #expect(ClipReader.holdsKey(key), "\(key)")
        }
        for fine in ["ask-me-anything-about-this-topic", "7734f02311ea2c4274ef4fc695e4e6f9d822255b", "task-management-for-everyone", "https://example.org/sk-short"] {
            #expect(!ClipReader.holdsKey(fine), "\(fine)")
        }
    }

    @Test("A repeated copy moves to the top and keeps its pin")
    func repeats() {
        var history = ClipHistory()
        history.add(Clip(kind: .text, text: "one", date: Date(timeIntervalSince1970: 1)))
        history.togglePin(history.clips[0].id)
        history.add(Clip(kind: .text, text: "two", date: Date(timeIntervalSince1970: 2)))
        history.add(Clip(kind: .text, text: "one", date: Date(timeIntervalSince1970: 3)))
        #expect(history.clips.map(\.text) == ["one", "two"])
        #expect(history.clips[0].pinned && history.clips[0].date == Date(timeIntervalSince1970: 3))
    }

    @Test("Old copies and those over the limit go; pinned ones stay")
    func trimming() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        var history = ClipHistory()
        history.add(Clip(kind: .text, text: "kept", date: now.addingTimeInterval(-40 * 86_400), pinned: true))
        history.add(Clip(kind: .text, text: "old", date: now.addingTimeInterval(-8 * 86_400)))
        history.add(Clip(kind: .text, text: "new", date: now.addingTimeInterval(-6 * 86_400)))
        history.expire(days: 7, now: now)
        #expect(history.clips.map(\.text) == ["new", "kept"])
        for index in 0..<(ClipHistory.limit + 5) { history.add(Clip(kind: .text, text: "n\(index)", date: now)) }
        #expect(history.clips.count == ClipHistory.limit + 1)
        #expect(history.clips.contains { $0.text == "kept" } && !history.clips.contains { $0.text == "new" })
    }

    @Test("Search needs every word, ignores accents and capitals, and puts pinned first")
    func search() {
        let history = ClipHistory([
            Clip(kind: .text, text: "Café menu", date: Date(timeIntervalSince1970: 1), pinned: true),
            Clip(kind: .link, text: "https://example.org/menu", date: Date(timeIntervalSince1970: 2)),
            Clip(kind: .file, text: "plan.pdf", paths: ["/Users/x/Invoices/plan.pdf"], date: Date(timeIntervalSince1970: 3)),
        ])
        #expect(history.search("MENU cafe").map(\.text) == ["Café menu"])
        #expect(history.search("menu").map(\.text) == ["Café menu", "https://example.org/menu"])
        #expect(history.search("invoices").map(\.text) == ["plan.pdf"])
        #expect(history.search("").count == 3)
    }

    @Test("Putting a copy back gives the same copy")
    func roundTrip() {
        for clip in [Clip(kind: .text, text: "a\n  b"), Clip(kind: .link, text: "https://example.org"), Clip(kind: .file, text: "x.txt", paths: ["/tmp/x.txt"])] {
            let board = board { ClipReader.write(clip, to: $0) }
            let read = ClipReader.read(board, app: nil)
            #expect(read?.kind == clip.kind && read?.text == clip.text && read?.paths == clip.paths)
        }
    }

    @Test("The assistant's tool finds copies, and says when the history is off")
    func tool() async throws {
        let history = ClipHistory([Clip(kind: .link, text: "https://example.org/a", app: "x", date: Date(timeIntervalSince1970: 2)),
                                   Clip(kind: .text, text: "example words", date: Date(timeIntervalSince1970: 1))])
        let tool = ClipHistoryTool(history: { history }, appName: { _ in "Safari" })
        let links = try await tool.run(["links_only": true])
        #expect(links.contains("from Safari] https://example.org/a") && !links.contains("example words"))
        #expect(try await tool.run(["query": "words"]).hasSuffix("] example words"))
        await #expect(throws: ToolFailure.self) { try await ClipHistoryTool(history: { nil }, appName: { _ in nil }).run([:]) }
        #expect(ToolPicker.pick(for: "what was that link I copied this morning?", from: ["weather", "clipboard_history", "spotlight_search"]).first == "clipboard_history")
    }
}
