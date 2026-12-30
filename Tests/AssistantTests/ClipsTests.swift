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

    private func picture(_ width: Int, _ height: Int, as type: NSBitmapImageRep.FileType) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                   isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return rep.representation(using: type, properties: [:])!
    }

    private func images(_ body: (ClipImages, URL) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("clips-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try await body(ClipImages(folder: folder), folder)
    }

    @Test("A picture is read only when nothing better is on the clipboard")
    func readsPictures() {
        let png = picture(4, 4, as: .png)
        #expect(ClipReader.readImage(board { $0.setData(png, forType: .png) }, app: nil) == png)
        #expect(ClipReader.readImage(board { $0.setData(picture(4, 4, as: .tiff), forType: .tiff) }, app: nil) != nil)
        #expect(ClipReader.readImage(board { $0.setData(png, forType: .png); $0.setString("A1", forType: .string) }, app: nil) == nil)
        #expect(ClipReader.readImage(board { $0.setData(png, forType: .png); $0.setData(Data(), forType: ClipReader.transient) }, app: nil) == nil)
        #expect(ClipReader.readImage(board { $0.setData(png, forType: .png) }, app: "com.apple.Passwords") == nil)
    }

    @Test("Pictures become PNG files only the user can read, one per content, swept when unused")
    func keepsPictures() async throws {
        try await images { images, folder in
            let ready = try #require(ClipImages.prepare(picture(300, 200, as: .tiff)))
            #expect(ready.width == 300 && ready.height == 200)
            #expect(ClipImages.prepare(Data("no picture".utf8)) == nil && ClipImages.prepare(picture(1, 1, as: .png)) == nil)
            try images.keep(ready); try images.keep(ready)
            let other = try #require(ClipImages.prepare(picture(30, 20, as: .png)))
            try images.keep(other)
            #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 2)
            let mode = try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(ready.name).path)[.posixPermissions] as? Int
            #expect(mode == 0o600)
            #expect(images.thumbnail(ready.name, pixels: 60)?.width == 60)

            let clip = Clip(picture: ready, app: nil)
            let board = board { #expect(ClipReader.write(clip, to: $0, images: images)) }
            #expect(ClipReader.readImage(board, app: nil) == ready.png)
            // Apps that only take TIFF still get the picture.
            #expect(NSImage(pasteboard: board)?.size.width == 300)

            images.sweep(keeping: [other.name])
            #expect(images.data(ready.name) == nil && images.data(other.name) != nil)
            // A lost picture must not empty the clipboard.
            let kept = self.board { $0.setString("still here", forType: .string) }
            #expect(!ClipReader.write(clip, to: kept, images: images) && kept.string(forType: .string) == "still here")
        }
    }

    @Test("Pictures are found by their words, limited in number, and dropped when they show a key")
    func pictureHistory() {
        func clip(_ index: Int) -> Clip { Clip(kind: .image, text: "Image 10 × 10", date: Date(timeIntervalSince1970: Double(index)), image: "\(index).png") }
        var history = ClipHistory()
        history.add(Clip(kind: .text, text: "older text", date: Date(timeIntervalSince1970: 0)))
        for index in 1...(ClipHistory.imageLimit + 3) { history.add(clip(index)) }
        #expect(history.imageNames.count == ClipHistory.imageLimit && !history.imageNames.contains("3.png") && history.search("older").count == 1)
        history.setWords("Boarding pass\nGate 12", for: "9.png")
        #expect(history.search("gate boarding").map(\.image) == ["9.png"] && history.search("gate").first?.line == "Boarding pass")
        history.setWords("", for: "11.png")
        #expect(history.clips.first { $0.image == "11.png" }?.line == "Image 10 × 10")
        history.add(clip(9))
        #expect(history.clips[0].words == "Boarding pass\nGate 12")
        history.setWords("key sk-" + String(repeating: "a1B2", count: 10), for: "10.png")
        #expect(!history.imageNames.contains("10.png"))
    }

    @Test("A history saved before pictures still opens")
    func olderFile() throws {
        let old = #"[{"id":"7B0C3C5E-52F6-4B7C-9B0E-0C2B7B0C3C5E","kind":"text","text":"a","paths":[],"date":0,"pinned":true}]"#
        #expect(try JSONDecoder().decode([Clip].self, from: Data(old.utf8)).first?.text == "a")
    }
}
