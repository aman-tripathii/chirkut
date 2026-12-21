import Foundation

/// Request bodies and stream parsing for tool calling in both API families.
///
/// Anthropic (claude-api reference, `anthropic-version: 2026-10-21`): tools carry `input_schema`
/// and, since the request streams, `eager_input_streaming: true`, so arguments are parsed and
/// validated by Chirkut before running; tool results go back as `tool_result` blocks in a user
/// message; the assistant turn is echoed with its blocks unchanged.
/// OpenAI format (OpenAI, Gemini, OpenRouter, llama-server): `tools` of type `function`, streamed
/// `tool_calls` deltas by index, results as `role: tool` messages.
enum AgentWire {
    // MARK: Anthropic

    static func anthropicTools(_ specs: [ToolSpec]) -> [[String: Any]] {
        specs.map { ["name": $0.name, "description": $0.description, "input_schema": $0.jsonSchema,
                     "eager_input_streaming": true] }
    }

    static func anthropicMessages(_ messages: [AgentMessage]) -> [[String: Any]] {
        // As on the OpenAI path, only the newest picture goes: inside its tool_result, which takes image blocks.
        let newestPicture = messages.lastIndex { if case .results(let results) = $0 { results.contains { $0.image != nil } } else { false } }
        return messages.enumerated().map { index, message in
            switch message {
            case .user(let text):
                return ["role": "user", "content": text]
            case .assistant(let text, let calls, let raw):
                if let raw, let blocks = try? JSONSerialization.jsonObject(with: raw) as? [[String: Any]] {
                    return ["role": "assistant", "content": blocks]
                }
                var blocks: [[String: Any]] = []
                if !text.isEmpty { blocks.append(["type": "text", "text": text]) }
                for call in calls {
                    let input = (try? JSONSerialization.jsonObject(with: Data(call.arguments.utf8))) as? [String: Any] ?? [:]
                    blocks.append(["type": "tool_use", "id": call.id, "name": call.name, "input": input])
                }
                return ["role": "assistant", "content": blocks]
            case .results(let results):
                return ["role": "user", "content": results.map { result -> [String: Any] in
                    guard index == newestPicture, let image = result.image else {
                        return ["type": "tool_result", "tool_use_id": result.callID, "content": result.content, "is_error": result.isError]
                    }
                    return ["type": "tool_result", "tool_use_id": result.callID, "is_error": result.isError, "content": [
                        ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": image.base64EncodedString()]],
                        ["type": "text", "text": result.content],
                    ] as [[String: Any]]]
                }]
            }
        }
    }

    /// Builds one Anthropic turn from its stream events.
    struct AnthropicAccumulator {
        private var blocks: [Int: [String: Any]] = [:]
        private var partialJSON: [Int: String] = [:]
        private(set) var text = ""
        private(set) var stopReason: String?
        private(set) var refusal: String?
        private(set) var failure: String?

        /// Feeds one event; returns true when the visible text changed.
        mutating func feed(_ event: SSEParser.Event) -> Bool {
            guard let object = CloudRequests.json(event.data) else { return false }
            let index = object["index"] as? Int ?? 0
            switch object["type"] as? String {
            case "content_block_start":
                blocks[index] = object["content_block"] as? [String: Any] ?? [:]
            case "content_block_delta":
                guard let delta = object["delta"] as? [String: Any] else { return false }
                switch delta["type"] as? String {
                case "text_delta":
                    let piece = delta["text"] as? String ?? ""
                    append(piece, to: "text", at: index, defaultType: "text")
                    text += piece
                    return true
                case "input_json_delta":
                    partialJSON[index, default: ""] += delta["partial_json"] as? String ?? ""
                case "thinking_delta":
                    append(delta["thinking"] as? String ?? "", to: "thinking", at: index, defaultType: "thinking")
                case "signature_delta":
                    append(delta["signature"] as? String ?? "", to: "signature", at: index, defaultType: "thinking")
                default:
                    break
                }
            case "message_delta":
                let delta = object["delta"] as? [String: Any]
                stopReason = delta?["stop_reason"] as? String ?? stopReason
                if stopReason == "refusal" {
                    refusal = ((delta?["stop_details"] as? [String: Any])?["explanation"] as? String) ?? ""
                }
            case "error":
                failure = CloudRequests.errorMessage(object) ?? "stream error"
            default:
                break
            }
            return false
        }

