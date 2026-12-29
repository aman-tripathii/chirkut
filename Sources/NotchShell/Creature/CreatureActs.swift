import CoreGraphics

/// What the character can be doing.
public enum CreatureAct: String, CaseIterable, Sendable {
    case rest, stretch, scratch, impatient, needsYou, cheer, shock, giggle, hello, dance, listen, think, sit, talk
    case walk, work, read, sleep
    /// From the owner's sticker boards (2026-12-11): headphones, the bean bag, a mug, sunglasses, the
    /// crown, arms crossed, the heart, the pillow; and popcorn for a film, which he asked for.
    case music, lounge, coffee, cool, proud, grumpy, love, cozy, movie
    case hang, drop, climb, held, land, fly
    /// Shows where Chirkut is about to click, then how the click went (built by `CreatureBrain`, which knows where).
    case point, nod, shrug

    /// It finishes these before anything else, whatever happens.
    var isCommitted: Bool { [.hang, .drop, .climb, .held, .land, .fly].contains(self) }
}

/// Random numbers the tests can repeat.
struct CreatureDice: Sendable {
    var seed: UInt64
    mutating func roll(_ range: ClosedRange<CGFloat>) -> CGFloat {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return range.lowerBound + (range.upperBound - range.lowerBound) * CGFloat(seed >> 11) / CGFloat(1 << 53)
    }
    mutating func chance(_ p: CGFloat) -> Bool { roll(0...1) < p }
}

extension CreatureAct {
    private static let crossed: Pose = [.cross: 1, .hip: 62]
    private static let seated: Pose = [.sit: 1, .hip: 22, .leftX: 62, .leftY: -84, .rightX: 62, .rightY: -84]
    /// Sitting in the bean bag: legs out, sunk in.
    static let inBag: Pose = [.sit: 1, .cross: 0, .hip: 74, .stride: 0]
    private static let dangling: Pose = [.dangle: 1, .hip: 195]
    private static let reading = crossed.with([.leftX: -5, .leftY: -98, .rightX: 110, .rightY: -90, .nod: 5])
    private static let typing = crossed.with([.leftX: -23, .leftY: -98, .rightX: 60, .rightY: -70, .nod: 5])
    /// Both fists on the notch's edge.
    static let hanging = dangling.with([.leftX: 190, .leftY: 680, .rightX: 150, .rightY: 680])
    static let flying = dangling.with([.rightX: 215, .rightY: 430, .lookY: 0.2])

