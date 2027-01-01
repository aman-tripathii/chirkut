import AppKit

/// The keyboard's volume and brightness keys. Chirkut only watches them: macOS still acts on each press.
public enum MediaKey: Equatable, Sendable {
    case volumeUp, volumeDown, mute, brightnessUp, brightnessDown

    public var isVolume: Bool { self == .volumeUp || self == .volumeDown || self == .mute }

    /// From a system-defined event's subtype and first data field; nil for another key and for a key going up.
    /// The key's code is in the high half of the field, and whether it went down (0x0A) in the next byte.
    public static func pressed(subtype: Int, data1: Int) -> MediaKey? {
        guard subtype == 8, (data1 & 0xFF00) >> 8 == 0x0A else { return nil }
        switch (data1 & 0xFFFF_0000) >> 16 {
        case 0: return .volumeUp
        case 1: return .volumeDown
        case 7: return .mute
        case 2: return .brightnessUp
        case 3: return .brightnessDown
        default: return nil
        }
    }
}

/// Tells when one of those keys is pressed, in any app. Where macOS does not hand the presses to other
/// apps, nothing arrives and nothing breaks: the volume is still followed through CoreAudio.
@MainActor
public final class MediaKeyWatch {
    public var onKey: ((MediaKey) -> Void)?
    private var monitors: [Any] = []

    public init() {}

    public func start() {
        guard monitors.isEmpty else { return }
        let handle: (NSEvent) -> Void = { [weak self] event in
            guard event.type == .systemDefined, let key = MediaKey.pressed(subtype: Int(event.subtype.rawValue), data1: event.data1) else { return }
            MainActor.assumeIsolated { self?.onKey?(key) }
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .systemDefined, handler: handle) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .systemDefined, handler: { handle($0); return $0 }) { monitors.append(local) }
    }

    public func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }
}
