import CoreGraphics
import Foundation

/// One moment on screen: the body, and where its floor line is.
struct CreatureFrame: Sendable {
    var act = CreatureAct.rest
    var body = CreatureBody()
    var feet = CGPoint.zero
    var opacity: CGFloat = 0
    /// Nothing above this is drawn: it hangs out of the notch from behind its edge.
    var ceiling: CGFloat?
}

/// Decides what the character does: an idle life of its own, and reactions to what Chirkut knows.
/// Pure logic with its own clock and random numbers, so every rule can be tested.
///
/// It hangs out of the notch, drops to stand just under the menu bar, strolls beside the island,
/// and travels to the bottom of the screen and back on a balloon. Its body can go from any pose to
/// any other, so a session that needs you interrupts whatever it was doing.
struct CreatureBrain: Sendable {
    enum Mood: Equatable, Sendable { case asleep, needsYou, failed, working, music, watching, podcast, idle }
    enum Level: Equatable, Sendable { case home, upper, ground }

    struct World: Equatable, Sendable {
        var mood = Mood.idle
        /// The island is open: up there it goes out of the way.
        var covered = false
        /// How far from the door the open island reaches.
        var coverHalf: CGFloat = 480
        /// Half the character's width.
        var bodyHalf: CGFloat = 40
        var fullscreen = false
        /// The closed island's bottom centre, and half its width.
        var door = CGPoint(x: 756, y: 950)
        var houseHalf: CGFloat = 100
        var groundY: CGFloat = 0
        var minX: CGFloat = 60
        var maxX: CGFloat = 1440
        /// The pointer, while it is being moved.
        var pointer: CGPoint?
        /// Points per pixel of the drawing.
        var scale: CGFloat = 96 / CreatureBody.height

        /// The floor line when it hangs from the door, which is also where it then stands.
        var upperY: CGFloat { door.y - 1012 * scale }
    }

    private(set) var act = CreatureAct.hang
    private(set) var level = Level.home
    private(set) var body: CreatureBody
    private var beats: [Beat] = [], left: CGFloat = 0
    private var clock: CGFloat = 0
    private var feet = CGPoint.zero
    /// Sliding out of the notch, 0 (inside) to 1 (hanging out).
    private var out: CGFloat = 0
    private var goingIn = false
    private var fade: CGFloat = 1
    private var walkTo: CGFloat = 0, flyTo = CGPoint.zero, pace: CGFloat = 1
    private var falling: CGFloat?
    private var cheers = false, greet = true, failureShown = false
    private var mood = Mood.idle, moodSince: CGFloat = 0, tripAt: CGFloat
    private var recent: [CreatureAct] = []
    /// What the user told it: where to go, one thing to do there, and what to keep doing.
    private var destination: CGPoint?, once: CreatureAct?, habit: CreatureAct?
    private var staysUntil: CGFloat = 0, habitUntil: CGFloat = 0, hidden = false
    /// Listening, thinking or talking, while the user talks with it.
    private var attention: CreatureAct?
    /// On its bean bag: everything it does there, it does sitting in it (the owner's idea,
    /// 2026-12-11: the seat and the activity are two things, popcorn with or without the bag).
    private(set) var seated = false
    /// It was sitting when the conversation began (and what was in its lap): it talks sitting.
    private var sittingWith: CreatureProp??
    static let sittingActs: Set<CreatureAct> = [.sit, .read, .work, .sleep, .movie, .coffee, .music, .lounge, .cool, .cozy, .love]
    private var dice: CreatureDice
    /// What Chirkut is about to click (screen points, as `feet`); it goes there and points until the click.
    private(set) var aim: CGRect?
    /// The overlay's label, which its window must not cover.
    private var keepClear: CGRect?
    /// How the click went, shown once it is done.
    private var reaction: CreatureAct?
    /// In the air on its balloon beside a target, away from both floors.
    private(set) var hovering = false

    init(seed: UInt64 = 1) {
        dice = CreatureDice(seed: seed)
        body = CreatureBody(time: dice.roll(0...500))
        tripAt = dice.roll(70...150)
        goInside()
    }

    // MARK: What happens to it

    /// A session just finished.
    mutating func celebrate() { cheers = true }

    /// Clicked: it giggles.
    mutating func pet() { if level != .home, !act.isCommitted { play(.giggle) } }

