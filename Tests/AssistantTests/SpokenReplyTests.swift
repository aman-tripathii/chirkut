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

    @Test("An answer still being written is read sentence by sentence")
    func sentences() {
        #expect(SpokenReply.next(in: "It is sunny", after: "", isComplete: false) == nil)
        #expect(SpokenReply.next(in: "It is sunny. Tomor", after: "", isComplete: false) == "It is sunny.")
        let said = SpokenReply.joined("", "It is sunny.", in: "It is sunny. Tomor")
        #expect(SpokenReply.next(in: "It is sunny. Tomorrow rain is", after: said, isComplete: false) == nil)
        #expect(SpokenReply.next(in: "It is sunny. Tomorrow rain is likely.", after: said, isComplete: true) == "Tomorrow rain is likely.")
        #expect(SpokenReply.next(in: "Version 2.5 is", after: "", isComplete: false) == nil)
        #expect(SpokenReply.next(in: "Something else", after: said, isComplete: true) == nil)
    }

    @Test("A Hindi answer is recognised as Hindi")
    func hindi() {
        #expect(SpokenReply.language(of: "भारत की राजधानी नई दिल्ली है।") == "hi")
        #expect(SpokenReply.language(of: "The capital of India is New Delhi.") == "en")
    }

    @Test("An answer is cut into sentences for the voice pack, Hindi too")
    func cuts() {
        #expect(SpokenReply.sentences("It is 3.5 km away. Take an umbrella!\nBye.") == ["It is 3.5 km away.", "Take an umbrella!", "Bye."])
        #expect(SpokenReply.sentences("नमस्ते। आज बारिश होगी।").count == 2)
    }

    @Test("Feelings come from the words", arguments: [("Congratulations, it passed!", "laugh"), ("Sorry, I could not find it.", "sigh"), ("Good night.", "breath"), ("अरे वाह, हो गया!", "laugh"), ("It is 3 PM.", nil), ("The upload is done.", nil)] as [(String, String?)])
    func feelings(text: String, feeling: String?) { #expect(SupertonicText.feeling(in: text) == feeling) }

    @Test("Text is cleaned for the voice; a tag in the text itself is not obeyed")
    func cleaned() {
        #expect(SupertonicText.prepared("Open <laugh> a/b \u{1F600} now") == "Open laugh a b now.")
        #expect(SupertonicText.prepared("Sorry, no.") == "<sigh> Sorry, no.")
    }
}
