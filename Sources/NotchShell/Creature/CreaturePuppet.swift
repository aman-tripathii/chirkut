import AppKit
import SpriteKit

/// Draws a `CreatureBody` with the owner's own artwork, cut into parts (design/character/puppet)
/// and bent live. Units are pixels of the drawing; the origin is the floor under its body.
@MainActor
final class CreaturePuppet: SKNode {
    /// What the window must hold around it.
    static let canvas = CGSize(width: 880, height: 1290)
    static let floor: CGFloat = 50

    @MainActor private struct Limb {
        let side = SKNode(), strip: SKSpriteNode, tip: SKSpriteNode
    }

    @MainActor private struct Eye {
        let sprite: SKSpriteNode, home: CGPoint, angle: CGFloat, reach: CGSize, inward: CGFloat
        let look = SKUniform(name: "u_look", vectorFloat2: .zero), upper = SKUniform(name: "u_upper", vectorFloat2: .zero)
        let lower = SKUniform(name: "u_lower", vectorFloat2: .zero), size = SKUniform(name: "u_pupil", float: 1), black: SKUniform
    }

    /// Where the wrist is in each hand's picture (0 to 1, y up), and the way its forearm points.
    private static let grip: [CreatureHand: (wrist: CGPoint, angle: CGFloat)] = [
        .rest: (CGPoint(x: 0.53, y: 0.95), -64), .wave: (CGPoint(x: 0.35, y: 0.07), 58), .point: (CGPoint(x: 0.04, y: 0.10), 30),
        .palm: (CGPoint(x: 0.04, y: 0.40), 18), .fist: (CGPoint(x: 0.46, y: 0.04), 82),
    ]
    /// Parts taken from clips are smaller than the drawing by these factors.
    private static let clipScale: CGFloat = 1.51, keyScale: CGFloat = 1.366

    private let parts: [String: SKTexture]
    /// How loud Chirkut's voice is now; nil when there is no voice to follow.
    @MainActor static var voiceLevel: () -> Float? = { nil }

    private let trunk: SKSpriteNode, head = SKNode(), fur: SKSpriteNode, tuft: SKSpriteNode, mouth: SKSpriteNode, prop = SKSpriteNode()
    private let wear = SKSpriteNode(), mark = SKSpriteNode(), seat = SKSpriteNode(), bite = SKSpriteNode()
    /// Where the hands are now (left, right), for what they hold.
    private var wrists = [CGPoint.zero, CGPoint.zero]
    /// How wide each added drawing is on the character, in pixels of the artwork.
    private static let widths: [String: CGFloat] = [
        "prop_mug": 150, "prop_popcorn": 200, "prop_pillow": 310, "prop_heart": 240, "prop_kernel": 44,
        "wear_headphones": 650, "wear_sunglasses": 690, "wear_crown": 200, "seat_beanbag": 720,
        "mark_notes": 170, "mark_question": 110, "mark_exclaim": 130, "mark_scribble": 160, "mark_sparkle": 150, "mark_hearts": 150, "mark_bulb": 150,
    ]
    private let arms: [Limb], legs: [Limb]
    private var eyes: [Eye] = []

