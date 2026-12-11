import Testing
@testable import Assistant

/// LFM3 1.7B wrote a draft, "</think>", then the answer, and Chirkut showed and spoke all of it (2026-12-11).
@Suite("Thinking left out of the answer")
struct ThinkTagsTests {
    @Test("Only what follows the last </think> is the answer; an open <think> shows nothing yet")
    func strip() {
        #expect(SpeakerLabel.removed("Remove my sunglasses? I don't have any.</think>No sunglasses on me.") == "No sunglasses on me.")
        #expect(SpeakerLabel.removed("<think>let me see</think>\nHello!") == "Hello!")
        #expect(SpeakerLabel.removed("Hi there <think>still thin") == "Hi there ")
        #expect(SpeakerLabel.removed("Chirkut: Hello") == "Hello")
        #expect(SpeakerLabel.removed("Plain answer.") == "Plain answer.")
    }
}
