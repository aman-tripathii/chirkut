import Foundation
import Testing
@testable import Assistant

@Suite("What Chirkut remembers about its user", .serialized) @MainActor
struct UserMemoryTests {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-memory-\(UUID().uuidString)/facts.json")

    @Test("Facts are kept, not twice, given to the model, and forgotten by their words")
    func keeps() {
        let memory = UserMemory(file: file, learns: false)
        #expect(memory.remember("The user lives in Pune.") && !memory.remember("The user lives in Pune"))
        #expect(memory.remember("The user likes short answers."))
        #expect(AssistantInstructions.aboutUser.contains("lives in Pune"))
        #expect(UserMemory(file: file, learns: false).facts.count == 2)
        let mode = try? FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        #expect(memory.forget(about: "lives in Pune") == ["The user lives in Pune."] && memory.facts.count == 1)
        memory.forgetAll()
        #expect(AssistantInstructions.aboutUser.isEmpty)
    }

    @Test("Secrets and long numbers are never kept", arguments: ["The user's password is tiger", "The user's card is 4111 1111 1111 1111", "The user's OTP is 9921", "The user's phone is 9876543210", "x"])
    func refuses(text: String) { #expect(!UserMemory(file: file, learns: false).remember(text)) }

    @Test("A long conversation is cut for a small model, newest reading kept")
    func fits() {
        func reading(_ id: String) -> [AgentMessage] { [.user("read " + id), .assistant(text: "", calls: [ToolCall(id: id, name: "r", arguments: "{}")], rawAnthropic: nil), .results([ToolResult(callID: id, name: "r", content: String(repeating: id, count: 5000), isError: false)]), .assistant(text: "ok", calls: [], rawAnthropic: nil)] }
        let cut = AgentRunner.fitted(reading("a") + reading("b"), to: 6000)
        guard case .results(let old) = cut[2], case .results(let new) = cut[6] else { Issue.record("shape"); return }
        #expect(old[0].content.count < 400 && new[0].content.count > 2500)
        let many = (0..<40).flatMap { _ in reading("c") }, short = AgentRunner.fitted(many, to: 6000)
        guard case .user = short[0] else { Issue.record("starts with the user"); return }
        #expect(short.count < many.count && AgentRunner.repaired(short) == short)
    }

    /// Development: CHIRKUT_FACTS=<file> writes what Apple's model would learn from sample talk.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CHIRKUT_FACTS"] != nil))
    func learning() async throws {
        var log: [String] = []
        for said in [["my name is Rahul and I live in Pune", "what is the weather"], ["I like short answers in Hindi", "my sister Neha is getting married in March"], ["multiple times i have to say chiku chiku", "what can you see on my screen summarise this"],
                     ["my screen is showing something", "i want you to scroll up to the"], ["I am tired today", "I am asking about the window"], ["I work at a startup as a designer"]] {
            log.append("\(said) -> \(await UserMemory.facts(in: said))")
        }
        try log.joined(separator: "\n").write(toFile: ProcessInfo.processInfo.environment["CHIRKUT_FACTS"]!, atomically: true, encoding: .utf8)
    }
}
