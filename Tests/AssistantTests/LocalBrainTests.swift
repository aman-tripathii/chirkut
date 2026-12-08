import Foundation
import Testing
@testable import Assistant

/// Development: CHIRKUT_LOCAL=<gguf file> asks a real local model two questions through the same path as the app; answers go to <file name>.txt in the temporary folder.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CHIRKUT_LOCAL"] != nil)) @MainActor
struct LocalBrainTests {
    @Test func talks() async throws {
        let file = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CHIRKUT_LOCAL"]!)
        let provider = AgentChatProvider(id: "t", displayName: "t", isOnDevice: true, tools: ReadTools.all(), status: { .ready }) {
            let endpoint = try await LlamaServer.shared.endpoint(for: file)
            return OpenAIAgentBackend(baseURL: endpoint.baseURL, key: endpoint.key, model: "m")
        }
        provider.mind = { let endpoint = try await LlamaServer.shared.endpoint(for: file); return (endpoint.baseURL, endpoint.key) }
        AssistantInstructions.isSpoken = true
        defer { AssistantInstructions.isSpoken = false }
        var log: [String] = []
        // CHIRKUT_LINES: one sentence a line; "~" first means heard without the name.
        for line in (ProcessInfo.processInfo.environment["CHIRKUT_LINES"] ?? "what is the capital of France\nwhat time is it").split(separator: "\n").map(String.init) {
            let began = Date(), heard = line.hasPrefix("~") ? String(line.dropFirst()) : line
            let decision = await provider.judge(heard, wasCalled: !line.hasPrefix("~")), judged = Date().timeIntervalSince(began)
            var last = "", first: Double?
            if decision?.isForMe != false { do { for try await text in provider.reply(to: heard) { if first == nil { first = Date().timeIntervalSince(began) }; last = text } } catch { last = "ERROR \(error)" } }
            log.append(String(format: "%.2f/%.2f s ", judged, first ?? 0) + "[\(decision.map { "\($0.isForMe ? "me" : "OTHER") \($0.need)" } ?? "none")] \(line) -> \(last.replacingOccurrences(of: "\n", with: " "))")
        }
        LlamaServer.shared.stop()
        try log.joined(separator: "\n").write(to: FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-local.txt"), atomically: true, encoding: .utf8)
    }
}
