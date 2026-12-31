import AppKit
import Assistant
import Foundation

/// Development: CHIRKUT_TOOL_SCRIPT=<steps.json> opens Suite Desk (CHIRKUT_SUITE_DESK, tab from CHIRKUT_SCRIPT_TAB)
/// and runs the steps through the real UI tools; the results and Suite Desk's state go to <steps.json>.out.
@MainActor
final class ToolScriptRun {
    func start(path: String) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            var out = ""
            if let desk = ProcessInfo.processInfo.environment["CHIRKUT_SUITE_DESK"],
               let data = FileManager.default.contents(atPath: path), let steps = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
                // CHIRKUT_SCRIPT_ROUNDS: the same steps again, each round in a fresh Suite Desk. Typing worked in the
                // first one of a session and in none after it (2026-12-31), which one round cannot show.
                let rounds = max(1, ProcessInfo.processInfo.environment["CHIRKUT_SCRIPT_ROUNDS"].flatMap(Int.init) ?? 1)
                for round in 1...rounds {
                    if rounds > 1 { out += "\n## Round \(round)\n" }
                    out += await self.round(desk: desk, steps: steps)
                }
            } else { out = "Could not read the steps or Suite Desk." }
            try? (out + "\nDONE\n").write(toFile: path + ".out", atomically: true, encoding: .utf8)
        }
    }

    private func round(desk: String, steps: [[String: Any]]) async -> String {
        let state = FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-script-desk.json")
        try? FileManager.default.removeItem(at: state)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = ["--state", state.path] + (ProcessInfo.processInfo.environment["CHIRKUT_SCRIPT_TAB"].map { ["--tab", $0] } ?? [])
        configuration.createsNewApplicationInstance = true
        let app = try? await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: desk), configuration: configuration)
        try? await Task.sleep(for: .seconds(2))
        var out = (await ToolScript.run(steps)).map { "- " + $0 }.joined(separator: "\n")
        try? await Task.sleep(for: .milliseconds(500))
        out += "\n\nState: " + ((try? String(contentsOf: state, encoding: .utf8)) ?? "none") + "\n"
        app?.terminate()
        for _ in 0..<20 where app?.isTerminated == false { try? await Task.sleep(for: .milliseconds(100)) }
        return out
    }
}
