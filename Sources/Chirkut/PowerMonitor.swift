import Foundation
import IOKit.ps

/// Watches the power source through IOKit's public power-source notifications and reports the
/// moment the Mac is plugged in, with the battery level (the island's Charging activity).
@MainActor
final class PowerMonitor {
    /// Called with the battery percentage when the Mac switches to the power adapter.
    var onPluggedIn: ((Int) -> Void)?
    /// Called on every switch between battery and the adapter, with whether the adapter supplies the Mac.
    var onChange: ((Bool) -> Void)?
    private var source: CFRunLoopSource?
    private var wasOnAdapter = false

    func start() {
        guard source == nil else { return }
        wasOnAdapter = Self.read().onAdapter
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let loop = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let monitor = Unmanaged<PowerMonitor>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.changed() }
        }, context)?.takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), loop, .defaultMode)
        source = loop
    }

    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .defaultMode) }
        source = nil
    }

    private func changed() {
        let now = Self.read()
        defer { wasOnAdapter = now.onAdapter }
        if now.onAdapter && !wasOnAdapter, let percent = now.percent { onPluggedIn?(percent) }
        if now.onAdapter != wasOnAdapter { onChange?(now.onAdapter) }
    }

    /// Whether the power adapter supplies the Mac, and the internal battery's level if it has one.
    static func read() -> (onAdapter: Bool, percent: Int?) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return (false, nil) }
        let providing = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?
        var percent: Int?
        let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] ?? []
        for source in list {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = description[kIOPSCurrentCapacityKey] as? Int,
                  let maximum = description[kIOPSMaxCapacityKey] as? Int, maximum > 0 else { continue }
            percent = Int((Double(current) / Double(maximum) * 100).rounded())
        }
        return (providing == kIOPMACPowerKey, percent)
    }
}
