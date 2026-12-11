import AppKit
import Assistant

/// An optional key that starts a conversation, like saying "Hey Chirkut": Right Option or Right
/// Command tapped on its own, or either Option key tapped twice. Off until chosen in Settings. Reading other apps' key presses
/// needs the Accessibility permission Chirkut already asks for; only modifier taps are looked at,
/// and no key is ever recorded.
@MainActor
final class TalkKey {
    static let shared = TalkKey()
    static let key = "voice.talkKey"
    enum Choice: String, CaseIterable { case off, rightOption, rightCommand, doubleOption
        var label: String {
            switch self {
            case .off: "Off"
            case .rightOption: "Right Option (⌥)"
            case .rightCommand: "Right Command (⌘)"
            case .doubleOption: "Option, tapped twice (⌥⌥)"
            }
        }
        var code: UInt16? { switch self { case .off, .doubleOption: nil; case .rightOption: ModifierTap.rightOption; case .rightCommand: ModifierTap.rightCommand } }
    }

    static var choice: Choice {
        get { Choice(rawValue: UserDefaults.standard.string(forKey: key) ?? FirstRun.talkKey) ?? .off }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }

    private var monitors: [Any] = []
    private var tap: ModifierTap?
    private var doubleTap: ModifierDoubleTap?
    var onTap: (() -> Void)?

    /// Starts or stops watching for the chosen key.
    func refresh() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        tap = Self.choice.code.map(ModifierTap.init)
        doubleTap = Self.choice == .doubleOption ? ModifierDoubleTap() : nil
        guard tap != nil || doubleTap != nil else { return }
        let handle: (NSEvent) -> Void = { [weak self] event in self?.handle(event) }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown], handler: handle) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown], handler: { handle($0); return $0 }) { monitors.append(local) }
    }

    private func handle(_ event: NSEvent) {
        if event.type == .keyDown {
            tap?.otherKey()
            doubleTap?.otherKey()
            return
        }
        let down: Bool
        switch event.keyCode {
        case ModifierTap.rightOption: down = event.modifierFlags.contains(.option)
        case ModifierTap.rightCommand: down = event.modifierFlags.contains(.command)
        case 56, 60: down = event.modifierFlags.contains(.shift)
        case 59, 62: down = event.modifierFlags.contains(.control)
        case 58: down = event.modifierFlags.contains(.option)
        case 55: down = event.modifierFlags.contains(.command)
        default: down = false
        }
        let single = tap?.changed(key: event.keyCode, isDown: down, at: event.timestamp) ?? false
        let double = doubleTap?.changed(key: event.keyCode, isDown: down, at: event.timestamp) ?? false
        if single || double { onTap?() }
    }
}