    mutating func grab(at point: CGPoint, _ world: World) {
        guard level != .home else { return }
        falling = nil
        play(.held)
        drag(to: point, world)
    }

    /// Held by the scribble on its head.
    mutating func drag(to point: CGPoint, _ world: World) {
        if act == .held, falling == nil { feet = CGPoint(x: point.x, y: point.y - 800 * world.scale) }
    }

    /// Let go: near the island it stays up there, anywhere else it falls to the ground.
    mutating func drop(_ world: World) {
        guard act == .held, falling == nil else { return }
        feet.x = min(max(feet.x, world.minX), world.maxX)
        level = !world.covered && feet.y > world.upperY - 60 && abs(feet.x - world.door.x) < world.houseHalf + 320 ? .upper : .ground
        falling = 0
    }

    /// In a conversation it stands still and does this; nil ends it.
    mutating func attend(_ act: CreatureAct?) {
        guard act != attention else { return }
        if attention == nil, act != nil { sittingWith = seated || Self.sittingActs.contains(self.act) ? .some(body.prop) : nil }
        if act == nil { sittingWith = nil }
        attention = act
        interrupt()
    }

    /// Does as it is told, and stays there for ten minutes or until it is told something else.
    mutating func obey(_ order: CreatureOrder, _ world: World) {
        if let seat = order.seat {
            seated = seat
            // Only the seat: it goes on with what it was doing, now in (or out of) the bag.
            if order.act == nil, order.places.isEmpty, !order.free, order.hide == nil { attention = nil; sittingWith = nil; interrupt(); return }
        }
        if order.act == .lounge { seated = true }
        if order.free || !order.places.isEmpty || order.hide != nil { seated = order.seat ?? false }
        attention = nil
        destination = nil; once = nil; habit = nil; staysUntil = 0
        interrupt()
        if let hide = order.hide { hidden = hide; return }
        hidden = false
        guard !order.free else { return }
        staysUntil = clock + 600
        if !order.places.isEmpty {
            var point = act == .fly ? flyTo : feet
            for place in order.places {
                switch place {
                case .left: point.x = world.minX
                case .right: point.x = world.maxX
                case .middle: point.x = world.door.x
                case .top: point.y = world.upperY
                case .bottom: point.y = world.groundY
                case .notch: point = CGPoint(x: world.door.x + (feet.x < world.door.x ? -1 : 1) * (world.houseHalf + 40), y: world.upperY)
                case .here:
                    if let pointer = world.pointer {
                        point = CGPoint(x: min(max(pointer.x, world.minX), world.maxX), y: pointer.y > (world.upperY + world.groundY) / 2 ? world.upperY : world.groundY)
                    }
                }
            }
            destination = point
        }
        switch order.act {
        case .sit, .sleep, .read, .work, .movie, .music, .lounge, .coffee, .cool, .cozy: habit = order.act; habitUntil = staysUntil
        case .dance: habit = .dance; habitUntil = clock + 25
        default: once = order.act
        }
    }

    /// Chirkut is about to click `target`: it goes beside it and points at it until `clicked`.
    mutating func point(at target: CGRect, avoid: CGRect? = nil, _ world: World) {
        aim = target
        keepClear = avoid
        reaction = nil
        destination = nil; once = nil; habit = nil; attention = nil; sittingWith = nil
        seated = false; hidden = false
        interrupt()
    }

    /// The click is done: a nod when it worked, a shrug when nothing changed.
    mutating func clicked(worked: Bool) {
        guard aim != nil else { return }
        aim = nil
        reaction = worked ? .nod : .shrug
        interrupt()
    }

    /// Stops pointing without a reaction: the action failed, was stopped, or its result is unknown.
    mutating func release() {
        guard aim != nil else { return }
        aim = nil
        interrupt()
    }

