import Foundation
import Sparkle

/// Signed auto-updates through Sparkle (MIT). Sparkle checks the appcast's EdDSA signature and the
/// downloaded archive before it ever replaces the app, so a tampered feed or download is refused.
///
/// The updater stays dormant until a release build points it at a real feed. Debug and ad-hoc
/// builds ship the Info.plist placeholders `__APPCAST_URL__` and `__SPARKLE_ED_KEY__`, which
/// `isConfigured` reads as "not set", so Sparkle never starts and the Check for updates button is
/// hidden. scripts/package.sh fills both in from CHIRKUT_APPCAST_URL and CHIRKUT_SPARKLE_ED_KEY at
/// release time (see docs/DEVELOPER-ID.md).
@MainActor
final class ChirkutUpdater {
    static let shared = ChirkutUpdater()

    private let controller: SPUStandardUpdaterController?

    /// True once a release build carries a real https feed and a real public key: only then does
    /// Sparkle run and the UI offer a manual check.
    var isConfigured: Bool { controller != nil }

    private init() {
        if Self.readyToUpdate {
            // startingUpdater: true begins the background schedule (SUScheduledCheckInterval).
            controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        } else {
            controller = nil
        }
    }

    /// Ask Sparkle to check now and show its own window. No-op on an unconfigured build.
    func checkForUpdates() {
        controller?.updater.checkForUpdates()
    }

    private static var readyToUpdate: Bool {
        usable(feed: Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String,
               key: Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String)
    }

    /// The feed and key must both be real: present, free of the build-time placeholder marker, and
    /// the feed an https URL. One missing half would make Sparkle fail to start, so dev and ad-hoc
    /// builds, which carry the `__…__` placeholders, read as not ready and the updater stays off.
    static func usable(feed: String?, key: String?) -> Bool {
        guard let feed = real(feed), let key = real(key),
              let url = URL(string: feed), url.scheme == "https"
        else { return false }
        return !key.isEmpty
    }

    private static func real(_ value: String?) -> String? {
        guard let value, !value.isEmpty, !value.contains("__") else { return nil }
        return value
    }
}
