import AppKit
import Assistant
import Foundation

/// Development: clicks the circles on Suite Desk's canvas with real, tagged pointer events and measures each
/// click: how long until the app received it, how long until Chirkut saw the result, how far it landed from
/// the aim, and whether the app saw Chirkut's tag. Phase 2 (pointer tools) is judged against these numbers.
///
///   CHIRKUT_REHEARSE=<report path>                  the Markdown report (and <path>.jsonl, one line a click)
///   CHIRKUT_SUITE_DESK=<path to Suite Desk.app>      scripts/suite-desk.sh builds it
///   CHIRKUT_REHEARSE_CLICKS=20                       how many clicks
///
/// It moves the real pointer, so leave the mouse alone while it runs (about 15 s for 20 clicks); the pointer is
/// put back after. A click it did not make (no tag) stops the run: that is the person, and they come first.
@MainActor
final class ClickRehearsal {
    private let environment = ProcessInfo.processInfo.environment
    private let poster = TaggedEventPoster()
    private let state = FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-rehearsal-desk.json")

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
        guard NSRunningApplication.runningApplications(withBundleIdentifier: TaskSuite.deskID).isEmpty else {
            return "Suite Desk is already open: quit it first."
        }
        let clicks = Int(environment["CHIRKUT_REHEARSE_CLICKS"] ?? "") ?? 20
        try? FileManager.default.removeItem(at: state)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = ["--state", state.path, "--tab", "Canvas"]
        configuration.createsNewApplicationInstance = true
        guard let desk = try? await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: configuration) else {
            return "Suite Desk did not start."
        }
        defer { desk.terminate(); try? FileManager.default.removeItem(at: state) }
        var ready = false
        for _ in 0..<40 where !ready {
            try? await Task.sleep(for: .milliseconds(150))
            ready = !(read()?["targets"] as? [String: [Double]] ?? [:]).isEmpty
        }
        guard ready else { return "Suite Desk showed no canvas targets." }
        try? await Task.sleep(for: .milliseconds(500))

        let pointer = CGEvent(source: nil)?.location
        defer { if let pointer { CGWarpMouseCursorPosition(pointer) } }
        var timings: [ActionTiming] = [], stopped: String?
        // Suite Desk keeps its last 100 inputs: new ones are told by their timestamp, not their position.
        var seenUntil = 0.0
        func newer(_ events: [[String: Any]]) -> [[String: Any]] { events.filter { (($0["t"] as? NSNumber)?.doubleValue ?? 0) > seenUntil } }
        func latest(_ events: [[String: Any]]) -> Double { events.compactMap { ($0["t"] as? NSNumber)?.doubleValue }.max() ?? seenUntil }
        for index in 0..<clicks {
            var timing = ActionTiming(action: "click")
            timing.mark(.observation)
            guard let now = read(), let targets = now["targets"] as? [String: [Double]] else { stopped = "the state could not be read"; break }
            let events = now["events"] as? [[String: Any]] ?? []
            // Anything the rehearsal did not post is the person: stop.
            if newer(events).contains(where: { ($0["tag"] as? NSNumber)?.int64Value != TaggedEventPoster.tag }) {
                stopped = "someone used the mouse or keyboard"; break
            }
            seenUntil = max(seenUntil, latest(events))
            let name = index.isMultiple(of: 2) ? "red" : "blue"
            guard let frame = targets[name], frame.count == 4 else { stopped = "no \(name) target"; break }
            // Somewhere inside the circle, not always its centre.
            let radius = frame[2] / 2 * 0.5, angle = Double.random(in: 0..<(2 * .pi)), distance = Double.random(in: 0...radius)
            let aim = CGPoint(x: frame[0] + frame[2] / 2 + cos(angle) * distance, y: frame[1] + frame[3] / 2 + sin(angle) * distance)
            // Real clicks land on whatever is in front: only ever into Suite Desk.
            if NSWorkspace.shared.frontmostApplication?.bundleIdentifier != TaskSuite.deskID {
                desk.activate()
                try? await Task.sleep(for: .milliseconds(400))
                guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == TaskSuite.deskID else { stopped = "Suite Desk was not in front"; break }
            }
            timing.mark(.inference)
            let sent: TimeInterval
            do { sent = try poster.post(.click(aim), to: .session) } catch { stopped = "\(error)"; break }
            timing.mark(.dispatch, at: sent)
            // Received: the app's own stamp. Feedback: Chirkut reads the hit back.
            let deadline = Date().addingTimeInterval(2)
            while Date() < deadline {
                if let after = read() {
                    let fresh = newer(after["events"] as? [[String: Any]] ?? [])
                    if timing.marks[.appResponse] == nil, let down = fresh.first(where: { $0["kind"] as? String == "leftDown" }),
                       let t = (down["t"] as? NSNumber)?.doubleValue, let x = (down["x"] as? NSNumber)?.doubleValue, let y = (down["y"] as? NSNumber)?.doubleValue {
                        timing.mark(.appResponse, at: t)
                        timing.miss = hypot(x - aim.x, y - aim.y)
                        timing.tagged = (down["tag"] as? NSNumber)?.int64Value == TaggedEventPoster.tag
                    }
                    if after["canvasHit"] as? String == name { timing.mark(.feedback); break }
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
            timings.append(timing)
            seenUntil = max(seenUntil, latest(read()?["events"] as? [[String: Any]] ?? []))
            try? await Task.sleep(for: .milliseconds(300))
        }
        return Self.report(timings, stopped: stopped, jsonl: environment["CHIRKUT_REHEARSE"].map { $0 + ".jsonl" })
    }

    private func read() -> [String: Any]? {
        (try? Data(contentsOf: state)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    static func report(_ timings: [ActionTiming], stopped: String?, jsonl: String?) -> String {
        if let jsonl { try? timings.map(\.jsonLine).joined(separator: "\n").write(toFile: jsonl, atomically: true, encoding: .utf8) }
        let misses = timings.compactMap(\.miss)
        let hits = timings.filter { $0.marks[.feedback] != nil }.count
        var out = "# Click rehearsal, \(Date.now.formatted(.iso8601.year().month().day()))\n\n"
        if let stopped { out += "Stopped early: \(stopped).\n\n" }
        out += "Clicks: \(timings.count). Hit the aimed circle: \(hits). Received by the app: \(misses.count). "
        out += "Carried Chirkut's tag: \(timings.filter { $0.tagged == true }.count).\n"
        if let p50 = TaskSuite.percentile(misses, 50), let max = misses.max() {
            out += String(format: "Miss: p50 %.2f pt, worst %.2f pt.\n", p50, max)
        }
        out += "\n" + ActionTiming.summary(timings) + "\n\n"
        out += "appResponse is dispatch to the moment Suite Desk's sendEvent saw the click; feedback is that moment to Chirkut reading the hit back from Suite Desk's state file (polled every 10 ms). "
        out += "The miss compares where the click was aimed with where the app was told it landed; the hit count is the check that it landed on the right circle.\n"
        return out
    }
}
