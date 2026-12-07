import Testing
@testable import Assistant

@Suite("Spoken replies")
struct SpokenReplyTests {
    @Test("Steps, code, Markdown and addresses are not read out")
    func speakable() {
        let answer = """
        ✓ Looking at the calendar
        ✗ Searching files

        ## Today
        - **Standup** at 10, see [the notes](https://example.com/n)
        ```
        let x = 1
        ```
        More at https://example.com
        """
        #expect(SpokenReply.speakable(answer) == "Today\nStandup at 10, see the notes\nMore at")
        #expect(SpokenReply.speakable("✓ Opening the app").isEmpty)
        #expect(SpokenReply.speakable("5 * 3 is 15") == "5 * 3 is 15")
    }

    @Test("A long answer stops at the end of a sentence")
    func long() {
        let text = SpokenReply.speakable(String(repeating: "This is one sentence. ", count: 60))
        #expect(text.count <= SpokenReply.limit)
        #expect(text.hasSuffix("sentence."))
    }

    @Test("A Hindi answer is recognised as Hindi")
    func hindi() {
        #expect(SpokenReply.language(of: "भारत की राजधानी नई दिल्ली है।") == "hi")
        #expect(SpokenReply.language(of: "The capital of India is New Delhi.") == "en")
    }
}
