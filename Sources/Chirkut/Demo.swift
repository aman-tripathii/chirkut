import AgentBridge
import Foundation
import NotchShell

/// Development: `CHIRKUT_DEMO=1` shows stand-in data for screenshots and recordings (the README),
/// so no one's plan usage, city, coding sessions or song lyrics appear in them. Nothing is saved.
enum Demo {
    static let isOn = ProcessInfo.processInfo.environment["CHIRKUT_DEMO"] == "1"

    static let fiveHour = RateWindow(usedPercent: 24, resetsAt: Date().addingTimeInterval(2 * 3600 + 40 * 60))
    static let sevenDay = RateWindow(usedPercent: 41, resetsAt: Date().addingTimeInterval(3 * 86400))
    static let place = WeatherPlace(name: "Bengaluru", latitude: 12.97, longitude: 77.59)
}
