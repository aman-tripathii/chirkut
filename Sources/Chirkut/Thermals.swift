import Foundation
import IOKit

/// The CPU's temperature on Apple silicon: the average of the chip's die sensors ("PMU tdie…"),
/// read through IOKit's HID event system. These IOHIDEventSystemClient functions are not public
/// API (the approach the open-source Stats app uses; this code is Chirkut's own): fine for a
/// directly distributed app, not for the Mac App Store, and a macOS update can break them, so
/// every step fails soft and the widget shows a dash. No permission is needed.
@MainActor
final class Thermals {
    private typealias Create = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
    private typealias SetMatching = @convention(c) (AnyObject, CFDictionary) -> Void
    private typealias CopyServices = @convention(c) (AnyObject) -> Unmanaged<CFArray>?
    private typealias CopyEvent = @convention(c) (AnyObject, Int64, Int32, Int64) -> Unmanaged<AnyObject>?
    private typealias GetFloat = @convention(c) (AnyObject, Int32) -> Double
    private typealias CopyProperty = @convention(c) (AnyObject, CFString) -> Unmanaged<CFTypeRef>?

    private static let temperatureEvent: Int64 = 15 // kIOHIDEventTypeTemperature

    private var copyEvent: CopyEvent?
    private var getFloat: GetFloat?
    private var sensors: [AnyObject] = []
    /// The event system client must outlive its sensors: releasing it tears their ports down and
    /// the next read crashes inside IOKit (seen on macOS 27.3).
    private var client: AnyObject?

    init() {
        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW),
              let createPtr = dlsym(handle, "IOHIDEventSystemClientCreate"),
              let matchingPtr = dlsym(handle, "IOHIDEventSystemClientSetMatching"),
              let servicesPtr = dlsym(handle, "IOHIDEventSystemClientCopyServices"),
              let eventPtr = dlsym(handle, "IOHIDServiceClientCopyEvent"),
              let floatPtr = dlsym(handle, "IOHIDEventGetFloatValue"),
              let propertyPtr = dlsym(handle, "IOHIDServiceClientCopyProperty") else { return }
        let create = unsafeBitCast(createPtr, to: Create.self)
        let setMatching = unsafeBitCast(matchingPtr, to: SetMatching.self)
        let copyServices = unsafeBitCast(servicesPtr, to: CopyServices.self)
        let copyProperty = unsafeBitCast(propertyPtr, to: CopyProperty.self)
        guard let client = create(kCFAllocatorDefault)?.takeRetainedValue() else { return }
        self.client = client
        // Apple's vendor page 0xff00, usage 5: the temperature sensors.
        setMatching(client, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
        let all = (copyServices(client)?.takeRetainedValue() as? [AnyObject]) ?? []
        sensors = all.filter { service in
            let name = copyProperty(service, "Product" as CFString)?.takeRetainedValue() as? String ?? ""
            return Self.isDieSensor(name)
        }
        copyEvent = unsafeBitCast(eventPtr, to: CopyEvent.self)
        getFloat = unsafeBitCast(floatPtr, to: GetFloat.self)
    }

    /// "PMU tdie3", "PMU2 tdie10": the SoC die sensors (not tcal, tdev, or the battery's gauge).
    nonisolated static func isDieSensor(_ name: String) -> Bool {
        name.hasPrefix("PMU") && name.contains("tdie")
    }

    /// Degrees Celsius, or nil when the sensors cannot be read.
    func cpuTemperature() -> Double? {
        guard let copyEvent, let getFloat else { return nil }
        let field = Int32(Self.temperatureEvent << 16)
        let readings = sensors.compactMap { sensor -> Double? in
            guard let event = copyEvent(sensor, Self.temperatureEvent, 0, 0)?.takeRetainedValue() else { return nil }
            let value = getFloat(event, field)
            return (5...130).contains(value) ? value : nil
        }
        guard !readings.isEmpty else { return nil }
        return readings.reduce(0, +) / Double(readings.count)
    }
}
