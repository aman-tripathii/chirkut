import CoreGraphics

/// Everything about the character that can move. Lengths are pixels of the owner's drawing
/// (design/character/puppet), where it stands 926 tall; angles are degrees.
enum Joint: Int, CaseIterable, Sendable {
    case turn          // -1 faces left, 0 you, 1 right
    case lookX, lookY  // -1...1
    case upper, lower  // eyelids, 0 open, 1 shut
    case pupil, nod, roll, lean
    case hip           // height of the hips over the floor line
    case stride, sit, cross, dangle, tap
    case talk, yawn, squash, hold
    case wear, mark, seat // how far what it wears, the mark over its head and its seat have appeared, 0 to 1
    case leftX, leftY, rightX, rightY // hands, from their shoulder; x points away from the body
}

typealias Pose = [Joint: CGFloat]

enum CreatureHand: String, CaseIterable, Sendable { case rest, wave, point, palm, fist }
enum CreatureEyes: String, Sendable { case open, happy, squint }
enum CreatureMouth: String, CaseIterable, Sendable { case smile, grin, open, yawn }
enum CreatureProp: String, CaseIterable, Sendable { case book, laptop, balloon, mug, popcorn, pillow, heart }
/// On its head or face.
enum CreatureWear: String, CaseIterable, Sendable { case headphones, sunglasses, crown }
/// The small drawn mark over its head, as on the owner's sticker boards.
enum CreatureMark: String, CaseIterable, Sendable { case notes, question, exclaim, scribble, sparkle, hearts, bulb }

/// One moment of an activity: where everything should go, and for how long. Joints it does not
/// name go back to rest, so any beat can follow any other.
struct Beat: Sendable {
    var pose: Pose = [:]
    var seconds: CGFloat
    var left = CreatureHand.rest, right = CreatureHand.rest
    var mouth = CreatureMouth.smile, eyes = CreatureEyes.open
    var prop: CreatureProp?
    var wear: CreatureWear?
    var mark: CreatureMark?
    /// It sits in its bean bag.
    var beanbag = false
    /// A piece of popcorn is in its right hand, on the way to its mouth.
    var bite = false
    /// It may follow the pointer with its eyes.
    var watches = false
}

/// The character's body: springs pull every joint to where the current beat wants it. Nothing is
/// recorded, so no two performances are the same.
struct CreatureBody: Sendable {
    static let height: CGFloat = 926
    /// Ground covered a second at a walk, and by one step of each leg.
    static let walkSpeed: CGFloat = 430, stride: CGFloat = 392

    static let rest: Pose = [.hip: 146, .lookX: 0.1, .pupil: 1, .leftX: 42, .leftY: -114, .rightX: 42, .rightY: -114]
    private static let speed: Pose = [
        .turn: 11, .lookX: 26, .lookY: 26, .upper: 30, .lower: 30, .pupil: 14, .nod: 12, .roll: 9, .hip: 13, .sit: 9, .cross: 9, .dangle: 12, .tap: 22,
        .talk: 25, .yawn: 9, .squash: 16, .hold: 12, .wear: 10, .mark: 9, .seat: 9, .leftX: 13, .leftY: 13, .rightX: 13, .rightY: 13,
    ]
    /// These arrive without overshooting.
    private static let firm: Set<Joint> = [.lookX, .lookY, .upper, .lower, .stride, .sit, .cross, .dangle, .talk, .yawn, .hold, .wear, .seat]

    private(set) var value: [CGFloat]
    private var velocity: [CGFloat], goal: [CGFloat]
    private(set) var beat = Beat(seconds: 0)
    /// What it holds, kept while it is being put away.
    private(set) var prop: CreatureProp?
    private(set) var wear: CreatureWear?
    private(set) var mark: CreatureMark?
    private(set) var time: CGFloat
    private(set) var phase: CGFloat = 0
    /// How far the heavy head is behind the hips, and how far the scribble on top has swung.
    private(set) var lag: CGFloat = 0, lagSpeed: CGFloat = 0, tuft: CGFloat = 0
    private var tuftSpeed: CGFloat = 0
    /// Counts down to the next blink; the eyes are shut while it is below zero.
    private(set) var blink: CGFloat = 1.6
    static let blinkLength: CGFloat = 0.13

