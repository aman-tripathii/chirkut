import Foundation
import Testing
@testable import Assistant

@Suite("Deciding what a sentence needs") @MainActor
struct MindTests {
    @Test("The model's four words become a decision; anything else does not")
    func parses() {
        func answer(_ text: String) -> Data { Data(#"{"choices":[{"message":{"content":"\#(text)"}}]}"#.utf8) }
        #expect(Mind.decision(from: answer("me weather hindi light")) == Mind.Decision(isForMe: true, need: .weather, isHindi: true))
        #expect(Mind.decision(from: answer("me chat english serious"))?.isSerious == true)
        #expect(Mind.decision(from: answer("other chat english light"))?.isForMe == false)
        #expect(Mind.decision(from: answer("me nonsense english light")) == nil && Mind.decision(from: Data()) == nil)
    }

    @Test("It must be sure that a sentence was for it", arguments: [(-0.01, -5.0, true), (-0.6, -0.8, false), (-5.0, -0.1, false)])
    func sure(me: Double, other: Double, isForMe: Bool) {
        let data = Data(#"{"choices":[{"message":{"content":"me chat english light"},"logprobs":{"content":[{"top_logprobs":[{"token":"other","logprob":\#(other)},{"token":"me","logprob":\#(me)}]}]}}]}"#.utf8)
        #expect(Mind.decision(from: data)?.isForMe == isForMe)
    }

    @Test("OG is shown by example, and serious talk has its own examples without jokes or slang")
    func og() {
        #expect(Personality.og.examples(isSerious: false).count > 10 && Personality.chirkut.examples(isSerious: false).isEmpty)
        #expect(!Personality.og.examples(isSerious: true).contains { $0.1.contains("भिडू") || $0.1.contains("(हँसी)") })
    }

    @Test("Stage directions are acted, not shown or read")
    func acting() {
        #expect(Acting.hidden("(हँसी) अरे! (साँस) बस (ok)") == "अरे! बस (ok)")
        #expect(Acting.phrases("(साँस) क्या हुआ? ... रुक", isSerious: true) == [.init(text: "क्या हुआ?", feeling: "sigh", pause: 0.25, tone: 0.94), .init(text: "रुक", pause: 0.9, tone: 0.94)])
        #expect(Acting.phrases("वाह!", isSerious: false) == [.init(text: "वाह!", tone: 1.07)])
        #expect(Acting.performed([0, 1, 2, 3, 4], rate: 10, pause: 0.2, tone: 2) == [0, 0, 0, 2])
    }

    @Test("Called by name, the model cannot answer that it was for someone else")
    func called() throws {
        func grammar(_ called: Bool) throws -> String {
            let request = try Mind.request("hi", turns: [], wasCalled: called, baseURL: URL(string: "http://x/v1")!, key: "k")
            return (try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any])["grammar"] as! String
        }
        let named = try JSONSerialization.jsonObject(with: Mind.request("hi", turns: [], wasCalled: true, baseURL: URL(string: "http://x/v1")!, key: "k").httpBody!) as! [String: Any]
        #expect(named["top_logprobs"] == nil)
        #expect(try !grammar(true).contains("other") && grammar(false).contains("other"))
    }

    @Test("Sums are exact, and only sums run", arguments: [("4500 * 18 / 100", "810"), ("(12+8)/3", "6.6667"), ("1,200 + 50", "1,250")])
    func sums(text: String, result: String) async throws { #expect(try await CalculateTool().run(["expression": text]).hasSuffix("= " + result)) }

    @Test(arguments: ["alert(1)", "while(1){}", "1/0", "", "this", "1/*x*/"])
    func refuses(text: String) async { await #expect(throws: ToolFailure.self) { _ = try await CalculateTool().run(["expression": text]) } }

    @Test("A reminder or a note must be made, not promised, and a window looked at; the screen need includes the front app; Shortcuts are reachable")
    func mustCallAndTools() {
        #expect(Mind.Need.reminder.mustCall && Mind.Need.note.mustCall && Mind.Need.clipboard.mustCall)
        // Control too since 2026-12-15: Gemma asked the user to show it the window instead of looking.
        #expect(!Mind.Need.chat.mustCall && Mind.Need.control.mustCall && !Mind.Need.move.mustCall)
        #expect(Mind.Need.screen.tools.contains("front_app") && Mind.Need.open.tools.contains("list_shortcuts"))
    }


    @Test("Spoken to in English, Chill and OG answer in English: no Hindi examples, and the rule says so")
    func englishForEnglish() {
        for personality in [Personality.chill, .og] {
            #expect(personality.examples(isSerious: false, isHindi: false).isEmpty)
            #expect(!personality.examples(isSerious: false, isHindi: true).isEmpty)
            #expect(personality.companion(isSerious: false, isHindi: false, hasTools: true).contains("answer in English"))
            #expect(!personality.companion(isSerious: false, isHindi: true, hasTools: true).contains("answer in English"))
        }
    }
}
