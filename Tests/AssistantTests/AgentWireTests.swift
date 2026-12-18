import Foundation
import Testing
@testable import Assistant

@Suite("Agent wire formats")
@MainActor
struct AgentWireTests {
    private let spec = ToolSpec(name: "spotlight_search", description: "Find files",
                                parameters: [ToolParameter("query", .string, "Words"),
                                             ToolParameter("limit", .integer, "How many", required: false)])

    private func event(_ json: String) -> SSEParser.Event { SSEParser.Event(name: nil, data: json) }

    @Test("Anthropic tools stream eagerly with a JSON schema; results go back as tool_result")
    func anthropicShape() throws {
        let tool = try #require(AgentWire.anthropicTools([spec]).first)
        #expect(tool["eager_input_streaming"] as? Bool == true)
        let schema = try #require(tool["input_schema"] as? [String: Any])
        #expect(schema["required"] as? [String] == ["query"])
        let wire = AgentWire.anthropicMessages([.results([ToolResult(callID: "toolu_1", name: "x", content: "no", isError: true)])])
        let block = try #require((wire.first?["content"] as? [[String: Any]])?.first)
        #expect(block["type"] as? String == "tool_result" && block["tool_use_id"] as? String == "toolu_1")
        #expect(block["is_error"] as? Bool == true)
    }

    @Test("A Claude turn is rebuilt from its stream and echoed back unchanged")
    func anthropicStream() throws {
        var acc = AgentWire.AnthropicAccumulator()
        for line in [
            #"{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Let me look."}}"#,
            #"{"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"toolu_9","name":"spotlight_search","input":{}}}"#,
            #"{"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\"query\":"}}"#,
            #"{"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"\"receipts\"}"}}"#,
            #"{"type":"message_delta","delta":{"stop_reason":"tool_use"}}"#,
        ] { _ = acc.feed(event(line)) }
        let turn = acc.turn()
        #expect(turn.text == "Let me look.")
        #expect(turn.calls == [ToolCall(id: "toolu_9", name: "spotlight_search", arguments: #"{"query":"receipts"}"#)])
        #expect(turn.stopReason == "tool_use")
        let echoed = AgentWire.anthropicMessages([.assistant(text: turn.text, calls: turn.calls, rawAnthropic: turn.rawAnthropic)])
        let blocks = try #require(echoed.first?["content"] as? [[String: Any]])
        #expect(blocks.count == 2)
        #expect((blocks[1]["input"] as? [String: Any])?["query"] as? String == "receipts")
    }

    @Test("OpenAI-format tool calls assemble across chunks by index")
    func openAIStream() {
        var acc = AgentWire.OpenAIAccumulator()
        for line in [
            #"{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_1","type":"function","function":{"name":"current_time","arguments":""}}]}}]}"#,
            #"{"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"{}"}}]}}]}"#,
            #"{"choices":[{"delta":{},"finish_reason":"tool_calls"}]}"#,
            "[DONE]",
        ] { _ = acc.feed(event(line)) }
        let turn = acc.turn()
        #expect(turn.calls == [ToolCall(id: "call_1", name: "current_time", arguments: "{}")])
        #expect(turn.stopReason == "tool_calls")
        let wire = AgentWire.openAIMessages([.assistant(text: "", calls: turn.calls, rawAnthropic: nil),
                                             .results([ToolResult(callID: "call_1", name: "current_time", content: "noon", isError: false)])],
                                            system: "s")
        #expect(wire.last?["role"] as? String == "tool")
        #expect(wire.last?["tool_call_id"] as? String == "call_1")
    }

