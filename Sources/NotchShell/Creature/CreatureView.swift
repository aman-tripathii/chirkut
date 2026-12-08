import AppKit
import Metal
import QuartzCore
import SpriteKit

/// Shows the puppet. It draws to its own Metal layer, once for each `show`: an SKView would wake up
/// at the display's full refresh rate (measured: 9% of a core and 100 MB).
final class CreatureView: NSView {
    var onDown: (() -> Void)?
    var onDrag: (() -> Void)?
    var onUp: (() -> Void)?

    private let clip = CALayer(), art = CAMetalLayer()
    private let renderer: SKRenderer, queue: MTLCommandQueue
    private let puppet: CreaturePuppet

    /// Bundled by scripts/package.sh; a bare debug build reads them from CHIRKUT_PARTS, if set.
    static var parts: URL? {
        ProcessInfo.processInfo.environment["CHIRKUT_PARTS"].map { URL(fileURLWithPath: $0) } ?? Bundle.main.resourceURL?.appendingPathComponent("Character/parts")
    }

    static func size(_ scale: CGFloat) -> CGSize {
        CGSize(width: (CreaturePuppet.canvas.width * scale).rounded(), height: (CreaturePuppet.canvas.height * scale).rounded())
    }

    init?(scale: CGFloat) {
        guard let puppet = Self.parts.flatMap(CreaturePuppet.init(folder:)), let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        self.puppet = puppet
        self.queue = queue
        renderer = SKRenderer(device: device)
        super.init(frame: NSRect(origin: .zero, size: Self.size(scale)))
        wantsLayer = true
        clip.masksToBounds = true
        layer?.addSublayer(clip)
        art.device = device
        art.pixelFormat = .bgra8Unorm
        art.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        art.isOpaque = false
        art.maximumDrawableCount = 2
        clip.addSublayer(art)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Chirkut")
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onDown?() }
    override func mouseDragged(with event: NSEvent) { onDrag?() }
    override func mouseUp(with event: NSEvent) { onUp?() }

    /// The part of the view the character covers, for deciding whether a click is meant for it.
    var body: CGRect { CGRect(x: bounds.width * 0.15, y: bounds.height * 0.04, width: bounds.width * 0.7, height: bounds.height * 0.6) }

    /// `ceiling`: how much of the view, from the bottom, may show.
    func show(_ frame: CreatureFrame, ceiling: CGFloat?) {
        let sharpness = window?.backingScaleFactor ?? 2, pixels = CGSize(width: bounds.width * sharpness, height: bounds.height * sharpness)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        clip.frame = CGRect(x: 0, y: 0, width: bounds.width, height: min(max(ceiling ?? bounds.height, 0), bounds.height))
        art.frame = bounds
        art.opacity = Float(frame.opacity)
        if renderer.scene == nil || art.drawableSize != pixels {
            art.contentsScale = sharpness
            art.drawableSize = pixels
            renderer.scene = puppet.stage(pixels)
        }
        CATransaction.commit()

        puppet.draw(frame.body)
        renderer.update(atTime: CACurrentMediaTime())
        // Without a free drawable (display asleep) this frame is skipped.
        guard let drawable = art.nextDrawable(), let buffer = queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        renderer.render(withViewport: CGRect(origin: .zero, size: pixels), commandBuffer: buffer, renderPassDescriptor: pass)
        buffer.present(drawable)
        buffer.commit()
    }
}
