import Foundation
import Testing
@testable import Assistant

/// Step F's tools against a fake browser: refs, the identity sent back, undo, and refusals.
@Suite("Browser tools")
@MainActor
struct BrowserToolsTests {
    @MainActor final class FakeBrowser {
        var calls: [(String, [String: any Sendable])] = []
        var replies: [String: String] = [:]

        lazy var call: BrowserCall = { [unowned self] method, params in
            calls.append((method, params))
            return Data((replies[method] ?? "{}").utf8)
        }
    }

    private let page = #"{"tabId":4,"url":"https://example.com/form","title":"Form","elements":[{"role":"textbox","name":"Email","identifier":"email","value":"old@x.com","enabled":true},{"role":"button","name":"Send","identifier":"","value":null,"enabled":true},{"role":"button","name":"Send","identifier":"","value":null,"enabled":true}]}"#

    private func tools(_ browser: FakeBrowser, log: AssistantUndoLog = AssistantUndoLog()) -> [String: AgentTool] {
        Dictionary(uniqueKeysWithValues: BrowserTools.all(call: browser.call, log: log).map { ($0.spec.name, $0) })
    }

    private func snapshotID(_ text: String) -> String {
        String(text.split(separator: " ")[1].prefix(4))
    }

    @Test("A snapshot lists refs; a click sends the role, name and which lookalike it was")
    func clickTarget() async throws {
        let browser = FakeBrowser()
        browser.replies["snapshot"] = page
        let all = tools(browser)
        let text = try await all["browser_snapshot"]!.run([:])
        let id = snapshotID(text)
        #expect(text.contains("\(id):e1 textbox \u{201C}Email\u{201D} = \u{201C}old@x.com\u{201D}"))
        #expect(text.contains("\(id):e3 button \u{201C}Send\u{201D}"))

        #expect(all["browser_click"]!.summary(["ref": "\(id):e3"]) == "Click the button \u{201C}Send\u{201D} on example.com")
        _ = try await all["browser_click"]!.run(["ref": "\(id):e3"])
        let (method, params) = browser.calls.last!
        #expect(method == "click")
        #expect(params["tabId"] as? Int == 4)
        #expect(params["url"] as? String == "https://example.com/form")
        let target = params["target"] as? [String: any Sendable]
        #expect(target?["occurrence"] as? Int == 1)
        #expect(target?["total"] as? Int == 2)
        #expect(target?["name"] as? String == "Send")
    }

    @Test("Typing records an undo that puts the old text back")
    func typeUndo() async throws {
        let browser = FakeBrowser()
        browser.replies["snapshot"] = page
        browser.replies["type"] = #"{"before":"old@x.com"}"#
        let log = AssistantUndoLog()
        let all = tools(browser, log: log)
        let id = snapshotID(try await all["browser_snapshot"]!.run([:]))
        _ = try await all["browser_type"]!.run(["ref": "\(id):e1", "text": "new@x.com", "replace": true])
        _ = try await log.undoLast()
        let (method, params) = browser.calls.last!
        #expect(method == "type")
        #expect(params["text"] as? String == "old@x.com")
        #expect(params["replace"] as? Bool == true)
    }

    @Test("Stale refs and non-text targets are refused before any approval card")
    func refusals() async throws {
        let browser = FakeBrowser()
        browser.replies["snapshot"] = page
        var asked = 0
        let runner = AgentRunner(backend: ScriptedBackend([]), tools: BrowserTools.all(call: browser.call, log: AssistantUndoLog()))
        runner.approve = { _, _ in asked += 1; return true }

        let stale = await runner.execute(ToolCall(id: "a", name: "browser_click", arguments: #"{"ref":"wzzz:e1"}"#))
        #expect(stale.isError && stale.content.contains("older snapshot"))

        let snap = await runner.execute(ToolCall(id: "b", name: "browser_snapshot", arguments: "{}"))
        let id = snapshotID(snap.content)
        let notText = await runner.execute(ToolCall(id: "c", name: "browser_type", arguments: #"{"ref":"\#(id):e2","text":"x"}"#))
        #expect(notText.isError && notText.content.contains("not a text field"))
        #expect(asked == 0)
        #expect(!browser.calls.contains { $0.0 == "click" || $0.0 == "type" })
    }
}
