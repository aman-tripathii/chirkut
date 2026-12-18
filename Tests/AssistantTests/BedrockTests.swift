import Foundation
import Testing
@testable import Assistant

/// Answers Bedrock requests from its own table, so it never races another suite's stub.
private final class BedrockStub: URLProtocol {
    nonisolated(unsafe) static var replies: [String: (Int, String)] = [:]
    nonisolated(unsafe) static var auth: [String] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.auth.append(request.value(forHTTPHeaderField: "Authorization") ?? "")
        let (status, body) = Self.replies[request.url?.absoluteString ?? ""] ?? (403, #"{"message":"not allowed"}"#)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Suite("Amazon Bedrock: region, OpenAI-format endpoint, and the model list", .serialized)
struct BedrockTests {
    let models = "https://bedrock.us-east-1.amazonaws.com/foundation-models?byOutputModality=TEXT"
    let profiles = "https://bedrock.us-east-1.amazonaws.com/inference-profiles?type=SYSTEM_DEFINED&maxResults=1000"

    func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BedrockStub.self]
        return URLSession(configuration: configuration)
    }

    @Test("Only real region names reach the host name")
    func regions() {
        #expect(Bedrock.valid("eu-central-1") == "eu-central-1")
        #expect(Bedrock.valid("us-gov-west-1") == "us-gov-west-1")
        #expect(Bedrock.valid("evil.com/x") == nil)
        #expect(Bedrock.valid("us-east-1.attacker.net#") == nil)
        #expect(Bedrock.valid(nil) == nil)
        #expect(Bedrock.runtimeURL(region: "ap-south-1").absoluteString == "https://bedrock-runtime.ap-south-1.amazonaws.com/openai/v1")
        #expect(Bedrock.runtimeURL(region: "bad region").absoluteString == "https://bedrock-runtime.us-east-1.amazonaws.com/openai/v1")
    }

    @Test("Chat goes to the regional OpenAI-format endpoint with the key as a Bearer token")
    func chat() throws {
        let request = try CloudRequests.openAIChat(baseURL: Bedrock.runtimeURL(region: "us-west-2"), key: "k", model: "openai.gpt-oss-120b-1:0",
                                                   history: [.init(role: "user", text: "hi")], system: "s")
        #expect(request.url?.absoluteString == "https://bedrock-runtime.us-west-2.amazonaws.com/openai/v1/chat/completions")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer k")
    }

    @Test("Model summaries keep on-demand models that are not legacy")
    func modelSummaries() {
        let ids = CloudRequests.bedrockModelIDs(Data(#"""
        {"modelSummaries":[
          {"modelId":"amazon.nova-pro-v1:0","inferenceTypesSupported":["ON_DEMAND"],"modelLifecycle":{"status":"ACTIVE"}},
          {"modelId":"anthropic.claude-x","inferenceTypesSupported":["INFERENCE_PROFILE"]},
          {"modelId":"old.model","inferenceTypesSupported":["ON_DEMAND"],"modelLifecycle":{"status":"LEGACY"}},
          {"modelId":"no.types"}]}
        """#.utf8))
        #expect(ids == ["amazon.nova-pro-v1:0", "no.types"])
    }

    @Test("Inference profiles skip inactive ones and hand back the next token")
    func profilePage() {
        let page = CloudRequests.bedrockProfileIDs(Data(#"""
        {"inferenceProfileSummaries":[{"inferenceProfileId":"us.anthropic.claude-a","status":"ACTIVE"},
                                      {"inferenceProfileId":"us.gone","status":"INACTIVE"}],"nextToken":"n2"}
        """#.utf8))
        #expect(page.ids == ["us.anthropic.claude-a"])
        #expect(page.next == "n2")
    }

    @Test("Models and every profile page are merged, sorted and deduplicated")
    func merged() async throws {
        BedrockStub.auth = []
        BedrockStub.replies = [
            models: (200, #"{"modelSummaries":[{"modelId":"b.model","inferenceTypesSupported":["ON_DEMAND"]}]}"#),
            profiles: (200, #"{"inferenceProfileSummaries":[{"inferenceProfileId":"us.a","status":"ACTIVE"}],"nextToken":"n2"}"#),
            profiles + "&nextToken=n2": (200, #"{"inferenceProfileSummaries":[{"inferenceProfileId":"b.model","status":"ACTIVE"}]}"#),
        ]
        let ids = try await CloudChatProvider.bedrockModels(key: "k", region: "us-east-1", session: session())
        #expect(ids == ["b.model", "us.a"])
        #expect(BedrockStub.auth.allSatisfy { $0 == "Bearer k" })
    }

    @Test("One list failing is enough to go on; both failing shows the first error")
    func failures() async throws {
        BedrockStub.replies = [profiles: (200, #"{"inferenceProfileSummaries":[{"inferenceProfileId":"us.a"}]}"#)]
        #expect(try await CloudChatProvider.bedrockModels(key: "k", region: "us-east-1", session: session()) == ["us.a"])
        BedrockStub.replies = [:]
        await #expect(throws: ProviderError.http(status: 403, message: "not allowed")) {
            try await CloudChatProvider.bedrockModels(key: "k", region: "us-east-1", session: session())
        }
    }
}
