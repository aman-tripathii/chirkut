import SwiftUI

/// The sung line split around the cutout: the first half left of it, the rest right, swept as one.
/// Nothing hangs below the menu bar, so browser tabs stay free.
struct LyricWings: View {
    let lyrics: IslandLyrics
    let media: IslandMedia
    let cutoutWidth: CGFloat

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !media.isPlaying)) { context in
            let time = media.position(at: context.date) ?? 0
            let index = lyrics.index(at: time)
            let line = index.map { lyrics.lines[$0].text } ?? ""
            let halves = Self.halves(line)
            let progress = Self.progress(index.map { lyrics.progress($0, at: time) } ?? 0, halves)
            HStack(spacing: 0) {
                SweepText(text: halves.left, progress: progress.left, size: 13)
                    .padding(.trailing, 8)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                Color.clear.frame(width: cutoutWidth)
                SweepText(text: halves.right, progress: progress.right, size: 13)
                    .padding(.leading, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(index)
            .transition(.opacity)
            .animation(.easeOut(duration: 0.2), value: index)
        }
        .accessibilityIdentifier("notch-lyric-wings")
    }

    /// Splits at the space nearest the middle. A single word stays on the left.
    static func halves(_ line: String) -> (left: String, right: String) {
        let words = line.split(separator: " ").map(String.init)
        guard words.count > 1 else { return (words.first ?? "", "") }
        let options = (1..<words.count).map { (words[..<$0].joined(separator: " "), words[$0...].joined(separator: " ")) }
        return options.min { abs($0.0.count - $0.1.count) < abs($1.0.count - $1.1.count) } ?? (line, "")
    }

    /// The whole line's progress as each half's own: the left fills first, then the right.
    static func progress(_ whole: Double, _ halves: (left: String, right: String)) -> (left: Double, right: Double) {
        let left = Double(halves.left.count), right = Double(halves.right.count)
        let sung = whole * (left + right)
        return (left > 0 ? min(sung / left, 1) : 0, right > 0 ? min(max((sung - left) / right, 0), 1) : 0)
    }
}
