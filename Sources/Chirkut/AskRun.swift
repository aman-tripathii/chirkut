import AppKit
import Assistant
import Foundation

/// Development: CHIRKUT_ASK=<request> opens Suite Desk (CHIRKUT_SUITE_DESK, tab from CHIRKUT_SCRIPT_TAB, state to
/// CHIRKUT_ASK_STATE) and sends the request through the chat as the person would, approvals and overlay included;
/// the answer goes to the talk log. For checking what asks and what does not (Phase 4).
@MainActor
final class AskRun {
    func start(app: AppDelegate, request: String) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(6))
            let environment = ProcessInfo.processInfo.environment
            var desk: NSRunningApplication?
            if let path = environment["CHIRKUT_SUITE_DESK"] {
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.arguments = (environment["CHIRKUT_ASK_STATE"].map { ["--state", $0] } ?? []) + (environment["CHIRKUT_SCRIPT_TAB"].map { ["--tab", $0] } ?? [])
                configuration.createsNewApplicationInstance = true
                desk = try? await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: configuration)
                try? await Task.sleep(for: .seconds(2))
            }
            app.chatStore.newChat()
            app.chatStore.draft = request
            app.chatStore.send()
            for _ in 0..<1800 where app.chatStore.isResponding || app.chatStore.messages.count < 2 { try? await Task.sleep(for: .milliseconds(100)) }
            app.heyChirkut.log("ask run answer: " + (app.chatStore.messages.last?.text ?? "").replacingOccurrences(of: "\n", with: " / "))
            app.heyChirkut.log("ask run done")
            try? await Task.sleep(for: .seconds(1))
            desk?.terminate()
        }
    }
}
