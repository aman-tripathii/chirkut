import Foundation
import Testing
@testable import Assistant

@Suite("Is every part of the request done")
struct DoneCheckTests {
    func reply(_ word: String) -> Data { try! JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": word]]]]) }

    @Test("Yes and no are read; anything else is no verdict")
    func verdicts() {
        #expect(DoneCheck.verdict(from: reply("yes")) == true)
        #expect(DoneCheck.verdict(from: reply(" No")) == false)
        #expect(DoneCheck.verdict(from: reply("maybe")) == nil)
        #expect(DoneCheck.verdict(from: Data("{}".utf8)) == nil)
    }

    @Test("The question carries the request, numbered steps with their outcome, and a yes/no grammar")
    func question() throws {
        let request = try DoneCheck.request(task: "Fill the form and press Submit.",
                                            steps: ["Click the tab “Sign-up” in Suite Desk (worked)", "Replace the text of the text field “Name”: “Asha Rao” (worked)"],
                                            answer: "I typed Asha Rao into the Name field.", baseURL: URL(string: "http://127.0.0.1:1")!, key: "k")
        let data = try #require(request.httpBody)
        let body = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(body["grammar"] as? String == #"root ::= "yes" | "no""#)
        let user = ((body["messages"] as? [[String: Any]])?.last?["content"] as? String) ?? ""
        #expect(user.contains("Request: Fill the form") && user.contains("1. Click the tab") && user.contains("2. Replace") && user.contains("(worked)"))
    }
}