    /// Nil when the artwork is not in the bundle (a bare debug build).
    init?(folder: URL) {
        var names = ["body", "head", "tuft", "fur", "limb", "shoe", "eye0", "eye1", "pupil", "eyes_happy0", "eyes_happy1", "eyes_squint0", "eyes_squint1"]
        names += CreatureHand.allCases.map { "hand_\($0.rawValue)" } + CreatureMouth.allCases.map { "mouth_\($0.rawValue)" } + CreatureProp.allCases.map { "prop_\($0.rawValue)" }
        names += CreatureWear.allCases.map { "wear_\($0.rawValue)" } + CreatureMark.allCases.map { "mark_\($0.rawValue)" } + ["seat_beanbag", "prop_kernel"]
        var parts: [String: SKTexture] = [:]
        for name in names {
            guard let image = NSImage(contentsOf: folder.appendingPathComponent("\(name).png")) else { return nil }
            parts[name] = SKTexture(image: image)
            // Drawn about ten times smaller than the artwork, so it needs the smaller copies.
            parts[name]?.usesMipmaps = true
        }
        self.parts = parts
        func sprite(_ name: String) -> SKSpriteNode { SKSpriteNode(texture: parts[name]) }
        trunk = sprite("body"); fur = sprite("head"); tuft = sprite("tuft"); mouth = sprite("mouth_smile")
        arms = (0..<2).map { _ in Limb(strip: sprite("limb"), tip: sprite("hand_rest")) }
        legs = (0..<2).map { _ in Limb(strip: sprite("limb"), tip: sprite("shoe")) }
        super.init()

        for limb in arms + legs {
            limb.strip.anchorPoint = .zero
            limb.strip.size = CGSize(width: 100, height: 100)
            limb.strip.subdivisionLevels = 1
            limb.tip.zPosition = 0.5
            limb.side.zPosition = 1
            limb.side.addChild(limb.strip)
            limb.side.addChild(limb.tip)
            addChild(limb.side)
        }
        for leg in legs { leg.tip.anchorPoint = CGPoint(x: 0.12, y: 0.72) }
        trunk.anchorPoint = CGPoint(x: 0.5, y: 0)
        trunk.zPosition = 5
        addChild(trunk)
        head.zPosition = 10
        addChild(head)
        fur.anchorPoint = .zero
        fur.position = CGPoint(x: -340, y: -40)
        fur.subdivisionLevels = 1
        head.addChild(fur)
        tuft.anchorPoint = CGPoint(x: 0.335, y: 0.05)
        tuft.position = CGPoint(x: -76, y: 393)
        tuft.subdivisionLevels = 1
        tuft.zPosition = 1
        head.addChild(tuft)
        for (i, (home, angle, reach, inward)) in [(CGPoint(x: -72, y: 205), CGFloat(-0.26), CGSize(width: 72, height: 74), CGFloat(30)),
                                                  (CGPoint(x: 153, y: 245), 0.50, CGSize(width: 60, height: 66), -34)].enumerated() {
            let eye = Eye(sprite: sprite("eye\(i)"), home: home, angle: angle, reach: reach, inward: inward, black: SKUniform(name: "u_black", texture: parts["pupil"]))
            eye.sprite.shader = SKShader(source: Self.eyeShader, uniforms: [eye.look, eye.upper, eye.lower, eye.size, eye.black, SKUniform(name: "u_fur", texture: parts["fur"])])
            eye.sprite.zPosition = 3 + CGFloat(i)
            head.addChild(eye.sprite)
            eyes.append(eye)
        }
        mouth.zPosition = 2.5
        head.addChild(mouth)
        prop.isHidden = true
        addChild(prop)
        wear.isHidden = true
        head.addChild(wear)
        mark.isHidden = true
        mark.zPosition = 40
        addChild(mark)
        seat.isHidden = true
        seat.anchorPoint = CGPoint(x: 0.5, y: 0)
        seat.zPosition = -2
        addChild(seat)
        bite.isHidden = true
        bite.zPosition = 0.6
        arms[1].side.addChild(bite)
    }

    /// Gives `sprite` this drawing at its width on the character.
    private func show(_ name: String, on sprite: SKSpriteNode) -> Bool {
        guard let picture = parts[name], let width = Self.widths[name] else { return false }
        sprite.texture = picture
        sprite.setScale(1)
        sprite.size = CGSize(width: width, height: width * picture.size().height / max(picture.size().width, 1))
        return true
    }

    required init?(coder: NSCoder) { nil }

    /// A scene of `pixels` with a thin cream line round everything, so the black character shows
    /// on dark wallpapers. No larger than needed: the outline effect keeps buffers of its size.
    func stage(_ pixels: CGSize) -> SKScene {
        removeFromParent()
        let scene = SKScene(size: pixels), scale = pixels.width / Self.canvas.width
        scene.backgroundColor = .clear
        setScale(scale)
        position = CGPoint(x: pixels.width / 2, y: Self.floor * scale)
        scene.addChild(self)
        scene.shader = SKShader(source: Self.rimShader, uniforms: [SKUniform(name: "u_step", vectorFloat2: vector_float2(Float(9 / Self.canvas.width), Float(9 / Self.canvas.height)))])
        scene.shouldEnableEffects = true
        return scene
    }

