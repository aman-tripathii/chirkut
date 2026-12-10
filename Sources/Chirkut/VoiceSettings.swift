import AVFoundation
import Assistant
import Foundation
import Observation
import Speech
import SwiftUI

/// The voice language and whether Apple's on-device speech model for it is on this Mac.
@MainActor
@Observable
final class VoiceSettings {
    enum ModelState: Equatable {
        case checking, installed, missing, unsupported, downloading, failed(String)
    }

    private(set) var languages: [(id: String, name: String)] = []
    private(set) var model: ModelState = .checking

    /// Empty means the Mac's own language.
    var language: String {
        get { UserDefaults.standard.string(forKey: VoiceInput.languageKey) ?? "" }
        set {
            if newValue.isEmpty { UserDefaults.standard.removeObject(forKey: VoiceInput.languageKey) }
            else { UserDefaults.standard.set(newValue, forKey: VoiceInput.languageKey) }
            refresh()
        }
    }

    /// The voice for answers ("" = the most natural one installed).
    var voiceID = UserDefaults.standard.string(forKey: SpokenReply.voiceKey) ?? "" {
        didSet { if voiceID.isEmpty { UserDefaults.standard.removeObject(forKey: SpokenReply.voiceKey) } else { UserDefaults.standard.set(voiceID, forKey: SpokenReply.voiceKey) } }
    }
    /// Read again whenever Settings shows them: a voice downloaded a minute ago must be here.
    private(set) var voices = SpokenReply.choices(for: AVSpeechSynthesisVoice.currentLanguageCode())
    func refreshVoices() {
        voices = SpokenReply.choices(for: AVSpeechSynthesisVoice.currentLanguageCode())
        if !voiceID.isEmpty, !VoicePack.all.contains(where: { voiceID.hasPrefix($0.prefix) }), !voices.contains(where: { $0.identifier == voiceID }) { voiceID = "" }
    }
    @ObservationIgnored private let sample = SpokenReply()
    func playSample() { sample.preview(voices.first { $0.identifier == voiceID } ?? voices.first) }
    static func label(_ voice: AVSpeechSynthesisVoice) -> String {
        voice.name.replacingOccurrences(of: #" \((Premium|Enhanced)\)"#, with: "", options: .regularExpression) + (voice.language == AVSpeechSynthesisVoice.currentLanguageCode() ? "" : ", " + (Locale.current.localizedString(forIdentifier: voice.language) ?? voice.language)) + (voice.quality == .premium ? " (most natural)" : voice.quality == .enhanced ? " (natural)" : " (basic)")
    }

    /// Read answers aloud when the question was spoken. Off until the user turns it on.
    var spokenReplies = UserDefaults.standard.bool(forKey: SpokenReply.enabledKey) {
        didSet { UserDefaults.standard.set(spokenReplies, forKey: SpokenReply.enabledKey) }
    }

    func refresh() {
        model = .checking
        Task {
            if languages.isEmpty {
                languages = await SpeechTranscriber.supportedLocales
                    .map { (id: $0.identifier, name: Locale.current.localizedString(forIdentifier: $0.identifier) ?? $0.identifier) }
                    .sorted { $0.name < $1.name }
            }
            switch await VoiceInput.modelInstalled() {
            case .some(true): model = .installed
            case .some(false): model = .missing
            case .none: model = .unsupported
            }
        }
    }

    /// Only from the Download button: the system fetches the model from Apple.
    func download() {
        model = .downloading
        Task {
            do {
                try await VoiceInput.downloadModel()
                refresh()
            } catch {
                model = .failed(error.localizedDescription)
            }
        }
    }
}

struct VoiceSection: View {
    let voice: VoiceSettings
    let hey: HeyChirkut
    @AppStorage(TalkKey.key) private var talkKeyChoice = TalkKey.Choice.off.rawValue
    @AppStorage(DuplexAudio.dimKey) private var dimOthers = "mid"
    private let packs = VoicePack.all
    /// The owner's picks first (2026-12-08), then the other voices as they are. "@4" is four semitones up.
    private static let picks: [(id: String, name: String)] = [
        ("supertonic:M1@4", "M1 Cartoon (Supertonic, most emotion)"), ("supertonic:M1", "M1 (Supertonic, most emotion)"), ("supertonic:M1@-2", "M1 Deep (Supertonic, most emotion)"),
        ("mithi:anirban", "Anirban (Mithi, best Hindi)"), ("mithi:anirban@4", "Anirban Cartoon (Mithi)"), ("mithi:anirban@-2", "Anirban Deep (Mithi)"),
        ("mithi:satvik", "Satvik (Mithi, best Hindi)"), ("mithi:satvik@4", "Satvik Cartoon (Mithi)"), ("mithi:satvik@-2", "Satvik Deep (Mithi)"),
    ]
    @AppStorage(HeyChirkut.siriKey) private var siri = false

