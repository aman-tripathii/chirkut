import Foundation
import Testing
@testable import Assistant

@Suite("Deciding what a sentence needs") @MainActor
struct MindTests {
    @Test("The model's three words become a decision; anything else does not")
    func parses() {
        func answer(_ text: String) -> Data { Data(#"{"choices":[{"message":{"content":"\#(text)"}}]}"#.utf8) }
        #expect(Mind.decision(from: answer("me weather hindi")) == Mind.Decision(isForMe: true, need: .weather, isHindi: true))
        #expect(Mind.decision(from: answer("other chat english"))?.isForMe == false)
        #expect(Mind.decision(from: answer("me nonsense english")) == nil && Mind.decision(from: Data()) == nil)
    }

    @Test("Called by name, the model cannot answer that it was for someone else")
    func called() throws {
        func grammar(_ called: Bool) throws -> String {
            let request = try Mind.request("hi", turns: [], wasCalled: called, baseURL: URL(string: "http://x/v1")!, key: "k")
            return (try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any])["grammar"] as! String
        }
        #expect(try !grammar(true).contains("other") && grammar(false).contains("other"))
    }

    @Test("Sums are exact, and only sums run", arguments: [("4500 * 18 / 100", "810"), ("(12+8)/3", "6.6667"), ("1,200 + 50", "1,250")])
    func sums(text: String, result: String) async throws { #expect(try await CalculateTool().run(["expression": text]).hasSuffix("= " + result)) }

    @Test(arguments: ["alert(1)", "while(1){}", "1/0", "", "this", "1/*x*/"])
    func refuses(text: String) async { await #expect(throws: ToolFailure.self) { _ = try await CalculateTool().run(["expression": text]) } }
}
