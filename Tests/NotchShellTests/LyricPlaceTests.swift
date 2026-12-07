import CoreGraphics
import Testing
@testable import NotchShell

@Suite("Lyrics beside the notch, or stepping aside under it")
@MainActor
struct LyricPlaceTests {
    private func playing(_ place: IslandAppearance.LyricPlace) -> NotchController {
        let controller = NotchController()
        controller.state.geometry = NotchGeometry(kind: .hardwareNotch, restingFrame: CGRect(x: 662, y: 950, width: 188, height: 32))
        controller.state.appearance.lyricPlace = place
        controller.setMedia(IslandMedia(title: "Song", subtitle: "A", isPlaying: true, appBundleID: nil))
        controller.setLyrics(IslandLyrics(title: "Song", status: .found, lines: [.init(text: "la", start: 0, end: nil)]))
        return controller
    }

    @Test("Beside is wider and no taller than the notch; without a notch the line stays under")
    func beside() {
        let controller = playing(.beside)
        #expect(controller.state.showsLyricWings && !controller.state.showsLyricStrip)
        #expect(controller.state.islandSize.height == 32)
        #expect(controller.state.islandSize.width > playing(.under).state.islandSize.width)
        controller.state.floating = true
        #expect(controller.state.showsLyricStrip && !controller.state.showsLyricWings)
    }

    @Test("The pointer on the line moves it away; on the notch it does not")
    func aside() {
        let controller = playing(.under)
        #expect(!controller.moveLyricsAside(for: CGPoint(x: 750, y: 965)))
        #expect(controller.state.showsLyricStrip)
        #expect(controller.moveLyricsAside(for: CGPoint(x: 750, y: 935)))
        #expect(!controller.state.showsLyricStrip)
        #expect(controller.state.islandSize.height == 32)
        #expect(controller.state.mode == .resting, "reaching for a tab does not open the island")
        #expect(!playing(.beside).moveLyricsAside(for: CGPoint(x: 750, y: 935)))
    }

    @Test("A line splits near its middle and fills left to right across the notch")
    func split() {
        let halves = LyricWings.halves("ja kai toffee-taffee kha lena, kucha dharaya na")
        #expect(halves.left == "ja kai toffee-taffee kha" && halves.right == "lena, kucha dharaya na")
        #expect(LyricWings.halves("Zehnaseeb") == ("Zehnaseeb", ""))
        #expect(LyricWings.halves("") == ("", ""))
        let quarter = LyricWings.progress(0.25, ("aaaa", "bbbb")), most = LyricWings.progress(0.75, ("aaaa", "bbbb"))
        #expect(quarter.left == 0.5 && quarter.right == 0)
        #expect(most.left == 1 && most.right == 0.5)
    }
}
