import AgentBridge
import AppKit
import NotchShell
import os
import SwiftUI

@main
struct ChirkutApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("Chirkut", systemImage: "bird.fill") {
            Button("Quit Chirkut") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    nonisolated private static let log = Logger(subsystem: "app.chirkut", category: "hooks")

    private let notch = NotchController()

    /// Until the approval cards land (roadmap 1.8), every event gets "no decision", so agents keep
    /// showing their own prompts. Only the event type is logged: never tool input, paths or prompts.
    private let hookServer = HookServer { envelope in
        AppDelegate.log.debug("hook event \(envelope.hookEventName, privacy: .public)")
        return nil
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu-bar only: no Dock icon, no app switcher entry.
        NSApp.setActivationPolicy(.accessory)
        notch.start()

        do {
            try hookServer.start()
        } catch {
            // Agents fall back to their own prompts when the socket is missing, so this degrades
            // gracefully. Surfacing it in the island is part of roadmap 1.7.
            Self.log.error("hook server failed to start: \(String(describing: error), privacy: .public)")
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        hookServer.stop()
        notch.stop()
    }
}
