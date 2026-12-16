import AppKit
import Foundation
import Testing
@testable import Assistant

@Suite("The person's input comes first")
@MainActor
struct InputArbiterTests {
    @Test("Clicks, keys and scrolls are the person; a hand resting on the mouse is not")
    func human() {
        #expect(InputArbiter.isHuman(type: .leftMouseDown, at: .zero, previous: .zero))
        #expect(InputArbiter.isHuman(type: .keyDown, at: .zero, previous: nil))
        #expect(InputArbiter.isHuman(type: .scrollWheel, at: .zero, previous: .zero))
        #expect(!InputArbiter.isHuman(type: .mouseMoved, at: CGPoint(x: 2, y: 2), previous: .zero))
        #expect(InputArbiter.isHuman(type: .mouseMoved, at: CGPoint(x: 10, y: 0), previous: .zero))
        #expect(!InputArbiter.isHuman(type: .mouseMoved, at: CGPoint(x: 10, y: 0), previous: nil))
    }

    @Test("Moving the mouse while Chirkut thinks is fine; once it acts, any input stops it until the next request")
    func yields() throws {
        let arbiter = InputArbiter()
        var told: [String] = []
        arbiter.onYield = { told.append($0) }
        try arbiter.mayPost(at: 100)                 // no request: nothing to yield to
        arbiter.beginRequest()
        arbiter.humanInput(at: 100)                  // the person moves while Chirkut thinks
        try arbiter.mayPost(at: 101)                 // a second later: acting starts
        try arbiter.mayPost(at: 102)
        arbiter.humanInput(at: 103)                  // they take over
        #expect(told.count == 1)
        #expect(throws: ToolFailure.self) { try arbiter.mayPost(at: 104) }
        arbiter.humanInput(at: 105)
        #expect(told.count == 1)                     // said once per request
        arbiter.endRequest()
        arbiter.beginRequest()
        try arbiter.mayPost(at: 110)                 // a new request starts clean
    }

    @Test("Input in the last half second holds back the first action")
    func busy() throws {
        let arbiter = InputArbiter()
        arbiter.beginRequest()
        arbiter.humanInput(at: 50)
        #expect(throws: ToolFailure.self) { try arbiter.mayPost(at: 50.3) }
        try arbiter.mayPost(at: 50.6)
    }

    @Test("Allow on a card lets the allowed step go on; input after it still stops Chirkut")
    func allowedCard() throws {
        let arbiter = InputArbiter()
        arbiter.beginRequest()
        try arbiter.mayPost(at: 10)          // acting
        arbiter.humanInput(at: 11)           // the mouse goes to the card
        #expect(throws: ToolFailure.self) { try arbiter.mayPost(at: 11.5) }
        arbiter.allowed()                    // Allow pressed
        try arbiter.mayPost(at: 12)          // the allowed step runs
        arbiter.humanInput(at: 13)           // the person moves again
        #expect(throws: ToolFailure.self) { try arbiter.mayPost(at: 14) }
    }

    @Test("The arbitrated poster posts nothing once the person took over")
    func poster() throws {
        let arbiter = InputArbiter(), recorder = RecordingPoster()
        let poster = ArbitratedPoster(recorder, arbiter: arbiter)
        arbiter.beginRequest()
        try poster.post(.key(36), to: .session)
        arbiter.humanInput()
        #expect(throws: ToolFailure.self) { try poster.post(.key(36), to: .session) }
        #expect(recorder.posted.count == 1)
    }
}
