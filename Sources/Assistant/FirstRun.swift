import Foundation

/// What a new user starts with, so Chirkut works after setup without hunting through Settings
/// (a friend's first install, 2026-12-11, needed the owner beside him). Each default is read where
/// the setting lives; these are the values in one place, and the tests hold them.
public enum FirstRun {
    /// Listen for "Hey Chirkut": on. The microphone is still asked for only from setup (below).
    public static let listens = true
    /// Read answers aloud when the question was spoken: on.
    public static let readsAloud = true
    /// Supertonic's M1, pitched up: the cartoon voice. The Mac's own voice until the pack is downloaded.
    public static let voiceID = "supertonic:M1@4"
    /// Minutes of quiet before listening stops.
    public static let idleMinutes = 3
    /// The talk key (TalkKey.Choice raw value).
    public static let talkKey = "rightOption"

    /// Whether Chirkut may start the microphone, which makes macOS ask for it. Not on its own
    /// at first launch: the question would come with no explanation. Once setup has asked, or
    /// the person has answered either way, or setup is done, it may.
    public static func mayStartMicrophone(asked: Bool, answered: Bool, setupDone: Bool) -> Bool {
        asked || answered || setupDone
    }

    /// Whether pressing the talk key should ask macOS for the microphone first. A press is the person's own
    /// request, so the question comes with its reason; without this, a key pressed before setup finished
    /// started a conversation and ended it at once, with nothing heard and nothing said (2026-12-22).
    public static func keyAsksForMicrophone(asked: Bool, answered: Bool, setupDone: Bool) -> Bool {
        !mayStartMicrophone(asked: asked, answered: answered, setupDone: setupDone)
    }
}
