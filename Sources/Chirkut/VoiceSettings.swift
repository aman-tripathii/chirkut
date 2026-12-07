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
            }
            .padding(4)
        } label: {
            Text("Voice")
        }
        .onAppear { voice.refresh() }
    }
}
