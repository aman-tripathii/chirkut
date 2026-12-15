import AppKit
import Assistant
import Foundation

/// Development: measures Chirkut's eyes inside the running app, on Suite Desk only (never the user's windows).
///
///   CHIRKUT_EYES_BENCH=<report path>
///   CHIRKUT_SUITE_DESK=<path to Suite Desk.app>
///
/// 100 back-to-back window captures through ScreenCaptureKit and 20 through `screencapture`, counting failures
/// and the time of each; then fast and accurate OCR, cold and warm, checked against the note Suite Desk shows;
/// and the app's memory before and after. The report holds timings and counts, no screen content beyond the
/// fixture's own note.
@MainActor
final class EyesBench {
    private let environment = ProcessInfo.processInfo.environment

    func start(reportPath: String) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            let report = await run()
            try? (report + "\nDONE\n").write(toFile: reportPath, atomically: true, encoding: .utf8)
        }
    }

    private func run() async -> String {
        guard let path = environment["CHIRKUT_SUITE_DESK"], FileManager.default.fileExists(atPath: path) else {
            return "Suite Desk is not built: run scripts/suite-desk.sh and set CHIRKUT_SUITE_DESK."
        }
        guard CGPreflightScreenCaptureAccess() else { return "Chirkut has no Screen Recording access." }
        guard NSRunningApplication.runningApplications(withBundleIdentifier: TaskSuite.deskID).isEmpty else { return "Suite Desk is already open: quit it first." }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = ["--tab", "Note"]
        configuration.createsNewApplicationInstance = true
        guard let desk = try? await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: configuration) else { return "Suite Desk did not start." }
        defer { desk.terminate() }
        var window: (id: CGWindowID, frame: CGRect)?
        for _ in 0..<40 where window == nil {
            try? await Task.sleep(for: .milliseconds(150))
            window = ScreenFeed.frontWindow(of: desk.processIdentifier)
        }
        guard let window else {
            let all = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
            let mine = all.filter { ($0[kCGWindowOwnerPID as String] as? pid_t) == desk.processIdentifier }
            return "Suite Desk (pid \(desk.processIdentifier), finished launching: \(desk.isFinishedLaunching)) showed no on-screen window. Its windows: "
                + mine.map { "layer \($0[kCGWindowLayer as String] ?? "-") onscreen \($0[kCGWindowIsOnscreen as String] ?? "-") \($0[kCGWindowBounds as String] ?? "-")" }.joined(separator: "; ")
                + ". All windows listed: \(all.count)."
        }
        try? await Task.sleep(for: .milliseconds(600))

        var out = "# Eyes bench, \(Date.now.formatted(.iso8601.year().month().day()))\n\nWindow \(Int(window.frame.width))x\(Int(window.frame.height)) pt (Suite Desk, Note tab).\n\n"
        out += "| Capture | Tries | Failed | First ms | p50 ms | p95 ms | Pixels |\n|---|---|---|---|---|---|---|\n"
        var last: ScreenFeed.Capture?
        for (path, tries) in [(ScreenFeed.Path.screenCaptureKit, 100), (.screencapture, 20)] {
            var times: [Double] = [], failures: [String] = []
            for _ in 0..<tries {
                let began = Date()
                do {
                    let capture = try await ScreenFeed.capture(window: window.id, frame: window.frame, using: path)
                    times.append(Date().timeIntervalSince(began) * 1000)
                    if path == .screenCaptureKit { last = capture }
                } catch { failures.append("\(error)") }
            }
            let pixels = last.map { "\($0.image.width)x\($0.image.height)" } ?? "-"
            out += "| \(path.rawValue) | \(tries) | \(failures.count) | \(Self.ms(times.first)) | \(Self.ms(TaskSuite.percentile(times, 50))) | \(Self.ms(TaskSuite.percentile(times, 95))) | \(path == .screenCaptureKit ? pixels : "") |\n"
            if let first = failures.first { out += "\nFirst \(path.rawValue) failure: \(first)\n\n" }
        }

        guard let image = last?.image else { return out + "\nNo ScreenCaptureKit capture to read.\n" }
        out += "\n| OCR | Cold ms | Warm p50 ms | Warm p95 ms | Lines | Read the note |\n|---|---|---|---|---|---|\n"
        let before = ProcessMemory.bytes() ?? 0
        for accurate in [false, true] {
            var times: [Double] = [], lines: [ScreenText.Line] = []
            for _ in 0..<11 {
                let began = Date()
                lines = (try? await ScreenText.recognize(image, in: window.frame, accurate: accurate)) ?? []
                times.append(Date().timeIntervalSince(began) * 1000)
            }
            let text = lines.map(\.text).joined(separator: "\n").lowercased()
            let read = ["groceries", "buy milk", "call the plumber"].filter(text.contains).count
            out += "| \(accurate ? "accurate" : "fast") | \(Self.ms(times.first)) | \(Self.ms(TaskSuite.percentile(Array(times.dropFirst()), 50))) | \(Self.ms(TaskSuite.percentile(Array(times.dropFirst()), 95))) | \(lines.count) | \(read) of 3 |\n"
            if accurate, let line = lines.first(where: { $0.text.lowercased().contains("buy milk") }) {
                out += "\n\"buy milk\" found at x \(Int(line.frame.minX)), y \(Int(line.frame.minY)), \(Int(line.frame.width))x\(Int(line.frame.height)) pt (global top-left).\n"
                out += "Window frame used: \(window.frame). Capture frame: \(last?.frame ?? .zero).\n"
            }
        }
        if let walk = UITools.measureWalk(pid: desk.processIdentifier) {
            out += String(format: "\nui_snapshot walk of Suite Desk (best of 10): %.1f ms without frames, %.1f ms with; %d controls, %d off screen.\n",
                          walk.plain, walk.framed, walk.controls, walk.offScreen)
        }
        let after = ProcessMemory.bytes() ?? 0
        out += "\nApp memory: \(before / 1_048_576) MB before OCR, \(after / 1_048_576) MB after both recognisers ran.\n"
        return out
    }

    static func ms(_ value: Double?) -> String { value.map { String(format: "%.0f", $0) } ?? "-" }
}
