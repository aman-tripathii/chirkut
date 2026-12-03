import Testing
@testable import Assistant

/// Push-to-talk's transcript: finished phrases stay, the phrase being heard is replaced as the
/// recogniser revises it.
@Suite("Voice transcript")
struct VoiceTranscriptTests {
    @Test("Revisions replace the pending phrase; final phrases accumulate")
    func revisions() {
        var transcript = VoiceTranscript()
        transcript.apply("open", isFinal: false)
        transcript.apply("open safe", isFinal: false)
        #expect(transcript.text == "open safe")
        transcript.apply("Open Safari.", isFinal: true)
        #expect(transcript.text == "Open Safari.")
        transcript.apply("and then", isFinal: false)
        #expect(transcript.text == "Open Safari. and then")
        transcript.apply("Then search for trains.", isFinal: true)
        #expect(transcript.text == "Open Safari. Then search for trains.")
    }

    @Test("Joining skips empty parts and stray spaces")
    func join() {
        #expect(VoiceTranscript.join("", "hello") == "hello")
        #expect(VoiceTranscript.join("typed ", " spoken") == "typed spoken")
        #expect(VoiceTranscript.join("typed", "") == "typed")
    }
}