    init(time: CGFloat = 0) {
        self.time = time
        value = Joint.allCases.map { Self.rest[$0] ?? 0 }
        goal = value
        velocity = value.map { _ in 0 }
    }

    subscript(joint: Joint) -> CGFloat { value[joint.rawValue] }

    mutating func play(_ beat: Beat) {
        self.beat = beat
        for joint in Joint.allCases { goal[joint.rawValue] = beat.pose[joint] ?? Self.rest[joint] ?? 0 }
        if let prop = beat.prop, self.prop == nil { self.prop = prop }
        // A different thing is put away first: the old one shrinks, then the new one appears.
        goal[Joint.hold.rawValue] = beat.prop == nil || beat.prop != prop ? 0 : 1
        if let wear = beat.wear, self.wear == nil { self.wear = wear }
        goal[Joint.wear.rawValue] = beat.wear == nil || beat.wear != wear ? 0 : 1
        if let mark = beat.mark, self.mark == nil { self.mark = mark }
        goal[Joint.mark.rawValue] = beat.mark == nil || beat.mark != mark ? 0 : 1
        goal[Joint.seat.rawValue] = beat.beanbag ? 1 : 0
    }

    mutating func look(_ x: CGFloat, _ y: CGFloat) {
        goal[Joint.lookX.rawValue] = x
        goal[Joint.lookY.rawValue] = y
    }

    /// `speed`: how fast it moves over the screen, in drawing pixels; `nextBlink` in seconds.
    mutating func step(_ dt: CGFloat, speed: CGFloat = 0, nextBlink: CGFloat = 3) {
        // Small steps keep the stiff springs steady when the app was busy.
        let count = max(1, Int((dt * 96).rounded(.up)))
        for _ in 0..<count { advance(dt / CGFloat(count), speed) }
        if blink < -Self.blinkLength { blink = nextBlink }
        // Put away: gone, or swapped for what the beat wants now.
        if prop != beat.prop, self[.hold] < 0.03 { prop = beat.prop; goal[Joint.hold.rawValue] = prop == nil ? 0 : 1 }
        if wear != beat.wear, self[.wear] < 0.03 { wear = beat.wear; goal[Joint.wear.rawValue] = wear == nil ? 0 : 1 }
        if mark != beat.mark, self[.mark] < 0.03 { mark = beat.mark; goal[Joint.mark.rawValue] = mark == nil ? 0 : 1 }
    }

    private mutating func advance(_ dt: CGFloat, _ speed: CGFloat) {
        time += dt
        blink -= dt
        for joint in Joint.allCases {
            let i = joint.rawValue, w = Self.speed[joint] ?? 10, damping: CGFloat = Self.firm.contains(joint) ? 1 : 0.62
            velocity[i] += (w * w * (goal[i] - value[i]) - 2 * damping * w * velocity[i]) * dt
            value[i] += velocity[i] * dt
        }
        let stride = self[.stride]
        if stride > 0.05 { phase += abs(speed) / Self.stride * dt }
        lagSpeed += (-150 * lag - 13 * lagSpeed + 0.55 * velocity[Joint.hip.rawValue] + 66 * cos(4 * .pi * phase) * stride) * dt
        lag += lagSpeed * dt
        tuftSpeed += (-70 * tuft - 4.2 * tuftSpeed - velocity[Joint.turn.rawValue] * 2.6 - velocity[Joint.roll.rawValue] * 0.12
            - lagSpeed * 0.05 - speed * 0.007 + Self.wobble(time * 1.4, 8) * 2) * dt
        tuft += tuftSpeed * dt
    }

    /// Slow wandering between -1 and 1 that does not visibly repeat.
    static func wobble(_ t: CGFloat, _ k: CGFloat) -> CGFloat {
        (sin(t * 1.31 + k * 5.1) + sin(t * 2.17 + k * 9.7) * 0.6 + sin(t * 0.53 + k * 2.3)) / 2.6
    }
}
