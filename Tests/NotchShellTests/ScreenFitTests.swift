import CoreGraphics
import Testing
@testable import NotchShell

/// Screen widths in points: each Mac's default, and the narrowest (largest text) setting.
@Suite("The open island fits every Mac's screen")
@MainActor
struct ScreenFitTests {
    nonisolated static let screens: [(String, CGFloat)] = [
        ("largest text on a 13 or 14-inch MacBook", 1024), ("MacBook Air 13", 1470), ("MacBook Pro 14", 1512), ("MacBook Air 15", 1710),
        ("MacBook Pro 16", 1728), ("iMac 24", 2240), ("Full HD display", 1920),
    ]

    @Test("Every tab fits, at every width setting, with the widest Home", arguments: screens)
    func fits(_ name: String, _ width: CGFloat) {
        for setting in IslandAppearance.Width.allCases {
            var appearance = IslandAppearance()
            appearance.width = setting
            appearance.homeWidgets = NotchLayout.editingWidgets
            for tab in IslandTab.allCases {
                for editing in [false, true] {
                    let size = NotchLayout.openSize(.init(tab: tab, hasMedia: true, homeEditing: editing), restingHeight: 32,
                                                    appearance: appearance, screenWidth: width)
                    #expect(size.width < width, "\(name), \(tab), \(setting)")
                }
            }
        }
    }

    @Test("Home drops widgets from the end only when they do not fit; the default set always does")
    func widgets() {
        let four = NotchLayout.editingWidgets
        #expect(NotchLayout.fitting(four, screenWidth: 1512) == four)
        #expect(NotchLayout.fitting(four, screenWidth: 1024) == Array(four.prefix(NotchLayout.fitting(four, screenWidth: 1024).count)))
        #expect(NotchLayout.fitting(four, screenWidth: 1024).count < 4)
        #expect(NotchLayout.fitting(IslandAppearance.HomeWidget.defaults, screenWidth: 1024).count == 3)
        #expect(NotchLayout.fitting(four, screenWidth: 100).count == 1)
    }
}