    /// Where it stands (or floats) to point at `target`: beside it on the floor it is near, on the side it comes
    /// from, or in the air on its right at its height, pointing across with the free left hand. Its window never
    /// covers the target (a pointer click there would refuse: "Chirkut's own window covers that spot") nor `avoid`,
    /// the overlay's label with Stop.
    static func spot(for target: CGRect, avoid: CGRect? = nil, from feet: CGPoint, _ world: World) -> (feet: CGPoint, hover: Bool) {
        let s = world.scale, half = CreaturePuppet.canvas.width / 2 * s, away = half + 40 * s
        func window(_ p: CGPoint) -> CGRect {
            CGRect(x: p.x - half, y: p.y - CreaturePuppet.floor * s, width: half * 2, height: CreaturePuppet.canvas.height * s)
        }
        /// Its fur, balloon and all: the window's clear parts let clicks through, so only this must keep off the label.
        func body(_ p: CGPoint) -> CGRect { CGRect(x: p.x - 360 * s, y: p.y, width: 720 * s, height: 1100 * s) }
        func clear(_ p: CGPoint) -> Bool { !window(p).intersects(target) && !(avoid.map { body(p).intersects($0) } ?? false) }
        func inside(_ p: CGPoint) -> Bool { p.x >= world.minX && p.x <= world.maxX }
        /// Moved further out, away from the target, until the label is clear too.
        func past(_ p: CGPoint) -> CGPoint {
            guard let avoid, body(p).intersects(avoid) else { return p }
            return CGPoint(x: p.x > target.midX ? max(p.x, avoid.maxX + 360 * s + 6) : min(p.x, avoid.minX - 360 * s - 6), y: p.y)
        }
        // Its own height in points: up to half of it below the upper floor, or one and a half over the ground.
        let tall = CreatureBody.height * s
        let floor: CGFloat? = target.midY > world.upperY - tall / 2 ? world.upperY
            : target.midY < world.groundY + tall * 1.5 ? world.groundY : nil
        func standing(on floor: CGFloat) -> [CGPoint] {
            let left = CGPoint(x: target.minX - away, y: floor), right = CGPoint(x: target.maxX + away, y: floor)
            return (feet.x < target.midX ? [left, right] : [right, left]).map(past)
        }
        if let floor {
            for p in standing(on: floor) where inside(p) && clear(p) { return (p, false) }
            let first = standing(on: floor)[0]
            return (CGPoint(x: min(max(first.x, world.minX), world.maxX), y: floor), false)
        }
        // Its right hand holds the balloon, so it floats on the target's right with its shoulder a little below the
        // target: pointing across, the hand stands clear of its fur (pointing up, the black hand vanished on it).
        let level = CGPoint(x: target.maxX + away, y: max(world.groundY, target.midY - (195 + 134) * s - 6))
        let below = CGPoint(x: target.maxX + away, y: max(world.groundY, target.minY - tall * 1.05))
        for p in [past(level), past(below)] where inside(p) && clear(p) { return (p, true) }
        // No room on its right: from the nearer floor.
        let floors = abs(target.midY - world.upperY) < abs(target.midY - world.groundY) ? [world.upperY, world.groundY] : [world.groundY, world.upperY]
        for floor in floors { for p in standing(on: floor) where inside(p) && clear(p) { return (p, false) } }
        return (CGPoint(x: min(max(below.x, world.minX), world.maxX), y: below.y), true)
    }

    /// Pointing at `target` from where it is now: the hand on its side reaches out along the line to it.
    private func pointing(at target: CGRect, _ world: World) -> [Beat] {
        let hip: CGFloat = hovering ? 195 : 146
        let d = CGPoint(x: (target.midX - feet.x) / world.scale, y: (target.midY - feet.y) / world.scale)
        let right = !hovering && d.x >= 0
        let shoulder = CGPoint(x: right ? 84 : -84, y: hip + 134)
        var v = CGPoint(x: d.x - shoulder.x, y: d.y - shoulder.y)
        let far = max(hypot(v.x, v.y), 1)
        v = CGPoint(x: v.x / far, y: v.y / far)
        func arm(_ reach: CGFloat) -> Pose { right ? [.rightX: v.x * reach, .rightY: v.y * reach] : [.leftX: -v.x * reach, .leftY: v.y * reach] }
        let base: Pose = (hovering ? CreatureAct.flying : [:]).with([.turn: v.x * 0.3, .lookX: v.x, .lookY: v.y, .lean: v.x * 3, .roll: -v.x * 5, .pupil: 1.1])
        let hand: (left: CreatureHand, right: CreatureHand) = right ? (.rest, .point) : (.point, hovering ? .fist : .rest)
        let prop: CreatureProp? = hovering ? .balloon : nil
        return [Beat(pose: base.with(arm(240)), seconds: 0.9, left: hand.left, right: hand.right, mouth: .grin, prop: prop),
                Beat(pose: base.with(arm(205)).with([.nod: 3]), seconds: 0.22, left: hand.left, right: hand.right, mouth: .grin, prop: prop),
                Beat(pose: base.with(arm(240)), seconds: 0.8, left: hand.left, right: hand.right, mouth: .smile, prop: prop)]
    }

