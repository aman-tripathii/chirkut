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
        var log: [String] = []
        for question in ["what is the capital of France", "what was the first thing I asked you", "what time is it"] {
            var last = ""
            do { for try await text in provider.reply(to: question) { last = text } } catch { last = "ERROR \(error)" }
            log.append("\(question) -> \(last.replacingOccurrences(of: "\n", with: " "))")
        }
        LlamaServer.shared.stop()
        try log.joined(separator: "\n").write(to: FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-local.txt"), atomically: true, encoding: .utf8)
    }
}
