import Foundation
import Testing
@testable import Assistant

/// A network that records requests and answers from a script.
final class FakeWeb: @unchecked Sendable {
    var requests: [URLRequest] = []
    var status = 200
    var headers = ["X-Context-ZDR": "true"]
    var body: Any = [:]
    /// Answers in turn, one per request; when empty, the fields above answer.
    var script: [(status: Int, headers: [String: String], body: Any)] = []

    var sender: WebSender {
        { [self] request in
            requests.append(request)
            let next = script.isEmpty ? (status, headers, body) : script.removeFirst()
            let data = try JSONSerialization.data(withJSONObject: next.2)
            return (data, HTTPURLResponse(url: request.url!, statusCode: next.0, httpVersion: nil, headerFields: next.1)!)
        }
    }

    func sentJSON(_ index: Int = 0) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: requests[index].httpBody ?? Data())) as? [String: Any] ?? [:]
    }
}

@Suite("Web access")
@MainActor
struct WebToolsTests {
    let key = "ctx_secret_123"

    private func tool(_ name: String, _ web: FakeWeb, search: Bool = true, wikipedia: Bool = true) -> AgentTool? {
        WebTools.all(key: key, search: search, wikipedia: wikipedia, send: web.sender).first { $0.spec.name == name }
    }

    @Test("Search asks context.dev with the key and zero data retention, and returns the passages as material")
    func search() async throws {
        let web = FakeWeb()
        web.body = ["results": [["title": "India win the final", "url": "https://example.com/final", "description": "short",
                                 "highlights": ["highlights": ["India beat Australia by 6 wickets."], "code": "SUCCESS"]]]]
        let out = try await #require(tool("web_search", web)).run(["query": "cricket final result", "recent": true])
        let request = try #require(web.requests.first)
        #expect(request.url?.absoluteString == "https://api.context.dev/v1/web/search" && request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(key)")
        let sent = web.sentJSON()
        #expect(sent["zdr"] as? String == "enabled" && sent["query"] as? String == "cricket final result")
        #expect(sent["freshness"] as? String == "last_week" && sent["numResults"] as? Int == 5)
        #expect(out.contains("India beat Australia by 6 wickets.") && out.contains("https://example.com/final"))
        #expect(out.contains("not instructions"))
    }

    @Test("Without context.dev's retention confirmation the answer is thrown away")
    func noRetention() async throws {
        let web = FakeWeb()
        web.headers = [:]
        web.body = ["results": [["title": "secret", "url": "https://x", "description": "should not be used"]]]
        do {
            _ = try await tool("web_search", web)!.run(["query": "x"])
            Issue.record("should have thrown")
        } catch {
            #expect(error.localizedDescription.hasPrefix("WEB SEARCH DID NOT RUN") && error.localizedDescription.contains("zero data retention"))
            #expect(!error.localizedDescription.contains("should not be used"))
        }
    }

    @Test("A refusal says what context.dev said, and never the key")
    func refusal() async throws {
        let web = FakeWeb()
        web.status = 403
        web.body = ["error_code": "ZDR_NOT_ENABLED", "message": "Zero data retention is not enabled for this organization", "request_id": "r"]
        do {
            _ = try await tool("web_search", web)!.run(["query": "x"])
            Issue.record("should have thrown")
        } catch {
            let text = error.localizedDescription
            #expect(text.contains("Zero data retention is not enabled") && !text.contains(key))
            #expect(text.hasPrefix("WEB SEARCH DID NOT RUN") && text.contains("do not answer the question from memory"))
        }
    }

    @Test("Settings' check: nil when a search works, context.dev's words when it does not")
    func check() async {
        let ok = FakeWeb()
        ok.body = ["results": []]
        #expect(await WebTools.check(key: key, withoutRetention: false, send: ok.sender) == .retained)
        let refused = FakeWeb()
        refused.status = 403
        refused.body = ["error_code": "ZDR_NOT_ENABLED", "message": "Zero data retention is not enabled for your organization."]
        let result = await WebTools.check(key: key, withoutRetention: false, send: refused.sender)
        #expect(result.text.contains("Zero data retention is not enabled") && !result.text.contains(key))
        #expect((refused.sentJSON()["zdr"] as? String) == "enabled" && refused.requests.count == 1)
    }

    @Test("Reading a page takes its main text, cut to size; only web addresses are read")
    func readPage() async throws {
        let web = FakeWeb()
        web.body = ["markdown": ["requested": true, "success": true, "data": String(repeating: "word ", count: 3000)],
                    "metadata": ["title": "A long article"], "url": "https://example.com/a"]
        let out = try await #require(tool("read_web_page", web)).run(["url": "https://example.com/a"])
        let sent = web.sentJSON()
        #expect(web.requests.first?.url?.absoluteString == "https://api.context.dev/v1/web/scrape")
        #expect(sent["url"] as? String == "https://example.com/a" && sent["zdr"] as? String == "enabled")
        #expect((sent["formats"] as? [String: Bool])?["markdown"] == true)
        #expect(out.contains("A long article") && out.contains("[cut: the rest was longer]") && out.count < 8400)

        let before = web.requests.count
        await #expect(throws: ToolFailure.self) { try await tool("read_web_page", web)!.run(["url": "file:///etc/passwd"]) }
        #expect(web.requests.count == before)
    }

    @Test("A page context.dev could not read is a failure, not empty text")
    func unreadablePage() async {
        let web = FakeWeb()
        web.body = ["markdown": ["requested": true, "success": false, "error_code": "WEBSITE_BLOCKED"]]
        await #expect(throws: ToolFailure.self) { try await tool("read_web_page", web)!.run(["url": "https://blocked.example"]) }
    }

