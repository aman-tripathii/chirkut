import AppKit
import QuartzCore
import SwiftUI

/// Five bars that move while music plays, drawn by Core Animation. The render server runs the
/// frames, so Chirkut itself does almost no work while they move: about 0.3% CPU, against 5% for
/// SwiftUI bars on a timeline and 8 to 11% for the animated waveform symbol (measured on an M5,
/// 30 seconds each). Nothing here listens to the sound. Each song gets its own steady rhythm from
/// its title and artist, so two songs move differently and the same song always moves the same;
/// with synced lyrics, how densely the words come sets the pace.
struct RhythmBars: NSViewRepresentable {
    let isPlaying: Bool
    /// The song's title and artist. Changing it changes the rhythm.
    let seed: String
    /// The song's pace from its synced lyrics, when known; otherwise the seed picks one.
    var tempo: Double? = nil
    /// The song's artwork: its main colours run down the bars. Nil keeps them white.
    var artwork: Data? = nil
    var animated = true

    func makeNSView(context: Context) -> BarsView { BarsView() }

    func updateNSView(_ view: BarsView, context: Context) {
        view.show(moving: isPlaying && animated, playing: isPlaying, seed: seed, tempo: tempo)
        view.paint(artwork)
    }

    /// How one bar moves: a full rise and fall lasts `2 × period` seconds, starting `offset`
    /// seconds in, between `low` and full height.
    nonisolated struct Beat: Equatable, Sendable {
        let period: Double
        let offset: Double
        let low: Double
    }

    nonisolated static let count = 5

    /// The bars' heights when they are not moving (Animate the level meter off): a frozen moment of
    /// the song's rhythm. Five clearly different heights in the song's own order, each nudged a
    /// little by the song, so it is never flat and two songs rarely look alike.
    nonisolated static func shape(_ beats: [Beat]) -> [Double] {
        let ladder = [0.35, 0.55, 0.72, 0.88, 1.0]
        let phases = beats.map { 0.5 + 0.5 * sin($0.offset / $0.period * .pi) }
        let order = phases.indices.sorted { phases[$0] < phases[$1] }
        var heights = [Double](repeating: 0.5, count: beats.count)
        for (rank, index) in order.enumerated() {
            let nudge = (beats[index].low - 0.275) * 0.6 // about ±0.045
            heights[index] = min(max(ladder[min(rank, ladder.count - 1)] + nudge, 0.3), 1)
        }
        return heights
    }

    /// The same seed always gives the same beats. A stable hash (FNV-1a), because Swift's own
    /// `Hasher` changes on every launch. One tempo per song, so the bars keep together, and a
    /// small spread per bar so they never move in step.
    nonisolated static func beats(seed: String, tempo known: Double? = nil) -> [Beat] {
        var state = seed.utf8.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
        func next() -> Double {
            // SplitMix64, so neighbouring draws are unrelated.
            state &+= 0x9e37_79b9_7f4a_7c15
            var z = state
            z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
            z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
            return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
        }
        let guessed = 0.8 + next() * 0.45 // 0.8x to 1.25x; drawn either way so the bars keep their pattern
        let tempo = known ?? guessed
        return (0..<count).map { _ in
            let period = (0.32 + next() * 0.24) / tempo
            return Beat(period: period, offset: next() * period * 2, low: 0.2 + next() * 0.15)
        }
    }

    final class BarsView: NSView {
        private let bars = (0..<RhythmBars.count).map { _ in CAGradientLayer() }
        private var artwork: Data?
        private var palette: [CGColor]?
        /// Each bar's own size, before its rhythm shrinks it: for tests.
        var barBounds: [CGRect] { bars.map(\.bounds) }
        private var shown: (moving: Bool, playing: Bool, seed: String, tempo: Double?)?

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            for bar in bars { layer?.addSublayer(bar) }
            setAccessibilityElement(false)
        }

        required init?(coder: NSCoder) { nil }

        func show(moving: Bool, playing: Bool, seed: String, tempo: Double?) {
            if let shown, shown.moving == moving, shown.playing == playing, shown.seed == seed, shown.tempo == tempo { return }
            shown = (moving, playing, seed, tempo)
            restyle()
        }

        /// Colours from the artwork, worked out once per cover.
        func paint(_ artwork: Data?) {
            guard artwork != self.artwork else { return }
            self.artwork = artwork
            let next = ArtPalette.colours(from: artwork)?.map(\.cgColor)
            guard next != palette else { return }
            palette = next
            restyle()
        }

        /// The colours a bar shows now, top first: for tests.
        var barColours: [CGColor] { (bars.first?.colors as? [CGColor]) ?? [] }

        override func layout() {
            super.layout()
            restyle()
        }

        /// White when paused or without colourful art; otherwise the art's colours, top to bottom,
        /// with one colour fading slightly toward the foot.
        static func colours(playing: Bool, palette: [CGColor]?) -> [CGColor] {
            let white = NSColor.white.cgColor
            guard playing, let palette, let first = palette.first else { return [white, white] }
            return palette.count == 1 ? [first, first.copy(alpha: 0.7) ?? first] : palette
        }

        private func restyle() {
            guard let shown, bounds.width > 0 else { return }
            let beats = RhythmBars.beats(seed: shown.seed, tempo: shown.tempo)
            let pitch = bounds.width / (CGFloat(bars.count) - 0.4), width = pitch * 0.6
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (index, bar) in bars.enumerated() {
                bar.removeAllAnimations()
                bar.colors = Self.colours(playing: shown.playing, palette: palette)
                bar.startPoint = CGPoint(x: 0.5, y: 1) // the strongest colour on top
                bar.endPoint = CGPoint(x: 0.5, y: 0)
                bar.opacity = shown.playing ? (index == 0 ? 0.95 : 0.8) : 0.45
                // Size and place, never `frame`: the bar is still shrunk from the last redraw,
                // and a frame set through that shrink makes it several times too tall.
                bar.bounds = CGRect(x: 0, y: 0, width: width, height: bounds.height)
                bar.position = CGPoint(x: CGFloat(index) * pitch + width / 2, y: bounds.height / 2)
                bar.cornerRadius = width / 2
                let beat = beats[index]
                // Not moving, they hold the song's own shape; paused they all sit low.
                let still = shown.playing ? RhythmBars.shape(beats)[index] : 0.25
                bar.transform = CATransform3DMakeScale(1, CGFloat(still), 1)
                guard shown.moving else { continue }
                let rise = CABasicAnimation(keyPath: "transform.scale.y")
                rise.fromValue = beat.low
                rise.toValue = 1.0
                rise.duration = beat.period
                rise.timeOffset = beat.offset
                rise.autoreverses = true
                rise.repeatCount = .infinity
                rise.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                bar.add(rise, forKey: "rhythm")
            }
            CATransaction.commit()
        }
    }
}
