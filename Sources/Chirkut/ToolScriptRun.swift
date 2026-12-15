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
                let state = FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-script-desk.json")
                try? FileManager.default.removeItem(at: state)
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.arguments = ["--state", state.path] + (ProcessInfo.processInfo.environment["CHIRKUT_SCRIPT_TAB"].map { ["--tab", $0] } ?? [])
                configuration.createsNewApplicationInstance = true
                let app = try? await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: desk), configuration: configuration)
                try? await Task.sleep(for: .seconds(2))
                out = (await ToolScript.run(steps)).map { "- " + $0 }.joined(separator: "\n")
                try? await Task.sleep(for: .milliseconds(500))
                out += "\n\nState: " + ((try? String(contentsOf: state, encoding: .utf8)) ?? "none").replacingOccurrences(of: #","events":\[.*?\]"#, with: "", options: .regularExpression)
                app?.terminate()
            } else { out = "Could not read the steps or Suite Desk." }
            try? (out + "\nDONE\n").write(toFile: path + ".out", atomically: true, encoding: .utf8)
        }
    }
}
