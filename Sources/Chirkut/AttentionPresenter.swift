import AgentBridge
import AppKit
import NotchShell

/// Sounds, the finish peek, and jumping to a session's window.
@MainActor
final class AttentionPresenter {
    static let soundsKey = "attention.soundsEnabled"
    /// No two sounds closer than this, so a burst of events chimes once.
    static let soundCooldown: TimeInterval = 2

    private let notch: NotchController
    private var lastSound: Date = .distantPast

    init(notch: NotchController) {
        self.notch = notch
        UserDefaults.standard.register(defaults: [Self.soundsKey: true])
    }

    var soundsEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: Self.soundsKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.soundsKey) }
    }

    /// React to what changed between two item lists. `isFrontmost` says whether the user is
    /// already looking at a session's app; a finish there needs no sound.
    func update(from old: [IslandItem], to new: [IslandItem], isFrontmost: (String) -> Bool = { _ in false }) {
        let attention = Attention.between(old, new)
        let unseenFinishes = attention.finished.filter { !isFrontmost($0.id) }
        if !attention.needsYou.isEmpty {
            play("Glass")
        } else if !unseenFinishes.isEmpty {
            play("Pop")
        }
        if !attention.finished.isEmpty {
            notch.peek(for: .seconds(3))
        }
    }

    /// A meeting is about to start.
    func meetingSoon() { play("Submarine") }

    private func play(_ name: String) {
        guard soundsEnabled, Date().timeIntervalSince(lastSound) > Self.soundCooldown else { return }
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
