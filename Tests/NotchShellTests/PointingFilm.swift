import AppKit
import Metal
import SpriteKit
import Testing
@testable import NotchShell

/// Development: films the character pointing at what Chirkut is about to click, off screen, from the real puppet.
/// CHIRKUT_POINT_FILM=<folder> writes clip1.raw … clip3.raw (BGRA, 1440 × 900, 30 a second) and a few PNGs;
/// ffmpeg turns them into a video. Skipped without it.
@MainActor
@Suite("Pointing film", .enabled(if: ProcessInfo.processInfo.environment["CHIRKUT_POINT_FILM"] != nil))
struct PointingFilm {
    static let size = CGSize(width: 1440, height: 900), fps = 30.0
    static let scale: CGFloat = 120 / CreatureBody.height

    struct Clip {
        var name: String, caption: String, label: String
        var target: CGRect
        var worked: Bool
        var startOnGround = false
        var after: Double = 3.5
        /// What the button says once the click worked.
        var done: String?
    }

    static let clips = [
        Clip(name: "clip1", caption: "1  Walks over and points", label: "Click “Save”", target: CGRect(x: 1096, y: 802, width: 64, height: 26), worked: true, done: "Saved"),
        Clip(name: "clip2", caption: "2  Floats to a target far from the notch", label: "Click “Send”", target: CGRect(x: 840, y: 380, width: 96, height: 32), worked: true, after: 8, done: "Sent"),
        Clip(name: "clip3", caption: "3  The click changed nothing: a shrug", label: "Click “Apply”", target: CGRect(x: 330, y: 136, width: 84, height: 28), worked: false, startOnGround: true),
    ]

    @Test func film() throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CHIRKUT_POINT_FILM"]!)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let parts = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../design/character/puppet/parts").standardized
        for clip in Self.clips { try shoot(clip, parts: parts, into: folder) }
    }

    private func world() -> CreatureBrain.World {
        var world = CreatureBrain.World()
        world.scale = Self.scale
        world.door = CGPoint(x: 720, y: 868)
        world.houseHalf = 100
        world.groundY = 74
        world.minX = 70
        world.maxX = 1370
        world.bodyHalf = 320 * Self.scale
        return world
    }

    private func shoot(_ clip: Clip, parts: URL, into folder: URL) throws {
        let puppet = try #require(CreaturePuppet(folder: parts))
        let scene = SKScene(size: Self.size)
        scene.backgroundColor = .black
        let desk = Desk(scene: scene, clip: clip)
        let rim = SKEffectNode()
        rim.shader = SKShader(source: CreaturePuppet.rimShader, uniforms: [SKUniform(name: "u_step", vectorFloat2: vector_float2(Float(9 / CreaturePuppet.canvas.width), Float(9 / CreaturePuppet.canvas.height)))])
        rim.shouldEnableEffects = true
        rim.zPosition = 50
        rim.addChild(puppet)
        scene.addChild(rim)
        puppet.setScale(Self.scale)

        var brain = CreatureBrain(seed: 7)
        let world = world()
        let dt = CGFloat(1 / Self.fps)
        // Out of the notch and settled, off camera.
        for _ in 0..<Int(10 * Self.fps) { _ = brain.step(dt, world) }
        if clip.startOnGround {
            brain.obey(CreatureOrder(places: [.bottom, .left]), world)
            for _ in 0..<Int(14 * Self.fps) { _ = brain.step(dt, world) }
            brain.obey(CreatureOrder(free: true), world)
            for _ in 0..<Int(1 * Self.fps) { _ = brain.step(dt, world) }
        }

        let device = try #require(MTLCreateSystemDefaultDevice()), queue = try #require(device.makeCommandQueue())
        let renderer = SKRenderer(device: device)
        renderer.scene = scene
        let description = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(Self.size.width), height: Int(Self.size.height), mipmapped: false)
        description.usage = [.renderTarget, .shaderRead]
        description.storageMode = .managed
        let texture = try #require(device.makeTexture(descriptor: description))
        let out = folder.appendingPathComponent("\(clip.name).raw")
        FileManager.default.createFile(atPath: out.path, contents: nil)
        let file = try FileHandle(forWritingTo: out)
        defer { try? file.close() }
        var bytes = [UInt8](repeating: 0, count: Int(Self.size.width * Self.size.height) * 4)

        var t = 0.0, pointingFor = 0.0, clickedAt: Double?, frame = 0
        let shows = 1.2
        while clickedAt.map({ t < $0 + clip.after }) ?? (t < 20) {
            if t >= shows, brain.aim == nil, clickedAt == nil {
                brain.point(at: clip.target, avoid: desk.labelRect, world)
                desk.showOverlay()
            }
            if brain.act == .point { pointingFor += 1 / Self.fps }
            if clickedAt == nil, pointingFor >= 1.6 {
                clickedAt = t
                desk.click(worked: clip.worked)
                brain.clicked(worked: clip.worked)
            }
            let shot = brain.step(dt, world)
            puppet.position = shot.feet
            puppet.alpha = shot.opacity
            puppet.draw(shot.body)
            desk.tick(t)

            renderer.update(atTime: t)
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = texture
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
            pass.colorAttachments[0].storeAction = .store
            let buffer = try #require(queue.makeCommandBuffer())
            renderer.render(withViewport: CGRect(origin: .zero, size: Self.size), commandBuffer: buffer, renderPassDescriptor: pass)
            let blit = try #require(buffer.makeBlitCommandEncoder())
            blit.synchronize(resource: texture)
            blit.endEncoding()
            buffer.commit()
            buffer.waitUntilCompleted()
            texture.getBytes(&bytes, bytesPerRow: Int(Self.size.width) * 4, from: MTLRegionMake2D(0, 0, Int(Self.size.width), Int(Self.size.height)), mipmapLevel: 0)
            file.write(Data(bytes))
            frame += 1
            t += 1 / Self.fps
        }
        #expect(clickedAt != nil, "it never got to pointing")
        try "\(frame)".write(to: folder.appendingPathComponent("\(clip.name).frames"), atomically: true, encoding: .utf8)
    }
}

