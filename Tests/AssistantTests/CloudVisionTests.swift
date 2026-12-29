import Foundation
import Testing
@testable import Assistant

/// A tool that hands back a picture, as look_at_window does.
@MainActor
private final class PictureTool: AgentTool, ShowsPicture {
    let spec = ToolSpec(name: "look_at_window", description: "A picture of a window.", parameters: [])
    func run(_ arguments: [String: Any]) async throws -> String { "Here is a picture." }
    func takePicture() -> Data? { Data([0xFF, 0xD8, 0xFF]) }
}

@Suite("Pictures of windows reach a cloud model only with consent, never from a private app, never by escalation")
@MainActor
struct CloudVisionTests {
    let never = Set(VisionPrivacy.neverByDefault)

    @Test("A model on this Mac may always see; a cloud one only with consent, and never a private app")
    func rules() {
        #expect(VisionPrivacy.refusal(bundleID: "com.apple.MobileSMS", appName: "Messages", destination: nil, consent: false, never: never) == nil)
        let off = VisionPrivacy.refusal(bundleID: "com.apple.Notes", appName: "Notes", destination: "Fireworks AI", consent: false, never: never)
        #expect(off?.contains("Let cloud models see windows") == true)
        #expect(VisionPrivacy.refusal(bundleID: "com.apple.Notes", appName: "Notes", destination: "Fireworks AI", consent: true, never: never) == nil)
        for app in ["com.apple.Passwords", "com.1password.1password", "com.apple.MobileSMS", "net.whatsapp.WhatsApp"] {
            #expect(VisionPrivacy.refusal(bundleID: app, appName: "it", destination: "Fireworks AI", consent: true, never: never)?.contains("never sends") == true)
        }
    }

    @Test("Off until the user turns it on")
    func offByDefault() {
        let defaults = UserDefaults.standard, saved = defaults.object(forKey: VisionPrivacy.consentKey)
        defer { defaults.set(saved, forKey: VisionPrivacy.consentKey) }
        defaults.removeObject(forKey: VisionPrivacy.consentKey)
        #expect(!VisionPrivacy.cloudConsent)
    }

    @Test("A stuck step handed to a cloud model carries no text kept from earlier screens")
    func escalationDropsEarlierScreens() async throws {
        func call(_ id: String, _ name: String, _ arguments: String = "{}") -> AgentTurn {
            AgentTurn(text: "", calls: [ToolCall(id: id, name: name, arguments: arguments)], rawAnthropic: nil, stopReason: "tool_use")
        }
        let done = AgentTurn(text: "Done.", calls: [], rawAnthropic: nil, stopReason: "end_turn")
        let local = ScriptedBackend([call("a", "ui_snapshot"), call("b", "ui_type", #"{"text":"b"}"#), call("c", "ui_type", #"{"text":"c"}"#), call("d", "ui_type", #"{"text":"d"}"#), done])
        let stronger = ScriptedBackend([call("s", "echo", #"{"text":"ok"}"#)])
        let runner = AgentRunner(backend: local, tools: [InboxTool(), FailingTool(), EchoTool()])
        runner.approve = { _, _ in true }
        runner.journal = try JobJournal.start(GoalContract(outcome: "Type hi"),
                                              at: FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-jobs-\(UUID().uuidString)/job.jsonl"))
        runner.escalation = ("a cloud model", { stronger })
        _ = try await runner.send("Type hi", system: "s") { _ in }
        func kept(_ messages: [AgentMessage]) -> Bool {
            messages.contains { if case .results(let results) = $0 { results.contains { $0.content.contains("Text you read on earlier screens") } } else { false } }
        }
        #expect(!stronger.seen.isEmpty)
        #expect(local.seen.contains(where: kept), "the model on this Mac does get it")
        #expect(!stronger.seen.contains(where: kept))
    }

    @Test("A stuck step handed to a cloud model carries no picture, though the local model saw one")
    func escalationDropsPictures() async throws {
        func call(_ id: String, _ name: String, _ arguments: String = "{}") -> AgentTurn {
            AgentTurn(text: "", calls: [ToolCall(id: id, name: name, arguments: arguments)], rawAnthropic: nil, stopReason: "tool_use")
        }
        let done = AgentTurn(text: "Done.", calls: [], rawAnthropic: nil, stopReason: "end_turn")
        // A failed step, then a look with another failure in the same turn, then a failure: two failures in a row with
        // the picture inside the last two steps, which a job's view keeps in full (JobView.keep).
        let lookAndType = AgentTurn(text: "", calls: [ToolCall(id: "p", name: "look_at_window", arguments: "{}"), ToolCall(id: "b", name: "ui_type", arguments: #"{"text":"b"}"#)],
                                    rawAnthropic: nil, stopReason: "tool_use")
        let local = ScriptedBackend([call("a", "ui_type", #"{"text":"a"}"#), lookAndType, call("c", "ui_type", #"{"text":"c"}"#), done])
        let stronger = ScriptedBackend([call("s", "echo", #"{"text":"ok"}"#)])
        let runner = AgentRunner(backend: local, tools: [PictureTool(), FailingTool(), EchoTool()])
        runner.approve = { _, _ in true }
        runner.journal = try JobJournal.start(GoalContract(outcome: "Type hi"),
                                              at: FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-jobs-\(UUID().uuidString)/job.jsonl"))
        runner.escalation = ("a cloud model", { stronger })
        _ = try await runner.send("Type hi", system: "s") { _ in }
        func pictures(_ messages: [AgentMessage]) -> Int {
            messages.reduce(0) { count, message in
                guard case .results(let results) = message else { return count }
                return count + results.filter { $0.image != nil }.count
            }
        }
        #expect(stronger.seen.count == 1)
        #expect(local.seen.dropFirst().contains { pictures($0) > 0 }, "the local model did get the picture")
        #expect(stronger.seen.allSatisfy { pictures($0) == 0 })
    }

    @Test("Claude gets the newest picture inside its tool_result, older ones as text only")
    func anthropicPicture() throws {
        let image = Data([1, 2, 3])
        let messages: [AgentMessage] = [
            .results([ToolResult(callID: "old", name: "look_at_window", content: "first look", isError: false, image: image)]),
            .results([ToolResult(callID: "new", name: "look_at_window", content: "second look", isError: false, image: image)]),
        ]
        let wire = AgentWire.anthropicMessages(messages)
        let old = try #require((wire[0]["content"] as? [[String: Any]])?.first)
        #expect(old["content"] as? String == "first look")
        let new = try #require((wire[1]["content"] as? [[String: Any]])?.first)
        let blocks = try #require(new["content"] as? [[String: Any]])
        #expect(blocks.first?["type"] as? String == "image")
        #expect((blocks.first?["source"] as? [String: Any])?["data"] as? String == image.base64EncodedString())
        #expect(blocks.last?["text"] as? String == "second look")
        #expect(new["tool_use_id"] as? String == "new")
    }
}

/// A ui_snapshot of an app with private text on it.
@MainActor
private final class InboxTool: AgentTool {
    let spec = ToolSpec(name: "ui_snapshot", description: "Looks", parameters: [])
    func run(_ arguments: [String: Any]) async throws -> String {
        "Snapshot saaa of Suite Desk, window \u{201C}Suite Desk\u{201D}: 1 controls.\nsaaa:e1 tab \u{201C}Inbox\u{201D} = \u{201C}on\u{201D}\nText shown: \u{201C}meera@example.com: private\u{201D}"
    }
}
