import Foundation
import Testing
@testable import Assistant

/// "Hey Chirkut, standup" runs the person's own steps (2026-12-11).
@Suite("Quick phrases")
struct QuickPhrasesTests {
    let standup = QuickPhrase(words: "standup", steps: [.open("~/Documents/standup.md")])
    let focus = QuickPhrases.example

    @Test("Matches however speech writes it: the call, spaces, case, please, full stops")
    func matches() {
        for heard in ["standup", "Hey Chirkut, standup.", "hey chirkut stand up", "Hey Shirkut, Stand-up please", "Hi chirkut, please standup!"] {
            #expect(QuickPhrases.match(heard, in: [focus, standup])?.words == "standup", "\(heard)")
        }
        #expect(QuickPhrases.match("Hey Chirkut, focus", in: [focus, standup])?.words == "focus")
    }

    @Test("Other sentences are left to the built-in orders and the assistant")
    func noMatch() {
        for heard in ["Hey Chirkut", "", "standup notes for tomorrow", "what is focus mode", "pause the music"] {
            #expect(QuickPhrases.match(heard, in: [focus, standup]) == nil, "\(heard)")
        }
        // A phrase with no steps does nothing, so it does not swallow the words either.
        #expect(QuickPhrases.match("focus", in: [QuickPhrase(words: "focus", steps: [])]) == nil)
    }

    @Test("Summaries read as a sentence")
    func summary() {
        #expect(focus.summary == "Quiet for an hour and pauses music")
        #expect(QuickPhrase(words: "x", steps: [.open("Notes"), .shortcut("Log time"), .ask("What's next?")]).summary
                == "Opens Notes, runs the shortcut \u{201C}Log time\u{201D} and asks \u{201C}What's next?\u{201D}")
    }

    @Test("Steps need their text; quiet and music need none")
    func complete() {
        #expect(!QuickPhrase.Step.open(" ").isComplete && QuickPhrase.Step.open("Notes").isComplete)
        #expect(QuickPhrase.Step.quietHour.isComplete && QuickPhrase.Step.Kind.shortcut.step("Log").text == "Log")
    }

    @Test("The example arrives once; deleting it keeps it deleted; phrases survive a restart")
    func storage() throws {
        let defaults = try #require(UserDefaults(suiteName: "quick-phrases-\(UUID().uuidString)"))
        #expect(QuickPhrases.load(defaults).map(\.words) == ["focus"])
        QuickPhrases.save([], defaults)
        #expect(QuickPhrases.load(defaults).isEmpty)
        QuickPhrases.save([standup], defaults)
        #expect(QuickPhrases.load(defaults) == [standup])
    }
}
