import Foundation
import Testing
@testable import Assistant

@Suite("Escape twice stops Chirkut")
struct StopKeyTests {
    @Test("Two presses within the window stop; slow presses or a key between do not")
    func double() {
        var detector = DoubleTapDetector(window: 0.4)
        var results: [Bool] = []
        results.append(detector.press(at: 10.0))
        results.append(detector.press(at: 10.3))    // a pair: stop
        results.append(detector.press(at: 10.35))   // a third press starts a new pair
        results.append(detector.press(at: 20.0))
        results.append(detector.press(at: 20.5))    // too slow
        results.append(detector.press(at: 20.8))    // 20.5 then 20.8: a pair
        #expect(results == [false, true, false, false, false, true])
        _ = detector.press(at: 30.0)
        detector.other()                             // a key between breaks it
        let broken = detector.press(at: 30.2)
        #expect(!broken)
    }
}
