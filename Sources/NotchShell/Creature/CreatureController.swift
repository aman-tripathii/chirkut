import AppKit

/// Puts the character on screen: one small window that follows it, a timer that runs only as fast
/// as what it is doing needs, and the mood read from the island's state. Nothing exists while the
/// setting is off.
@MainActor
final class CreatureController {
    private unowned let state: NotchState
    var isQuiet: () -> Bool = { false }

    private var panel: NSPanel?
    private var view: CreatureView?
    private var timer: Timer?
    private var interval: TimeInterval = 0
    private var brain = CreatureBrain(seed: UInt64(Date().timeIntervalSince1970))
    private var last = Date()
    private var done: Set<String> = []
    private var pressedAt: CGPoint?
    private var moved = false
    private var pointerAt = CGPoint.zero, pointerMoved = Date.distantPast
    /// Development (CHIRKUT_CREATURE_DEMO=1): every mood in turn, a few seconds each.
    private let demo = ProcessInfo.processInfo.environment["CHIRKUT_CREATURE_DEMO"] == "1"
    private let started = Date()

    init(state: NotchState) { self.state = state }

    var isOn: Bool { panel != nil }

    // MARK: Talking with it

    private let bubble = CreatureBubble()
    private var bubbleUntil: Date?
    /// Double-clicked: the user wants to talk.
    var onCall: (() -> Void)?
    /// True while a spoken answer is still being read aloud.
    var isSpeaking: () -> Bool = { false }

    /// On screen now, so the user can talk with it.
    var isOut: Bool { panel?.isVisible == true && !brain.isHome }

    /// `seconds` nil: until the next call.
    func say(_ text: String, doing act: CreatureAct?, seconds: Double?, choices: [(String, () -> Void)] = [], onPress: (() -> Void)? = nil) {
        guard isOn else { return }
        brain.attend(act)
        bubble.show(text, choices: choices.map { choice in .init(title: choice.0) { [weak self] in choice.1(); self?.hush() } },
                    onPress: onPress.map { press in { [weak self] in press(); self?.hush() } })
        bubbleUntil = seconds.map { Date().addingTimeInterval($0) }
        tick()
    }

    func hush() {
        bubbleUntil = nil
        bubble.hide()
        brain.attend(nil)
    }

    func obey(_ order: CreatureOrder) {
        guard isOn, var world = world() else { return }
        world.pointer = NSEvent.mouseLocation
        brain.obey(order, world)
        tick()
    }

    // MARK: Pointing at what Chirkut is about to click

    private var aimedAt: Date?

    /// Sends it beside `target` (AppKit screen points) to point at it. False when it is not out, or the target is on
    /// another display.
    func point(at target: CGRect, avoid: CGRect?) -> Bool {
        guard isOut, let world = world(), let screen = NSScreen.islandScreen, screen.frame.intersects(target) else { return false }
        brain.point(at: target, avoid: avoid, world)
        aimedAt = Date()
        tick()
        return true
    }

    /// Where it is pointing now, nil when it is not.
    var aim: CGRect? { brain.aim }
    /// It has arrived and is pointing.
    var isPointing: Bool { brain.act == .point }

    /// The action is done: a nod when it worked, a shrug when nothing changed, and nil when that is unknown.
    func clicked(worked: Bool?) {
        aimedAt = nil
        if let worked { brain.clicked(worked: worked) } else { brain.release() }
        tick()
    }

    /// Points per pixel of the drawing, from Settings' size (the standing character's height).
    private var scale: CGFloat { CGFloat(state.appearance.creatureSize) / CreatureBody.height }