    @Test("A local model gets a tool-calling turn without its words; a final answer and the cloud keep them")
    func callText() {
        let call = ToolCall(id: "c1", name: "ui_click", arguments: #"{"ref":"s1:e4"}"#)
        let messages: [AgentMessage] = [.user("Fill the form."),
                                        .assistant(text: "Now I will click Sign-up.", calls: [call], rawAnthropic: nil),
                                        .results([ToolResult(callID: "c1", name: "ui_click", content: "Clicked", isError: false)]),
                                        .assistant(text: "Done.", calls: [], rawAnthropic: nil)]
        let local = AgentWire.openAIMessages(messages, system: "s", callText: false)
        #expect(local[2]["content"] as? String == "")
        #expect((local[2]["tool_calls"] as? [[String: Any]])?.count == 1)
        #expect(local[4]["content"] as? String == "Done.")
        let cloud = AgentWire.openAIMessages(messages, system: "s")
        #expect(cloud[2]["content"] as? String == "Now I will click Sign-up.")
    }

    @Test("Arguments are checked against the schema before a tool runs")
    func validation() {
        #expect(spec.validate(["query": "a", "limit": 5]) == nil)
        #expect(spec.validate([:]) == "missing query")
        #expect(spec.validate(["query": 3]) == "query must be string")
        #expect(spec.validate(["query": "a", "limit": true]) == "limit must be integer")
    }
}

/// Answers every request with one streamed reply, blank lines between its events as servers send them.
private final class StreamStub: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/event-stream"])!, cacheStoragePolicy: .notAllowed)
        let chunks = ["Par", "is"].map { #"data: {"choices":[{"delta":{"content":"\#($0)"}}]}"# } + ["data: [DONE]"]
        client?.urlProtocol(self, didLoad: Data((chunks.joined(separator: "\n\n") + "\n\n").utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

/// Keeps the body of each request, then answers like `StreamStub`.
private final class BodyStub: URLProtocol {
    nonisolated(unsafe) static var bodies: [Data] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable { let n = stream.read(&buffer, maxLength: buffer.count); if n <= 0 { break }; body.append(buffer, count: n) }
        }
        Self.bodies.append(body)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/event-stream"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"data: {"choices":[{"delta":{"content":"ok"}}]}\#n\#ndata: [DONE]\#n\#n"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Suite("A streamed answer through the real connection") @MainActor
struct AgentStreamTests {
    @Test("Every event is read, though the line reader drops the blank lines between them")
    func reads() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StreamStub.self]
        let backend = OpenAIAgentBackend(baseURL: URL(string: "http://stub.test/v1")!, key: "k", model: "m", session: URLSession(configuration: configuration))
        var seen: [String] = []
        let turn = try await backend.turn(messages: [.user("capital?")], tools: [], system: "") { seen.append($0) }
        #expect(turn.text == "Paris" && seen == ["Par", "Paris"])
    }

    @Test("A local backend sends what the model said before a tool call as empty, so it does not repeat the call")
    func localCallText() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BodyStub.self]
        let session = URLSession(configuration: configuration)
        let call = ToolCall(id: "c1", name: "ui_click", arguments: #"{"ref":"s1:e4"}"#)
        let messages: [AgentMessage] = [.user("Fill the form."),
                                        .assistant(text: "Now I will click Sign-up.", calls: [call], rawAnthropic: nil),
                                        .results([ToolResult(callID: "c1", name: "ui_click", content: "Clicked", isError: false)])]
        func sent(callText: Bool) async throws -> String? {
            BodyStub.bodies = []
            let backend = OpenAIAgentBackend(baseURL: URL(string: "http://stub.test/v1")!, key: "k", model: "m", session: session, callText: callText)
            _ = try await backend.turn(messages: messages, tools: [], system: "") { _ in }
            let body = try #require(BodyStub.bodies.last)
            let wire = try #require((try JSONSerialization.jsonObject(with: body) as? [String: Any])?["messages"] as? [[String: Any]])
            return wire.first { $0["tool_calls"] != nil }?["content"] as? String
        }
        #expect(try await sent(callText: false) == "")
        #expect(try await sent(callText: true) == "Now I will click Sign-up.")
    }
}