    // MARK: One frame

    func draw(_ body: CreatureBody) {
        let t = body.time, stride = clamp(body[.stride]), turn = clamp(body[.turn], -1.15, 1.15), breath = sin(t * 2.4), squash = body[.squash]
        let gait = 2 * .pi * body.phase, way: CGFloat = turn < 0 ? -1 : 1
        let hip = CGPoint(x: body[.lean] * 0.6, y: body[.hip] + 1.5 * breath - 13 * stride * abs(cos(gait)) + 5 * stride)

        trunk.position = CGPoint(x: hip.x, y: hip.y - 10)
        trunk.zRotation = radians(body[.lean])
        trunk.xScale = (1 - 0.10 * abs(turn)) * (1 + squash * 0.5 + 0.012 * breath)
        trunk.yScale = 1 - squash * 0.5

        head.position = CGPoint(x: hip.x - 23 + turn * (turn < 0 ? -20 : 4) - body[.lean] * 1.6 + body[.roll] * 1.8, y: hip.y + 150 - body.lag - 22 * squash + 1.5 * breath)
        head.zRotation = -radians(body[.roll] + body[.lean] * 0.5 + 1.3 * CreatureBody.wobble(t * 0.8, 1) + 1.6 * stride * sin(gait))
        head.xScale = 1 + squash * 0.35 + body.lag * 0.0022
        head.yScale = 1 - squash * 0.35 - body.lag * 0.0028

        drawFur(body, turn)
        drawFace(body, turn)
        drawLegs(body, hip, turn, stride, gait, way)
        drawArms(body, hip, turn, stride, gait, way)
        drawProp(body, hip)
        drawExtras(body, hip)
    }

    /// What it wears, the mark over its head, its bean bag and the popcorn in its hand.
    private func drawExtras(_ body: CreatureBody, _ hip: CGPoint) {
        let worn = body[.wear]
        wear.isHidden = body.wear == nil || worn < 0.03
        if let kind = body.wear, !wear.isHidden, show("wear_\(kind.rawValue)", on: wear) {
            switch kind {
            case .headphones:
                // The band on the crown of the head, the cups over where ears would be: the picture's top
                // edge sits just above the head's top, and it never reaches past the window's edge.
                wear.anchorPoint = CGPoint(x: 0.5, y: 1); wear.position = CGPoint(x: -14, y: 470 + 60 * (1 - worn)); wear.zRotation = radians(2); wear.zPosition = 6
            case .sunglasses:
                wear.anchorPoint = CGPoint(x: 0.5, y: 0.5); wear.position = CGPoint(x: 44, y: 222 + 90 * (1 - worn)); wear.zRotation = radians(10); wear.zPosition = 6
            case .crown:
                wear.anchorPoint = CGPoint(x: 0.5, y: 0); wear.position = CGPoint(x: -150, y: 410 + 90 * (1 - worn)); wear.zRotation = radians(16); wear.zPosition = 2
            }
            wear.alpha = clamp(worn * 2)
        }
        let shown = body[.mark]
        mark.isHidden = body.mark == nil || shown < 0.03
        if let kind = body.mark, !mark.isHidden, show("mark_\(kind.rawValue)", on: mark) {
            mark.position = CGPoint(x: head.position.x + 265, y: head.position.y + 430 + 10 * sin(body.time * 2.2) + 30 * shown)
            mark.zRotation = radians(6 * CreatureBody.wobble(body.time * 1.1, 9))
            mark.setScale(0.4 + 0.6 * clamp(shown))
            mark.alpha = clamp(shown * 1.6)
        }
        let sunk = body[.seat]
        seat.isHidden = sunk < 0.03
        if !seat.isHidden, show("seat_beanbag", on: seat) {
            seat.position = CGPoint(x: hip.x - 10, y: -34)
            seat.setScale(0.6 + 0.4 * clamp(sunk))
            seat.alpha = clamp(sunk * 2)
        }
        bite.isHidden = !(body.beat.bite && body.prop == .popcorn && body[.hold] > 0.5)
        if !bite.isHidden, show("prop_kernel", on: bite) { bite.position = CGPoint(x: wrists[1].x + 8, y: wrists[1].y + 26) }
    }

