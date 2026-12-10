import AppKit

/// Quits Chirkut and opens it again a second later, in the background.
@MainActor
enum Relaunch {
    static func now() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        // The bundle path is an argument ($0), never part of the command text.
        task.arguments = ["-c", "sleep 1; /usr/bin/open -g \"$0\"", Bundle.main.bundlePath]
        do { try task.run() } catch { return }
        NSApp.terminate(nil)
    }
}
