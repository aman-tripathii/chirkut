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
    }

    /// ⌃⌥ for every shortcut: a combination apps rarely claim.
    static let modifiers = UInt32(controlKey | optionKey)

    private var refs: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    fileprivate static var actions: [UInt32: () -> Void] = [:]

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
            }
        }
    }

    func unregister() {
        for ref in refs { UnregisterEventHotKey(ref) }
        refs = []
        Self.actions = [:]
    }

    private func installHandlerIfNeeded() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard status == noErr else { return status }
            // Carbon delivers hot keys on the main thread.
            MainActor.assumeIsolated { HotKeys.actions[hotKeyID.id]?() }
            return noErr
        }, 1, &spec, nil, &handler)
    }

    /// Virtual key codes (kVK_*) for the shortcuts Chirkut uses.
    enum Key {
        static let a = UInt32(kVK_ANSI_A)
        static let t = UInt32(kVK_ANSI_T)
        static let m = UInt32(kVK_ANSI_M)
        static let space = UInt32(kVK_Space)
        static let returnKey = UInt32(kVK_Return)
        static let digits = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4].map(UInt32.init)
    }
}
