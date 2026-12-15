import AppKit
import Assistant
import Foundation

/// Development: CHIRKUT_POINTER_CHECK=<report path> with CHIRKUT_SUITE_DESK runs ui_click's pointer fallback on
/// Suite Desk's Star control (no press action) and click_text on "Save Draft", then reads Suite Desk's state.
@MainActor
final class PointerCheckRun {
    func start(reportPath: String) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            let report = await run()
            try? (report + "\nDONE\n").write(toFile: reportPath, atomically: true, encoding: .utf8)
        }
    }

    private func run() async -> String {
        guard let path = ProcessInfo.processInfo.environment["CHIRKUT_SUITE_DESK"], FileManager.default.fileExists(atPath: path) else { return "No Suite Desk." }
        let state = FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-pointer-desk.json")
        try? FileManager.default.removeItem(at: state)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = ["--state", state.path, "--tab", "Mail"]
        configuration.createsNewApplicationInstance = true
        guard let desk = try? await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: configuration) else { return "Suite Desk did not start." }
        defer { desk.terminate(); try? FileManager.default.removeItem(at: state) }
        try? await Task.sleep(for: .seconds(2))
        let pointer = CGEvent(source: nil)?.location
        defer { if let pointer { CGWarpMouseCursorPosition(pointer) } }
        var out = "# Pointer check, \(Date.now.formatted(.iso8601.year().month().day()))\n\n"
        out += (await PointerCheck.run(app: "Suite Desk")).map { "- " + $0 }.joined(separator: "\n") + "\n\n"
        try? await Task.sleep(for: .milliseconds(800))
        let saved = (try? Data(contentsOf: state)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        out += "Suite Desk state: starred \(saved["starred"] ?? "?"), drafts \((saved["drafts"] as? [Any])?.count ?? -1).\n"
        let events = (saved["events"] as? [[String: Any]] ?? []).filter { $0["kind"] as? String == "leftDown" }
        out += "Clicks it received: \(events.count), tagged as Chirkut's: \(events.filter { ($0["tag"] as? NSNumber)?.int64Value == TaggedEventPoster.tag }.count).\n"
        return out
    }
}
