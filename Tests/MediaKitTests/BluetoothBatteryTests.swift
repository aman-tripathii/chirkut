import Foundation
import Testing
@testable import MediaKit

/// The battery of a connected headset, from system_profiler's JSON.
@Suite("Bluetooth battery")
struct BluetoothBatteryTests {
    private let report = Data("""
    {"SPBluetoothDataType":[{"device_connected":[
      {"realme Buds T310":{"device_batteryLevelMain":"100%"}},
      {"Maya's AirPods Pro":{"device_batteryLevelLeft":"82%","device_batteryLevelRight":"79%","device_batteryLevelCase":"40%"}}
    ],"device_not_connected":[{"Old Speaker":{"device_batteryLevelMain":"5%"}}]}]}
    """.utf8)

    @Test("Main level, or the lower earbud without the case; disconnected devices are ignored")
    func parse() {
        #expect(BluetoothBattery.parse(report, name: "realme Buds T310") == 100)
        #expect(BluetoothBattery.parse(report, name: "Maya's AirPods Pro") == 79)
        #expect(BluetoothBattery.parse(report, name: "Old Speaker") == nil)
    }

    @Test("Symbols follow the device name")
    func symbols() {
        #expect(BluetoothBattery.symbol(for: "Maya's AirPods Pro") == "airpods.pro")
        #expect(BluetoothBattery.symbol(for: "realme Buds T310") == "headphones")
    }
}
