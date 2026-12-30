import Foundation
import Testing
@testable import MediaKit

@Suite("Headphones")
@MainActor
struct HeadphonesTests {
    private let report = Data("""
    {"SPBluetoothDataType":[{"device_connected":[
      {"Desk Mouse":{"device_address":"AA:00","device_minorType":"Mouse","device_batteryLevelMain":"64%"}},
      {"realme Buds T310":{"device_address":"AA:01","device_minorType":"Headset","device_batteryLevelMain":"100%"}},
      {"Someone's phone":{"device_address":"AA:02","device_rssi":"-60"}},
      {"Maya's AirPods Pro":{"device_address":"AA:03","device_minorType":"Headphones","device_batteryLevelLeft":"82%","device_batteryLevelRight":"79%","device_batteryLevelCase":"40%"}}
    ],"device_not_connected":[{"Old Speaker":{"device_address":"AA:04","device_minorType":"Speaker","device_batteryLevelMain":"5%"}},
      {"Old Mouse":{"device_address":"AA:05","device_minorType":"Mouse"}}]}]}
    """.utf8)

    @Test("Connected ones first, sound before the rest; phones and a mouse that is away are left out")
    func parse() {
        let devices = BluetoothReport.parse(report)
        #expect(devices.map(\.name) == ["Maya's AirPods Pro", "realme Buds T310", "Desk Mouse", "Old Speaker"])
        #expect(devices[0].parts.map(\.label) == ["L", "R", "Case"] && devices[0].parts.map(\.percent) == [82, 79, 40])
        // The case does not count for how long the music lasts.
        #expect(devices[0].lowest == 79)
        #expect(devices[1].lowest == 100 && devices[1].parts.isEmpty)
        // An old reading of a device that is away is not its battery.
        #expect(!devices[3].connected && devices[3].lowest == nil)
        #expect(BluetoothReport.parse(Data("nonsense".utf8)).isEmpty)
        #expect(BluetoothReport.percent("250%") == nil && BluetoothReport.percent("7 %") == 7)
    }

    @Test("Symbols follow the name and the kind")
    func symbols() {
        #expect(BluetoothReport.symbol(for: "Maya's AirPods Pro") == "airpods.pro")
        #expect(BluetoothReport.symbol(for: "realme Buds T310", kind: "Headset") == "headphones")
        #expect(BluetoothReport.symbol(for: "MX", kind: "Mouse") == "computermouse.fill")
    }

    @Test("One click connects and asks for the sound; a connected one only gets the sound")
    func choose() async {
        var opened: [String] = [], chosen: [String] = []
        let devices = BluetoothReport.parse(report)
        let store = Headphones(read: { devices }, open: { opened.append($0); return .connected })
        store.onChosen = { chosen.append($0) }
        await store.choose("AA:04")          // nothing is known yet
        #expect(opened.isEmpty)
        await store.refresh()
        await store.choose("AA:04")
        #expect(opened == ["AA:04"] && chosen == ["Old Speaker"] && store.connecting == nil)
        await store.choose("AA:03")
        #expect(opened.count == 1 && chosen == ["Old Speaker", "Maya's AirPods Pro"])
        await store.choose("AA:00")          // a mouse plays nothing
        #expect(chosen.count == 2)
    }

    @Test("A device that is away and a refused permission say so, and the next try clears it")
    func fails() async {
        var outcome = Headphones.Outcome.failed, chosen = 0
        let devices = BluetoothReport.parse(report)
        let store = Headphones(read: { devices }, open: { _ in outcome })
        store.onChosen = { _ in chosen += 1 }
        await store.refresh()
        await store.choose("AA:04")
        #expect(store.note == "Old Speaker did not answer" && !store.needsPermission && chosen == 0)
        outcome = .notAllowed
        await store.choose("AA:04")
        #expect(store.needsPermission && store.note != nil && chosen == 0)
        outcome = .connected
        await store.choose("AA:04")
        #expect(!store.needsPermission && store.note == nil && chosen == 1)
    }
}
