import Foundation
import Testing
@testable import NotchShell

@Suite("Focus timer")
@MainActor
final class FocusTimerTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)
    private let name = "focus-tests-\(UUID().uuidString)"
    private let defaults: UserDefaults

    init() {
        defaults = UserDefaults(suiteName: name)!
        defaults.set(false, forKey: FocusTimer.soundKey)
    }

    deinit { UserDefaults.standard.removePersistentDomain(forName: name) }

    private func timer(_ awake: @escaping @MainActor (Bool) -> Void = { _ in }) -> FocusTimer { FocusTimer(defaults: defaults, stayAwake: awake) }

    @Test("Five more minutes extend this run, running or paused, and leave the ruler alone")
    func extends() {
        let timer = timer()
        timer.extend(now: now)
        #expect(!timer.isRunning && timer.left(at: now) == 25 * 60)
        timer.startOrPause(now: now)
        timer.extend(now: now.addingTimeInterval(60))
        #expect(timer.left(at: now.addingTimeInterval(60)) == 29 * 60)
        timer.startOrPause(now: now.addingTimeInterval(120))
        timer.extend(now: now.addingTimeInterval(500))
        #expect(timer.isPaused && timer.left(at: now) == 33 * 60 && timer.selectedMinutes == 25)
        for _ in 0..<60 { timer.extend(now: now) }
        #expect(timer.left(at: now) == FocusTimer.longest)
        timer.reset()
        #expect(timer.left(at: now) == 25 * 60)
    }

    @Test("The banner's button goes on with what finished, unless something else was started")
    func goesOn() {
        let timer = timer()
        var finished: [FocusTimer.Mode] = []
        timer.onFinish = { finished.append($0) }
        timer.startOrPause(now: now); timer.finish()
        #expect(finished == [.focus] && timer.mode == .rest && !timer.isRunning)
        timer.goOn(with: .focus, now: now)
        #expect(timer.mode == .focus && timer.left(at: now) == 5 * 60)
        timer.finish()
        timer.startOrPause(now: now) // the break
        timer.goOn(with: .focus, now: now)
        #expect(timer.mode == .rest && timer.left(at: now) == 5 * 60 && timer.selectedMinutes == 5)
        timer.reset()
    }

    @Test("The Mac is held awake only while it runs with the switch on, and let go every way it can stop")
    func awake() {
        var calls: [Bool] = []
        let timer = timer { calls.append($0) }
        timer.startOrPause(now: now); timer.reset()
        #expect(calls.isEmpty)
        timer.keepsAwake = true
        #expect(calls.isEmpty)
        timer.startOrPause(now: now); timer.extend(now: now)
        #expect(calls == [true])
        timer.startOrPause(now: now)                            // paused
        #expect(calls == [true, false])
        timer.startOrPause(now: now); timer.finish()
        #expect(calls == [true, false, true, false])
        timer.startOrPause(now: now); timer.keepsAwake = false  // switched off meanwhile
        #expect(calls == [true, false, true, false, true, false])
        timer.keepsAwake = true; timer.reset()
        #expect(calls.count == 8 && calls.last == false)
        #expect(FocusTimer(defaults: defaults, stayAwake: { _ in }).keepsAwake)
    }

    @Test("macOS gets the request and it is taken back")
    func system() throws {
        func held() throws -> Bool {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset"); process.arguments = ["-g", "assertions"]; process.standardOutput = pipe
            try process.run()
            let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            return text.split(separator: "\n").contains { $0.contains("pid \(ProcessInfo.processInfo.processIdentifier)(") && $0.contains("Focus timer") }
        }
        let awake = Awake()
        awake.hold(true)
        #expect(try held())
        awake.hold(false)
        #expect(try !held())
    }

    @Test("The clock shows hours only when there are any")
    func clock() { #expect(FocusTimer.clock(59.2) == "1:00" && FocusTimer.clock(3599) == "59:59" && FocusTimer.clock(3661) == "1:01:01") }
}
