import AppKit
import ApplicationServices
import Assistant
import Foundation

/// Development: measures the live screen stream inside the app.
///
///   CHIRKUT_STREAM_BENCH=<report path>
///   CHIRKUT_SUITE_DESK=<path to Suite Desk.app>
///
/// Chirkut's own CPU with no stream, then with a stream at 10 and at 30 frames a second while the screen is
/// still (complete frames against the idle ones macOS skips); then ten tab switches in Suite Desk, pressed
/// through Accessibility (the pointer does not move), timing how long until the screen counts as settled.
/// Frames stay in memory and are never saved. The capture's own work happens in macOS's capture service,
/// which this does not count.
@MainActor
final class StreamBench {
    private let environment = ProcessInfo.processInfo.environment

    func start(reportPath: String) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            let report = await run()
            try? (report + "\nDONE\n").write(toFile: reportPath, atomically: true, encoding: .utf8)
        }
    }

    /// Seconds of CPU this process has used.
    static func cpu() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    private func run() async -> String {
        guard CGPreflightScreenCaptureAccess() else { return "Chirkut has no Screen Recording access." }
        var out = "# Screen stream bench, \(Date.now.formatted(.iso8601.year().month().day()))\n\n"
        let span = 10.0
        func cpuShare(_ body: () async -> Void) async -> Double {
            let before = Self.cpu(), began = Date()
            await body()
            return (Self.cpu() - before) / Date().timeIntervalSince(began) * 100
        }
        let baseline = await cpuShare { try? await Task.sleep(for: .seconds(span)) }
        out += "Chirkut with no stream: \(String(format: "%.1f", baseline))% of one core over \(Int(span)) s.\n\n"
        var diagnosis = ""
        out += "| Frames a second | First frame ms | Complete frames | Idle (skipped) | Chirkut CPU % of a core | Memory MB |\n|---|---|---|---|---|---|\n"
        for fps in [10, 30] {
            let stream = ScreenStream(framesPerSecond: fps)
            let began = ProcessInfo.processInfo.systemUptime
            do { try await stream.start() } catch { out += "| \(fps) | failed to start: \(error) | | | | |\n"; continue }
            for _ in 0..<100 where stream.firstFrame == nil { try? await Task.sleep(for: .milliseconds(20)) }
            let first = stream.firstFrame.map { String(format: "%.0f", ($0 - began) * 1000) } ?? "-"
            let start = stream.counts
            let share = await cpuShare { try? await Task.sleep(for: .seconds(span)) }
            let end = stream.counts
            out += "| \(fps) | \(first) | \(end.complete - start.complete) | \(end.idle - start.idle) | \(String(format: "%.1f", share)) | \((ProcessMemory.bytes() ?? 0) / 1_048_576) |\n"
            if fps == 10 {
                let frames = stream.recentFrames
                let shares = frames.map(\.share)
                diagnosis = "While still, at 10 a second: frames \(frames.count), share changed p50 \(String(format: "%.4f", TaskSuite.percentile(shares, 50) ?? 0)), max \(String(format: "%.4f", shares.max() ?? 0)), frame size \(frames.last.map { "\(Int($0.size.width))x\(Int($0.size.height))" } ?? "-"), display \(stream.displayFrame). "
                var tally: [String: Int] = [:]
                for frame in frames { for rect in frame.dirty { tally["\(Int(rect.minX)),\(Int(rect.minY)) \(Int(rect.width))x\(Int(rect.height))", default: 0] += 1 } }
                diagnosis += "Most frequent dirty rectangles: " + tally.sorted { $0.value > $1.value }.prefix(5).map { "\($0.key) (\($0.value))" }.joined(separator: "; ") + ".\n"
            }
            await stream.stop()
        }

        let own = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [])
            .filter { ($0[kCGWindowOwnerPID as String] as? pid_t) == ProcessInfo.processInfo.processIdentifier }
            .compactMap { ($0[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) } }
        diagnosis += "Chirkut's own on-screen windows: " + own.map { "\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" }.joined(separator: "; ") + ".\n"
        out += "\n" + diagnosis
        guard let path = environment["CHIRKUT_SUITE_DESK"], FileManager.default.fileExists(atPath: path),
              NSRunningApplication.runningApplications(withBundleIdentifier: TaskSuite.deskID).isEmpty else {
            return out + "\nSuite Desk is not built or already open: the settle part was skipped.\n"
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        guard let desk = try? await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: configuration) else { return out + "\nSuite Desk did not start.\n" }
        defer { desk.terminate() }
        try? await Task.sleep(for: .seconds(1.5))
        let stream = ScreenStream(framesPerSecond: 30)
        do { try await stream.start() } catch { return out + "\nStream failed: \(error)\n" }
        defer { Task { await stream.stop() } }
        // Watch Suite Desk's window only: other apps' animations are not this action's doing.
        guard let window = ScreenFeed.frontWindow(of: desk.processIdentifier) else { return out + "\nSuite Desk's window was not found.\n" }
        stream.watch(window.frame)
        let quietBefore = await stream.waitUntilSettled(timeout: 3)
        out += "\nWatching Suite Desk's window \(Int(window.frame.width))x\(Int(window.frame.height)) pt: settled before the first press: \(quietBefore).\n"
        var tabs: [AXUIElement] = []
        for _ in 0..<15 where tabs.count < 2 {
            tabs = Self.tabButtons(pid: desk.processIdentifier)
            if tabs.count < 2 { try? await Task.sleep(for: .milliseconds(200)) }
        }
        guard tabs.count >= 2 else { return out + "Suite Desk's tabs were not found through Accessibility. Roles seen: \(Self.roles(pid: desk.processIdentifier)).\n" }
        var settles: [Double] = [], missed = 0
        for index in 0..<10 {
            let tab = tabs[(index + 1) % tabs.count]
            let pressed = ProcessInfo.processInfo.systemUptime
            AXUIElementPerformAction(tab, kAXPressAction as CFString)
            // The change must be seen first, then the quiet after it.
            var saw = false
            for _ in 0..<50 { if !stream.isSettled() { saw = true; break }; try? await Task.sleep(for: .milliseconds(10)) }
            if !saw { missed += 1; continue }
            if await stream.waitUntilSettled(timeout: 3) { settles.append((ProcessInfo.processInfo.systemUptime - pressed) * 1000) }
        }
        let local = window.frame.offsetBy(dx: -stream.displayFrame.minX, dy: -stream.displayFrame.minY)
        let inside = stream.recentFrames.suffix(60)
        var tally: [String: Int] = [:]
        for frame in inside { for rect in frame.dirty where rect.intersects(local) { tally["\(Int(rect.minX)),\(Int(rect.minY)) \(Int(rect.width))x\(Int(rect.height))", default: 0] += 1 } }
        out += "Last 60 frames: share changed (within the window) p50 \(String(format: "%.4f", TaskSuite.percentile(inside.map(\.share), 50) ?? 0)); dirty rectangles touching the window: " + tally.sorted { $0.value > $1.value }.prefix(6).map { "\($0.key) (\($0.value))" }.joined(separator: "; ") + ".\n"
        out += "Tab switches in Suite Desk at 30 frames a second: \(settles.count) of 10 settled, \(missed) with no change seen within 0.5 s.\n"
        if let p50 = TaskSuite.percentile(settles, 50), let p95 = TaskSuite.percentile(settles, 95) {
            out += String(format: "Press to settled: p50 %.0f ms, p95 %.0f ms (includes the 300 ms of quiet that defines settled).\n", p50, p95)
        }
        return out
    }

    static func roles(pid: pid_t) -> String {
        var seen: [String: Int] = [:]
        func walk(_ element: AXUIElement, depth: Int) {
            guard depth < 10 else { return }
            var role: CFTypeRef?
            AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
            seen[role as? String ?? "?", default: 0] += 1
            var children: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children) == .success, let list = children as? [AXUIElement] else { return }
            for child in list { walk(child, depth: depth + 1) }
        }
        var windows: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXWindowsAttribute as CFString, &windows)
        for window in windows as? [AXUIElement] ?? [] { walk(window, depth: 0) }
        return "windows status \(status.rawValue), trusted \(AXIsProcessTrusted()), " + seen.map { "\($0.key) \($0.value)" }.sorted().joined(separator: ", ")
    }

    /// Suite Desk's tab buttons, in order.
    static func tabButtons(pid: pid_t) -> [AXUIElement] {
        var found: [AXUIElement] = []
        func walk(_ element: AXUIElement, depth: Int) {
            guard depth < 8 else { return }
            var role: CFTypeRef?
            AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
            if role as? String == kAXRadioButtonRole { found.append(element) }
            var children: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children) == .success, let list = children as? [AXUIElement] else { return }
            for child in list { walk(child, depth: depth + 1) }
        }
        var windows: CFTypeRef?
        if AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXWindowsAttribute as CFString, &windows) == .success, let list = windows as? [AXUIElement] {
            for window in list { walk(window, depth: 0) }
        }
        return found
    }
}
