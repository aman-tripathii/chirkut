import AppKit
import Assistant
import Foundation

/// Development: CHIRKUT_TYPE_CHECK=<report path> with CHIRKUT_SUITE_DESK types Devanagari, an emoji with its skin
/// tone and 2,000 characters into Suite Desk's Raw field (it refuses Accessibility values) and checks every
/// character arrived. Phase 2's typing acceptance.
@MainActor
final class TypeCheckRun {
    func start(reportPath: String) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            let report = await run()
            try? (report + "\nDONE\n").write(toFile: reportPath, atomically: true, encoding: .utf8)
        }
    }

    private func run() async -> String {
        guard let path = ProcessInfo.processInfo.environment["CHIRKUT_SUITE_DESK"], FileManager.default.fileExists(atPath: path) else { return "No Suite Desk." }
        let state = FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-type-desk.json")
        try? FileManager.default.removeItem(at: state)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = ["--state", state.path, "--tab", "Raw"]
        configuration.createsNewApplicationInstance = true
        guard let desk = try? await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: configuration) else { return "Suite Desk did not start." }
        defer { desk.terminate(); try? FileManager.default.removeItem(at: state) }
        try? await Task.sleep(for: .seconds(2))
        let long = (0..<2000).map { index in String("abcdefghij0123456789 ,.-".randomElement()!) + (index % 97 == 0 ? "é" : "") }.joined().prefix(2000)
        let texts = ["नमस्ते दुनिया, आज मौसम अच्छा है।", " 👋🏽 ok 👨‍👩‍👧", " " + String(long)]
        var out = "# Typing check, \(Date.now.formatted(.iso8601.year().month().day()))\n\n"
        let began = Date()
        out += (await TypingCheck.run(app: "Suite Desk", texts: texts)).map { "- " + $0 }.joined(separator: "\n") + "\n\n"
        out += String(format: "Time for all three: %.1f s.\n", Date().timeIntervalSince(began))
        try? await Task.sleep(for: .milliseconds(800))
        let saved = (try? Data(contentsOf: state)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let raw = saved["raw"] as? String ?? ""
        let wanted = texts.joined()
        out += "Field holds \(raw.count) characters, wanted \(wanted.count): \(raw == wanted ? "every character arrived" : "DIFFERENT")\n"
        if raw != wanted {
            let common = zip(raw, wanted).prefix { $0 == $1 }.count
            out += "First difference at character \(common): got \(raw.dropFirst(common).prefix(20).debugDescription), wanted \(wanted.dropFirst(common).prefix(20).debugDescription).\n"
        }
        return out
    }
}
