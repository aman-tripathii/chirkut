import AppKit
import Assistant
import Foundation

/// Development: does Chirkut stop the moment the person moves? 200 scripted trials through the real global
/// monitor. Each one starts a request, lets a stand-in agent act once (recorded, nothing clicked), then nudges
/// the pointer 5 pt with an untagged event (the "person") and back, times how long until the arbiter noticed,
/// and checks the agent's next post is refused. Between trials a tagged nudge (Chirkut's own) must not count.
///
///   CHIRKUT_YIELD_BENCH=<report path>        CHIRKUT_YIELD_TRIALS=200
///
/// The pointer twitches 5 pt per trial; keep your hands off the mouse and keyboard (that would count too).
@MainActor
final class YieldBench {
    func start(reportPath: String) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            let report = await run()
            try? (report + "\nDONE\n").write(toFile: reportPath, atomically: true, encoding: .utf8)
        }
    }

    /// Moves the pointer sideways: untagged as the person would, or tagged as Chirkut's own.
    private func nudge(by dx: CGFloat, tagged: Bool) {
        guard let here = CGEvent(source: nil)?.location else { return }
        let source = tagged ? Self.taggedSource : CGEventSource(stateID: .hidSystemState)
        CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: here.x + dx, y: here.y), mouseButton: .left)?
            .post(tap: .cghidEventTap)
    }

    private static let taggedSource: CGEventSource? = {
        let source = CGEventSource(stateID: .privateState)
        source?.userData = TaggedEventPoster.tag
        return source
    }()

    private func run() async -> String {
        let arbiter = InputArbiter.shared
        let trials = Int(ProcessInfo.processInfo.environment["CHIRKUT_YIELD_TRIALS"] ?? "") ?? 200
        let recorder = RecordingPoster(), agent = ArbitratedPoster(recorder, arbiter: arbiter)
        let start = CGEvent(source: nil)?.location
        defer { if let start { CGWarpMouseCursorPosition(start) } }
        var noticed: [Double] = [], missed = 0, leaked = 0, ownCounted = 0, startFailed = 0
        for _ in 0..<trials {
            // Chirkut's own nudge must not count as the person.
            let before = arbiter.generation
            nudge(by: 6, tagged: true)
            try? await Task.sleep(for: .milliseconds(40))
            nudge(by: -6, tagged: true)
            try? await Task.sleep(for: .milliseconds(40))
            if arbiter.generation != before { ownCounted += 1 }
            // Past the half second in which the person counts as busy.
            try? await Task.sleep(for: .milliseconds(550))

            arbiter.beginRequest()
            do { try agent.post(.key(0), to: .session) } catch { startFailed += 1; arbiter.endRequest(); continue }
            let generation = arbiter.generation
            let sent = ProcessInfo.processInfo.systemUptime
            nudge(by: 5, tagged: false)
            var seen: TimeInterval?
            while ProcessInfo.processInfo.systemUptime - sent < 0.5 {
                if arbiter.generation != generation { seen = ProcessInfo.processInfo.systemUptime; break }
                try? await Task.sleep(for: .milliseconds(1))
            }
            if let seen { noticed.append((seen - sent) * 1000) } else { missed += 1 }
            if (try? agent.post(.key(0), to: .session)) != nil { leaked += 1 }
            nudge(by: -5, tagged: false)
            try? await Task.sleep(for: .milliseconds(30))
            arbiter.endRequest()
        }
        var out = "# Yield bench, \(Date.now.formatted(.iso8601.year().month().day()))\n\n"
        out += "Trials: \(trials). Person noticed: \(noticed.count). Not noticed within 0.5 s: \(missed). Agent posts after the person moved: \(leaked). "
        out += "Chirkut's own tagged nudges counted as the person: \(ownCounted). Trials where the agent could not start: \(startFailed).\n"
        if let p50 = TaskSuite.percentile(noticed, 50), let p95 = TaskSuite.percentile(noticed, 95), let worst = noticed.max() {
            out += String(format: "From the person's event to Chirkut stopping: p50 %.1f ms, p95 %.1f ms, worst %.1f ms.\n", p50, p95, worst)
        }
        out += "Agent posts recorded (never sent): \(recorder.posted.count).\n"
        return out
    }
}
