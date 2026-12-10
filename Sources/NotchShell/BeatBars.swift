import AppKit
import os
import SwiftUI

/// The music's current bar heights (0...1, bass first). Written from the audio queue, read by the
/// bars when they draw, so a beat never goes through SwiftUI.
public final class BeatLevels: Sendable {
    public static let shared = BeatLevels()
    public static let count = 5
    private static let still = [Float](repeating: 0, count: count)
    private let state = OSAllocatedUnfairLock(initialState: (levels: BeatLevels.still, at: Date.distantPast))

    /// Seconds since sound last arrived.
    public var age: TimeInterval { state.withLock { -$0.at.timeIntervalSinceNow } }

    /// The bars now; at rest when no sound has arrived for a moment (a silent passage).
    public var current: [Float] { state.withLock { -$0.at.timeIntervalSinceNow < 0.3 ? $0.levels : Self.still } }

    public func reset() { state.withLock { $0 = (Self.still, .distantPast) } }

    public func set(_ levels: [Float]) {
        guard levels.count == Self.count else { return }
        state.withLock { $0 = (levels, Date()) }
    }
}

/// Five bars that move with the music. Plain layers on a 20 Hz timer, and nothing is sent to the
/// screen when no bar changed height, because this runs all the time a song plays.
struct BeatBars: NSViewRepresentable {
    /// The song's artwork, for the same colours as the rhythm bars. Nil keeps them white.
    var artwork: Data? = nil

    func makeNSView(context: Context) -> BarsView { BarsView() }
    func updateNSView(_ view: BarsView, context: Context) { view.paint(artwork) }
    static func dismantleNSView(_ view: BarsView, coordinator: ()) { view.stop() }

    final class BarsView: NSView {
        private let bars = (0..<BeatLevels.count).map { _ in CAGradientLayer() }
        private var artwork: Data?
        private var heights = [CGFloat](repeating: 0, count: BeatLevels.count)
        private var timer: Timer?

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            for bar in bars {
                bar.colors = RhythmBars.BarsView.colours(playing: true, palette: nil)
                bar.startPoint = CGPoint(x: 0.5, y: 1)
                bar.endPoint = CGPoint(x: 0.5, y: 0)
                bar.opacity = 0.9
                layer?.addSublayer(bar)
            }
            setAccessibilityElement(false)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            let timer = Timer(timeInterval: 1.0 / 20, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.draw(force: false) }
            }
            timer.tolerance = 0.01
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }

        /// The cover's colours down each bar, worked out once per cover.
        func paint(_ artwork: Data?) {
            guard artwork != self.artwork else { return }
            self.artwork = artwork
            let colours = RhythmBars.BarsView.colours(playing: true, palette: ArtPalette.colours(from: artwork)?.map(\.cgColor))
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for bar in bars { bar.colors = colours }
            CATransaction.commit()
        }

        /// What the first bar shows: for tests.
        var barColours: [CGColor] { (bars.first?.colors as? [CGColor]) ?? [] }

        func stop() {
            timer?.invalidate()
            timer = nil
        }

        override func layout() {
            super.layout()
            draw(force: true)
        }

        private func draw(force: Bool) {
            let next = Self.heights(BeatLevels.shared.current, in: bounds.height)
            guard force || next != heights else { return }
            heights = next
            let pitch = bounds.width / (CGFloat(bars.count) - 0.4), width = pitch * 0.6
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (index, bar) in bars.enumerated() {
                bar.frame = CGRect(x: CGFloat(index) * pitch, y: (bounds.height - next[index]) / 2, width: width, height: next[index])
                bar.cornerRadius = width / 2
            }
            CATransaction.commit()
        }

        /// Bar heights in whole points, never shorter than a dot.
        static func heights(_ levels: [Float], in height: CGFloat) -> [CGFloat] {
            levels.map { max(2, (height * CGFloat(min(max($0, 0), 1))).rounded()) }
        }
    }
}