    @AppStorage(Hinglish.key) private var hinglish = true

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Text("Hold ⌃⌥V to talk, let go to send. Or press the mic in Chat. Speech becomes text on this Mac; the audio is never saved or sent.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Picker("Language", selection: Binding(get: { voice.language }, set: { voice.language = $0 })) {
                    Text("Same as this Mac").tag("")
                    ForEach(voice.languages, id: \.id) { language in
                        Text(language.name).tag(language.id)
                    }
                }
                .accessibilityIdentifier("settings-voice-language")
                HStack {
                    switch voice.model {
                    case .checking:
                        Text("Checking the speech model…").foregroundStyle(.secondary)
                    case .installed:
                        Label("Speech model on this Mac", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                    case .missing:
                        Text("Apple's speech model for this language is not on this Mac yet.")
                        Spacer()
                        Button("Download from Apple") { voice.download() }
                            .accessibilityIdentifier("settings-voice-download")
                    case .unsupported:
                        Text("On-device speech does not support this language.").foregroundStyle(.secondary)
                    case .downloading:
                        ProgressView().controlSize(.small)
                        Text("Downloading…").foregroundStyle(.secondary)
                    case .failed(let message):
                        Text("Download failed: \(message)").foregroundStyle(.red)
                    }
                }
                .font(.callout)
                Toggle("Read the answer aloud when I ask by voice", isOn: Binding(get: { voice.spokenReplies }, set: { voice.spokenReplies = $0 }))
                    .help("Uses your Mac's own voices. Talking again, Stop or ⌃⌥M (mute) ends it.")
                    .accessibilityIdentifier("settings-spoken-replies")
                Toggle("Show Hindi in English letters (Hinglish)", isOn: $hinglish)
                    .help("\u{201C}Ek din\u{201D} instead of \u{201C}एक दिन\u{201D}, in Chat and beside the character. The voice is not affected.")
                    .accessibilityIdentifier("settings-hinglish")
                HStack {
                    Picker("Voice", selection: Binding(get: { voice.voiceID }, set: { voice.voiceID = $0 })) {
                        Text("Most natural installed" + (voice.voices.first.map { ": " + $0.name.replacingOccurrences(of: #" \((Premium|Enhanced)\)"#, with: "", options: .regularExpression) } ?? "")).tag("")
                        let ready = packs.filter(\.isReady)
                        ForEach(Self.picks.filter { pick in ready.contains { pick.id.hasPrefix($0.prefix) } }, id: \.id) { Text($0.name).tag($0.id) }
                        Divider()
                        ForEach(ready, id: \.kindName) { pack in
                            ForEach(pack.voices.filter { name in !Self.picks.contains { $0.id == pack.prefix + name } }, id: \.self) { Text("\($0.capitalized) (\(pack.kindName))").tag(pack.prefix + $0) }
                        }
                        Divider()
                        ForEach(voice.voices, id: \.identifier) { Text(VoiceSettings.label($0)).tag($0.identifier) }
                    }
                    .accessibilityIdentifier("settings-voice-choice")
                    Button("Play") { voice.playSample() }.accessibilityIdentifier("settings-voice-sample")
                }
                ForEach(packs, id: \.kindName) { row($0) }
                Text("The others are your Mac's own voices. More natural ones are a free download: System Settings, Accessibility, Spoken Content (or Live Speech), Voice, Manage Voices. Pick one marked Premium or Enhanced and it appears here.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Divider()
                heyChirkut
            }
            .padding(4)
        } label: {
            Text("Voice")
        }
        .onAppear { voice.refresh(); voice.refreshVoices(); hey.isWatched = true }
        .onReceive(NotificationCenter.default.publisher(for: AVSpeechSynthesizer.availableVoicesDidChangeNotification)) { _ in voice.refreshVoices() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in voice.refreshVoices() }
        .onDisappear { hey.isWatched = false; if hey.lesson != nil { hey.stopTeaching() } }
    }

    private func row(_ pack: VoicePack) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                switch pack.state {
                case .missing: Text(pack.kind == .supertonic ? "Supertonic: five male voices that laugh, sigh and breathe" : "Mithi: five Indian male voices")
                case .installing(let step): ProgressView().controlSize(.small); Text(step)
                case .ready: Label("\(pack.kindName) voices installed", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                case .failed(let problem): Text(problem).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if pack.isReady { Button("Delete") { pack.remove(); if voice.voiceID.hasPrefix(pack.prefix) { voice.voiceID = "" } }.accessibilityIdentifier("settings-\(pack.kind.rawValue)-delete") }
                else if case .installing = pack.state {} else { Button("Download") { Task { await pack.install() } }.accessibilityIdentifier("settings-\(pack.kind.rawValue)-install") }
            }
            .font(.callout)
            if pack.kind == .supertonic {
                Text("400 MB, English and Hindi, about 0.5 GB of memory while talking. By downloading you accept the model's [licence and its use restrictions](https://huggingface.co/Supertone/supertonic-3/blob/main/LICENSE): no harm, deception or impersonation, and no medical advice.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("1.2 GB, English and Hindi, about 1.1 GB of memory while talking. Includes espeak-ng (GPL-3.0) and needs uv.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var heyChirkut: some View {
        Text("Start a conversation without the microphone waiting: double-click the character, or say \u{201C}Hey Siri, Chirkut\u{201D}.").font(.callout).fixedSize(horizontal: false, vertical: true)
        Toggle("Let Siri start a conversation", isOn: $siri).accessibilityIdentifier("settings-hey-siri")
        if siri {
            Text("In the Shortcuts app make one called Chirkut with the action \u{201C}Open URLs\u{201D} and this address: chirkut://talk. Siri is the one waiting, so the orange dot shows only while you talk.")
                .font(.caption).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        Toggle("Listen for \u{201C}Hey Chirkut\u{201D}", isOn: Binding(get: { hey.isEnabled }, set: { hey.isEnabled = $0 }))
            .accessibilityIdentifier("settings-hey-chirkut")
        Picker("Talk key", selection: $talkKeyChoice) {
            ForEach(TalkKey.Choice.allCases, id: \.self) { Text($0.label).tag($0.rawValue) }
        }
        .onChange(of: talkKeyChoice) { TalkKey.shared.refresh() }
        .accessibilityIdentifier("settings-talk-key")
        Picker("While you talk, other sound", selection: $dimOthers) {
            Text("Goes down a lot").tag("mid")
            Text("Goes down a little").tag("min")
        }
        .accessibilityIdentifier("settings-dim-others")
        Text("Music and videos keep playing, quieter, while you talk with Chirkut, and stop only if you ask. With headphones, Spotify and Music go down to 30%.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        Text("Tap the key on its own to start talking, like saying \u{201C}Hey Chirkut\u{201D}; tap it again to end. Typing with it works as before." + (AXIsProcessTrusted() ? "" : " Needs Chirkut's Accessibility permission (System Settings, Privacy & Security)."))
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        Text("Keeps your Mac's microphone on, so macOS shows its orange dot. Everything is heard on this Mac, no sound is saved, and it stops while the screen is locked. Say the name once: the conversation stays open until you say \u{201C}bye\u{201D} or are quiet for half a minute (you hear a soft tink).")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        HStack {
            if let lesson = hey.lesson {
                HStack(spacing: 3) {
                    ForEach(0..<HeyChirkut.lessons, id: \.self) { Image(systemName: $0 < lesson.count ? "checkmark.circle.fill" : "circle").foregroundStyle($0 < lesson.count ? Color.green : .secondary) }
                }
                .accessibilityElement().accessibilityLabel("\(lesson.count) of \(HeyChirkut.lessons) learned")
                Text(lesson.count == 0 ? "Say \u{201C}Hey Chirkut\u{201D}, then pause." : "Got it. Say it again.")
                Spacer()
                Button("Stop") { hey.stopTeaching() }.accessibilityIdentifier("settings-hey-teach-stop")
            } else if hey.justLearned {
                Label(hey.isEnabled ? "Learned. Try it now: say \u{201C}Hey Chirkut, come here\u{201D}." : "Learned. Now turn on the switch above.", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                Spacer()
                Button("Teach more") { hey.teach() }.accessibilityIdentifier("settings-hey-teach")
            } else {
                Text(hey.learned.isEmpty ? "Teach it your voice: say it four times." : "Also answers to: " + hey.learned.joined(separator: ", ")).foregroundStyle(.secondary)
                Spacer()
                if !hey.learned.isEmpty { Button("Forget") { hey.forget() }.accessibilityIdentifier("settings-hey-forget") }
                Button("Teach") { hey.teach() }.accessibilityIdentifier("settings-hey-teach")
            }
        }
        .font(.callout)
        if hey.isEnabled || hey.lesson != nil {
            HStack(spacing: 8) {
                Image(systemName: "mic.fill").foregroundStyle(hey.level > 0 ? Color.green : .secondary)
                ProgressView(value: min(Double(hey.level).squareRoot() * 2.5, 1)).frame(width: 90).tint(.green)
                if let heard = hey.lastHeard {
                    Text("Heard: \u{201C}\(heard.text)\u{201D}").lineLimit(1).truncationMode(.head)
                    if heard.woke { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Recognised") }
                } else {
                    Text("Say something: the bar moves when it hears you.").foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            .accessibilityIdentifier("settings-hey-heard")
        }
        if SecondEar.hasRecogniser {
            Toggle("Hear Hinglish and its name better", isOn: Binding(
                get: { UserDefaults.standard.object(forKey: HeyChirkut.hearsBetterKey) as? Bool ?? true },
                set: { UserDefaults.standard.set($0, forKey: HeyChirkut.hearsBetterKey) }))
                .accessibilityIdentifier("settings-hey-hears-better")
            Text("A second recogniser on this Mac (Qwen3-ASR) listens to each sentence again. It writes \u{201C}Chirkut\u{201D} where dictation writes \u{201C}Chiku\u{201D}. Adds about a quarter of a second.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        if SecondEar.hasVoicePrint {
            Toggle("Only my voice", isOn: Binding(get: { hey.onlyMine }, set: { hey.onlyMine = $0 }))
                .accessibilityIdentifier("settings-hey-only-mine")
            HStack {
                let learned = hey.voiceProfile?.prints.count ?? 0
                Text(learned >= HeyChirkut.printsWanted ? "Knows your voice. Other people and the TV are ignored, unless they say its name."
                     : "Learning your voice from the times you call it by name: \(learned) of \(HeyChirkut.printsWanted).")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if learned > 0 { Button("Forget my voice") { hey.forgetVoice() }.accessibilityIdentifier("settings-hey-forget-voice") }
            }
            .font(.callout)
        }
        if let problem = hey.problem {
            HStack {
                Text(problem).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if hey.needsModel { Button(hey.isDownloading ? "Downloading…" : "Download from Apple") { hey.download() }.disabled(hey.isDownloading).accessibilityIdentifier("settings-hey-download") }
            }
        }
    }
}