    /// The head's outline stays, as in the owner's side view; the fur inside slides round with the
    /// turn, the edges drag, and everything trembles a little, as if redrawn twelve times a second.
    private func drawFur(_ body: CreatureBody, _ turn: CGFloat) {
        let beat = (body.time * 12).rounded(.down)
        fur.warpGeometry = grid(6, 5) { u, v in
            let a = u * 2 - 1, b = v * 2 - 1, middle = (1 - a * a) * (1 - b * b), k = (u * 42 + v * 15).rounded()
            return CGPoint(x: u + middle * turn * 0.10 - body.tuft * 0.0012 * max(abs(a), abs(b)) * (0.3 + v) + sin(beat * 2.4 + k) * 0.0011,
                           y: v - middle * body[.nod] * 0.004 - body.lag * 0.0009 * abs(a) + sin(beat * 1.7 + k * 1.9) * 0.0013)
        }
        tuft.warpGeometry = grid(2, 5) { u, v in
            let k = v * v
            return CGPoint(x: u + k * (body.tuft * 0.014 + CreatureBody.wobble(body.time * 1.1, 4) * 0.02),
                           y: v + k * (body.lagSpeed * 0.0006 + 0.012 * CreatureBody.wobble(body.time, 6) - (u - 0.4) * body.tuft * 0.010))
        }
    }

    /// The eyes ride round the ball of the head; the far one slips behind its edge.
    private func drawFace(_ body: CreatureBody, _ turn: CGFloat) {
        let t = body.time, nod = body[.nod], closing = body.blink < 0 ? sin(clamp(-body.blink / CreatureBody.blinkLength) * .pi) * 1.5 : 0
        for (i, eye) in eyes.enumerated() {
            let angle = eye.angle + turn * (turn > 0 ? 1 : 1.41), wide = sin(clamp((1.40 - abs(angle)) / 0.62) * .pi / 2) * (1 - 0.12 * abs(turn))
            eye.sprite.isHidden = wide < 0.04
            eye.sprite.position = CGPoint(x: eye.home.x + (sin(angle) - sin(eye.angle)) * 238 + (1 - wide) * (angle > 0 ? 20 : -20), y: eye.home.y - nod * 1.6)
            eye.sprite.xScale = max(wide, 0.03)
            eye.sprite.yScale = 0.94 + 0.06 * clamp(wide)
            let drawn = body.beat.eyes != .open
            eye.black.textureValue = parts[drawn ? "eyes_\(body.beat.eyes.rawValue)\(i)" : "pupil"]
            var x = body[.lookX] + 0.10 * CreatureBody.wobble(t * 1.7, 5), y = body[.lookY] - 0.02
            let far = hypot(x, y)
            if far > 1 { x /= far; y /= far }
            eye.look.vectorFloat2Value = drawn ? vector_float2(Float(eye.inward * 0.5), 0)
                : vector_float2(Float(x * eye.reach.width + eye.inward * (1 - abs(turn)) * (1 - clamp(far * 0.9))), Float(y * eye.reach.height + 4))
            eye.size.floatValue = drawn ? 1.55 : Float(body[.pupil])
            let upper = clamp(max(body[.upper], drawn ? 0 : closing)), lower = clamp(max(body[.lower], upper > 0.6 ? (upper - 0.6) * 2.5 : 0))
            eye.upper.vectorFloat2Value = vector_float2(Float(128 - 146 * upper), Float(-10 + 34 * upper))
            eye.lower.vectorFloat2Value = vector_float2(Float(-135 + 110 * lower), Float(24 * lower))
        }
        // With a voice playing, the mouth follows its loudness and closes when it stops; without one
        // (reading aloud is off, or a Mac voice), it keeps its own rhythm while the words show.
        let voice = Self.voiceLevel()
        let talks = body[.talk] > 0.4 && (voice.map { $0 > 0.008 } ?? true), yawns = body.beat.mouth == .yawn && body[.yawn] > 0.1
        let shape: CreatureMouth = talks ? (voice.map { $0 > 0.035 ? .open : .grin } ?? (sin(t * 5.3) > 0.1 ? .grin : .open)) : body.beat.mouth == .yawn && !yawns ? .smile : body.beat.mouth
        let picture = parts["mouth_\(shape.rawValue)"]!, angle = 0.18 + turn * 0.9, size = shape == .smile ? 1 : Self.clipScale
        mouth.texture = picture
        mouth.setScale(1) // a sprite's size includes its scale
        mouth.size = CGSize(width: picture.size().width * size, height: picture.size().height * size)
        mouth.position = CGPoint(x: 65 + (sin(angle) - sin(0.18)) * 225, y: (shape == .smile ? 148 : yawns ? 96 : 140) - nod * 2)
        mouth.xScale = max(0.25, cos(angle)) * (yawns ? 0.5 + 0.4 * body[.yawn] : 1)
        mouth.yScale = talks ? (voice.map { 0.7 + min(CGFloat($0) * 7, 0.6) } ?? 0.8 + 0.25 * sin(t * 17 + 2 * sin(t * 6.1))) : yawns ? 0.2 + 0.7 * body[.yawn] : 1
    }

