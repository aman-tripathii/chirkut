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

    /// Every language Apple's speech models support; the ones already on this Mac first, so
    /// picking one of those needs no download (a friend's English (India) Mac, 2026-12-11).
    private(set) var languages: [(id: String, name: String, onMac: Bool)] = []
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
    var voiceID = UserDefaults.standard.string(forKey: SpokenReply.voiceKey) ?? FirstRun.voiceID {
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

    /// Read answers aloud when the question was spoken. On for a new user (FirstRun).
    var spokenReplies = UserDefaults.standard.object(forKey: SpokenReply.enabledKey) as? Bool ?? FirstRun.readsAloud {
        didSet { UserDefaults.standard.set(spokenReplies, forKey: SpokenReply.enabledKey) }
    }

    func refresh() {
        model = .checking
        Task {
            let onMac = Set(await DictationTranscriber.installedLocales.map(\.identifier))
            languages = await SpeechTranscriber.supportedLocales
                .map { (id: $0.identifier, name: Locale.current.localizedString(forIdentifier: $0.identifier) ?? $0.identifier, onMac: onMac.contains($0.identifier)) }
                .sorted { $0.onMac != $1.onMac ? $0.onMac : $0.name < $1.name }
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

extension VoiceSettings {
    /// The owner's picks first (2026-12-08), then the other voices as they are. "@4" is four semitones up.
    static let picks: [(id: String, name: String)] = [
        ("supertonic:M1@4", "M1 Cartoon (Supertonic, most emotion)"), ("supertonic:M1", "M1 (Supertonic, most emotion)"), ("supertonic:M1@-2", "M1 Deep (Supertonic, most emotion)"),
        ("mithi:anirban", "Anirban (Mithi, best Hindi)"), ("mithi:anirban@4", "Anirban Cartoon (Mithi)"), ("mithi:anirban@-2", "Anirban Deep (Mithi)"),
        ("mithi:satvik", "Satvik (Mithi, best Hindi)"), ("mithi:satvik@4", "Satvik Cartoon (Mithi)"), ("mithi:satvik@-2", "Satvik Deep (Mithi)"),
    ]
}

/// The Language line, in Settings › Listening and in Set up: which speech model Chirkut listens
/// with, the languages already on this Mac first, and one download for the Mac's own.
struct SpeechLanguageLine: View {
    let hey: HeyChirkut
    let voice: VoiceSettings

    var body: some View {
        SKLine(label: "Language", sub: hey.downloadProblem ?? hey.standIn.map { "Listening in \($0.using) until \($0.for) is downloaded." } ?? status,
               info: "Apple\u{2019}s on-device speech models. Languages marked \u{201C}on this Mac\u{201D} work straight away. Others download once from Apple and then run on this Mac only.") {
            if hey.needsModel || hey.standIn != nil || voice.model == .missing {
                Button(hey.isDownloading ? "Downloading\u{2026}" : "Download from Apple") { Task { await hey.download(); voice.refresh() } }
                    .buttonStyle(.skDark).disabled(hey.isDownloading).accessibilityIdentifier("settings-voice-download")
            }
            SKPopup(selection: Binding(get: { voice.language }, set: { voice.language = $0; Task { await hey.languageChanged() } }),
                    options: [("", "Same as this Mac")] + voice.languages.map { ($0.id, $0.onMac ? "\($0.name), on this Mac" : $0.name) })
                .accessibilityIdentifier("settings-voice-language")
        }
        .onAppear { voice.refresh(); Task { await hey.updateStandIn() } }
    }

    private var status: String? {
        switch voice.model {
        case .checking: "Checking the speech model\u{2026}"
        case .installed: "Speech model on this Mac"
        case .missing: "Apple\u{2019}s speech model is not on this Mac yet"
        case .unsupported: "On-device speech does not support this language"
        case .downloading: "Downloading\u{2026}"
        case .failed(let message): "Download failed: \(message)"
        }
    }
}
