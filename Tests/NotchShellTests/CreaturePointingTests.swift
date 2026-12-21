import CoreGraphics
import Testing
@testable import NotchShell

@Suite("The character points at what Chirkut is about to click")
struct CreaturePointingTests {
    private var world: CreatureBrain.World {
        var world = CreatureBrain.World()
        world.groundY = 80
        return world
    }

    /// Out of the notch and standing under it.
    private func standing(seed: UInt64 = 5) -> CreatureBrain {
        var brain = CreatureBrain(seed: seed)
        for _ in 0..<(10 * 24) { _ = brain.step(1.0 / 24, world) }
        return brain
    }

    private func run(_ brain: inout CreatureBrain, _ seconds: Double, until done: (CreatureBrain, CreatureFrame) -> Bool = { _, _ in false }) -> CreatureFrame? {
        for _ in 0..<Int(seconds * 24) {
            let frame = brain.step(1.0 / 24, world)
            if done(brain, frame) { return frame }
        }
        return nil
    }

    @Test("Near the top it walks beside the target and points at it with the hand on that side", arguments: [CGFloat(300), 1200])
    func walksAndPoints(x: CGFloat) throws {
        var brain = standing()
        let target = CGRect(x: x, y: brain.step(0, world).feet.y + 40, width: 64, height: 26)
        brain.point(at: target, world)
        let frame = try #require(run(&brain, 15) { brain, _ in brain.act == .point })
        #expect(!brain.hovering)
        #expect(abs(frame.feet.y - world.upperY) < 1)
        // Beside it, not on it.
        #expect(frame.feet.x < target.minX || frame.feet.x > target.maxX)
        let hand = frame.feet.x < target.midX ? frame.body.beat.right : frame.body.beat.left
        #expect(hand == .point)
    }

    @Test("Far from both floors it floats below the target, never above it, where the overlay's Stop is")
    func floats() throws {
        var brain = standing()
        let target = CGRect(x: 800, y: 420, width: 96, height: 32)
        brain.point(at: target, world)
        let frame = try #require(run(&brain, 20) { brain, _ in brain.act == .point })
        #expect(brain.hovering)
        let top = frame.feet.y + CreatureBody.height * world.scale
        #expect(top <= target.minY + 1)
        #expect(frame.body.beat.left == .point)
        #expect(frame.body.prop == .balloon)
    }

    @Test("It keeps pointing until the click, then nods if it worked or shrugs if nothing changed", arguments: [true, false])
    func reacts(worked: Bool) throws {
        var brain = standing()
        let target = CGRect(x: 1100, y: brain.step(0, world).feet.y + 40, width: 64, height: 26)
        brain.point(at: target, world)
        _ = try #require(run(&brain, 15) { brain, _ in brain.act == .point })
        // Still pointing a while later: it waits for the click however long it takes.
        _ = run(&brain, 6)
        #expect(brain.act == .point)
        brain.clicked(worked: worked)
        _ = run(&brain, 0.1)
        #expect(brain.act == (worked ? .nod : .shrug))
        #expect(brain.aim == nil)
        _ = run(&brain, 5)
        #expect(![CreatureAct.point, .nod, .shrug].contains(brain.act))
    }

    @Test("After floating to a target it comes down to a floor")
    func landsAfterwards() throws {
        var brain = standing()
        brain.point(at: CGRect(x: 800, y: 420, width: 96, height: 32), world)
        _ = try #require(run(&brain, 20) { brain, _ in brain.act == .point })
        brain.clicked(worked: true)
        let landed = run(&brain, 20) { brain, frame in !brain.hovering && brain.act != .fly && abs(frame.feet.y - 80) < 1 }
        #expect(landed != nil)
    }

    @Test("A click without a target changes nothing")
    func clickWithoutTarget() {
        var brain = standing()
        let before = brain.act
        brain.clicked(worked: false)
        #expect(brain.act == before)
    }
}
