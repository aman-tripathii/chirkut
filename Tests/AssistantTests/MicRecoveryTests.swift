import Foundation
import Testing
@testable import Assistant

/// The microphone that goes deaf after the Mac sleeps (-10868 on every retry).
@Suite("Microphone after sleep")
struct MicRecoveryTests {
    let stale = "microphone: AVCaptureSessionRuntimeErrorNotification ... Code=-10868 \"(null)\""
    let t0 = Date(timeIntervalSince1970: 1_000_000)

    @Test("Three stale-device failures in a row relaunch Chirkut")
    func relaunches() {
        var r = MicRecovery()
        #expect(r.failed(stale, at: t0, lastRelaunch: nil) == .retry)
        #expect(r.failed(stale, at: t0 + 2, lastRelaunch: nil) == .retry)
        #expect(r.failed(stale, at: t0 + 4, lastRelaunch: nil) == .relaunch)
    }

    @Test("Other microphone problems only retry, and break the count")
    func otherProblems() {
        var r = MicRecovery()
        _ = r.failed(stale, at: t0, lastRelaunch: nil)
        _ = r.failed(stale, at: t0 + 2, lastRelaunch: nil)
        #expect(r.failed("microphone: wasDisconnected", at: t0 + 4, lastRelaunch: nil) == .retry)
        #expect(r.failed(stale, at: t0 + 6, lastRelaunch: nil) == .retry)
        for i in 0..<10 { #expect(r.failed("recogniser: busy", at: t0 + 10 + Double(i) * 2, lastRelaunch: nil) == .retry) }
    }

    @Test("Failures far apart are not in a row")
    func farApart() {
        var r = MicRecovery()
        for i in 0..<6 { #expect(r.failed(stale, at: t0 + Double(i) * 60, lastRelaunch: nil) == .retry) }
    }

    @Test("Relaunched a minute ago and stuck again: give up instead of looping")
    func noLoop() {
        var r = MicRecovery()
        _ = r.failed(stale, at: t0, lastRelaunch: t0 - 60)
        _ = r.failed(stale, at: t0 + 2, lastRelaunch: t0 - 60)
        #expect(r.failed(stale, at: t0 + 4, lastRelaunch: t0 - 60) == .giveUp)
        // Long after the last relaunch, relaunching is allowed again.
        _ = r.failed(stale, at: t0 + 1000, lastRelaunch: t0 - 60)
        _ = r.failed(stale, at: t0 + 1002, lastRelaunch: t0 - 60)
        #expect(r.failed(stale, at: t0 + 1004, lastRelaunch: t0 - 60) == .relaunch)
    }
}
