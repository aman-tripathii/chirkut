import Testing
@testable import Assistant

/// The teleprompter's wrapping and its voice following.
@Suite("Prompter text")
struct PrompterTextTests {
    @Test("Words are lowercased without punctuation; contractions stay one word")
    func normalize() {
        #expect(PrompterText.normalize("Hello, World! It's 2026.") == ["hello", "world", "its", "2026"])
    }

    @Test("Lines wrap at the width, keep paragraphs apart, and count the words they cover")
    func lines() {
        let lines = PrompterText.lines("one two three four\n\nfive six", maxChars: 9)
        #expect(lines.map(\.text) == ["one two", "three", "four", "", "five six"])
        #expect(lines.map(\.firstWord) == [0, 2, 3, 4, 4])
        #expect(lines.last?.wordCount == 2)
    }

    @Test("Following finds the words just said near the reader, not the same words far away")
    func follow() {
        let script = PrompterText.normalize("we ship today and we ship again next week because we ship fast")
        #expect(PrompterText.follow(spoken: "and we ship", script: script, from: 2) == 6)
        #expect(PrompterText.follow(spoken: "because we ship", script: script, from: 6) == 12)
        // "we ship" alone, from the start, means the first one.
        #expect(PrompterText.follow(spoken: "um we ship", script: script, from: 0) == 2)
        #expect(PrompterText.follow(spoken: "something unrelated", script: script, from: 3) == nil)
    }

    @Test("One word only moves the reader a little")
    func singleWord() {
        let script = PrompterText.normalize("alpha beta gamma delta epsilon zeta eta theta")
        #expect(PrompterText.follow(spoken: "gamma", script: script, from: 1) == 3)
        #expect(PrompterText.follow(spoken: "theta", script: script, from: 1) == nil)
    }
}
