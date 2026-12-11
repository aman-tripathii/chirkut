import Foundation
import Testing
@testable import Assistant

/// A friend's Mac in English (India) without its speech model heard nothing at all (2026-12-11).
@Suite("Speech language")
struct SpeechLanguageTests {
    let english = ["en_AU", "en_CA", "en_GB", "en_IE", "en_IN", "en_NZ", "en_SG", "en_US", "en_ZA"].map(Locale.init(identifier:))
    private func choose(_ wanted: String, installed: [String]) -> SpeechLanguage.Choice {
        SpeechLanguage.choose(wanted: Locale(identifier: wanted), installed: installed.map(Locale.init(identifier:)),
                              supported: english + [Locale(identifier: "hi_IN")])
    }

    @Test("The Mac's own language when its model is installed, in either spelling")
    func own() {
        let choice = choose("en-IN", installed: ["en_IN", "en_US"])
        #expect(choice.use.identifier(.bcp47) == "en-IN" && choice.standsInFor == nil && !choice.needsDownload)
    }

    @Test("English (India) missing: English (US) stands in, then UK English, so listening works today")
    func standIn() {
        let us = choose("en_IN", installed: ["en_GB", "en_US"])
        #expect(us.use.identifier(.bcp47) == "en-US" && us.standsInFor?.identifier(.bcp47) == "en-IN" && !us.needsDownload)
        let uk = choose("en_IN", installed: ["en_GB", "en_AU"])
        #expect(uk.use.identifier(.bcp47) == "en-GB")
        let any = choose("en_IN", installed: ["en_AU"])
        #expect(any.use.identifier(.bcp47) == "en-AU")
    }

    @Test("Nothing of the language installed: a download is needed; another language never stands in")
    func download() {
        let none = choose("en_IN", installed: [])
        #expect(none.needsDownload && none.use.identifier(.bcp47) == "en-IN")
        let hindi = choose("hi_IN", installed: ["en_US"])
        #expect(hindi.needsDownload && hindi.standsInFor == nil)
    }
}
