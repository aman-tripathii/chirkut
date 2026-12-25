import Foundation
import Testing
@testable import Assistant

@Suite("Training rows from confirmed jobs", .serialized)
@MainActor
struct TraceRecorderTests {
    final class PressTool: AgentTool {
        let spec = ToolSpec(name: "ui_click", description: "Press", parameters: [ToolParameter("label", .string, "Label")], effect: .action)
        func run(_ arguments: [String: Any]) async throws -> String { "Pressed" }
        func summary(_ arguments: [String: Any]) -> String { "Click the tab “\(arguments["label"] as? String ?? "")” in Suite Desk" }
    }

    static func folder() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-traces-\(UUID().uuidString)", isDirectory: true) }

    func job(_ recorder: TraceRecorder, done: Bool, prompt: String = "job: Add up the two invoices in Suite Desk's Inbox and save the total in the Amount tab") async throws -> AgentChatProvider {
        let backend = ScriptedBackend([
            AgentTurn(text: "", calls: [ToolCall(id: UUID().uuidString, name: "ui_click", arguments: #"{"label":"Inbox"}"#)], rawAnthropic: nil, stopReason: "tool_calls"),
            AgentTurn(text: "", calls: [ToolCall(id: UUID().uuidString, name: "ui_click", arguments: #"{"label":"Amount"}"#)], rawAnthropic: nil, stopReason: "tool_calls"),
            AgentTurn(text: "Saved.", calls: [], rawAnthropic: nil, stopReason: "end_turn"),
        ])
        let provider = AgentChatProvider(id: "t", displayName: "t", isOnDevice: false, tools: [PressTool(), ScreenTool("Suite Desk\nAmount: 4650")], status: { .ready }) { backend }
        provider.approve = { _, _ in true }
        provider.jobs = JobStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-jobs-\(UUID().uuidString)", isDirectory: true))
        provider.screenJudge = { _, _ in done }
        provider.traces = recorder
        for try await _ in provider.reply(to: prompt) {}
        return provider
    }

    func files(_ folder: URL, _ sub: String) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder.appendingPathComponent(sub), includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "jsonl" }
    }

    @Test("A confirmed job keeps one row per step: what was sent, the tools, and the call made")
    func keeps() async throws {
        let folder = Self.folder(), recorder = TraceRecorder(folder: folder)
        let provider = try await job(recorder, done: true)
        let kept = files(folder, "confirmed")
        try #require(kept.count == 1)
        #expect(kept[0].lastPathComponent == (provider.lastJob?.uuidString ?? "") + ".jsonl")
        let rows = try String(contentsOf: kept[0], encoding: .utf8).split(whereSeparator: \.isNewline)
            .compactMap { try JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
        #expect(rows.count == 2, "two steps made a call; the closing answer is not a row")
        let messages = try #require(rows[0]["messages"] as? [[String: Any]])
        #expect(messages.first?["role"] as? String == "system")
        let last = try #require(messages.last)
        #expect(last["role"] as? String == "assistant")
        let call = try #require((last["tool_calls"] as? [[String: Any]])?.first?["function"] as? [String: Any])
        #expect(call["name"] as? String == "ui_click" && call["arguments"] as? String == #"{"label":"Inbox"}"#)
        #expect((rows[0]["tools"] as? [[String: Any]])?.isEmpty == false)
        #expect(files(folder, "pending").isEmpty)
        #expect(recorder.summary() == (jobs: 1, steps: 2, goals: 1))
    }

    @Test("A job that was not confirmed leaves nothing")
    func dropsUnconfirmed() async throws {
        let folder = Self.folder()
        _ = try await job(TraceRecorder(folder: folder), done: false)
        #expect(files(folder, "confirmed").isEmpty && files(folder, "pending").isEmpty)
    }

    @Test("Switched off, or an ordinary request: nothing is written")
    func off() async throws {
        let folder = Self.folder(), recorder = TraceRecorder(folder: folder)
        recorder.enabled = { false }
        _ = try await job(recorder, done: true)
        let on = TraceRecorder(folder: folder)
        _ = try await job(on, done: true, prompt: "add up the two invoices in Suite Desk")
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test("When someone else confirms (the bench), rows wait until it does")
    func external() async throws {
        let folder = Self.folder(), recorder = TraceRecorder(folder: folder, decidesItself: false)
        let provider = try await job(recorder, done: false)
        #expect(files(folder, "pending").count == 1 && files(folder, "confirmed").isEmpty)
        recorder.finish(job: try #require(provider.lastJob), confirmed: true, source: "bench checker")
        #expect(files(folder, "confirmed").count == 1)
        #expect(try String(contentsOf: folder.appendingPathComponent("confirmed/\(provider.lastJob!.uuidString).source"), encoding: .utf8) == "bench checker\n")
    }

    @Test("The bench keeps a failed job's steps apart, for reading; the app never does")
    func failed() async throws {
        let folder = Self.folder(), recorder = TraceRecorder(folder: folder, decidesItself: false, keepsFailed: true)
        let provider = try await job(recorder, done: false)
        recorder.finish(job: try #require(provider.lastJob), confirmed: false, source: "bench checker")
        #expect(files(folder, "failed").count == 1 && files(folder, "confirmed").isEmpty && files(folder, "pending").isEmpty)
        #expect(try String(contentsOf: files(folder, "failed")[0], encoding: .utf8).split(separator: "\n").count == 2)
        #expect(recorder.summary().steps == 0)
        #expect(!TraceRecorder(folder: folder).keepsFailed)
    }

    @Test("A row never carries a picture")
    func noPictures() throws {
        let folder = Self.folder(), recorder = TraceRecorder(folder: folder), job = UUID()
        let messages: [AgentMessage] = [.user("Click the red circle"),
                                        .results([ToolResult(callID: "p", name: "look_at_window", content: "A picture follows.", isError: false, image: Data([1, 2, 3]))])]
        let turn = AgentTurn(text: "", calls: [ToolCall(id: "c", name: "click_at", arguments: #"{"box_2d":"[1,2,3,4]"}"#)], rawAnthropic: nil, stopReason: "tool_calls")
        recorder.record(job: job, step: 0, system: "s", messages: messages, tools: [], turn: turn)
        recorder.finish(job: job, confirmed: true, source: "test")
        let text = try String(contentsOf: folder.appendingPathComponent("confirmed/\(job.uuidString).jsonl"), encoding: .utf8)
        #expect(!text.contains("image_url") && !text.contains("base64"))
        #expect(text.contains("A picture follows."))
    }

    @Test("Rows of jobs that never ended are gone after a day")
    func stale() throws {
        let folder = Self.folder(), recorder = TraceRecorder(folder: folder), job = UUID()
        let turn = AgentTurn(text: "", calls: [ToolCall(id: "c", name: "x", arguments: "{}")], rawAnthropic: nil, stopReason: "tool_calls")
        recorder.record(job: job, step: 0, system: "s", messages: [.user("hi")], tools: [], turn: turn)
        recorder.discardStale(now: Date().addingTimeInterval(3_600))
        #expect(files(folder, "pending").count == 1)
        recorder.discardStale(now: Date().addingTimeInterval(90_000))
        #expect(files(folder, "pending").isEmpty)
    }
}
