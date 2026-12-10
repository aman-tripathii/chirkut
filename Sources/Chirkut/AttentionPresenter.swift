import AgentBridge
import AppKit
import NotchShell

/// Sounds, the finish peek, and jumping to a session's window.
@MainActor
final class AttentionPresenter {
    static let soundsKey = "attention.soundsEnabled"
    static let remindKey = "attention.remind"
    /// No two sounds closer than this, so a burst of events chimes once.
    static let soundCooldown: TimeInterval = 2
    /// A finish banner stays this long on hover after its peek.
    static let finishBannerLife: TimeInterval = 20

    private let notch: NotchController
    private var lastSound: Date = .distantPast
    private var reminder = WaitReminder()
    private var reminderTask: Task<Void, Never>?

    init(notch: NotchController) {
        self.notch = notch
        UserDefaults.standard.register(defaults: [Self.soundsKey: true, Self.remindKey: true])
    }

    var soundsEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: Self.soundsKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.soundsKey) }
    }

    /// React to what changed between two item lists. `isFrontmost` says whether the user is
    /// already looking at a session's app; a finish there needs no sound.
    func update(from old: [IslandItem], to new: [IslandItem], isFrontmost: (String) -> Bool = { _ in false }) {
        scheduleReminder()
        let attention = Attention.between(old, new.filter { !$0.muted })
        let unseenFinishes = attention.finished.filter { !isFrontmost($0.id) }
        if !attention.needsYou.isEmpty {
            play("Glass")
        } else if !attention.failed.isEmpty {
            play("Basso")
        } else if !unseenFinishes.isEmpty {
            play("Pop")
        }
        // A finish you did not see gets a small banner (Open, Reply). One you watched happen opens
        // nothing: the whole island opening at every finish was irritating (2026-12-09).
        // A meeting banner is never pushed aside by a finish.
        let meetingShowing = notch.state.banner.map { $0.finishedItemID == nil } ?? false
        if let failed = attention.failed.first, !meetingShowing {
            notch.showBanner(.failed(failed, until: Date().addingTimeInterval(Self.finishBannerLife)), peek: .seconds(6))
        } else if !unseenFinishes.isEmpty, !meetingShowing,
           let banner = IslandBanner.finished(unseenFinishes, until: Date().addingTimeInterval(Self.finishBannerLife)) {
            notch.showBanner(banner, peek: .seconds(5))
        }
    }

    /// Whether the user is looking at a session's app right now (set by the app).
    var isLookingAt: (String) -> Bool = { _ in false }

    /// Sleeps until the next reminder is due, then chimes and peeks, unless the user is already in
    /// that session's app. Nothing runs while no agent waits.
    private func scheduleReminder() {
        reminderTask?.cancel()
        reminderTask = Task { [weak self] in
            while !Task.isCancelled, let next = self.flatMap({ $0.reminder.next($0.notch.state.items) }) {
                try? await Task.sleep(for: .seconds(max(0.1, next.timeIntervalSinceNow)))
                guard !Task.isCancelled, let self else { return }
                let due = self.reminder.due(self.notch.state.items, at: .now)
                guard UserDefaults.standard.bool(forKey: Self.remindKey), due.contains(where: { !$0.muted && !self.isLookingAt($0.id) }) else { continue }
                self.play("Glass")
                self.notch.peek(for: .seconds(8))
            }
        }
    }

    /// A meeting is about to start.
    func meetingSoon() { play("Submarine") }

    private func play(_ name: String) {
        guard soundsEnabled, !notch.isQuiet(), Date().timeIntervalSince(lastSound) > Self.soundCooldown else { return }
        lastSound = .now
        NSSound(named: NSSound.Name(name))?.play()
    }

    /// Brings the app a session runs in (Terminal, iTerm, VS Code, ...) to the front: the first
    /// ancestor of its hook call that is a regular, Dock-visible app. Activates the app, not yet
    /// the exact tab or window. Returns false when no such app is known.
    @discardableResult
    static func focus(_ origin: HookOrigin?) -> Bool {
        guard let app = app(for: origin), let url = app.bundleURL else { return false }
        // Not NSRunningApplication.activate(): since macOS 14 it is ignored when called from an
        // app that is not active, and a notch app never is. Opening the running app's bundle
        // brings it forward instead (the same approach coucou uses).
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        return true
    }

    /// The regular, Dock-visible app a session runs in: the first such ancestor of its hook call.
    static func app(for origin: HookOrigin?) -> NSRunningApplication? {
        guard let origin else { return nil }
        for entry in origin.chain {
            if let app = NSRunningApplication(processIdentifier: entry.pid), app.activationPolicy == .regular {
                return app
            }
        }
        return nil
    }

    /// True when the user is already looking at that session's app.
    static func isFrontmost(_ origin: HookOrigin?) -> Bool {
        guard let app = app(for: origin) else { return false }
        return NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
    }
}
