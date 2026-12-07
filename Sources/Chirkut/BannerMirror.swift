import AppKit
import Assistant
import NotchShell
import Observation

/// Shows macOS's notification banners (WhatsApp, Messages...) in the island, with Open and, when
/// the app offers it, Reply (which presses the banner's own Reply so macOS shows its field;
/// Chirkut never types or sends). Off by default: it reads message text, so the user opts in.
@MainActor
@Observable
final class BannerMirror {
    static let key = "banners.filter"
    static let prefix = "msg-"
    static let replyAction = "msg-reply"
    static let openAction = "msg-open"

    var filter: BannerFilter {
        didSet {
            guard filter != oldValue else { return }
            UserDefaults.standard.set(filter.rawValue, forKey: Self.key)
            apply()
        }
    }

    @ObservationIgnored private let watcher = SystemBannerWatcher()
    @ObservationIgnored private let notch: NotchController
    @ObservationIgnored private var shown: [String: SystemBanner] = [:]

    init(notch: NotchController) {
        self.notch = notch
        filter = UserDefaults.standard.string(forKey: Self.key).flatMap(BannerFilter.init(rawValue:)) ?? .off
        watcher.onBanner = { [weak self] banner in self?.show(banner) }
    }

    func apply() {
        if filter == .off { watcher.stop(); shown = [:] } else { watcher.start() }
    }

    private func show(_ banner: SystemBanner) {
        guard filter.allows(banner), !notch.isQuiet() else { return }
        let id = Self.prefix + banner.id
        shown = [id: banner]
        var actions: [IslandBanner.Action] = [.init(id: Self.openAction, label: "Open")]
        if banner.replyAction != nil {
            actions.append(.init(id: Self.replyAction, label: "Reply", symbol: "arrowshape.turn.up.left.fill", isPrimary: true))
        }
        let bundleID = NSWorkspace.shared.runningApplications.first { $0.localizedName == banner.app }?.bundleIdentifier
        notch.showBanner(IslandBanner(
            id: id, symbol: "message.fill",
            title: banner.title.isEmpty ? banner.app : banner.title,
            subtitle: banner.body,
            actions: actions, until: Date().addingTimeInterval(10),
            iconBundleID: bundleID,
            eyebrow: [banner.app, banner.subtitle].filter { !$0.isEmpty }.joined(separator: " · ")
        ), peek: .seconds(7))
    }

    /// Handles a press on one of its banners; false for other banners.
    func handle(bannerID: String, actionID: String) -> Bool {
        guard bannerID.hasPrefix(Self.prefix) else { return false }
        guard let banner = shown.removeValue(forKey: bannerID) else { return true }
        switch actionID {
        case Self.replyAction: if !watcher.reply(banner) { watcher.open(banner) }
        case Self.openAction: watcher.open(banner)
        default: break
        }
        return true
    }
}