    private func drawLegs(_ body: CreatureBody, _ hip: CGPoint, _ turn: CGFloat, _ stride: CGFloat, _ gait: CGFloat, _ way: CGFloat) {
        let sit = smooth(body[.sit]), cross = smooth(body[.cross]), dangle = smooth(body[.dangle])
        for (i, leg) in legs.enumerated() {
            let side: CGFloat = i == 0 ? -1 : 1, u = (gait + (i == 0 ? 0 : .pi)).truncatingRemainder(dividingBy: 2 * .pi) / .pi
            // On the floor the foot goes back at walking speed; then it swings forward.
            let stepX = u < 1 ? 98 - 196 * u : -98 + 196 * smooth(u - 1), stepY = u < 1 ? 0 : 44 * sin((u - 1) * .pi)
            var foot = CGPoint(x: mix(31 * side, stepX * way, stride), y: 28 + stepY * stride + max(0, body[.hip] - 152) * 1.12 * (1 - dangle) + (i == 1 ? 24 * body[.tap] : 0))
            foot = mix(mix(mix(foot, CGPoint(x: 112 * side, y: 16), sit), CGPoint(x: 30 * side, y: 26), cross),
                       CGPoint(x: hip.x + 27 * side + body.tuft * 0.5, y: hip.y - 112 + 5 * CreatureBody.wobble(body.time * 2, CGFloat(i))), dangle)
            let start = CGPoint(x: hip.x + mix(30, 13, stride) * side, y: hip.y + 4)
            _ = bend(leg, start, foot, length: mix(124, 262, cross), width: 40, out: CGPoint(x: mix(side * mix(0.4, 1, cross), way, stride), y: 1.2 * sit + 0.1 - 0.2 * cross))
            let face = sit + cross > 0.5 ? side : mix(side, way, smooth(stride * 1.6))
            leg.tip.position = foot
            leg.tip.xScale = abs(face) < 0.25 ? (face < 0 ? -0.25 : 0.25) : face
            leg.tip.zRotation = radians(stride * (u >= 1 ? -32 * sin((u - 1) * .pi * 1.25) : 0) * way + (52 * sit - 35 * cross - 62 * dangle + (i == 1 ? 22 * body[.tap] : 0)) * side)
        }
    }