    /// Goes to its spot beside the target, then points.
    private mutating func approach(_ target: CGRect, _ world: World) {
        let (spot, hover) = Self.spot(for: target, avoid: keepClear, from: feet, world)
        if hover {
            if hypot(spot.x - feet.x, spot.y - feet.y) > 3 { hovering = true; return fly(to: spot) }
        } else {
            if abs(spot.y - feet.y) > 2 || hovering { hovering = false; return fly(to: spot) }
            if abs(spot.x - feet.x) > 4 { return walk(to: spot.x, pace: 2) }
        }
        act = .point
        beats = pointing(at: target, world)
        left = 0
    }

    var isHome: Bool { level == .home }
    private var stays: Bool { clock < staysUntil }

    // MARK: One step

    /// Frames per second it needs now. Almost nothing while it is home, less while it sleeps.
    var framesPerSecond: Double { level == .home && out == 0 ? 2 : act == .sleep ? 12 : 24 }

    mutating func step(_ dt: CGFloat, _ world: World) -> CreatureFrame {
        clock += dt
        if world.mood != mood {
            mood = world.mood
            moodSince = clock
            if mood != .failed { failureShown = false }
            // Springs join any two poses, so it can react at once.
            if isUrgent || (act != .walk && habit == nil && attention == nil) { interrupt() }
        }
        // Up there under an open island it fades out, and later comes out of the notch again.
        // Only when the island hides all of it: beside an open island it stays where it is.
        let under = abs(feet.x - world.door.x) + world.bodyHalf <= world.coverHalf
        if world.covered, (level == .upper && under) || (level == .home && out > 0), act != .held {
            fade -= dt / 0.2
            if fade <= 0 { goInside() }
            return frame(world)
        }
        fade = min(1, fade + dt / 0.2)
        if level == .home, !stepHome(dt, world) { return frame(world) }
        if cheers, act != .cheer { interrupt() }

        var speed: CGFloat = 0
        let hurry: CGFloat = isUrgent ? 1.6 : 1
        switch act {
        case .held:
            if let fall = falling {
                let floor = level == .ground ? world.groundY : world.upperY
                falling = fall + 2600 * dt
                feet.y -= (fall + 2600 * dt) * dt
                if feet.y <= floor { feet.y = floor; falling = nil; play(.land) }
            }
        case .walk:
            let gap = walkTo - feet.x
            // It turns first and only then moves, so the feet do not slide.
            if body[.turn] * gap > 0, abs(body[.turn]) > 0.4 {
                speed = CreatureBody.walkSpeed * pace * hurry * min(1, max(0, body[.stride])) * (gap > 0 ? 1 : -1)
                let step = speed * world.scale * dt
                feet.x = abs(step) >= abs(gap) ? walkTo : feet.x + step
            }
        case .fly:
            let dx = flyTo.x - feet.x, dy = flyTo.y - feet.y, far = hypot(dx, dy), step = min(far, (isUrgent || stays || aim != nil ? 300 : 105) * dt * min(1, body[.dangle]))
            if far > 0.5 { feet.x += dx / far * step; feet.y += dy / far * step } else { feet = flyTo }
        default: break
        }

        left -= dt
        while left <= 0 {
            if beats.isEmpty { finish(world) }
            guard !beats.isEmpty else { break }
            let beat = beats.removeFirst()
            left += max(beat.seconds, 0.05)
            body.play(beat)
        }
        if body.beat.watches, let pointer = world.pointer {
            let dx = pointer.x - feet.x, dy = pointer.y - feet.y - 520 * world.scale, far = max(hypot(dx, dy), 1)
            if far < 700 { let reach = min(1, far / (500 * world.scale)); body.look(dx / far * reach, dy / far * reach) }
        }
        body.step(dt, speed: speed, nextBlink: dice.roll(1.3...4.8))
        return frame(world)
    }

    private var isUrgent: Bool { mood == .needsYou || mood == .failed || cheers }

    /// Stops what it is doing, unless it is in the air or in the notch.
    private mutating func interrupt() {
        guard level != .home, !act.isCommitted else { return }
        beats = []
        left = 0
        walkTo = feet.x
    }

    private mutating func play(_ next: CreatureAct) {
        act = next
        beats = adjusted(next.beats(&dice), next)
        left = 0
    }

