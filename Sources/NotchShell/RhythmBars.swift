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
    var animated = true

    func makeNSView(context: Context) -> BarsView { BarsView() }

    func updateNSView(_ view: BarsView, context: Context) {
        view.show(moving: isPlaying && animated, playing: isPlaying, seed: seed, tempo: tempo)
    }

    /// How one bar moves: a full rise and fall lasts `2 × period` seconds, starting `offset`
    /// seconds in, between `low` and full height.
    nonisolated struct Beat: Equatable, Sendable {
        let period: Double
        let offset: Double
        let low: Double
    }

    nonisolated static let count = 5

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
        private let bars = (0..<RhythmBars.count).map { _ in CALayer() }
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

        override func layout() {
            super.layout()
            restyle()
        }

        private func restyle() {
            guard let shown, bounds.width > 0 else { return }
            let beats = RhythmBars.beats(seed: shown.seed, tempo: shown.tempo)
            let pitch = bounds.width / (CGFloat(bars.count) - 0.4), width = pitch * 0.6
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (index, bar) in bars.enumerated() {
                bar.removeAllAnimations()
                bar.backgroundColor = NSColor.white.withAlphaComponent(shown.playing ? (index == 0 ? 0.95 : 0.75) : 0.45).cgColor
                // Size and place, never `frame`: the bar is still shrunk from the last redraw,
                // and a frame set through that shrink makes it several times too tall.
                bar.bounds = CGRect(x: 0, y: 0, width: width, height: bounds.height)
                bar.position = CGPoint(x: CGFloat(index) * pitch + width / 2, y: bounds.height / 2)
                bar.cornerRadius = width / 2
                let beat = beats[index]
                // At rest the bars keep the song's shape, low; paused they all sit at a dot.
                let still = shown.playing ? beat.low + 0.35 * (1 - beat.low) * Double(index % 2 + 1) / 2 : 0.25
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