    func setOn(_ on: Bool) {
        guard on != isOn else { return }
        if on {
            guard let view = CreatureView(scale: scale) else { return }
            let panel = Panel(contentRect: NSRect(origin: .zero, size: CreatureView.size(scale)), styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false)
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 4)
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.isReleasedWhenClosed = false
            panel.hidesOnDeactivate = false
            panel.ignoresMouseEvents = true
            view.onDown = { [weak self] in self?.pressed() }
            view.onDrag = { [weak self] in self?.dragged() }
            view.onUp = { [weak self] in self?.released() }
            panel.contentView = view
            self.panel = panel
            self.view = view
            done = Set(state.items.filter { $0.status == .done }.map(\.id))
            brain = CreatureBrain(seed: UInt64(Date().timeIntervalSince1970))
            last = Date()
            tick()
        } else {
            hush()
            timer?.invalidate()
            timer = nil
            interval = 0
            panel?.orderOut(nil)
            panel = nil
            view = nil
        }
    }

    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    }

    private func world() -> CreatureBrain.World? {
        guard let geometry = state.geometry, let screen = NSScreen.islandScreen else { return nil }
        var world = CreatureBrain.World()
        let island = state.mode == .resting ? state.islandSize : geometry.restingFrame.size
        world.scale = scale
        world.door = CGPoint(x: geometry.restingFrame.midX, y: geometry.restingFrame.maxY - island.height)
        world.houseHalf = max(geometry.restingFrame.width, island.width) / 2
        world.groundY = screen.visibleFrame.minY
        world.minX = screen.frame.minX + 70
        world.maxX = screen.frame.maxX - 70
        world.covered = state.mode == .expanded || state.activity != nil
        world.coverHalf = state.islandSize.width / 2
        world.bodyHalf = 320 * scale
        world.fullscreen = state.fullscreen
        world.mood = mood()
        let pointer = NSEvent.mouseLocation
        if pointer != pointerAt { pointerAt = pointer; pointerMoved = Date() }
        if Date().timeIntervalSince(pointerMoved) < 2 { world.pointer = pointer }
        return world
    }

    private func mood() -> CreatureBrain.Mood {
        if demo {
            let moods: [CreatureBrain.Mood] = [.idle, .working, .needsYou, .idle, .music, .failed, .idle]
            let elapsed = Date().timeIntervalSince(started), index = Int(elapsed / 14) % moods.count
            if index == 3, !demoCheered { demoCheered = true; brain.celebrate() }
            if index != 3 { demoCheered = false }
            return moods[index]
        }
        if isQuiet() { return .asleep }
        let items = state.items.filter { !$0.muted }
        let finished = Set(items.filter { $0.status == .done }.map(\.id))
        if !finished.subtracting(done).isEmpty { brain.celebrate() }
        done = finished
        switch items.headlineStatus {
        case .needsYou: return .needsYou
        case .failed: return .failed
        case .working: return .working
        default:
            guard let media = state.media, media.isPlaying else { return .idle }
            return media.kind.isWatched ? .watching : media.kind == .podcast ? .podcast : .music
        }
    }

    private var demoCheered = false

    private func tick() {
        guard let panel, let view, let world = world() else { return }
        let now = Date()
        // Never left pointing: an action that never reported back lets it go.
        if let since = aimedAt, now.timeIntervalSince(since) > 12 { aimedAt = nil; brain.release() }
        let frame = brain.step(CGFloat(min(now.timeIntervalSince(last), 0.1)), world)
        last = now
        let size = CreatureView.size(scale)
        let target = CGRect(x: (frame.feet.x - size.width / 2).rounded(), y: (frame.feet.y - CreaturePuppet.floor * scale).rounded(),
                            width: size.width, height: size.height)
        if panel.frame != target { panel.setFrame(target, display: false) }
        if frame.opacity < 0.01 {
            if panel.isVisible { panel.orderOut(nil) }
        } else {
            view.show(frame, ceiling: frame.ceiling.map { $0 - target.minY })
            if !panel.isVisible { panel.orderFrontRegardless() }
        }
        if let until = bubbleUntil, Date() > until, !isSpeaking() { hush() }
        if bubble.isShown, let screen = NSScreen.islandScreen {
            if isOut { bubble.follow(head: CGRect(x: target.midX - 340 * scale, y: target.minY + 330 * scale, width: 680 * scale, height: 400 * scale), in: screen.visibleFrame) } else { hush() }
        }
        // Clicks go through the window except on the character itself.
        let pointer = panel.convertPoint(fromScreen: NSEvent.mouseLocation)
        panel.ignoresMouseEvents = pressedAt == nil && !view.body.contains(pointer)
        // At least 10 a second while the pointer is near, so a click on it is never missed.
        let near = view.body.insetBy(dx: -80, dy: -80).contains(pointer)
        let next = 1 / max(BatteryCalm.frames(brain.framesPerSecond, calm: state.calm), near ? 10 : 0)
        if next != interval {
            interval = next
            timer?.invalidate()
            let timer = Timer(timeInterval: next, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
            timer.tolerance = next * 0.15
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
    }

    // MARK: The pointer

    private func pressed() {
        pressedAt = NSEvent.mouseLocation
        moved = false
    }

    private func dragged() {
        guard let pressedAt else { return }
        let point = NSEvent.mouseLocation
        if !moved, hypot(point.x - pressedAt.x, point.y - pressedAt.y) > 5 {
            moved = true
            if let world = world() { brain.grab(at: point, world) }
        }
        if moved {
            if let world = world() { brain.drag(to: point, world) }
            tick()
        }
    }

    private func released() {
        if moved, let world = world() { brain.drop(world) } else if NSApp.currentEvent?.clickCount == 2 { onCall?() } else { brain.pet() }
        pressedAt = nil
        tick()
    }
}
