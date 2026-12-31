import CoreGraphics
import Foundation
import Testing
@testable import Assistant

@Suite("Synthetic input and its clock")
@MainActor
struct InputPosterTests {
    @Test("Every event Chirkut makes carries its tag; a plain event does not")
    func tagged() throws {
        let poster = TaggedEventPoster()
        let click = try poster.events(for: .click(CGPoint(x: 120, y: 340)))
        #expect(click.map(\.type) == [.leftMouseDown, .leftMouseUp])
        #expect(click.allSatisfy(TaggedEventPoster.isChirkut))
        #expect(click[0].location == CGPoint(x: 120, y: 340))
        let plain = try #require(CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: .zero, mouseButton: .left))
        #expect(!TaggedEventPoster.isChirkut(plain))
    }

    @Test("A double click is two pairs, the second marked as the second click; keys keep their modifiers")
    func shapes() throws {
        let poster = TaggedEventPoster()
        let double = try poster.events(for: .click(.zero, count: 2))
        #expect(double.map { $0.getIntegerValueField(.mouseEventClickState) } == [1, 1, 2, 2])
        let right = try poster.events(for: .rightClick(.zero))
        #expect(right.map(\.type) == [.rightMouseDown, .rightMouseUp])
        let save = try poster.events(for: .key(1, flags: .maskCommand))
        #expect(save.count == 2 && save.allSatisfy { $0.flags.contains(.maskCommand) && TaggedEventPoster.isChirkut($0) })
    }

    @Test("Text and pointer events carry no modifiers of their own, so a ⌘A before them cannot turn them into shortcuts")
    func noInheritedModifiers() throws {
        let poster = TaggedEventPoster()
        _ = try poster.events(for: .key(0, flags: .maskCommand))
        let actions: [InputAction] = [.text("hello desk"), .click(.zero, count: 1), .rightClick(.zero), .press(.zero), .dragTo(.zero), .release(.zero)]
        for action in actions {
            for event in try poster.events(for: action) { #expect(event.flags.rawValue == 0, "\(action.name)") }
        }
    }

    @Test("The recording poster posts nothing and remembers everything")
    func recording() throws {
        let poster = RecordingPoster()
        try poster.post(.click(CGPoint(x: 1, y: 2)), to: .session)
        try poster.post(.key(36), to: .process(42))
        #expect(poster.posted.map(\.action) == [.click(CGPoint(x: 1, y: 2)), .key(36)])
        #expect(poster.posted.map(\.target) == [.session, .process(42)])
    }

    @Test("Each step is timed from the stage before it that was marked")
    func clock() {
        var timing = ActionTiming(action: "click")
        timing.mark(.observation, at: 10.000)
        timing.mark(.inference, at: 10.400)
        timing.mark(.dispatch, at: 10.401)
        timing.mark(.appResponse, at: 10.409)
        timing.mark(.feedback, at: 10.430)
        timing.miss = 0.26
        timing.tagged = true
        let steps = timing.steps
        #expect(steps[.observation] == nil && steps[.transport] == nil)
        #expect(abs((steps[.inference] ?? 0) - 0.4) < 1e-9 && abs((steps[.appResponse] ?? 0) - 0.008) < 1e-9)
        #expect(abs((timing.total ?? 0) - 0.43) < 1e-9)
        let line = timing.jsonLine
        #expect(line.contains(#""appResponseMs":8"#) && line.contains(#""totalMs":430"#) && line.contains(#""missPt":0.3"#) && line.contains(#""tagged":true"#))
        let table = ActionTiming.summary([timing, timing])
        #expect(table.contains("| appResponse | 2 | 8.0 | 8.0 |") && !table.contains("| transport |"))
    }
}
