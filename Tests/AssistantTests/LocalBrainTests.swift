import Foundation
import Testing
@testable import Assistant

/// Stands in for the app's own tools: does nothing, and shows what it was asked.
@MainActor private final class Stub: AgentTool {
    let spec: ToolSpec
    let answer: String
    init(_ name: String, _ about: String, _ parameters: [ToolParameter], _ answer: String) { spec = ToolSpec(name: name, description: about, parameters: parameters); self.answer = answer }
    func run(_ arguments: [String: Any]) async throws -> String { Stub.asked.append("\(spec.name) \(arguments)"); return answer }
    static var asked: [String] = []
    static var all: [AgentTool] { [
        Stub("music_control", "Controls the music or video that is playing on this Mac: pause (also for stop), play (also for resume), next, previous. Play also starts Spotify or Music when nothing is on; it goes on where it was. When they name a song, artist or kind of music, give it as song.",
             [ToolParameter("action", .string, "pause, play, next or previous"), ToolParameter("player", .string, "Spotify or Music, only if they named it", required: false), ToolParameter("song", .string, "The song, artist or kind of music they named, spelled properly. \"Kesariya chala do\" means Kesariya", required: false)],
             "Nothing is playing yet. Spotify is open with the search for that song. Tell the user to press play on the one they want."),
        Stub("battery", "The Mac's battery level and whether it is plugged in.", [], "The battery is at 64 percent, not plugged in."),
        Stub("write_feedback", "Writes down the user's feedback, complaint or wish about Chirkut for its developer.", [ToolParameter("feedback", .string, "What they want changed, in one clear English sentence, using what was said before")],
             "Written down in Settings, Assistant, Feedback. It is not sent by itself; the user can copy it from there."),
    ] }
}

/// Development: CHIRKUT_ADAPTER_LIVE=<gguf file> starts the real server for a model that has a "lora-" add-on beside
/// it, with the switch on and then off, and asks the server what it loaded each time.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CHIRKUT_ADAPTER_LIVE"] != nil)) @MainActor
struct AdapterLiveTests {
    private func loaded(_ endpoint: LlamaServer.Endpoint) async throws -> [String] {
        var request = URLRequest(url: endpoint.baseURL.deletingLastPathComponent().appendingPathComponent("lora-adapters"))
        request.setValue("Bearer \(endpoint.key)", forHTTPHeaderField: "Authorization")
        let (data, _) = try await URLSession.shared.data(for: request)
        let list = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] ?? []
        return list.compactMap { $0["path"] as? String }
    }

    @Test func switchesTheAddOn() async throws {
        let file = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CHIRKUT_ADAPTER_LIVE"]!)
        let addOn = try #require(LlamaServer.adapterFile(for: file))
        defer { LlamaServer.shared.stop(); UserDefaults.standard.removeVolatileDomain(forName: UserDefaults.argumentDomain) }
        UserDefaults.standard.setVolatileDomain([LlamaServer.adapterKey: true], forName: UserDefaults.argumentDomain)
        let on = try await LlamaServer.shared.endpoint(for: file)
        #expect(try await loaded(on) == [addOn.path])
        #expect(LlamaServer.adapterInUse == addOn.path && LlamaServer.canSee)
        UserDefaults.standard.setVolatileDomain([LlamaServer.adapterKey: false], forName: UserDefaults.argumentDomain)
        let off = try await LlamaServer.shared.endpoint(for: file)
        #expect(off.key != on.key)  // restarted, not reused
        #expect(try await loaded(off).isEmpty)
        #expect(LlamaServer.adapterInUse == nil)
    }
}

/// Development: CHIRKUT_LOCAL=<gguf file> asks a real local model two questions through the same path as the app; answers go to <file name>.txt in the temporary folder.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CHIRKUT_LOCAL"] != nil)) @MainActor
struct LocalBrainTests {
    @Test func talks() async throws {
        let file = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CHIRKUT_LOCAL"]!)
        let provider = AgentChatProvider(id: "t", displayName: "t", isOnDevice: true, tools: ReadTools.all() + Stub.all, status: { .ready }) {
            let endpoint = try await LlamaServer.shared.endpoint(for: file)
            return OpenAIAgentBackend(baseURL: endpoint.baseURL, key: endpoint.key, model: "m")
        }
        provider.mind = { let endpoint = try await LlamaServer.shared.endpoint(for: file); return (endpoint.baseURL, endpoint.key) }
        AssistantInstructions.isSpoken = true
        // CHIRKUT_PERSONALITY=og: for this run only, nothing is saved.
        if let wanted = ProcessInfo.processInfo.environment["CHIRKUT_PERSONALITY"] { UserDefaults.standard.setVolatileDomain([Personality.key: wanted], forName: UserDefaults.argumentDomain) }
        defer { AssistantInstructions.isSpoken = false }
        var log: [String] = []
        // CHIRKUT_LINES: one sentence a line; "~" first means heard without the name.
        for line in (ProcessInfo.processInfo.environment["CHIRKUT_LINES"] ?? "what is the capital of France\nwhat time is it").split(separator: "\n").map(String.init) {
            // CHIRKUT_FRESH=1: each sentence on its own, as the task suite runs them. Without it the judge also reads
            // the two exchanges before, so a run of unrelated sentences changes with every answer (9 of 75 between
            // two runs of the same code, 2026-12-15).
            if ProcessInfo.processInfo.environment["CHIRKUT_FRESH"] == "1" { provider.reset() }
            let began = Date(), heard = line.hasPrefix("~") ? String(line.dropFirst()) : line
            let decision = await provider.judge(heard, wasCalled: !line.hasPrefix("~")), judged = Date().timeIntervalSince(began)
            var last = "", first: Double?
            if decision?.isForMe != false { do { for try await text in provider.reply(to: heard) { if first == nil { first = Date().timeIntervalSince(began) }; last = text } } catch { last = "ERROR \(error)" } }
            log.append(String(format: "%.2f/%.2f s ", judged, first ?? 0) + "[\(decision.map { "\($0.isForMe ? "me" : "OTHER") \($0.need)\($0.isSerious ? " SERIOUS" : "")" } ?? "none")] \(line) -> \(last.replacingOccurrences(of: "\n", with: " "))" + (Stub.asked.isEmpty ? "" : "   {\(Stub.asked.joined(separator: "; "))}"))
            Stub.asked = []
        }
        LlamaServer.shared.stop()
        try log.joined(separator: "\n").write(to: FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-local.txt"), atomically: true, encoding: .utf8)
    }
}