    private func drawArms(_ body: CreatureBody, _ hip: CGPoint, _ turn: CGFloat, _ stride: CGFloat, _ gait: CGFloat, _ way: CGFloat) {
        // The pictures of the book and the laptop include the hands on them.
        let handsInPicture = body[.hold] > 0.5 && (body.prop == .book || body.prop == .laptop)
        for (i, arm) in arms.enumerated() {
            let side: CGFloat = i == 0 ? -1 : 1, hand = i == 0 ? body.beat.left : body.beat.right, swing = cos(gait + (i == 0 ? 0 : .pi)) * stride
            let goal = i == 0 ? CGPoint(x: body[.leftX], y: body[.leftY]) : CGPoint(x: body[.rightX], y: body[.rightY])
            // Worked out for the right arm; the left one is its mirror image.
            arm.side.xScale = side
            arm.side.zPosition = goal.y > 330 || (stride > 0.4 && side == -way) ? 4 : 30
            let shoulder = CGPoint(x: hip.x * side + mix(84, 16, abs(turn)), y: hip.y + 134 - 10 * body[.squash] - body.lag * 0.3)
            let wrist = CGPoint(x: shoulder.x + mix(goal.x, 4 - swing * 104 * way * side, stride) + 3 * CreatureBody.wobble(body.time, CGFloat(i) + 2),
                                y: shoulder.y + mix(goal.y, -106 + 26 * abs(swing), stride) + 3 * CreatureBody.wobble(body.time * 1.2, CGFloat(i) + 7))
            let angle = bend(arm, shoulder, wrist, length: 125, width: 37, out: CGPoint(x: 1, y: -0.7))
            let grip = Self.grip[hand]!, picture = parts["hand_\(hand.rawValue)"]!, size = hand == .rest ? 1 : Self.clipScale
            arm.tip.isHidden = handsInPicture
            arm.tip.texture = picture
            arm.tip.size = CGSize(width: picture.size().width * size, height: picture.size().height * size)
            arm.tip.anchorPoint = grip.wrist
            arm.tip.position = wrist
            wrists[i] = wrist
            arm.tip.zRotation = radians(angle - grip.angle)
        }
    }

    private func drawProp(_ body: CreatureBody, _ hip: CGPoint) {
        let hold = body[.hold]
        prop.isHidden = body.prop == nil || hold < 0.03
        guard let kind = body.prop, !prop.isHidden, let picture = parts["prop_\(kind.rawValue)"] else { return }
        if !show("prop_\(kind.rawValue)", on: prop) {
            prop.texture = picture
            prop.setScale(1)
            prop.size = CGSize(width: picture.size().width * Self.keyScale, height: picture.size().height * Self.keyScale)
        }
        prop.setScale(max(0.05, hold))
        prop.alpha = clamp(hold * 2)
        // Between the two hands, in the puppet's own space (the left arm is mirrored).
        let hands = CGPoint(x: (wrists[1].x - wrists[0].x) / 2, y: (wrists[0].y + wrists[1].y) / 2)
        switch kind {
        case .book, .laptop:
            prop.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            prop.position = CGPoint(x: kind == .book ? 80 : 113, y: hip.y + (kind == .book ? 45 : 82) - 60 * (1 - hold))
            prop.zRotation = radians(0.8 * CreatureBody.wobble(body.time * 1.3, 3))
            prop.zPosition = 32
        case .balloon:
            // The string's end sits in the raised right hand.
            prop.anchorPoint = CGPoint(x: 0.48, y: 0)
            prop.position = CGPoint(x: hip.x + 84 + body[.rightX] + 22, y: hip.y + 134 + body[.rightY] + 62)
            prop.zRotation = radians(5 * CreatureBody.wobble(body.time * 0.9, 3) - body[.lean])
            prop.zPosition = 3
        case .mug, .pillow, .heart:
            // Held in both hands, which are drawn over its edges.
            prop.anchorPoint = CGPoint(x: 0.5, y: kind == .mug ? 0.45 : 0.5)
            prop.position = CGPoint(x: hands.x, y: hands.y + (kind == .mug ? 6 : 0))
            prop.zRotation = radians((kind == .mug ? 1 : 3) * CreatureBody.wobble(body.time * 1.2, 3))
            prop.zPosition = 28
        case .popcorn:
            // In its lap; the left hand keeps it there, the right one eats.
            prop.anchorPoint = CGPoint(x: 0.5, y: 0)
            prop.position = CGPoint(x: hip.x - 62, y: hip.y - 20 - 60 * (1 - hold))
            prop.zRotation = radians(-5 + 1.5 * CreatureBody.wobble(body.time * 1.2, 3))
            prop.zPosition = 28
        }
    }

    // MARK: Bending

