import AgentBridge
import Assistant
import Foundation
import NotchShell

/// Development: `CHIRKUT_DEMO=1` shows stand-in data for screenshots and recordings (the README),
/// so no one's plan usage, city, coding sessions or song lyrics appear in them. Nothing is saved.
enum Demo {
    static let isOn = ProcessInfo.processInfo.environment["CHIRKUT_DEMO"] == "1"

    static let fiveHour = RateWindow(usedPercent: 24, resetsAt: Date().addingTimeInterval(2 * 3600 + 40 * 60))
    static let sevenDay = RateWindow(usedPercent: 41, resetsAt: Date().addingTimeInterval(3 * 86400))
    static let place = WeatherPlace(name: "Bengaluru", latitude: 12.97, longitude: 77.59)
    static let clips = ClipHistory([
        Clip(kind: .text, text: "Flight AI 506, seat 14A, gate closes 18:20", app: "com.apple.mail", date: Date().addingTimeInterval(-86400), pinned: true),
        Clip(kind: .link, text: "https://developer.apple.com/documentation/appkit/nspasteboard", app: "com.apple.Safari", date: Date().addingTimeInterval(-120)),
        Clip(kind: .text, text: "git rebase --onto main feature~3 feature", app: "com.apple.Terminal", date: Date().addingTimeInterval(-900)),
        Clip(kind: .file, text: "Quarterly plan.pdf", paths: ["/Users/Shared/Quarterly plan.pdf"], app: "com.apple.finder", date: Date().addingTimeInterval(-5400)),
        Clip(kind: .text, text: "Thanks for the notes. I will send the new draft on Friday.", app: "com.apple.Notes", date: Date().addingTimeInterval(-20000)),
    ])
}
