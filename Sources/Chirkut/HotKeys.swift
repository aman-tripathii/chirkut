import Carbon.HIToolbox
import Foundation

/// System-wide shortcuts through Carbon's `RegisterEventHotKey`. Needs no Accessibility or Input
/// Monitoring permission: the app receives only the exact combinations it registered, never other
/// typing.
@MainActor
final class HotKeys {
    struct Shortcut {
        let keyCode: UInt32
        let action: () -> Void
        /// For hold-to-use shortcuts (push-to-talk): called when the key is let go.
        var onRelease: (() -> Void)? = nil
    }

    /// ⌃⌥ for every shortcut: a combination apps rarely claim.
    static let modifiers = UInt32(controlKey | optionKey)

    private var refs: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    fileprivate static var actions: [UInt32: () -> Void] = [:]
    fileprivate static var releases: [UInt32: () -> Void] = [:]

    func register(_ shortcuts: [Shortcut]) {
        unregister()
        installHandlerIfNeeded()
        for (index, shortcut) in shortcuts.enumerated() {
            let id = UInt32(index + 1)
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: OSType(0x43484B54), id: id) // 'CHKT'
            let status = RegisterEventHotKey(shortcut.keyCode, Self.modifiers, hotKeyID,
                                             GetApplicationEventTarget(), 0, &ref)
            // A combination another app already owns fails quietly; the rest still work.
            if status == noErr, let ref {
                refs.append(ref)
                Self.actions[id] = shortcut.action
                Self.releases[id] = shortcut.onRelease
            }
        }
    }

    func unregister() {
        for ref in refs { UnregisterEventHotKey(ref) }
        refs = []
        Self.actions = [:]
        Self.releases = [:]
    }

    private func installHandlerIfNeeded() {
        guard handler == nil else { return }
        var specs = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard status == noErr else { return status }
            // Carbon delivers hot keys on the main thread.
            let released = GetEventKind(event) == UInt32(kEventHotKeyReleased)
            MainActor.assumeIsolated {
                if released { HotKeys.releases[hotKeyID.id]?() } else { HotKeys.actions[hotKeyID.id]?() }
            }
            return noErr
        }, 2, &specs, nil, &handler)
    }

    /// Virtual key codes (kVK_*) for the shortcuts Chirkut uses.
    enum Key {
        static let a = UInt32(kVK_ANSI_A)
        static let c = UInt32(kVK_ANSI_C)
        static let q = UInt32(kVK_ANSI_Q)
        static let t = UInt32(kVK_ANSI_T)
        static let m = UInt32(kVK_ANSI_M)
        static let v = UInt32(kVK_ANSI_V)
        static let s = UInt32(kVK_ANSI_S)
        static let space = UInt32(kVK_Space)
        static let returnKey = UInt32(kVK_Return)
        static let digits = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4].map(UInt32.init)
    }
}