    /// Bends a limb from `a` to `b` and returns the way its end points. A short reach makes more
    /// elbow; a long one stretches, as in the drawings.
    private func bend(_ limb: Limb, _ a: CGPoint, _ b: CGPoint, length: CGFloat, width: CGFloat, out: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y, far = max(hypot(dx, dy), 1), bow = sqrt(max(0, length * length - far * far)) * 0.95 + 3
        var normal = CGPoint(x: -dy / far, y: dx / far)
        if normal.x * out.x + normal.y * out.y < 0 { normal = CGPoint(x: -normal.x, y: -normal.y) }
        let c = CGPoint(x: (a.x + b.x) / 2 + normal.x * bow, y: (a.y + b.y) / 2 + normal.y * bow)
        limb.strip.warpGeometry = grid(1, 10) { u, v in
            let t = 1 - v, s = v
            let x = a.x * s * s + c.x * 2 * t * s + b.x * t * t, y = a.y * s * s + c.y * 2 * t * s + b.y * t * t
            let gx = (c.x - a.x) * s + (b.x - c.x) * t, gy = (c.y - a.y) * s + (b.y - c.y) * t, k = width * (0.5 - u) / max(hypot(gx, gy), 1)
            return CGPoint(x: (x + gy * k) / 100, y: (y - gx * k) / 100)
        }
        return atan2(b.y - c.y, b.x - c.x) * 180 / .pi
    }

    private func grid(_ columns: Int, _ rows: Int, _ place: (CGFloat, CGFloat) -> CGPoint) -> SKWarpGeometryGrid {
        var from: [vector_float2] = [], to: [vector_float2] = []
        for j in 0...rows {
            for i in 0...columns {
                let u = CGFloat(i) / CGFloat(columns), v = CGFloat(j) / CGFloat(rows), p = place(u, v)
                from.append(vector_float2(Float(u), Float(v)))
                to.append(vector_float2(Float(p.x), Float(p.y)))
            }
        }
        return SKWarpGeometryGrid(columns: columns, rows: rows, sourcePositions: from, destinationPositions: to)
    }

    private func clamp(_ v: CGFloat, _ a: CGFloat = 0, _ b: CGFloat = 1) -> CGFloat { min(max(v, a), b) }
    private func mix(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }
    private func mix(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint { CGPoint(x: mix(a.x, b.x, t), y: mix(a.y, b.y, t)) }
    private func smooth(_ t: CGFloat) -> CGFloat { let t = clamp(t); return t * t * (3 - 2 * t) }
    private func radians(_ degrees: CGFloat) -> CGFloat { degrees * .pi / 180 }

    private static let rimShader = """
    void main() {
        vec4 c = texture2D(u_texture, v_tex_coord); float a = 0.0;
        for (int i = 0; i < 12; i++) { float w = float(i) * 0.5236; a = max(a, texture2D(u_texture, v_tex_coord + vec2(cos(w), sin(w)) * u_step).a); }
        gl_FragColor = c + vec4(0.984, 0.918, 0.827, 1.0) * a * (1.0 - c.a);
    }
    """

    /// The white of the eye with the pupil (or the laughing lines) on it, and lids of real fur.
    private static let eyeShader = """
    void main() {
        vec2 q = v_tex_coord; vec4 c = texture2D(u_texture, q); vec2 e = (q - 0.5) * 260.0;
        vec2 p = (e - u_look) / (80.0 * u_pupil) + 0.5;
        if (p.x > 0.0 && p.x < 1.0 && p.y > 0.0 && p.y < 1.0) { vec4 b = texture2D(u_black, p); c.rgb = mix(c.rgb, b.rgb / max(b.a, 0.01) * c.a, b.a); }
        float arc = 1.0 - (e.x * e.x) / 12100.0; float n = sin(e.x * 0.11) * 0.9 + sin(e.x * 0.29) * 0.6;
        float top = u_upper.x - arc * u_upper.y + n; float low = u_lower.x - arc * u_lower.y + n;
        float lid = max(smoothstep(-2.0, 2.0, e.y - top), smoothstep(-2.0, 2.0, low - e.y));
        float edge = exp(-abs(e.y - top) * 0.16) * 0.5 * step(top, e.y);
        c.rgb = mix(c.rgb, texture2D(u_fur, q).rgb * (1.25 - edge) * c.a, lid);
        gl_FragColor = c * v_color_mix.a;
    }
    """
}