        private mutating func append(_ piece: String, to field: String, at index: Int, defaultType: String) {
            var block = blocks[index] ?? ["type": defaultType]
            block[field] = (block[field] as? String ?? "") + piece
            blocks[index] = block
        }

        /// The finished turn. A tool call whose arguments are not valid JSON keeps the raw text,
        /// so the runner answers it with an error instead of running it.
        func turn() -> AgentTurn {
            var calls: [ToolCall] = []
            var raw: [[String: Any]] = []
            for index in blocks.keys.sorted() {
                guard var block = blocks[index] else { continue }
                if block["type"] as? String == "tool_use" {
                    let arguments = partialJSON[index] ?? ""
                    let id = block["id"] as? String ?? "call_\(index)"
                    calls.append(ToolCall(id: id, name: block["name"] as? String ?? "", arguments: arguments))
                    block["input"] = (try? JSONSerialization.jsonObject(with: Data((arguments.isEmpty ? "{}" : arguments).utf8))) ?? [String: Any]()
                }
                raw.append(block)
            }
            let data = try? JSONSerialization.data(withJSONObject: raw)
            return AgentTurn(text: text, calls: calls, rawAnthropic: data, stopReason: stopReason)
        }
    }

    // MARK: OpenAI format

    static func openAITools(_ specs: [ToolSpec]) -> [[String: Any]] {
        specs.map { ["type": "function", "function": ["name": $0.name, "description": $0.description,
                                                       "parameters": $0.jsonSchema]] }
    }

    /// The person's newest request before `index`, without the notes Chirkut adds below it (the time, and such).
    static func request(before index: Int, in messages: [AgentMessage]) -> String? {
        for message in messages[..<index].reversed() {
            guard case .user(let text) = message else { continue }
            let said = text.components(separatedBy: "\n\n(Not said by the user").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if said.isEmpty || said.hasPrefix("(Not said by the user") { continue }   // a reminder, not the request
            return String(said.prefix(300))
        }
        return nil
    }