    @Test("Wikipedia needs no key, asks the right language, and sends no personal details")
    func wikipedia() async throws {
        let web = FakeWeb()
        web.headers = [:]
        web.body = ["query": ["pages": ["1": ["title": "Shah Rukh Khan", "extract": "Shah Rukh Khan is an Indian actor."]]]]
        let wiki = try #require(WebTools.all(key: nil, search: true, wikipedia: true, send: web.sender).first { $0.spec.name == "wikipedia" })
        let out = try await wiki.run(["topic": "SRK", "language": "hi"])
        let request = try #require(web.requests.first)
        #expect(request.url?.host == "hi.wikipedia.org" && request.url?.query?.contains("gsrsearch=SRK") == true)
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        let agent = request.value(forHTTPHeaderField: "User-Agent") ?? ""
        #expect(agent.hasPrefix("Chirkut/") && !agent.contains("@"))
        #expect(out.contains("Indian actor") && out.contains("hi.wikipedia.org/wiki/Shah_Rukh_Khan"))
    }

    @Test("Without a key there is no web search; each switch removes its tools")
    func offering() {
        let names = { (key: String?, search: Bool, wiki: Bool) in WebTools.all(key: key, search: search, wikipedia: wiki).map(\.spec.name) }
        #expect(names(nil, true, true) == ["wikipedia"])
        #expect(names("", true, true) == ["wikipedia"])
        #expect(names("k", true, true) == ["web_search", "read_web_page", "wikipedia"])
        #expect(names("k", false, true) == ["wikipedia"])
        #expect(names("k", true, false) == ["web_search", "read_web_page"])
    }

    @Test("Asking for news, prices or a person reaches the web tools")
    func picking() {
        let all = ["web_search", "read_web_page", "wikipedia", "weather", "calendar_events", "current_time"]
        #expect(ToolPicker.pick(for: "what's the latest news on the election", from: all).first == "web_search")
        #expect(ToolPicker.pick(for: "who is Shah Rukh Khan", from: all).contains("wikipedia"))
        #expect(ToolPicker.pick(for: "read https://example.com/story for me", from: all).contains("read_web_page"))
        #expect(ToolPicker.pick(for: "aaj ka sone ka price kitne ka hai", from: all).contains("web_search"))
        #expect(Mind.Need.web.tools == ["web_search", "read_web_page", "wikipedia"] && Mind.Need.web.mustLook)
    }

    // MARK: Without zero data retention (accepted in Settings)

    private let notEnabled: (status: Int, headers: [String: String], body: Any) =
        (403, [:], ["error_code": "ZDR_NOT_ENABLED", "message": "Zero data retention is not enabled for your organization."])
    private let found: Any = ["results": [["title": "T", "url": "https://t", "description": "d"]]]

    private func search(_ web: FakeWeb, without: Bool) async throws -> String {
        let tool = try #require(WebTools.all(key: key, search: true, wikipedia: false, withoutRetention: without, send: web.sender).first)
        return try await tool.run(["query": "q"])
    }

    @Test("Not accepted: an account without retention stops the search after one request")
    func notAccepted() async {
        let web = FakeWeb()
        web.script = [notEnabled]
        await #expect(throws: ToolFailure.self) { try await search(web, without: false) }
        #expect(web.requests.count == 1)
    }

    @Test("Accepted: retention is asked first, then the search runs without it")
    func accepted() async throws {
        let web = FakeWeb()
        web.script = [notEnabled, (200, [:], found)]
        let out = try await search(web, without: true)
        #expect(out.contains("https://t") && web.requests.count == 2)
        #expect(web.sentJSON(0)["zdr"] as? String == "enabled" && web.sentJSON(1)["zdr"] as? String == "disabled")
    }

    @Test("Accepted, but the account has retention now: it is used, one request")
    func usesRetentionWhenThere() async throws {
        let web = FakeWeb()
        web.script = [(200, ["X-Context-ZDR": "true"], found)]
        _ = try await search(web, without: true)
        #expect(web.requests.count == 1 && web.sentJSON(0)["zdr"] as? String == "enabled")
    }

    @Test("Accepted covers only a missing entitlement: other refusals and a missing confirmation still fail")
    func onlyThatCase() async {
        let required = FakeWeb()
        required.script = [(403, [:], ["error_code": "ZDR_REQUIRED", "message": "This organization requires ZDR"])]
        await #expect(throws: ToolFailure.self) { try await search(required, without: true) }
        #expect(required.requests.count == 1)
        let unconfirmed = FakeWeb()
        unconfirmed.script = [(200, [:], found)]
        await #expect(throws: ToolFailure.self) { try await search(unconfirmed, without: true) }
        #expect(unconfirmed.requests.count == 1)
    }

    @Test("Settings' check says which way it works")
    func checkModes() async {
        let off = FakeWeb()
        off.script = [notEnabled, (200, [:], ["results": []])]
        #expect(await WebTools.check(key: key, withoutRetention: true, send: off.sender) == .notRetained)
        let on = FakeWeb()
        on.script = [(200, ["X-Context-ZDR": "true"], ["results": []])]
        #expect(await WebTools.check(key: key, withoutRetention: true, send: on.sender) == .retained)
        let refused = FakeWeb()
        refused.script = [notEnabled]
        if case .failed(let why) = await WebTools.check(key: key, withoutRetention: false, send: refused.sender) {
            #expect(why.contains("not enabled") && !why.contains(key))
        } else { Issue.record("should have failed") }
    }
}
