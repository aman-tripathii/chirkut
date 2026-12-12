import AppKit
import CoreGraphics
import Foundation
import SpriteKit
import Testing
@testable import NotchShell

@Suite("The living character")
struct CreatureBrainTests {
    private func world(_ mood: CreatureBrain.Mood, covered: Bool = false) -> CreatureBrain.World {
        var world = CreatureBrain.World()
        world.mood = mood; world.covered = covered; world.groundY = 80
        return world
    }
    private func run(_ brain: inout CreatureBrain, _ mood: CreatureBrain.Mood, _ seconds: Double, covered: Bool = false) -> [CreatureFrame] {
        (0..<Int(seconds * 24)).map { _ in brain.step(1.0 / 24, world(mood, covered: covered)) }
    }

    @Test("Whatever happens its joints stay sane and it stays on screen", arguments: Array(1...12) as [UInt64])
    func sane(seed: UInt64) {
        var brain = CreatureBrain(seed: seed)
        let moods: [CreatureBrain.Mood] = [.idle, .working, .needsYou, .music, .idle, .failed, .working, .asleep, .idle, .needsYou, .asleep, .music]
        for (index, mood) in moods.enumerated() {
            if index % 3 == 1 { brain.celebrate() }
            let frames = run(&brain, mood, 47 + Double(seed))
            #expect(frames.allSatisfy { $0.body.value.allSatisfy { $0.isFinite && abs($0) < 1200 } })
            #expect(frames.allSatisfy { $0.feet.x >= 60 && $0.feet.x <= 1440 && $0.feet.y >= 79 })
        }
    }

    @Test("A slow frame does not blow up the springs")
    func slowFrames() {
        var body = CreatureBody(), dice = CreatureDice(seed: 4)
        for act in CreatureAct.allCases { for beat in act.beats(&dice) { body.play(beat); body.step(0.1) } }
        #expect(body.value.allSatisfy { $0.isFinite && abs($0) < 1200 })
    }

    @Test("It swings out of the notch, hides behind its edge on the way, and stands under it")
    func comesOut() throws {
        var brain = CreatureBrain(seed: 3)
        let frames = run(&brain, .idle, 8)
        #expect(frames.first { $0.opacity > 0 }?.ceiling == 950)
        let last = try #require(frames.last)
        #expect(brain.level == .upper && abs(last.feet.y - world(.idle).upperY) < 1)
    }

    @Test("Each mood has its own activities")
    func moods() {
        var brain = CreatureBrain(seed: 5)
        _ = run(&brain, .idle, 8)
        func acts(_ mood: CreatureBrain.Mood, _ seconds: Double) -> Set<CreatureAct> { Set(run(&brain, mood, seconds).map(\.act)) }
        #expect(acts(.needsYou, 25).isSuperset(of: [.needsYou, .impatient]))
        #expect(acts(.working, 60).contains(.work))
        #expect(acts(.music, 25).contains(.dance))
        #expect(acts(.failed, 15).contains(.shock))
        brain.celebrate()
        #expect(acts(.working, 20).contains(.cheer))
    }

    @Test("Left alone it lives a varied life, different every time")
    func idleLife() {
        var lives: Set<[CreatureAct]> = []
        for seed in 1...6 as ClosedRange<UInt64> {
            var brain = CreatureBrain(seed: seed &* 7919), acts: [CreatureAct] = []
            for frame in run(&brain, .idle, 280) where acts.last != frame.act { acts.append(frame.act) }
            #expect(Set(acts).count >= 8, "\(acts)")
            lives.insert(acts)
        }
        #expect(lives.count == 6)
        var brain = CreatureBrain(seed: 2)
        #expect(run(&brain, .idle, 500).last?.act == .sleep)
    }