    /// `callText: false` sends a turn that called tools without its words. Gemma 4's chat template (and other
    /// local ones) prints those words after the tool's result, so the model's own "Now I will click Sign-up"
    /// reads as the newest line, after the click already happened, and it clicks again. Replaying one bench job
    /// (2026-12-18, Gemma 4 E4B): the repeated click came back in 9 of 10 samples with the words, 0 of 10 without.
    /// The words stay in the conversation; a job's "Note:" lines still reach its recap (JobView).
    static func openAIMessages(_ messages: [AgentMessage], system: String, callText: Bool = true) -> [[String: Any]] {
        var out: [[String: Any]] = [["role": "system", "content": system]]
        // Only the newest picture is sent again: each one is hundreds of tokens, and an old view is out of date.
        let newestPicture = messages.lastIndex { if case .results(let results) = $0 { results.contains { $0.image != nil } } else { false } }
        for (index, message) in messages.enumerated() {
            switch message {
            case .user(let text):
                out.append(["role": "user", "content": text])
            case .assistant(let text, let calls, _):
                var entry: [String: Any] = ["role": "assistant", "content": calls.isEmpty || callText ? text : ""]
                if !calls.isEmpty {
                    entry["tool_calls"] = calls.map {
                        ["id": $0.id, "type": "function", "function": ["name": $0.name, "arguments": $0.arguments.isEmpty ? "{}" : $0.arguments]]
                    }
                }
                out.append(entry)
            case .results(let results):
                for result in results {
                    out.append(["role": "tool", "tool_call_id": result.callID, "content": result.content])
                }
                // A tool message carries text only: the picture follows as the user's, the way llama-server takes images.
                // Picture first, words after: Gemma's boxes were 3 to 43 thousandths off this way, 64 to 100 with the
                // words first (the same picture and conversation, 2026-12-16). And the request again after it: with
                // the picture between the request and the answer, Gemma clicked the blue circle when asked for the red
                // one, 8 times in 8; with the request repeated, the red one 8 times in 8.
                for result in results where index == newestPicture {
                    guard let image = result.image else { continue }
                    let request = Self.request(before: index, in: messages).map { " The request: " + $0 } ?? ""
                    out.append(["role": "user", "content": [
                        ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + image.base64EncodedString()]],
                        ["type": "text", "text": "The picture from \(result.name)." + request],
                    ] as [[String: Any]]])
                }
            }
        }
        return out
    }

    struct OpenAIAccumulator {
        private var ids: [Int: String] = [:]
        private var names: [Int: String] = [:]
        private var arguments: [Int: String] = [:]
        private(set) var text = ""
        private(set) var finishReason: String?

        mutating func feed(_ event: SSEParser.Event) -> Bool {
            guard event.data != "[DONE]", let object = CloudRequests.json(event.data),
                  let choice = (object["choices"] as? [[String: Any]])?.first else { return false }
            finishReason = choice["finish_reason"] as? String ?? finishReason
            guard let delta = choice["delta"] as? [String: Any] else { return false }
            for call in delta["tool_calls"] as? [[String: Any]] ?? [] {
                let index = call["index"] as? Int ?? 0
                if let id = call["id"] as? String, !id.isEmpty { ids[index] = id }
                let function = call["function"] as? [String: Any]
                if let name = function?["name"] as? String, !name.isEmpty { names[index, default: ""] += name }
                arguments[index, default: ""] += function?["arguments"] as? String ?? ""
            }
            if let piece = delta["content"] as? String, !piece.isEmpty {
                text += piece
                return true
            }
            return false
        }

        /// The text for the screen: a tool call the server did not recognise stays out of view,
        /// even half written.
        var visibleText: String { LeakedCalls.split(text).text }

        func turn() -> AgentTurn {
            let calls = names.keys.sorted().map { index in
                ToolCall(id: ids[index] ?? "call_\(index)", name: names[index] ?? "", arguments: arguments[index] ?? "")
            }
            let leaked = LeakedCalls.split(text)
            // Only when the server found no call: then the written ones are the model's real calls.
            return AgentTurn(text: leaked.text, calls: calls.isEmpty ? leaked.calls : calls, rawAnthropic: nil, stopReason: finishReason)
        }
    }

    /// Tool calls a local model wrote into its answer as text, when llama-server's parser did not
    /// pick them up (seen with LFM3 1.7B on 2026-12-15: `<tool_call> <function=wikipedia>
    /// <parameter=topic> … </parameter> </function> </tool_call>`, shown to the user as the reply).
    /// Both written forms are read: that XML one, and a JSON object with "name" and "arguments".
    enum LeakedCalls {
        /// Qwen's and LFM's `<tool_call>…</tool_call>`, and Gemma 4's own `<|tool_call>call:name{…}<tool_call|>`
        /// (Gemma wrote one as its answer in the task suite, 2026-12-15).
        static let marks = [("<tool_call>", "</tool_call>"), ("<|tool_call>", "<tool_call|>")]

        static func split(_ text: String) -> (text: String, calls: [ToolCall]) {
            guard marks.contains(where: { text.contains($0.0) }) else { return (text, []) }
            var kept = "", calls: [ToolCall] = []
            var rest = Substring(text)
            while let (open, mark) = marks.compactMap({ mark in rest.range(of: mark.0).map { ($0, mark) } }).min(by: { $0.0.lowerBound < $1.0.lowerBound }) {
                kept += rest[..<open.lowerBound]
                let after = rest[open.upperBound...]
                guard let close = after.range(of: mark.1) else { rest = ""; break }   // half written: hidden
                let body = String(after[..<close.lowerBound])
                if let call = mark.0 == "<|tool_call>" ? gemma(body, index: calls.count) : parse(body, index: calls.count) { calls.append(call) }
                rest = after[close.upperBound...]
            }
            kept += rest
            return (kept.trimmingCharacters(in: .whitespacesAndNewlines), calls)
        }

        /// `call:ui_click{ref:<|"|>s1:e2<|"|>,replace:true}`: text between `<|"|>` marks, numbers and
        /// booleans bare.
        static func gemma(_ body: String, index: Int) -> ToolCall? {
            let quote = "<|\"|>"
            var body = Substring(body.trimmingCharacters(in: .whitespacesAndNewlines))
            if body.hasPrefix("call:") { body = body.dropFirst(5) }
            guard let brace = body.firstIndex(of: "{"), body.hasSuffix("}") else { return nil }
            let name = body[..<brace].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else { return nil }
            var rest = body[body.index(after: brace)..<body.index(before: body.endIndex)]
            var arguments: [String: Any] = [:]
            while let colon = rest.firstIndex(of: ":") {
                let key = rest[..<colon].trimmingCharacters(in: CharacterSet(charactersIn: ", \n"))
                rest = rest[rest.index(after: colon)...]
                if rest.hasPrefix(quote) {
                    let start = rest.index(rest.startIndex, offsetBy: quote.count)
                    guard let end = rest[start...].range(of: quote) else { return nil }
                    arguments[key] = String(rest[start..<end.lowerBound])
                    rest = rest[end.upperBound...]
                } else {
                    let end = rest.firstIndex(of: ",") ?? rest.endIndex
                    let raw = rest[..<end].trimmingCharacters(in: .whitespaces)
                    arguments[key] = (try? JSONSerialization.jsonObject(with: Data(raw.utf8), options: .fragmentsAllowed)) ?? raw
                    rest = rest[end...]
                }
            }
            guard let data = try? JSONSerialization.data(withJSONObject: arguments) else { return nil }
            return ToolCall(id: "leaked_\(index)", name: name, arguments: String(decoding: data, as: UTF8.self))
        }

        static func parse(_ body: String, index: Int) -> ToolCall? {
            let body = body.trimmingCharacters(in: .whitespacesAndNewlines)
            let id = "leaked_\(index)"
            if body.hasPrefix("{"), let object = CloudRequests.json(body), let name = object["name"] as? String, !name.isEmpty {
                let arguments = object["arguments"] ?? object["parameters"] ?? [String: Any]()
                let json = (arguments as? String) ?? (try? JSONSerialization.data(withJSONObject: arguments)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
                return ToolCall(id: id, name: name, arguments: json)
            }
            guard let start = body.range(of: "<function="), let end = body[start.upperBound...].firstIndex(of: ">") else { return nil }
            let name = body[start.upperBound..<end].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { return nil }
            var arguments: [String: Any] = [:]
            var rest = body[end...]
            while let open = rest.range(of: "<parameter="), let gt = rest[open.upperBound...].firstIndex(of: ">"),
                  let close = rest[gt...].range(of: "</parameter>") {
                let key = rest[open.upperBound..<gt].trimmingCharacters(in: .whitespaces)
                let value = rest[rest.index(after: gt)..<close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
                // A number or a boolean stays one; anything else is text.
                arguments[key] = (try? JSONSerialization.jsonObject(with: Data(value.utf8), options: .fragmentsAllowed)).flatMap { $0 is String ? nil : $0 } ?? value
                rest = rest[close.upperBound...]
            }
            guard let data = try? JSONSerialization.data(withJSONObject: arguments) else { return nil }
            return ToolCall(id: id, name: name, arguments: String(decoding: data, as: UTF8.self))
        }
    }
}

// MARK: - Backends

/// Claude through the Messages API with tools.
@MainActor
public final class AnthropicAgentBackend: AgentBackend, ToolChoosing {
    var mustCall = false
    /// The last step: no tool may be called.
    var forbidTools = false
    private let key: String
    private let model: String
    private let session: URLSession

    public init(key: String, model: String, session: URLSession = .shared) {
        self.key = key; self.model = model; self.session = session
    }

    public func turn(messages: [AgentMessage], tools: [ToolSpec], system: String,
                     onText: @escaping (String) -> Void) async throws -> AgentTurn {
        var request = URLRequest(url: CloudService.anthropic.baseURL.appendingPathComponent("messages"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue(CloudRequests.anthropicVersion, forHTTPHeaderField: "anthropic-version")
        request.setValue(CloudRequests.fallbackBeta, forHTTPHeaderField: "anthropic-beta")
        var body: [String: Any] = [
            "model": model, "max_tokens": 32000, "stream": true, "system": system,
            "output_config": ["effort": "low"], "fallbacks": "default",
            "tools": AgentWire.anthropicTools(tools),
            "messages": AgentWire.anthropicMessages(messages),
        ]
        // Only "none": forcing a call ("any") is refused with a 400 on Opus 5.5, Sonnet 5.5 and Fable 5.x
        // (Claude's tool-use docs, checked 2026-12-11), and Claude does not need the push.
        var choice: [String: Any]? = forbidTools ? ["type": "none"] : nil
        if tools.isEmpty { choice = nil }
        if let choice { body["tool_choice"] = choice }
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        var accumulator = AgentWire.AnthropicAccumulator()
        try await AgentStreaming.events(request, session: session) { event in
            if accumulator.feed(event) { onText(accumulator.text) }
        }
        if let failure = accumulator.failure { throw ProviderError.http(status: 200, message: failure) }
        if let refusal = accumulator.refusal { throw ProviderError.refused(refusal) }
        mustCall = false
        return accumulator.turn()
    }
}

/// Any OpenAI-format server with tools: OpenAI, Gemini, OpenRouter, or the local llama-server.
@MainActor
public final class OpenAIAgentBackend: AgentBackend, ToolChoosing {
    /// The next turn has to call a tool. Cleared only after a turn went through, so a retry keeps it.
    var mustCall = false
    /// The last step: no tool may be called.
    var forbidTools = false
    private let baseURL: URL
    private let key: String
    private let model: String
    private let session: URLSession
    /// Whether a turn that called tools is sent back with its words: false for models on this Mac, whose
    /// chat templates put those words after the tool's result (see `AgentWire.openAIMessages`).
    private let callText: Bool

    public init(baseURL: URL, key: String, model: String, session: URLSession = .shared, callText: Bool = true) {
        self.baseURL = baseURL; self.key = key; self.model = model; self.session = session; self.callText = callText
    }

    public func turn(messages: [AgentMessage], tools: [ToolSpec], system: String,
                     onText: @escaping (String) -> Void) async throws -> AgentTurn {
        var request = URLRequest(url: baseURL.appendingPathComponent("chat/completions"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        var body: [String: Any] = ["model": model, "stream": true,
                                   "messages": AgentWire.openAIMessages(messages, system: system, callText: callText)]
        if !tools.isEmpty {
            body["tools"] = AgentWire.openAITools(tools)
            if forbidTools { body["tool_choice"] = "none" } else if mustCall { body["tool_choice"] = "required" }
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        var accumulator = AgentWire.OpenAIAccumulator()
        try await AgentStreaming.events(request, session: session) { event in
            if accumulator.feed(event) { onText(accumulator.visibleText) }
        }
        mustCall = false
        return accumulator.turn()
    }
}

enum AgentStreaming {
    /// Streams server-sent events from `request`, failing with the server's message on non-200.
    @MainActor
    static func events(_ request: URLRequest, session: URLSession, onEvent: (SSEParser.Event) -> Void) async throws {
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw ProviderError.badResponse }
        guard http.statusCode == 200 else {
            var body = Data()
            for try await byte in bytes { body.append(byte); if body.count > 64_000 { break } }
            throw ProviderError.http(status: http.statusCode, message: CloudRequests.errorMessage(body))
        }
        var parser = SSEParser()
        for try await line in bytes.lines {
            if let event = parser.feed(line) { onEvent(event) }
            // `lines` drops the blank separator lines, so dispatch on each data line too. Without this
            // every brain with tools answered with silence.
            if line.hasPrefix("data:"), let event = parser.feed("") { onEvent(event) }
        }
        if let event = parser.finish() { onEvent(event) }
    }
}