/// A plain desktop: wallpaper, menu bar, the closed island, one window with the target button, and the overlay.
@MainActor
private final class Desk {
    let clip: PointingFilm.Clip
    private let outline = SKShapeNode(), pill = SKNode(), button: SKShapeNode, buttonText: SKLabelNode
    /// The label with Stop, where the character must not go.
    private(set) var labelRect = CGRect.zero
    private var overlayFrom: Double?, overlayHide: Double?, pressAt: Double?
    private var showRequested = false, hideRequested = false, pressRequested = false, worked = false
    private var now = 0.0

    init(scene: SKScene, clip: PointingFilm.Clip) {
        self.clip = clip
        let size = PointingFilm.size
        // Wallpaper: a quiet two-tone gradient.
        let wall = SKSpriteNode(texture: Desk.gradient(size), size: size)
        wall.anchorPoint = .zero
        scene.addChild(wall)
        // The window.
        let window = CGRect(x: 160, y: 96, width: 1120, height: 750)
        let body = SKShapeNode(rect: window, cornerRadius: 12)
        body.fillColor = NSColor(white: 0.985, alpha: 1); body.strokeColor = NSColor(white: 0, alpha: 0.18); body.lineWidth = 1
        scene.addChild(body)
        let bar = SKShapeNode(rect: CGRect(x: window.minX, y: window.maxY - 52, width: window.width, height: 52), cornerRadius: 0)
        bar.fillColor = NSColor(white: 0.94, alpha: 1); bar.strokeColor = .clear
        scene.addChild(bar)
        for (i, color) in [NSColor(red: 1, green: 0.37, blue: 0.34, alpha: 1), NSColor(red: 1, green: 0.74, blue: 0.18, alpha: 1), NSColor(red: 0.16, green: 0.79, blue: 0.25, alpha: 1)].enumerated() {
            let dot = SKShapeNode(circleOfRadius: 6)
            dot.fillColor = color; dot.strokeColor = .clear
            dot.position = CGPoint(x: window.minX + 22 + CGFloat(i) * 20, y: window.maxY - 26)
            scene.addChild(dot)
        }
        Desk.text("Notes", 13, .semibold, NSColor(white: 0.2, alpha: 1), at: CGPoint(x: window.minX + 96, y: window.maxY - 31), in: scene, left: true)
        // Lines of a document: gray bars, nothing to read.
        for row in 0..<9 {
            let width: CGFloat = [620, 560, 640, 300, 600, 520, 610, 450, 380][row]
            let line = SKShapeNode(rect: CGRect(x: window.minX + 60, y: window.maxY - 110 - CGFloat(row) * 34, width: width, height: 10), cornerRadius: 5)
            line.fillColor = NSColor(white: 0.86, alpha: 1); line.strokeColor = .clear
            scene.addChild(line)
        }
        // The target.
        let target = clip.target
        button = SKShapeNode(rect: target, cornerRadius: 7)
        button.fillColor = NSColor(red: 0.16, green: 0.45, blue: 0.95, alpha: 1); button.strokeColor = .clear
        scene.addChild(button)
        let word = String(clip.label.split(separator: "“").last?.dropLast() ?? "")
        buttonText = Desk.text(word, 13, .semibold, .white, at: CGPoint(x: target.midX, y: target.midY - 5), in: scene)
        // Menu bar, island, dock.
        let menu = SKShapeNode(rect: CGRect(x: 0, y: size.height - 24, width: size.width, height: 24), cornerRadius: 0)
        menu.fillColor = NSColor(white: 1, alpha: 0.55); menu.strokeColor = .clear
        scene.addChild(menu)
        let island = SKShapeNode(rect: CGRect(x: 620, y: size.height - 32, width: 200, height: 40), cornerRadius: 12)
        island.fillColor = .black; island.strokeColor = .clear; island.zPosition = 60
        scene.addChild(island)
        let dock = SKShapeNode(rect: CGRect(x: 420, y: 6, width: 600, height: 62), cornerRadius: 18)
        dock.fillColor = NSColor(white: 1, alpha: 0.35); dock.strokeColor = NSColor(white: 1, alpha: 0.5)
        scene.addChild(dock)
        // Caption, bottom left on the wallpaper.
        Desk.text(clip.caption, 15, .medium, NSColor(white: 1, alpha: 0.95), at: CGPoint(x: 24, y: 32), in: scene, left: true).zPosition = 70
        // The overlay, as AgentOverlay draws it: white on a thin dark edge, a black capsule above with Stop.
        let frame = target.insetBy(dx: -6, dy: -6)
        outline.path = CGPath(roundedRect: frame, cornerWidth: 8, cornerHeight: 8, transform: nil)
        outline.strokeColor = .white; outline.lineWidth = 2; outline.fillColor = NSColor(white: 1, alpha: 0.06)
        outline.glowWidth = 0
        let edge = SKShapeNode(path: CGPath(roundedRect: frame.insetBy(dx: -1.5, dy: -1.5), cornerWidth: 9, cornerHeight: 9, transform: nil))
        edge.strokeColor = NSColor(white: 0, alpha: 0.45); edge.lineWidth = 2; edge.fillColor = .clear
        outline.addChild(edge)
        outline.alpha = 0; outline.zPosition = 40
        scene.addChild(outline)
        let labelWidth = CGFloat(clip.label.count) * 6.6 + 74
        let capsule = SKShapeNode(rect: CGRect(x: 0, y: 0, width: labelWidth, height: 26), cornerRadius: 13)
        capsule.fillColor = NSColor(white: 0, alpha: 0.88); capsule.strokeColor = .clear
        pill.addChild(capsule)
        Desk.text(clip.label, 12, .regular, .white, at: CGPoint(x: 12, y: 8), in: pill, left: true)
        let stop = SKShapeNode(rect: CGRect(x: labelWidth - 52, y: 4, width: 48, height: 18), cornerRadius: 9)
        stop.fillColor = NSColor(white: 1, alpha: 0.9); stop.strokeColor = .clear
        pill.addChild(stop)
        Desk.text("Stop", 11, .semibold, .black, at: CGPoint(x: labelWidth - 28, y: 8), in: pill)
        let above = frame.maxY + 6 + 26 > size.height - 24
        // As the app shows it with pointing on: ending at the target's right edge.
        pill.position = CGPoint(x: max(8, frame.maxX - labelWidth), y: above ? frame.minY - 32 : frame.maxY + 6)
        labelRect = CGRect(x: pill.position.x, y: pill.position.y, width: labelWidth, height: 26)
        pill.alpha = 0; pill.zPosition = 41
        scene.addChild(pill)
    }

