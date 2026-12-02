import Foundation
import Testing
@testable import Assistant

@Suite("CloudRequests")
struct CloudRequestsTests {
    private let history = [CloudRequests.Turn(role: "user", text: "hi")]

    private func body(_ request: URLRequest) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
    }

    @Test("Anthropic: endpoint, version, key header, streaming body with fallbacks")
    func anthropic() throws {
        let request = try CloudRequests.anthropicMessages(key: "sk-test", model: "claude-opus-5-5", history: history, system: "sys")
        #expect(request.url?.absoluteString == "https://api.anthropic.com/v1/messages")
        #expect(request.value(forHTTPHeaderField: "x-api-key") == "sk-test")
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2026-10-21")
        #expect(request.value(forHTTPHeaderField: "anthropic-beta") == "server-side-fallback-2026-07-01")
        let json = try body(request)
        #expect(json["model"] as? String == "claude-opus-5-5")
        #expect(json["stream"] as? Bool == true)
        #expect(json["fallbacks"] as? String == "default")
        #expect(json["system"] as? String == "sys")
        #expect((json["messages"] as? [[String: String]]) == [["role": "user", "content": "hi"]])
        // The key travels only in its header, never in the body.
        #expect(!String(decoding: request.httpBody!, as: UTF8.self).contains("sk-test"))
    }

    @Test("OpenAI format: bearer auth, system first, per-service base URL")
    func openAI() throws {
        let request = try CloudRequests.openAIChat(service: .openRouter, key: "k", model: "m", history: history, system: "sys")
        #expect(request.url?.absoluteString == "https://openrouter.ai/api/v1/chat/completions")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer k")
        let messages = try #require(try body(request)["messages"] as? [[String: String]])
        #expect(messages.first == ["role": "system", "content": "sys"])
        #expect(messages.last == ["role": "user", "content": "hi"])
    }

    @Test("Model lists use each family's auth")
    func models() {
        let anthropic = CloudRequests.modelList(service: .anthropic, key: "a")
        #expect(anthropic.url?.absoluteString == "https://api.anthropic.com/v1/models")
        #expect(anthropic.value(forHTTPHeaderField: "x-api-key") == "a")
        let gemini = CloudRequests.modelList(service: .gemini, key: "g")
        #expect(gemini.value(forHTTPHeaderField: "Authorization") == "Bearer g")
        #expect(CloudRequests.modelIDs(Data(#"{"data":[{"id":"b"},{"id":"a"},{"x":1}]}"#.utf8)) == ["b", "a"])
    }

    @Test("Anthropic stream events: text deltas, thinking ignored, refusals and errors surfaced")
    func anthropicChunks() {
        func chunk(_ data: String) -> CloudRequests.AnthropicChunk {
            CloudRequests.anthropicChunk(SSEParser.Event(name: nil, data: data))
        }
        #expect(chunk(#"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Hello"}}"#) == .text("Hello"))
        #expect(chunk(#"{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"hmm"}}"#) == .ignore)
        #expect(chunk(#"{"type":"message_delta","delta":{"stop_reason":"end_turn"}}"#) == .ignore)
        #expect(chunk(#"{"type":"message_delta","delta":{"stop_reason":"refusal"}}"#) == .refused(""))
        #expect(chunk(#"{"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#) == .failed("Overloaded"))
        #expect(chunk("not json") == .ignore)
    }

    @Test("OpenAI stream chunks: content deltas, role-only chunks and [DONE] skipped")
    func openAIChunks() {
        func text(_ data: String) -> String? { CloudRequests.openAIText(SSEParser.Event(name: nil, data: data)) }
        #expect(text(#"{"choices":[{"delta":{"content":"Hi"}}]}"#) == "Hi")
        #expect(text(#"{"choices":[{"delta":{"role":"assistant"}}]}"#) == nil)
        #expect(text("[DONE]") == nil)
    }

    @Test("Error bodies from both families become readable messages")
    func errors() {
        #expect(CloudRequests.errorMessage(Data(#"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#.utf8)) == "invalid x-api-key")
        #expect(CloudRequests.errorMessage(Data(#"{"error":{"message":"Incorrect API key"}}"#.utf8)) == "Incorrect API key")
        #expect(ProviderError.http(status: 401, message: "x").errorDescription == "The API key was rejected. Check it in Settings.")
    }
}

