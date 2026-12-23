import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import Assistant

@Suite("Vision tools")
@MainActor
struct VisionToolsTests {
    private func folder(_ files: [String]) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vision-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for file in files { FileManager.default.createFile(atPath: dir.appendingPathComponent(file).path, contents: Data()) }
        return dir
    }

    @Test("The vision file is found beside the model by its name without the quantisation")
    func visionFileNaming() throws {
        let dir = try folder(["gemma-4-E4B-it-Q4_K_M.gguf", "mmproj-gemma-4-E4B-it-F16.gguf", "LFM3-1.7B-Q4_K_M.gguf"])
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(LlamaServer.visionFile(for: dir.appendingPathComponent("gemma-4-E4B-it-Q4_K_M.gguf"))?.lastPathComponent == "mmproj-gemma-4-E4B-it-F16.gguf")
        #expect(LlamaServer.visionFile(for: dir.appendingPathComponent("gemma-4-E4B-it-UD-Q4_K_XL.gguf"))?.lastPathComponent == "mmproj-gemma-4-E4B-it-F16.gguf")
        #expect(LlamaServer.visionFile(for: dir.appendingPathComponent("LFM3-1.7B-Q4_K_M.gguf")) == nil)
    }

    @Test("The server gets --mmproj with a vision file and --no-mmproj without one")
    func serverArguments() {
        let seeing = LlamaServer.arguments(model: "/m/q.gguf", port: 1, key: "k", vision: "/m/mmproj-q.gguf")
        #expect(seeing.contains("--mmproj") && seeing.contains("/m/mmproj-q.gguf") && !seeing.contains("--no-mmproj"))
        let blind = LlamaServer.arguments(model: "/m/q.gguf", port: 1, key: "k")
        #expect(blind.contains("--no-mmproj") && !blind.contains("--mmproj"))
    }

    @Test("The tool-call add-on is found beside its own model only, and never taken for the vision file")
    func adapterFileNaming() throws {
        let dir = try folder(["gemma-4-E4B-it-Q4_K_M.gguf", "mmproj-gemma-4-E4B-it-F16.gguf",
                              "lora-gemma-4-E4B-it-tools.gguf", "LFM3-1.7B-Q4_K_M.gguf"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let gemma = dir.appendingPathComponent("gemma-4-E4B-it-Q4_K_M.gguf")
        #expect(LlamaServer.adapterFile(for: gemma)?.lastPathComponent == "lora-gemma-4-E4B-it-tools.gguf")
        #expect(LlamaServer.visionFile(for: gemma)?.lastPathComponent == "mmproj-gemma-4-E4B-it-F16.gguf")
        #expect(LlamaServer.adapterFile(for: dir.appendingPathComponent("LFM3-1.7B-Q4_K_M.gguf")) == nil)
        #expect(LlamaServer.anyAdapter(in: dir))
        let empty = try folder(["gemma-4-E4B-it-Q4_K_M.gguf"])
        defer { try? FileManager.default.removeItem(at: empty) }
        #expect(!LlamaServer.anyAdapter(in: empty))
    }

    @Test("The server gets --lora only with an add-on, and keeps its vision file either way")
    func adapterArguments() {
        let with = LlamaServer.arguments(model: "/m/q.gguf", port: 1, key: "k", vision: "/m/mmproj-q.gguf", adapter: "/m/lora-q.gguf")
        #expect(with.firstIndex(of: "--lora").map { with[$0 + 1] } == "/m/lora-q.gguf")
        #expect(with.contains("--mmproj"))
        let without = LlamaServer.arguments(model: "/m/q.gguf", port: 1, key: "k", vision: "/m/mmproj-q.gguf")
        #expect(!without.contains("--lora"))
    }

    @Test("A point from 0 to 1000 lands inside the window, clamped at its edges")
    func placeMapping() {
        let window = CGRect(x: 100, y: 200, width: 800, height: 400)
        #expect(LookTool.place(x: 0, y: 0, in: window) == CGPoint(x: 100, y: 200))
        #expect(LookTool.place(x: 500, y: 500, in: window) == CGPoint(x: 500, y: 400))
        #expect(LookTool.place(x: 1000, y: 1000, in: window) == CGPoint(x: 900, y: 600))
        #expect(LookTool.place(x: -50, y: 2000, in: window) == CGPoint(x: 100, y: 600))
    }

    @Test("A box from the model becomes its centre, in any spelling with four numbers")
    func boxCentre() throws {
        let centre = try #require(LookTool.centre(ofBox: "[303, 564, 532, 744]"))
        #expect(centre.x == 654 && centre.y == 417.5)
        #expect(LookTool.centre(ofBox: #"{"box_2d": [0, 0, 1000, 1000]}"#).map { [$0.x, $0.y] } == [500, 500])
        #expect(LookTool.centre(ofBox: "303 564 532") == nil)
        #expect(LookTool.centre(ofBox: "the red one") == nil)
    }

    @Test("The picture is a JPEG no larger than the long side, keeping its shape")
    func jpegScaling() throws {
        let context = try #require(CGContext(data: nil, width: 2000, height: 1000, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 2000, height: 1000))
        let image = try #require(context.makeImage())
        let jpeg = try #require(LookTool.jpeg(image, longSide: 896))
        #expect(jpeg.prefix(2) == Data([0xFF, 0xD8]))
        let source = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
        let small = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(small.width == 896 && small.height == 448)
        let tiny = try #require(CGContext(data: nil, width: 300, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage())
        let tinyJPEG = try #require(LookTool.jpeg(tiny, longSide: 896))
        let kept = try #require(CGImageSourceCreateWithData(tinyJPEG as CFData, nil))
        #expect(CGImageSourceCreateImageAtIndex(kept, 0, nil)?.width == 300)   // never enlarged
    }

    @Test("Only the newest picture goes to the model, as an image part after the tool results")
    func pictureOnTheWire() throws {
        var old = ToolResult(callID: "a", name: "look_at_window", content: "first", isError: false)
        old.image = Data([1, 2, 3])
        var new = ToolResult(callID: "b", name: "look_at_window", content: "second", isError: false)
        new.image = Data([4, 5, 6])
        let wire = AgentWire.openAIMessages([
            .user("draw\n\n(Not said by the user: It is now Wednesday.)"),
            .assistant(text: "", calls: [ToolCall(id: "a", name: "look_at_window", arguments: "{}")], rawAnthropic: nil),
            .results([old]),
            .user("(Not said by the user: you said it was done, but no action tool has run.)"),
            .assistant(text: "", calls: [ToolCall(id: "b", name: "look_at_window", arguments: "{}")], rawAnthropic: nil),
            .results([new]),
        ], system: "s")
        let pictures = wire.compactMap { $0["content"] as? [[String: Any]] }
            .flatMap { $0 }.compactMap { ($0["image_url"] as? [String: Any])?["url"] as? String }
        #expect(pictures == ["data:image/jpeg;base64," + Data([4, 5, 6]).base64EncodedString()])
        // The picture message comes after the tool message it belongs to.
        let toolIndex = try #require(wire.lastIndex { $0["role"] as? String == "tool" })
        let pictureIndex = try #require(wire.lastIndex { $0["content"] is [[String: Any]] })
        #expect(pictureIndex == toolIndex + 1 && wire[pictureIndex]["role"] as? String == "user")
        // The picture comes before its words: Gemma places things far better that way.
        #expect((wire[pictureIndex]["content"] as? [[String: Any]])?.first?["type"] as? String == "image_url")
        // ...and the request again after it, without Chirkut's notes or reminders.
        #expect((wire[pictureIndex]["content"] as? [[String: Any]])?.last?["text"] as? String == "The picture from look_at_window. The request: draw")
    }

    @Test("A named control is found by its label, whatever words come around it; a drawing is not")
    func namedControl() {
        func tab(_ label: String, x: CGFloat) -> UIEntry {
            UIEntry(identity: UIIdentity(role: "AXRadioButton", subrole: "AXTabButton", label: label, identifier: ""), occurrence: 1, total: 1,
                    value: "off", enabled: true, frame: CGRect(x: x, y: 10, width: 60, height: 20))
        }
        let entries = [tab("Mail", x: 0), tab("Canvas", x: 100), tab("Settings", x: 200)]
        let kind = entries[0].kind
        for what in ["Canvas", "Canvas tab", "the Canvas tab", "\u{201C}Canvas\u{201D} " + kind, "'canvas'"] {
            #expect(ClickAtTool.named(what, in: entries)?.identity.label == "Canvas", "\(what)")
        }
        #expect(ClickAtTool.named("the red circle", in: entries) == nil)
        #expect(ClickAtTool.named("tab", in: entries) == nil)
        #expect(ClickAtTool.named("Canvas", in: entries + [tab("Canvas", x: 300)]) == nil)   // two of them: the box decides
    }

    @Test("Trimming the history keeps the picture, so a nudge after a look still has it")
    func fittedKeepsPicture() {
        var look = ToolResult(callID: "a", name: "look_at_window", content: String(repeating: "x", count: 900), isError: false)
        look.image = Data([7])
        let fitted = AgentRunner.fitted([.user("click it"), .assistant(text: "", calls: [ToolCall(id: "a", name: "look_at_window", arguments: "{}")], rawAnthropic: nil),
                                         .results([look]), .assistant(text: "I need to switch tabs first.", calls: [], rawAnthropic: nil)], to: 14_000)
        let kept = fitted.compactMap { if case .results(let results) = $0 { results.first } else { nil } }.first
        #expect(kept?.image == Data([7]))
    }

    @Test("click_at refuses before a look, and is a low-risk action that does not ask")
    func clickNeedsALook() {
        let store = VisionStore()
        let click = ClickAtTool(store: store)
        #expect(click.precheck(["box_2d": "[1, 1, 2, 2]"]) != nil)
        store.window = CGRect(x: 0, y: 0, width: 10, height: 10)
        #expect(click.precheck(["box_2d": "[1, 1, 2, 2]"]) == nil)
        #expect(click.precheck(["box_2d": "middle"]) != nil)
        #expect(click.spec.effect == .action)
    }
}