    /// In the bean bag everything is done sitting in it; a conversation begun while sitting goes on
    /// sitting, with the popcorn, book or laptop still in its lap.
    private func adjusted(_ beats: [Beat], _ next: CreatureAct) -> [Beat] {
        guard ![.walk, .fly, .hang, .drop, .climb, .held, .land].contains(next) else { return beats }
        let talking = [CreatureAct.talk, .listen, .think].contains(next), sitting = talking && sittingWith != nil
        guard seated || sitting else { return beats }
        let lap = sittingWith.flatMap { $0 }.flatMap { [.popcorn, .book, .laptop].contains($0) ? $0 : nil }
        return beats.map { beat in
            var beat = beat
            beat.pose = beat.pose.with(seated ? CreatureAct.inBag : [.cross: 1, .hip: 62, .stride: 0])
            if seated { beat.beanbag = true }
            if talking, beat.prop == nil, let lap { beat.prop = lap }
            return beat
        }
    }

    private mutating func goInside() {
        level = .home; out = 0; fade = 1; goingIn = false
        play(.hang)
        // Already hanging when it next shows.
        body.play(beats[0])
        body.step(1.5)
    }

    /// Inside the notch, or sliding in or out of it. True once its body should move.
    private mutating func stepHome(_ dt: CGFloat, _ world: World) -> Bool {
        feet = CGPoint(x: world.door.x, y: world.upperY)
        let wantsOut = mood != .asleep && !hidden && !goingIn && !world.covered
        out = min(max(out + (wantsOut ? dt : -dt) / 0.6, 0), 1)
        if out == 0 { goingIn = false }
        return out > 0
    }

    /// The activity ended: what now?
    private mutating func finish(_ world: World) {
        switch act {
        case .hang where level == .home:
            if out >= 1, !goingIn { level = .upper; play(.drop) } else { play(.hang) }
        case .climb:
            level = .home; out = 1; goingIn = true
            play(.hang)
        case .held: play(.held)
        case .walk where abs(walkTo - feet.x) > 1: stride()
        case .fly:
            if hypot(flyTo.x - feet.x, flyTo.y - feet.y) > 2 { return play(.fly) }
            if hovering { return choose(world) }
            level = abs(feet.y - world.groundY) < abs(feet.y - world.upperY) ? .ground : .upper
            play(.land)
        case .sleep where attention == nil && destination == nil && !hidden && once == nil && (mood == .asleep || habit == .sleep && !isUrgent || (mood == .idle && !cheers && habit == nil)):
            resume()
        case .sleep where attention == nil: play(.stretch)
        default: choose(world)
        }
    }

    /// More of the same, without getting up or yawning first.
    private mutating func resume() {
        play(act)
        beats.removeFirst(min(beats.count, act == .sleep ? 2 : act == .dance ? 0 : 1))
    }

    private mutating func stride() {
        act = .walk
        let side: CGFloat = walkTo > feet.x ? 1 : -1
        beats = [Beat(pose: [.stride: 1, .turn: side, .lookX: 0.45 * side, .lean: -3 * side], seconds: 0.1)]
    }

    private mutating func walk(to target: CGFloat, pace: CGFloat? = nil) { seated = false; walkTo = target; self.pace = pace ?? dice.roll(0.85...1.25); stride() }
    private mutating func fly(to target: CGPoint) { seated = false; flyTo = target; play(.fly) }

