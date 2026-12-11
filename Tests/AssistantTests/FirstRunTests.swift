import Testing
@testable import Assistant

/// A new user's starting point (a friend's first install needed the owner beside him, 2026-12-11).
@Suite("First run")
@MainActor
struct FirstRunTests {
    @Test("Listening, reading aloud, the cartoon voice, 3 idle minutes and Right Option are the defaults")
    func defaults() {
        #expect(FirstRun.listens && FirstRun.readsAloud)
        #expect(FirstRun.voiceID == "supertonic:M1@4" && FirstRun.voiceID.hasPrefix(VoicePack.supertonic.prefix))
        #expect(FirstRun.idleMinutes == 3 && IdleClock.choices.contains(FirstRun.idleMinutes))
        #expect(FirstRun.talkKey == "rightOption")
    }

    @Test("The microphone is not started at first launch with no explanation")
    func microphoneWaits() {
        #expect(!FirstRun.mayStartMicrophone(asked: false, answered: false, setupDone: false))
        #expect(FirstRun.mayStartMicrophone(asked: true, answered: false, setupDone: false))
        #expect(FirstRun.mayStartMicrophone(asked: false, answered: true, setupDone: false))
        #expect(FirstRun.mayStartMicrophone(asked: false, answered: false, setupDone: true))
    }
}