    /// The activity as beats. Lengths, sides and details are rolled anew every time.
    func beats(_ dice: inout CreatureDice) -> [Beat] {
        func pause(_ range: ClosedRange<CGFloat>) -> CGFloat { dice.roll(range) }
        switch self {
        case .rest:
            return (0..<Int(pause(2...4))).map { _ in
                Beat(pose: [.lookX: pause(-0.8...0.8), .lookY: pause(-0.3...0.6), .roll: pause(-5...5), .lean: pause(-2...2)], seconds: pause(0.9...2.2), watches: true)
            }
        case .sit:
            return [Beat(pose: [.hip: 120, .lookY: -0.8], seconds: 0.35)] + (0..<Int(pause(4...8))).map { _ in
                Beat(pose: Self.seated.with([.lookX: pause(-0.9...0.9), .lookY: pause(-0.3...0.7), .roll: pause(-6...6), .upper: dice.chance(0.2) ? 0.45 : 0]), seconds: pause(0.9...2.4), watches: true)
            }
        case .stretch:
            let up: Pose = [.leftX: 235, .leftY: 190, .rightX: 235, .rightY: 190, .yawn: 1, .roll: pause(-6...6), .nod: -8, .squash: -0.05, .hip: 152]
            return [Beat(pose: [.upper: 0.5, .squash: 0.08, .hip: 122, .yawn: 0.25, .leftX: 80, .leftY: -70, .rightX: 80, .rightY: -70], seconds: 0.45, left: .fist, right: .fist, mouth: .yawn),
                    Beat(pose: up, seconds: pause(1.3...1.9), left: .wave, right: .wave, mouth: .yawn, eyes: .squint),
                    Beat(pose: [.upper: 0.55, .lookY: -0.2], seconds: pause(0.5...0.9)), Beat(seconds: 0.4)]
        case .scratch:
            // In steps: as one expression, Swift 6.3 gives up on it.
            let reach = Beat(pose: [.lookX: 0.6, .lookY: 0.6, .roll: -6, .rightX: 190, .rightY: 250], seconds: 0.4, right: .wave)
            let strokes = (0..<Int(pause(4...7))).map { i -> Beat in
                let even = i % 2 == 0
                return Beat(pose: [.lookX: 0.6, .lookY: 0.6, .roll: even ? -6 : -4, .rightX: even ? 172 : 200, .rightY: even ? 272 : 250], seconds: 0.13, right: .wave)
            }
            return [reach] + strokes + [Beat(seconds: 0.5)]
        case .think:
            let chin: Pose = [.rightX: 34, .rightY: 38, .leftX: 10, .leftY: -70, .roll: pause(3...8)]
            return [Beat(pose: chin.with([.lookX: 0.5, .lookY: 0.8]), seconds: pause(1...1.8), right: .fist, mark: .question), Beat(pose: chin.with([.lookX: -0.5, .lookY: 0.7, .roll: -4]), seconds: pause(0.8...1.5), right: .fist, mark: .question)]
                + (dice.chance(0.5) ? [Beat(pose: [.rightX: 150, .rightY: 190, .lookY: 0.4, .hip: 152, .pupil: 1.15], seconds: 1.1, right: .point, mouth: .grin, mark: .bulb)] : [Beat(pose: [.leftX: 104, .leftY: -24, .rightX: 104, .rightY: -24, .roll: -6, .upper: 0.25], seconds: 0.9, left: .palm, right: .palm)])
        case .listen:
            return [Beat(pose: [.rightX: 222, .rightY: 130, .roll: 9, .lookX: 0.5, .lookY: 0.1, .pupil: 1.1], seconds: pause(1.6...2.6), right: .palm), Beat(seconds: 0.3)]
        case .hello:
            return [Beat(pose: [.hip: 124, .squash: 0.06], seconds: 0.16)] + (0..<Int(pause(4...7))).map { i in
                Beat(pose: [.rightX: i % 2 == 0 ? 195 : 235, .rightY: i % 2 == 0 ? 208 : 160, .roll: -8, .lookX: 0], seconds: i == 0 ? 0.42 : 0.2, right: .wave, mouth: .grin)
            } + [Beat(seconds: 0.4)]
        case .needsYou:
            // Waves both arms, then points up at the notch, where the question is.
            return (0..<Int(pause(5...8))).map { i in
                let a: CGFloat = i % 2 == 0 ? 1 : 0
                return Beat(pose: [.leftX: 215 + 25 * a, .leftY: 215 - 40 * a, .rightX: 240 - 25 * a, .rightY: 175 + 40 * a, .hip: i % 2 == 0 ? 128 : 166, .lookX: 0, .pupil: 1.12], seconds: 0.22, left: .wave, right: .wave, mouth: .open, mark: .exclaim)
            } + [Beat(pose: [.rightX: 205, .rightY: 240, .roll: -5, .lookX: 0.2, .lookY: 0.9, .talk: 1], seconds: pause(1.2...1.8), right: .point)]
        case .impatient:
            return [Beat(pose: [.leftX: 6, .leftY: -72, .rightX: 6, .rightY: -72, .upper: 0.42, .lookX: 0], seconds: 0.4, left: .fist, right: .fist)] + (0..<Int(pause(8...14))).map { i in
                Beat(pose: [.leftX: 6, .leftY: -72, .rightX: 6, .rightY: -72, .upper: 0.42, .lookX: i > 5 ? 0.5 : 0, .lookY: i > 5 ? 0.7 : 0, .tap: i % 2 == 0 ? 1 : 0], seconds: 0.17, left: .fist, right: .fist)
            }
        case .cheer:
            return (0..<Int(pause(2...4))).flatMap { _ in [
                Beat(pose: [.hip: 104, .squash: 0.14, .leftX: 70, .leftY: -90, .rightX: 70, .rightY: -90], seconds: 0.17, left: .fist, right: .fist, mouth: .open, eyes: .squint),
                Beat(pose: [.hip: 235, .squash: -0.06, .leftX: 225, .leftY: 235, .rightX: 225, .rightY: 235], seconds: 0.3, left: .fist, right: .fist, mouth: .open, eyes: .squint),
            ] } + [Beat(pose: [.hip: 130, .squash: 0.08, .leftX: 225, .leftY: 200, .rightX: 225, .rightY: 200], seconds: 0.2, left: .fist, right: .fist, mouth: .grin), Beat(pose: [.leftX: 200, .leftY: 180, .rightX: 200, .rightY: 180], seconds: 0.7, left: .fist, right: .fist, mouth: .grin, eyes: .happy)]
        case .shock:
            return (0..<10).map { i in
                Beat(pose: [.leftX: 118, .leftY: 60, .rightX: 118, .rightY: 60, .pupil: 0.5, .lookX: 0, .hip: 156, .squash: -0.05, .lean: i % 2 == 0 ? 1.5 : -1.5, .roll: i % 2 == 0 ? 2 : -2], seconds: i == 0 ? 0.35 : 0.1, left: .wave, right: .wave, mouth: .open)
            } + [Beat(pose: [.upper: 0.5, .hip: 126, .nod: 8, .lookY: -0.5, .squash: 0.06], seconds: pause(1.2...2)), Beat(seconds: 0.3)]
        case .giggle:
            return (0..<Int(pause(6...11))).map { i in
                Beat(pose: [.leftX: -10, .leftY: -62, .rightX: -10, .rightY: -62, .hip: i % 2 == 0 ? 134 : 150, .roll: i % 2 == 0 ? 6 : 2, .nod: -4], seconds: i == 0 ? 0.25 : 0.12, mouth: .open, eyes: .squint)
            } + [Beat(seconds: 0.4)]
        case .dance:
            // Eight moves from a small set, in an order of its own.
            return (0..<8).flatMap { i -> [Beat] in
                let side: CGFloat = i % 2 == 0 ? 1 : -1, move = Int(pause(0...2.99)), low: Pose = [.hip: 122, .squash: 0.05, .roll: 8 * side, .lean: 3 * side]
                let arms: Pose = switch move {
                case 0: side > 0 ? [.rightX: 190, .rightY: 60, .leftX: 60, .leftY: -60] : [.leftX: 190, .leftY: 60, .rightX: 60, .rightY: -60]
                case 1: [.leftX: 110, .leftY: 10 + 30 * side, .rightX: 110, .rightY: 10 - 30 * side]
                default: [.leftX: 215, .leftY: 170 + 30 * side, .rightX: 215, .rightY: 170 - 30 * side]
                }
                let hand: CreatureHand = [.point, .fist, .wave][move], up: Pose = [.hip: 152, .roll: 4 * side]
                return [Beat(pose: low.with(arms), seconds: 0.26, left: hand, right: hand, mouth: .grin, eyes: .happy), Beat(pose: up.with(arms), seconds: 0.22, left: hand, right: hand, mouth: .grin, eyes: .happy)]
            }
        case .work:
            return [Beat(pose: [.hip: 118, .lookY: -0.8], seconds: 0.3)] + (0..<Int(pause(10...22))).map { i in
                // Mostly typing; now and then it stops and looks up.
                dice.chance(0.16) ? Beat(pose: Self.typing.with([.lookX: pause(-0.6...0.6), .lookY: 0.6, .nod: -4, .roll: pause(-6...6)]), seconds: pause(0.8...1.6), prop: .laptop)
                    : Beat(pose: Self.typing.with([.lookX: pause(0.2...0.6), .lookY: -0.75, .leftY: i % 2 == 0 ? -94 : -101, .upper: 0.12]), seconds: pause(0.3...0.9), prop: .laptop)
            }
        case .read:
            return [Beat(pose: [.hip: 118, .lookY: -0.8], seconds: 0.3)] + (0..<Int(pause(3...7))).flatMap { _ -> [Beat] in
                let lids = pause(0.1...0.35), page = (0..<3).map { i in Beat(pose: Self.reading.with([.lookX: -0.1 + 0.3 * CGFloat(i), .lookY: -0.8, .upper: lids]), seconds: pause(0.7...1.3), prop: .book) }
                return page + (dice.chance(0.3) ? [Beat(pose: Self.reading.with([.lookX: pause(-0.5...0.5), .lookY: 0.5, .roll: 6, .nod: -5]), seconds: pause(0.8...1.5), prop: .book)] : [])
            }
        case .sleep:
            let nap = Self.seated.with([.leftX: -6, .leftY: -96, .rightX: -6, .rightY: -96, .upper: 1, .lower: 1])
            return [Beat(pose: Self.seated.with([.upper: 0.5]), seconds: 1), Beat(pose: Self.seated.with([.upper: 0.5, .yawn: 0.8, .nod: -6]), seconds: 1.1, mouth: .yawn)]
                + (0..<10).map { i in Beat(pose: nap.with([.nod: i % 2 == 0 ? 12 : 8, .roll: 7, .squash: i % 2 == 0 ? 0.03 : -0.01]), seconds: 2) }
        case .talk:
            return (0..<5).map { _ in
                let side = dice.chance(0.5), look: Pose = [.talk: 1, .lookX: pause(-0.3...0.3), .lookY: pause(-0.1...0.3), .roll: pause(-7...7), .nod: pause(-4...6)]
                switch Int(pause(0...2.99)) {
                case 0: return Beat(pose: look.with([.leftX: 104, .leftY: -24, .rightX: 104, .rightY: -24]), seconds: pause(0.7...1.3), left: .palm, right: .palm)
                case 1: return Beat(pose: look.with(side ? [.rightX: 120, .rightY: 40] : [.leftX: 120, .leftY: 40]), seconds: pause(0.6...1.1), left: side ? .rest : .point, right: side ? .point : .rest)
                default: return Beat(pose: look, seconds: pause(0.5...1))
                }
            }
        case .music:
            // Eyes shut in bliss, head going with the song, notes over it (the owner found headphones did not suit him).
            let base = Self.crossed.with([.leftX: 36, .leftY: -98, .rightX: 36, .rightY: -98])
            return [Beat(pose: [.hip: 118, .lookY: -0.8], seconds: 0.3)] + (0..<Int(pause(14...24))).map { i in
                let side: CGFloat = i % 2 == 0 ? 1 : -1, peek = dice.chance(0.08)
                // Closed happy arcs, not a lowered lid: a lid over open eyes read as a glare.
                return Beat(pose: base.with([.roll: 7 * side, .nod: i % 2 == 0 ? 5 : -1, .lean: 1.5 * side]),
                            seconds: pause(0.42...0.5), mouth: .smile, eyes: peek ? .open : .happy, mark: .notes)
            }
        case .lounge:
            // Sunk into the bean bag, doing nothing at all: slow breaths, a look round, eyes shut now and then.
            let sunk = Self.inBag.with([.leftX: 96, .leftY: -96, .rightX: 96, .rightY: -96, .roll: -5])
            return [Beat(pose: [.hip: 118, .lookY: -0.8], seconds: 0.3, beanbag: true)] + (0..<Int(pause(5...9))).map { _ in
                // Content shut-eyed arcs some of the time; a half-lowered lid read as annoyed.
                let content = dice.chance(0.4)
                return Beat(pose: sunk.with([.upper: content ? 0 : 0.1, .lookX: pause(-0.7...0.7), .lookY: pause(-0.1...0.5), .roll: -pause(2...8), .squash: pause(0...0.03)]),
                            seconds: pause(1.4...3), eyes: content ? .happy : .open, beanbag: true, watches: true)
            }
        case .coffee:
            let hold = Self.crossed.with([.leftX: -6, .leftY: -52, .rightX: -6, .rightY: -52])
            return [Beat(pose: [.hip: 118, .lookY: -0.8], seconds: 0.3)] + (0..<Int(pause(3...6))).flatMap { _ -> [Beat] in [
                Beat(pose: hold.with([.lookX: pause(-0.7...0.7), .lookY: pause(0...0.6), .roll: pause(-5...5)]), seconds: pause(1.4...3), prop: .mug, watches: true),
                Beat(pose: hold.with([.lookY: -0.7, .nod: 4, .upper: 0.3]), seconds: pause(0.5...0.9), prop: .mug),
                Beat(pose: Self.crossed.with([.leftX: -8, .leftY: 84, .rightX: -8, .rightY: 84, .nod: -5, .upper: 0.8, .lower: 0.2]), seconds: pause(0.9...1.3), prop: .mug),
                Beat(pose: hold.with([.upper: 0.25, .roll: pause(-4...4)]), seconds: pause(0.7...1.1), mouth: .grin, eyes: .happy, prop: .mug),
            ] }
        case .cool:
            // Leaning back, one hand behind its head.
            let back = Self.seated.with([.leftX: 92, .leftY: -118, .rightX: 96, .rightY: 338, .roll: -9, .lean: -3])
            return [Beat(pose: [.hip: 120, .lookY: -0.8], seconds: 0.35)] + (0..<Int(pause(5...9))).map { i in
                Beat(pose: back.with([.nod: pause(-4...3), .roll: -9 + pause(-3...3), .tap: dice.chance(0.3) ? 1 : 0]), seconds: pause(1.2...2.6), right: .fist, mouth: i % 3 == 2 ? .grin : .smile, wear: .sunglasses, mark: i < 2 ? .sparkle : nil)
            }
        case .proud:
            // Hands on its hips, chin up.
            let hips: Pose = [.leftX: 34, .leftY: -84, .rightX: 34, .rightY: -84, .nod: -7, .upper: 0.72, .lower: 0.1, .hip: 152]
            return [Beat(pose: [.hip: 128, .squash: 0.06], seconds: 0.2, wear: .crown)] + (0..<Int(pause(4...7))).map { i in
                Beat(pose: hips.with([.roll: i % 2 == 0 ? 5 : -4, .lean: i % 2 == 0 ? 1.5 : -1.5, .upper: i == 2 ? 0.3 : 0.72]), seconds: pause(0.8...1.5), left: .fist, right: .fist, mouth: .grin, wear: .crown, mark: .sparkle)
            } + [Beat(seconds: 0.5)]
        case .grumpy:
            let folded: Pose = [.leftX: -64, .leftY: -44, .rightX: -70, .rightY: -36, .upper: 0.5, .lower: 0.3, .nod: 3]
            return (0..<Int(pause(6...10))).map { i in
                Beat(pose: folded.with([.lookX: i % 3 == 0 ? 0.7 : 0.4, .lookY: 0.1, .roll: i % 2 == 0 ? -3 : -5, .tap: i % 2 == 0 ? 1 : 0]), seconds: pause(0.3...0.7), left: .fist, right: .fist, mark: .scribble)
            } + [Beat(pose: [.upper: 0.4, .squash: 0.05, .hip: 132], seconds: 0.6), Beat(seconds: 0.4)]
        case .love:
            let hug = Self.crossed.with([.leftX: 20, .leftY: -34, .rightX: 20, .rightY: -34])
            return [Beat(pose: [.hip: 118, .lookY: -0.8], seconds: 0.3)] + (0..<Int(pause(5...9))).map { i in
                Beat(pose: hug.with([.roll: i % 2 == 0 ? 8 : -6, .lean: i % 2 == 0 ? 2 : -2, .nod: 3, .squash: 0.03]), seconds: pause(0.7...1.2), mouth: .smile, eyes: .happy, prop: .heart, mark: .hearts)
            }
        case .cozy:
            // Hugging its pillow: a shiver first, then it settles.
            let hug = Self.seated.with([.leftX: 54, .leftY: -50, .rightX: 54, .rightY: -50])
            return [Beat(pose: [.hip: 120, .lookY: -0.8], seconds: 0.35)] + (0..<8).map { i in
                Beat(pose: hug.with([.lean: i % 2 == 0 ? 1.6 : -1.6, .roll: i % 2 == 0 ? 2 : -2, .pupil: 0.72, .lookX: 0.2]), seconds: 0.1, prop: .pillow)
            } + (0..<Int(pause(5...9))).map { _ in
                Beat(pose: hug.with([.lookX: pause(-0.8...0.8), .lookY: pause(-0.2...0.6), .roll: pause(-6...6), .nod: 4, .upper: dice.chance(0.3) ? 0.4 : 0]), seconds: pause(1...2.4), prop: .pillow, watches: true)
            }
        case .movie:
            // Popcorn in its lap. It watches, takes a piece, eats, and now and then the film gets it.
            let lap = Self.crossed.with([.leftX: 44, .leftY: -74, .rightX: 30, .rightY: -84])
            func watch(_ seconds: CGFloat) -> Beat { Beat(pose: lap.with([.lookX: pause(-0.15...0.25), .lookY: pause(0.1...0.35), .roll: pause(-4...4), .pupil: 1.08]), seconds: seconds, prop: .popcorn) }
            var out = [Beat(pose: [.hip: 118, .lookY: -0.8], seconds: 0.3), watch(pause(1...1.8))]
            for _ in 0..<Int(pause(5...8)) {
                out += [Beat(pose: lap.with([.rightX: -150, .rightY: -30, .lookX: -0.5, .lookY: -0.7, .nod: 4]), seconds: 0.42, right: .fist, prop: .popcorn),
                        Beat(pose: lap.with([.rightX: -44, .rightY: 146, .lookY: 0.25, .nod: -2]), seconds: 0.36, right: .fist, mouth: .open, prop: .popcorn, bite: true)]
                out += (0..<Int(pause(4...6))).map { i in Beat(pose: lap.with([.lookY: 0.25, .squash: i % 2 == 0 ? 0.035 : 0, .nod: i % 2 == 0 ? 2 : 0]), seconds: 0.17, mouth: i % 2 == 0 ? .grin : .smile, prop: .popcorn) }
                switch Int(pause(0...4.99)) {
                case 0: // a fright
                    out += [Beat(pose: lap.with([.pupil: 0.55, .hip: 70, .squash: -0.05, .leftX: 90, .leftY: 30, .rightX: 90, .rightY: 30, .lookY: 0.3]), seconds: pause(0.9...1.4), left: .wave, right: .wave, mouth: .open, prop: .popcorn, mark: .exclaim)]
                case 1: // a funny bit
                    out += (0..<6).map { i in Beat(pose: lap.with([.hip: i % 2 == 0 ? 58 : 68, .roll: i % 2 == 0 ? 6 : 2, .nod: -4]), seconds: 0.13, mouth: .open, eyes: .squint, prop: .popcorn) }
                default: break
                }
                out.append(watch(pause(1.6...4)))
            }
            return out
        case .walk: return [Beat(pose: [.stride: 1], seconds: 1)]
        case .point: return [Beat(seconds: 0.5)]
        case .nod:
            // Yes, that worked: two quick nods and a small fist.
            return [Beat(pose: [.nod: 13, .upper: 0.15], seconds: 0.17, mouth: .grin, eyes: .happy), Beat(pose: [.nod: -4], seconds: 0.15, mouth: .grin, eyes: .happy),
                    Beat(pose: [.nod: 12, .upper: 0.15], seconds: 0.17, mouth: .grin, eyes: .happy),
                    Beat(pose: [.nod: -2, .leftX: 150, .leftY: 40, .hip: 154, .roll: -4], seconds: pause(1.0...1.3), left: .fist, mouth: .grin, eyes: .happy, mark: .sparkle),
                    Beat(seconds: 0.3)]
        case .shrug:
            // Nothing changed: palms up, head to one side, a question over it.
            return [Beat(pose: [.leftX: 122, .leftY: -6, .rightX: 122, .rightY: -6, .hip: 158, .roll: -8, .upper: 0.32, .nod: -3, .squash: -0.03], seconds: pause(1.4...1.8), left: .palm, right: .palm, mark: .question),
                    Beat(pose: [.upper: 0.3, .lookY: -0.3, .roll: -3], seconds: 0.6)]
        case .hang: return [Beat(pose: Self.hanging.with([.lean: 4, .roll: 4, .lookX: -0.5]), seconds: 0.8, left: .fist, right: .fist), Beat(pose: Self.hanging.with([.lean: -4, .roll: -4, .lookX: 0.5]), seconds: 0.8, left: .fist, right: .fist)]
        case .drop: return [Beat(pose: Self.hanging.with([.lookY: -0.9]), seconds: 0.35, left: .fist, right: .fist), Beat(pose: [.hip: 100, .squash: 0.14, .leftX: 120, .leftY: -10, .rightX: 120, .rightY: -10], seconds: 0.2, left: .wave, right: .wave), Beat(seconds: 0.5)]
        case .climb: return [Beat(pose: [.hip: 108, .squash: 0.1, .lookY: 0.9], seconds: 0.3), Beat(pose: Self.hanging, seconds: 0.5, left: .fist, right: .fist)]
        case .held: return (0..<6).map { i in Beat(pose: Self.dangling.with([.lookX: i % 2 == 0 ? 0.6 : -0.6, .lookY: 0.7, .leftX: 80, .leftY: i % 2 == 0 ? -80 : -30, .rightX: 80, .rightY: i % 2 == 0 ? -30 : -80, .squash: -0.05]), seconds: 0.4, left: .wave, right: .wave, mouth: .open) }
        case .land: return [Beat(pose: [.hip: 84, .squash: 0.2, .leftX: 130, .leftY: -40, .rightX: 130, .rightY: -40, .upper: 0.7], seconds: 0.2, left: .wave, right: .wave), Beat(pose: [.roll: 9, .upper: 0.35], seconds: 0.35), Beat(pose: [.roll: -7], seconds: 0.35), Beat(seconds: 0.3)]
        case .fly: return (0..<4).map { i in Beat(pose: Self.flying.with([.lookX: pause(-0.8...0.8), .lookY: pause(-0.5...0.7), .lean: i % 2 == 0 ? 3 : -3, .roll: i % 2 == 0 ? 3 : -3]), seconds: pause(0.9...1.4), right: .fist, mouth: .grin, prop: .balloon) }
        }
    }
}

extension [Joint: CGFloat] {
    func with(_ other: Pose) -> Pose { merging(other) { $1 } }
}