    /// Standing with nothing to do.
    private mutating func choose(_ world: World) {
        let range = level == .ground ? world.minX...max(world.minX, world.maxX)
            : max(world.minX, world.door.x - world.houseHalf - 260)...min(world.maxX, world.door.x + world.houseHalf + 260)
        func stroll() -> Bool {
            // Comfortable in the bean bag: it stays.
            guard !seated else { return false }
            let target = dice.roll(range)
            guard abs(target - feet.x) > 500 * world.scale else { return false }
            walk(to: target)
            return true
        }
        if let attention { return play(attention) }
        if let reaction {
            self.reaction = nil
            act = reaction
            // In the air the right hand keeps the balloon.
            beats = reaction.beats(&dice).map { beat in
                guard hovering else { return beat }
                var beat = beat
                beat.pose = CreatureAct.flying.with(beat.pose.filter { ![.rightX, .rightY, .hip].contains($0.key) })
                beat.prop = .balloon; beat.right = .fist
                return beat
            }
            left = 0
            return
        }
        if let aim { return approach(aim, world) }
        if hovering {
            // Done: down to the nearer floor.
            hovering = false
            return fly(to: CGPoint(x: feet.x, y: abs(feet.y - world.upperY) < abs(feet.y - world.groundY) ? world.upperY : world.groundY))
        }
        if hidden {
            if level == .ground { return fly(to: CGPoint(x: world.door.x, y: world.upperY)) }
            if abs(feet.x - world.door.x) > 1 { return walk(to: world.door.x, pace: 2) }
            return play(.climb)
        }
        if let target = destination {
            if abs(target.y - feet.y) > 2 { return fly(to: target) }
            // It runs when it is told to.
            if abs(target.x - feet.x) > 12 { return walk(to: target.x, pace: 2) }
            destination = nil
        }
        if let act = once { once = nil; return play(act) }
        if mood == .needsYou || mood == .failed, level == .ground, !world.covered, !stays {
            return fly(to: CGPoint(x: world.door.x + (feet.x < world.door.x ? -1 : 1) * (world.houseHalf + 40), y: world.upperY))
        }
        if cheers { cheers = false; return play(.cheer) }
        if let habit, clock < habitUntil, !isUrgent, mood != .asleep { if act == habit { resume() } else { play(habit) }; return }
        habit = isUrgent && clock < habitUntil ? habit : nil
        switch mood {
        case .needsYou: play(act == .needsYou ? .impatient : act == .impatient ? .rest : .needsYou)
        case .failed:
            if !failureShown { failureShown = true; return play(.shock) }
            play(act == .think ? .rest : .think)
        case .asleep:
            if level == .ground { return play(.sleep) }
            if abs(feet.x - world.door.x) > 1 { return walk(to: world.door.x) }
            play(.climb)
        case .working:
            if act != .work, dice.chance(0.75) { return play(.work) }
            if !stays, dice.chance(0.5), stroll() { return }
            play(pick([.think, .scratch, .stretch, .rest]))
        // A song on: dancing, or headphones on, sometimes sunk into the bean bag.
        // A film, a show or a video: popcorn in its lap, for as long as it plays.
        case .watching:
            if act == .movie { resume() } else { play(.movie) }
        // A podcast: it listens, with a coffee, in the bean bag or with its pillow.
        case .podcast:
            play(act == .coffee || act == .lounge || act == .cozy ? (dice.chance(0.6) ? act : .listen) : pick([.coffee, .lounge, .cozy, .listen]))
        case .music: play(act == .dance && dice.chance(0.4) ? pick([.music, .lounge, .rest]) : act == .music || act == .lounge ? (dice.chance(0.6) ? act : .dance) : .dance)
        case .idle:
            if greet { greet = false; return play(.hello) }
            if clock >= tripAt, !stays {
                tripAt = clock + dice.roll(90...200)
                return fly(to: level == .upper ? CGPoint(x: min(max(feet.x + dice.roll(-280...280), world.minX), world.maxX), y: world.groundY)
                    : CGPoint(x: min(max(feet.x, world.door.x - world.houseHalf - 160), world.door.x + world.houseHalf + 160), y: world.upperY))
            }
            if clock - moodSince > 300 { return play(.sleep) }
            // Being there, and between that something else, not what it did lately.
            if act != .rest { return play(.rest) }
            if !stays, dice.chance(0.35), stroll() { return }
            play(pick([.scratch, .stretch, .think, .read, .sit, .listen, .read, .sit, .coffee, .cool, .cozy, .lounge, .proud, .love, .grumpy]))
        }
    }

    private mutating func pick(_ acts: [CreatureAct]) -> CreatureAct {
        let fresh = acts.filter { !recent.contains($0) }, from = fresh.isEmpty ? acts : fresh
        let act = from[min(Int(dice.roll(0...CGFloat(from.count))), from.count - 1)]
        recent = (recent + [act]).suffix(3)
        return act
    }

    private func frame(_ world: World) -> CreatureFrame {
        var frame = CreatureFrame(act: act, body: body, feet: feet)
        frame.opacity = world.fullscreen || (level == .home && out == 0) ? 0 : max(0, min(1, fade))
        if level == .home { frame.feet.y += (1 - out * out * (3 - 2 * out)) * 1060 * world.scale }
        if level == .home || act == .drop || act == .climb { frame.ceiling = world.door.y }
        return frame
    }
}
