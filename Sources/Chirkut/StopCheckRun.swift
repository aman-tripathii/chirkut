import AppKit
import Assistant
import Carbon.HIToolbox
import Foundation

/// Development: CHIRKUT_STOP_CHECK=<report path> asks for a long answer, presses Escape twice into Chirkut itself
/// (so no other app gets the keys), and times how long until the answer stops. Five tries.
@MainActor
final class StopCheckRun {
    func start(app: AppDelegate, reportPath: String) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(6))
            var out = "# Stop key check, \(Date.now.formatted(.iso8601.year().month().day()))\n\nBrain: \(app.chatStore.provider.displayName).\n\n"
            var stops: [Double] = []
            for attempt in 1...5 {
                app.chatStore.newChat()
                app.chatStore.draft = "Tell me a long story about a cat who learns to fly, at least ten paragraphs."
                app.chatStore.send()
                var waited = 0
                while !app.chatStore.isResponding || (app.chatStore.messages.last?.text.count ?? 0) < 20 {
                    try? await Task.sleep(for: .milliseconds(100)); waited += 1
                    if waited > 600 { break }
                }
                guard app.chatStore.isResponding else { out += "- try \(attempt): the answer was already over before Escape (\(app.chatStore.messages.last?.text.count ?? 0) characters)\n"; continue }
                let pid = ProcessInfo.processInfo.processIdentifier
                let pressed = ProcessInfo.processInfo.systemUptime
                for _ in 0..<2 {
                    for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Escape), keyDown: down)?.postToPid(pid) }
                    try? await Task.sleep(for: .milliseconds(120))
                }
                var stopped: Double?
                for _ in 0..<300 {
                    if !app.chatStore.isResponding { stopped = (ProcessInfo.processInfo.systemUptime - pressed) * 1000; break }
                    try? await Task.sleep(for: .milliseconds(10))
                }
                if let stopped { stops.append(stopped) }
                out += "- try \(attempt): " + (stopped.map { String(format: "stopped %.0f ms after the first Escape", $0) } ?? "did NOT stop within 3 s") + "\n"
                try? await Task.sleep(for: .seconds(1))
            }
            out += "\nStopped \(stops.count) of 5.\n"
            app.chatStore.newChat()
            try? (out + "\nDONE\n").write(toFile: reportPath, atomically: true, encoding: .utf8)
        }
    }
}
