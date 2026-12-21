import Foundation

/// Who may see a picture of a window (Phase 6, cloud vision). A local model always may: the picture stays on this
/// Mac. A cloud model only when the user turned on "Let cloud models see windows", never for an app on the never
/// list, and the notch says so every time one is sent.
@MainActor
public enum VisionPrivacy {
    nonisolated public static let consentKey = "assistant.cloudSeesWindows"
    nonisolated public static let neverKey = "assistant.neverCapture"

    /// The user's yes to pictures going to a cloud model. Off until they turn it on.
    public static var cloudConsent: Bool {
        get { UserDefaults.standard.bool(forKey: consentKey) }
        set { UserDefaults.standard.set(newValue, forKey: consentKey) }
    }

    /// Apps never pictured for a cloud model: password managers and the places passwords and messages live.
    public static let neverByDefault: [String] = [
        "com.apple.Passwords", "com.apple.keychainaccess", "com.1password.1password", "com.agilebits.onepassword7",
        "com.bitwarden.desktop", "com.lastpass.LastPass", "com.dashlane.dashlanephonefinal", "in.sinew.Enpass-Desktop",
        "com.apple.MobileSMS", "net.whatsapp.WhatsApp", "ru.keepcoder.Telegram", "org.whispersystems.signal-desktop",
    ]

    /// The never list: the defaults and any the user added (bundle ids).
    public static var neverCapture: Set<String> {
        Set(neverByDefault).union(UserDefaults.standard.stringArray(forKey: neverKey) ?? [])
    }

    /// Where the running turn's pictures would go: a cloud provider's name, or nil for a model on this Mac.
    /// Set by AgentChatProvider when a turn starts.
    public static var destination: String?

    /// Called just before a picture goes to a cloud model: the app pictured and where it goes.
    public static var onSend: ((_ app: String, _ destination: String) -> Void)?

    /// Why a picture of the app with this bundle id may not go to `destination`, or nil when it may.
    public static func refusal(bundleID: String?, appName: String, destination: String?, consent: Bool, never: Set<String>) -> String? {
        guard let destination else { return nil }
        guard consent else {
            return "Pictures of windows stay on this Mac: \(destination) is a cloud model, and \u{201C}Let cloud models see windows\u{201D} is off in Settings. Use ui_snapshot instead, or tell the user."
        }
        if let bundleID, never.contains(bundleID) {
            return "Chirkut never sends a picture of \(appName) to a cloud model. Use ui_snapshot instead, or tell the user."
        }
        return nil
    }
}
