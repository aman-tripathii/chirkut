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

    /// React to what changed between two item lists.
    func update(from old: [IslandItem], to new: [IslandItem]) {
        let attention = Attention.between(old, new)
        if !attention.needsYou.isEmpty {
            play("Glass")
        } else if !attention.finished.isEmpty {
            play("Pop")
        }
        if !attention.finished.isEmpty {
            notch.peek(for: .seconds(3))
        }
    }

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
        guard let origin else { return false }
        for entry in origin.chain {
            if let app = NSRunningApplication(processIdentifier: entry.pid), app.activationPolicy == .regular {
                return app.activate()
            }
        }
        return false
    }
}