    func showOverlay() { overlayFrom = now }

    func click(worked: Bool) {
        // Gone before the click, as AgentOverlay.hideNow does, then the press.
        overlayHide = now
        pressAt = now + 0.05
        self.worked = worked
    }

    func tick(_ t: Double) {
        now = t
        var shown: CGFloat = 0
        if let from = overlayFrom { shown = CGFloat(min(1, (t - from) / 0.15)) }
        if let gone = overlayHide { shown = t >= gone ? 0 : shown }
        outline.alpha = shown; pill.alpha = shown
        if let press = pressAt, t >= press {
            let p = t - press
            button.fillColor = p < 0.14 ? NSColor(red: 0.10, green: 0.33, blue: 0.75, alpha: 1)
                : worked ? NSColor(red: 0.20, green: 0.66, blue: 0.35, alpha: 1) : NSColor(red: 0.16, green: 0.45, blue: 0.95, alpha: 1)
            if worked, p >= 0.14, let done = clip.done { buttonText.text = done }
        }
    }

    @discardableResult
    static func text(_ string: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor, at point: CGPoint, in parent: SKNode, left: Bool = false) -> SKLabelNode {
        let label = SKLabelNode(text: string)
        label.fontName = NSFont.systemFont(ofSize: size, weight: weight).fontName
        label.fontSize = size
        label.fontColor = color
        label.horizontalAlignmentMode = left ? .left : .center
        label.verticalAlignmentMode = .baseline
        label.position = point
        parent.addChild(label)
        return label
    }

    static func gradient(_ size: CGSize) -> SKTexture {
        let image = NSImage(size: size, flipped: false) { rect in
            NSGradient(colors: [NSColor(red: 0.36, green: 0.47, blue: 0.62, alpha: 1), NSColor(red: 0.72, green: 0.62, blue: 0.58, alpha: 1)])?.draw(in: rect, angle: 70)
            return true
        }
        return SKTexture(image: image)
    }
}