    @Test("It drops what it is doing the moment a session needs you", arguments: [.work, .walk] as [CreatureAct])
    func interrupts(doing: CreatureAct) {
        var brain = CreatureBrain(seed: 11)
        var steps = 0
        while brain.act != doing || brain.level == .home, steps < 24 * 400 { _ = brain.step(1.0 / 24, world(.working)); steps += 1 }
        #expect(brain.act == doing)
        #expect(run(&brain, .needsYou, 0.2).last?.act == .needsYou)
    }

    @Test("Walking moves it; its feet stay put in everything else on the ground", arguments: [2, 4, 6] as [UInt64])
    func walking(seed: UInt64) {
        var brain = CreatureBrain(seed: seed)
        _ = run(&brain, .working, 8)
        let frames = run(&brain, .working, 240)
        #expect(frames.contains { $0.act == .walk })
        for (a, b) in zip(frames, frames.dropFirst()) where a.act == b.act {
            let moved = abs(b.feet.x - a.feet.x)
            #expect(moved < 5)
            if b.act != .walk, b.act != .fly { #expect(moved == 0) }
        }
    }

    @Test("It travels by balloon, and comes up at once when needed")
    func trips() {
        var brain = CreatureBrain(seed: 8)
        var steps = 0
        while brain.level != .ground, steps < 24 * 290 { _ = brain.step(1.0 / 24, world(.idle)); steps += 1 }
        #expect(brain.level == .ground)
        _ = run(&brain, .needsYou, 25)
        #expect(brain.level == .upper)
    }

    @Test("Under an open island it is gone in a moment, then comes out again; Quiet keeps it in")
    func hides() {
        var brain = CreatureBrain(seed: 9)
        _ = run(&brain, .working, 12)
        #expect(run(&brain, .working, 0.5, covered: true).last?.opacity == 0)
        #expect(brain.framesPerSecond <= 2)
        #expect(run(&brain, .working, 8).last?.opacity == 1)
        #expect(run(&brain, .asleep, 60).last?.opacity == 0)
    }

    @Test("Picked up it dangles; dropped it falls, lands and goes on")
    func carried() {
        var brain = CreatureBrain(seed: 7)
        _ = run(&brain, .music, 10)
        brain.grab(at: CGPoint(x: 400, y: 600), world(.music))
        #expect(brain.step(1.0 / 24, world(.needsYou)).act == .held)
        brain.drop(world(.music))
        let frames = run(&brain, .music, 6)
        #expect(frames.contains { $0.act == .land } && brain.level == .ground)
        #expect(frames.last?.feet == CGPoint(x: 400, y: 80))
    }

    @Test("It looks at the moving pointer")
    func pointer() {
        for (x, sign) in [(200.0, -1.0), (1300.0, 1.0)] {
            var brain = CreatureBrain(seed: 21)
            var steps = 0, world = world(.idle)
            while brain.act != .rest, steps < 24 * 60 { _ = brain.step(1.0 / 24, world); steps += 1 }
            world.pointer = CGPoint(x: x, y: 800)
            for _ in 0..<12 { _ = brain.step(1.0 / 24, world) }
            #expect(brain.body[.lookX] * sign > 0.5)
        }
    }

    @Test("Beside an open island, or half under it, it stays where it is")
    func staysBeside() {
        var brain = CreatureBrain(seed: 9)
        let feet = run(&brain, .working, 12).last!.feet
        var world = world(.working, covered: true)
        world.coverHalf = abs(feet.x - world.door.x) + world.bodyHalf / 2
        let frames = (0..<120).map { _ in brain.step(1.0 / 24, world) }
        #expect(frames.first?.opacity == 1 && frames[10].opacity == 1)
    }

    @Test("Told to sit on the left it runs there, sits and stays; freed, it goes on with its life", arguments: [1, 5, 9] as [UInt64])
    func obeys(seed: UInt64) throws {
        var brain = CreatureBrain(seed: seed)
        _ = run(&brain, .idle, 8)
        brain.obey(CreatureOrder(places: [.left], act: .sit), world(.idle))
        _ = run(&brain, .idle, 20)
        let frames = run(&brain, .idle, 200)
        #expect(frames.allSatisfy { $0.feet.x == 60 && $0.act == .sit })
        // Agents at work do not move it; one that needs you gets its attention, from there.
        #expect(run(&brain, .working, 20).allSatisfy { $0.act == .sit })
        #expect(run(&brain, .needsYou, 1).last?.act == .needsYou)
        // The open island does not reach that far.
        #expect(run(&brain, .idle, 5, covered: true).last?.opacity == 1)
        brain.obey(CreatureOrder(free: true), world(.idle))
        #expect(Set(run(&brain, .idle, 120).map(\.act)).count > 4)
    }

    @Test("A film playing brings out the popcorn; a podcast, a coffee or a seat to listen")
    func watchesAndListens() {
        var brain = CreatureBrain(seed: 6)
        _ = run(&brain, .idle, 8)
        #expect(run(&brain, .watching, 60).suffix(40).allSatisfy { $0.act == .movie })
        let podcast = Set(run(&brain, .podcast, 90).suffix(60).map(\.act))
        #expect(!podcast.isDisjoint(with: [.coffee, .lounge, .cozy, .listen]) && !podcast.contains(.dance))
    }

    /// The owner's own words (2026-12-11): a film together, with popcorn.
    @Test("Asked to watch a movie it sits with its popcorn and keeps watching", arguments: [
        "let's watch a movie", "Hey Chirkut, watch a movie with me", "get your popcorn", "Let's watch a movie, get your popcorn", "movie time", "chalo movie dekhte hain",
    ])
    func movie(heard: String) throws {
        let command = try #require(SpokenCommand.parse(heard), "\(heard)")
        guard case .character(let order) = command else { Issue.record("not an order: \(heard)"); return }
        #expect(order.act == .movie)
        var brain = CreatureBrain(seed: 3)
        _ = run(&brain, .idle, 8)
        brain.obey(order, world(.idle))
        let frames = run(&brain, .idle, 90)
        #expect(frames.suffix(60).allSatisfy { $0.act == .movie })
        #expect(frames.contains { $0.body.prop == .popcorn } && frames.contains { $0.body.beat.bite })
    }

    /// The owner's own sentences from his chat log (2026-12-11), which went to the model instead.
    @Test("Said the way people say it, with the speech engine's mistakes", arguments: [
        ("Go get popcorn. We are going to watch a movie.", CreatureAct.movie), ("relax on your beanbag", .lounge),
    ] as [(String, CreatureAct)])
    func natural(heard: String, act: CreatureAct) {
        guard case .character(let order)? = SpokenCommand.parse(heard) else { Issue.record("not an order: \(heard)"); return }
        #expect(order.act == act)
    }

    @Test("The bean bag is a seat, not an activity", arguments: [
        ("grab your beanbag", true), ("Go grab your bin bag.", true), ("sit on your bean bag", true), ("get off the beanbag", false), ("leave your beanbag", false),
    ] as [(String, Bool)])
    func seat(heard: String, on: Bool) {
        guard case .character(let order)? = SpokenCommand.parse(heard) else { Issue.record("not an order: \(heard)"); return }
        #expect(order.seat == on && (order.act == nil || order.act == .sit))
    }

    /// The owner's scenario (2026-12-11): watching, then "grab your beanbag", then talking to it.
    @Test("Popcorn, then the bean bag under it, then a chat without getting up")
    func movieInBag() {
        var brain = CreatureBrain(seed: 8)
        _ = run(&brain, .idle, 8)
        brain.obey(CreatureOrder(act: .movie), world(.idle))
        let floor = run(&brain, .idle, 20)
        #expect(floor.suffix(10).allSatisfy { $0.act == .movie && $0.body.beat.beanbag == false })
        brain.obey(CreatureOrder(seat: true), world(.idle))
        let bag = run(&brain, .idle, 20)
        #expect(bag.suffix(10).allSatisfy { $0.act == .movie && $0.body.beat.beanbag && $0.body.prop == .popcorn })
        brain.attend(.talk)
        let talk = run(&brain, .idle, 6)
        #expect(talk.suffix(4).allSatisfy { $0.act == .talk && $0.body.beat.beanbag && $0.body.prop == .popcorn })
        brain.attend(nil)
        brain.obey(CreatureOrder(seat: false), world(.idle))
        #expect(run(&brain, .idle, 20).suffix(10).allSatisfy { $0.act == .movie && !$0.body.beat.beanbag })
    }

    @Test("Sitting with a book, it talks sitting; standing, it talks standing; told to go somewhere, it leaves the bag")
    func sitsToTalk() {
        var brain = CreatureBrain(seed: 9)
        _ = run(&brain, .idle, 8)
        brain.obey(CreatureOrder(act: .read), world(.idle))
        _ = run(&brain, .idle, 10)
        brain.attend(.talk)
        #expect(run(&brain, .idle, 5).suffix(3).allSatisfy { $0.act == .talk && $0.body[.cross] > 0.5 && $0.body.prop == .book })
        brain.attend(nil)
        brain.obey(CreatureOrder(seat: true), world(.idle))
        _ = run(&brain, .idle, 5)
        brain.obey(CreatureOrder(places: [.left]), world(.idle))
        #expect(!brain.seated)
    }

    @Test("Taking things off frees it", arguments: ["remove your sunglasses", "take off your headphones", "take your crown off", "Hey Chirkut, remove your sunglasses"])
    func takeOff(heard: String) {
        guard case .character(let order)? = SpokenCommand.parse(heard) else { Issue.record("not an order: \(heard)"); return }
        #expect(order.free)
    }

    @Test("The sticker board activities have their orders", arguments: [
        ("put on your headphones", CreatureAct.music), ("drink your coffee", .coffee), ("chai pi lo", .coffee), ("be cool", .cool), ("wear your sunglasses", .cool),
        ("wear your crown", .proud), ("relax in your beanbag", .lounge), ("hug your pillow", .cozy), ("hug your heart", .love),
    ] as [(String, CreatureAct)])
    func stickers(heard: String, act: CreatureAct) {
        guard case .character(let order)? = SpokenCommand.parse(heard) else { Issue.record("not an order: \(heard)"); return }
        #expect(order.act == act)
    }

    @Test("Each new activity shows its own things", arguments: [
        (CreatureAct.music, "notes"), (.lounge, "beanbag"), (.coffee, "mug"), (.cool, "sunglasses"), (.proud, "crown"), (.grumpy, "scribble"), (.love, "heart"), (.cozy, "pillow"), (.movie, "popcorn"),
    ] as [(CreatureAct, String)])
    func things(act: CreatureAct, thing: String) {
        var dice = CreatureDice(seed: 7)
        let beats = act.beats(&dice)
        let shown = beats.flatMap { [$0.prop?.rawValue, $0.wear?.rawValue, $0.mark?.rawValue, $0.beanbag ? "beanbag" : nil].compactMap { $0 } }
        #expect(shown.contains(thing))
    }

    @Test("Told to go to the bottom right it flies; told to go home it does, until called out")
    func goesPlaces() {
        var brain = CreatureBrain(seed: 4)
        _ = run(&brain, .idle, 8)
        brain.obey(CreatureOrder(places: [.bottom, .right], act: .sleep), world(.idle))
        let last = run(&brain, .idle, 30).last
        #expect(last?.feet == CGPoint(x: 1440, y: 80) && last?.act == .sleep)
        brain.obey(CreatureOrder(hide: true), world(.idle))
        #expect(run(&brain, .idle, 40).last?.opacity == 0)
        #expect(run(&brain, .needsYou, 20).last?.opacity == 0)
        brain.obey(CreatureOrder(hide: false), world(.idle))
        #expect(run(&brain, .idle, 8).last?.opacity == 1)
    }

    @Test("In a conversation it stands still and listens, thinks or talks")
    func converses() {
        var brain = CreatureBrain(seed: 6)
        _ = run(&brain, .working, 12)
        for act in [CreatureAct.listen, .think, .talk] {
            brain.attend(act)
            #expect(run(&brain, .working, 10).dropFirst().allSatisfy { $0.act == act })
        }
        brain.attend(nil)
        #expect(run(&brain, .working, 30).last?.act != .talk)
    }

    @Test("Spoken orders, in English and Hindi", arguments: [
        ("Hey Chirkut, go sit on the left side.", .character(.init(places: [.left], act: .sit))),
        ("Go and sit down on the right, please", .character(.init(places: [.right], act: .sit))),
        ("chirkut come here", .character(.init(places: [.here]))), ("Come to me", .character(.init(places: [.here]))),
        ("Go to the bottom left corner", .character(.init(places: [.bottom, .left]))), ("dance", .character(.init(act: .dance))),
        ("Stop", .character(.init(act: .rest))), ("Go home", .character(.init(hide: true))), ("Come out!", .character(.init(hide: false))),
        ("go play", .character(.init(free: true))), ("so jao", .character(.init(act: .sleep))), ("left mein jaake baith jao", .character(.init(places: [.left], act: .sit))),
        ("बाएं तरफ जाकर बैठ जाओ", .character(.init(places: [.left], act: .sit))), ("चिरकुट इधर आओ", .character(.init(places: [.here]))),
        ("Scroll down", .scroll(.down, little: false)), ("scroll up a little", .scroll(.up, little: true)), ("Scroll to the bottom.", .scroll(.bottom, little: false)), ("नीचे स्क्रॉल करो", .scroll(.down, little: false)),
        ("What's the weather today?", .weather(city: nil)), ("How is the weather in New Delhi right now?", .weather(city: "New Delhi")), ("आज का मौसम कैसा है?", .weather(city: nil)),
        ("Hey, chocolate. Go sit on the left.", .character(.init(places: [.left], act: .sit))), ("Jergunt, scroll down", .scroll(.down, little: false)), ("Pay chair code. What's the weather today?", .weather(city: nil)),
        ("Check my email", .email), ("Read my new emails", .email), ("Do I have any unread mail?", .email), ("email check karo", .email),
        ("Click on Sign in", .click("sign in")), ("click the pull requests tab", .click("pull requests")), ("Open YouTube", .open("youtube")), ("Go to github.com", .open("github.com")), ("open Visual Studio Code", .open("visual studio code")),
        ("Search YouTube for lofi music", .search("lofi music", on: "youtube")), ("google best biryani in Pune", .search("best biryani in pune", on: "google")),
        ("Find the file invoice march", .findFile("invoice march")), ("find my resume pdf", .findFile("resume")),
    ] as [(String, SpokenCommand)])
    func spoken(heard: String, command: SpokenCommand) { #expect(SpokenCommand.parse(heard) == command) }

    @Test("Everything else is left to the assistant", arguments: [
        "", "Hey Chirkut", "left", "What is on my calendar today?", "Open the file on the left", "read it to me", "What is left to do?",
        "Write a note about the weather", "will the weather in Pune ruin my trip tomorrow", "work on the report", "click on this", "hey don't scroll down", "Reply to the email from Suraj", "send an email to Mohit", "Find a good restaurant", "play some music", "Go to sleep mode settings",
    ])
    func notOrders(heard: String) { #expect(SpokenCommand.parse(heard) == nil) }

    private var folder: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../design/character/puppet/parts").standardized }

    @Test("Every part of the artwork is there") @MainActor
    func parts() { #expect(CreaturePuppet(folder: folder) != nil) }

    /// Development: CHIRKUT_SHEET=<file.png> draws six moments of every activity, to look at.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CHIRKUT_SHEET"] != nil)) @MainActor
    func sheet() throws {
        let puppet = try #require(CreaturePuppet(folder: folder)), device = try #require(MTLCreateSystemDefaultDevice()), queue = try #require(device.makeCommandQueue())
        let renderer = SKRenderer(device: device), w = 176, h = 258, acts = CreatureAct.allCases, columns = 12, rows = (acts.count + 1) / 2
        renderer.scene = puppet.stage(CGSize(width: w, height: h))
        let format = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        format.usage = [.renderTarget, .shaderRead]
        let target = try #require(device.makeTexture(descriptor: format)), space = CGColorSpace(name: CGColorSpace.sRGB)!
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let page = try #require(CGContext(data: nil, width: w * columns, height: h * rows, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info))
        page.setFillColor(CGColor(srgbRed: 0.33, green: 0.42, blue: 0.55, alpha: 1))
        page.fill(CGRect(x: 0, y: 0, width: w * columns, height: h * rows))
        var dice = CreatureDice(seed: 12), clock = 0.0
        for (n, act) in acts.enumerated() {
            var body = CreatureBody(), beats = act.beats(&dice)
            if act == .walk { beats = [Beat(pose: [.stride: 1, .turn: -1, .lookX: -0.45], seconds: 2)] }
            let total = beats.reduce(0) { $0 + $1.seconds }, length = min(total, act == .sleep ? 9 : 4)
            var time: CGFloat = 0, left: CGFloat = 0, shot = 0
            while shot < 6 {
                if left <= 0, !beats.isEmpty { let beat = beats.removeFirst(); body.play(beat); left += beat.seconds }
                body.step(1 / 48, speed: act == .walk ? -430 : 0)
                time += 1 / 48; left -= 1 / 48
                guard time >= length * (CGFloat(shot) + 0.8) / 6 else { continue }
                puppet.draw(body)
                for _ in 0..<2 {
                    clock += 1
                    renderer.update(atTime: clock)
                    let buffer = try #require(queue.makeCommandBuffer()), pass = MTLRenderPassDescriptor()
                    pass.colorAttachments[0].texture = target; pass.colorAttachments[0].loadAction = .clear; pass.colorAttachments[0].storeAction = .store
                    pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
                    renderer.render(withViewport: CGRect(x: 0, y: 0, width: w, height: h), commandBuffer: buffer, renderPassDescriptor: pass)
                    buffer.commit(); buffer.waitUntilCompleted()
                }
                var bytes = [UInt8](repeating: 0, count: w * h * 4)
                target.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
                let image = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: info)?.makeImage()
                page.draw(try #require(image), in: CGRect(x: (n % 2 * 6 + shot) * w, y: (rows - 1 - n / 2) * h, width: w, height: h))
                shot += 1
            }
        }
        let png = NSBitmapImageRep(cgImage: try #require(page.makeImage())).representation(using: .png, properties: [:])
        try png?.write(to: URL(fileURLWithPath: ProcessInfo.processInfo.environment["CHIRKUT_SHEET"]!))
    }

    @Test("Asking for the agents' status is an order of its own", arguments: ["agent status", "what's the status of my agents", "what is Claude doing", "is Claude done", "Hey Chirkut, agent status", "is anything waiting for me", "check status"])
    func status(heard: String) { #expect(SpokenCommand.parse(heard) == .status) }

    @Test("Other questions with similar words are not", arguments: ["what is the status of my order on Amazon", "is dinner done", "what is the weather"])
    func notStatus(heard: String) { #expect(SpokenCommand.parse(heard) != .status) }

    @Test("Music orders", arguments: [("stop the music", SpokenCommand.Music.pause), ("pause the song", .pause), ("music band karo", .pause), ("Hey Chirkut, stop music", .pause), ("गाना बंद करो", .pause),
                                      ("play the music", .play), ("resume music", .play), ("next song", .next), ("skip", .next), ("previous track", .previous)])
    func music(heard: String, order: SpokenCommand.Music) { #expect(SpokenCommand.parse(heard) == .music(order)) }

    @Test("Not music orders", arguments: ["play Coldplay on YouTube", "stop", "the music stopped", "music stopped"])
    func notMusic(heard: String) { if case .music = SpokenCommand.parse(heard) { Issue.record("\(heard)") } }
}
