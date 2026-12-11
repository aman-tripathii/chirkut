import Foundation
import Speech

/// Which of Apple's on-device speech models to listen with, and fetching them. A friend's Mac set
/// to English (India) had no model for it, the download did not take, and Chirkut heard nothing
/// at all (2026-12-11). So: the Mac's language when its model is installed; otherwise an installed
/// model of the same language (English (US) for English (India)), named in Settings, while the
/// right one downloads; a download only when neither is there.
public enum SpeechLanguage {
    public struct Choice: Equatable, Sendable {
        /// The model to listen with now.
        public let use: Locale
        /// The language the person speaks, when `use` stands in for it.
        public let standsInFor: Locale?
        /// Nothing usable is installed: listening waits for a download.
        public let needsDownload: Bool
    }

    /// Pure, for tests: `installed` and `supported` as the speech framework lists them.
    public static func choose(wanted: Locale, installed: [Locale], supported: [Locale]) -> Choice {
        func same(_ a: Locale, _ b: Locale) -> Bool { a.identifier(.bcp47) == b.identifier(.bcp47) }
        let target = supported.first { same($0, wanted) } ?? wanted
        if installed.contains(where: { same($0, target) }) { return Choice(use: target, standsInFor: nil, needsDownload: false) }
        let language = wanted.language.languageCode
        let kin = installed.filter { $0.language.languageCode == language }
        // A common variant first: US, then UK English; for other languages, any installed one.
        let preferred = ["en-US", "en-GB"].compactMap { id in kin.first { $0.identifier(.bcp47) == id } }.first ?? kin.first
        if let stand = preferred { return Choice(use: stand, standsInFor: target, needsDownload: false) }
        return Choice(use: target, standsInFor: nil, needsDownload: true)
    }

    /// For listening for "Hey Chirkut" (dictation).
    @MainActor public static func forDictation() async -> Choice {
        choose(wanted: VoiceInput.preferredLocale, installed: await DictationTranscriber.installedLocales,
               supported: await DictationTranscriber.supportedLocales)
    }

    /// For push-to-talk (transcription).
    @MainActor public static func forTranscription() async -> Choice {
        choose(wanted: VoiceInput.preferredLocale, installed: await SpeechTranscriber.installedLocales,
               supported: await SpeechTranscriber.supportedLocales)
    }

    public enum DownloadFailure: LocalizedError {
        case unsupported(String), notInstalled(String), failed(String, String)
        public var errorDescription: String? {
            switch self {
            case .unsupported(let name): "Apple has no on-device speech model for \(name). Choose another language in Settings, Listening."
            case .notInstalled(let name): "Apple's download finished, but the speech model for \(name) is still not on this Mac. Try again in a few minutes, or choose English (US) in Settings, Listening."
            case .failed(let name, let why): "Apple's speech model for \(name) did not download: \(why)"
            }
        }
    }

    /// Both models for the person's own language, in one request: dictation (Hey Chirkut) and
    /// transcription (push-to-talk). The language is reserved for Chirkut first (an app may hold
    /// up to five), and the result is checked rather than assumed. Only ever from a button.
    @MainActor public static func download() async throws {
        let wanted = VoiceInput.preferredLocale, name = VoiceInput.displayName(wanted)
        guard let dictation = await DictationTranscriber.supportedLocale(equivalentTo: wanted) else { throw DownloadFailure.unsupported(name) }
        let transcription = await SpeechTranscriber.supportedLocale(equivalentTo: wanted)
        do { _ = try await AssetInventory.reserve(locale: dictation) } catch { /* already reserved, or at the limit: the request below says */ }
        var modules: [any SpeechModule] = [DictationTranscriber(locale: dictation, preset: .shortDictation)]
        if let transcription { modules.append(SpeechTranscriber(locale: transcription, preset: .transcription)) }
        do {
            try await AssetInventory.assetInstallationRequest(supporting: modules)?.downloadAndInstall()
        } catch {
            throw DownloadFailure.failed(name, error.localizedDescription)
        }
        let installed = await DictationTranscriber.installedLocales
        guard installed.contains(where: { $0.identifier(.bcp47) == dictation.identifier(.bcp47) }) else { throw DownloadFailure.notInstalled(name) }
    }
}
