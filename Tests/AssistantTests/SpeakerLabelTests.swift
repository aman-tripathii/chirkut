import Testing
@testable import Assistant

/// Answers began "Chirkut: …", which, read aloud, sounded like Chirkut calling the person by its name.
@Suite("Speaker label")
struct SpeakerLabelTests {
    @Test("A leading label is removed in any of its forms")
    func removed() {
        for answer in ["Chirkut: He is a cricketer.", "chirkut:He is a cricketer.", "**Chirkut:** He is a cricketer.",
                       "Chirkut - He is a cricketer.", "  Chirkut :  He is a cricketer.", "Assistant: He is a cricketer."] {
            #expect(SpeakerLabel.removed(answer) == "He is a cricketer.", "\(answer)")
        }
        #expect(SpeakerLabel.removed("चिरकुट: हाँ भाई") == "हाँ भाई")
    }

    @Test("The name anywhere else stays: in a sentence, as a greeting, or mid-answer")
    func kept() {
        for answer in ["Chirkut is my name, yaar.", "I am Chirkut: your notch friend.", "Hey Aman! Chirkut: at your service",
                       "Chirkutiya hai tu", "Sure. Chirkut: no.", ""] {
            #expect(SpeakerLabel.removed(answer) == answer, "\(answer)")
        }
    }

    @Test("While the answer streams in, a label being written is held back, not flashed")
    func streaming() {
        for partial in ["C", "Chir", "Chirkut", "**Chirk", "चिर"] { #expect(SpeakerLabel.removed(partial) == "", "\(partial)") }
        #expect(SpeakerLabel.removed("Chirkut: He") == "He")
        #expect(SpeakerLabel.removed("Cricket") == "Cricket")
        #expect(SpeakerLabel.removed("Chirkut is") == "Chirkut is")
    }
}
