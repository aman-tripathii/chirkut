import Foundation
import Testing
@testable import Assistant

/// Answers Fireworks requests from its own table, so it never races another suite's stub.
private final class FireworksStub: URLProtocol {
    nonisolated(unsafe) static var replies: [String: (Int, String)] = [:]
    nonisolated(unsafe) static var asked: [String] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url?.absoluteString ?? ""
        Self.asked.append(url)
        let (status, body) = Self.replies[url] ?? (404, #"{"error":"not found"}"#)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Suite("Typed model ids and the Fireworks model list", .serialized)
struct TypedModelTests {
    @Test("A typed id is trimmed; empty, spaced or absurd text is refused")
    func normalize() {
        #expect(TypedModel.normalize("  accounts/fireworks/models/kimi-k2\n") == "accounts/fireworks/models/kimi-k2")
        #expect(TypedModel.normalize("   ") == nil)
        #expect(TypedModel.normalize("gpt 5") == nil)
        #expect(TypedModel.normalize(String(repeating: "a", count: 201)) == nil)
    }

    @Test("A refresh keeps a typed id the list lacks, and replaces a picked id that vanished")
    func refresh() {
        #expect(TypedModel.afterRefresh(current: "private/model", typed: true, listed: ["a", "b"], fallback: nil) == "private/model")
        #expect(TypedModel.afterRefresh(current: "gone", typed: false, listed: ["a", "b"], fallback: nil) == "a")
        #expect(TypedModel.afterRefresh(current: "gone", typed: false, listed: ["a", "b"], fallback: "b") == "b")
        #expect(TypedModel.afterRefresh(current: "b", typed: false, listed: ["a", "b"], fallback: "a") == "b")
        #expect(TypedModel.afterRefresh(current: nil, typed: false, listed: [], fallback: nil) == nil)
        // An empty list never wipes the model in use.
        #expect(TypedModel.afterRefresh(current: "kept", typed: false, listed: [], fallback: nil) == "kept")
    }

    @Test("The popup shows the model in use even when the list lacks it")
    func options() {
        #expect(TypedModel.options(listed: ["a", "b"], current: "x") == ["x", "a", "b"])
        #expect(TypedModel.options(listed: ["a", "b"], current: "b") == ["a", "b"])
        #expect(TypedModel.options(listed: [], current: nil) == [])
    }

    @Test("Fireworks speaks the OpenAI format at its inference root")
    func fireworksRequests() throws {
        #expect(CloudService.fireworks.baseURL.absoluteString == "https://api.fireworks.ai/inference/v1")
        let chat = try CloudRequests.openAIChat(service: .fireworks, key: "f", model: "m", history: [.init(role: "user", text: "hi")], system: "s")
        #expect(chat.url?.absoluteString == "https://api.fireworks.ai/inference/v1/chat/completions")
        #expect(chat.value(forHTTPHeaderField: "Authorization") == "Bearer f")
        let catalog = CloudRequests.fireworksCatalog(key: "f", pageToken: "t2")
        #expect(catalog.url?.absoluteString == "https://api.fireworks.ai/v1/accounts/fireworks/models?pageSize=200&pageToken=t2")
        #expect(catalog.value(forHTTPHeaderField: "Authorization") == "Bearer f")
    }

    @Test("Catalog pages keep serverless models and hand back the next token")
    func catalogPage() {
        let page = CloudRequests.fireworksModelIDs(Data(#"""
        {"models":[{"name":"accounts/fireworks/models/a","supportsServerless":true},
                   {"name":"accounts/fireworks/models/dedicated","supportsServerless":false},
                   {"name":"accounts/fireworks/models/b"}],
         "nextPageToken":"t2"}
        """#.utf8))
        #expect(page.ids == ["accounts/fireworks/models/a", "accounts/fireworks/models/b"])
        #expect(page.next == "t2")
        #expect(CloudRequests.fireworksModelIDs(Data(#"{"models":[],"nextPageToken":""}"#.utf8)).next == nil)
    }

    @Test("When the OpenAI-format list fails, Fireworks models come from every catalog page")
    func fallback() async throws {
        let store = KeychainStore(service: "app.chirkut.tests.\(UUID().uuidString)")
        try store.save("f", for: CloudService.fireworks.rawValue)
        defer { try? store.delete(CloudService.fireworks.rawValue) }
        let root = "https://api.fireworks.ai/v1/accounts/fireworks/models?pageSize=200"
        FireworksStub.asked = []
        FireworksStub.replies = [
            root: (200, #"{"models":[{"name":"accounts/fireworks/models/z","supportsServerless":true}],"nextPageToken":"p2"}"#),
            root + "&pageToken=p2": (200, #"{"models":[{"name":"accounts/fireworks/models/a","supportsServerless":true}]}"#),
        ]
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FireworksStub.self]
        let models = try await CloudChatProvider.availableModels(for: .fireworks, keychain: store, session: URLSession(configuration: configuration))
        #expect(models == ["accounts/fireworks/models/a", "accounts/fireworks/models/z"])
        #expect(FireworksStub.asked.first == "https://api.fireworks.ai/inference/v1/models")
    }
}
