import CoreGraphics
import Foundation
import Testing
@testable import NotchShell

/// docs/NOTCH-V3.md 3b and 2b: Home's chosen widgets set its width; device banners carry a ring.
@Suite("Home widgets and device banners")
@MainActor
struct HomeWidgetsTests {
    @Test("Fewer widgets make a narrower Home; editing makes room for all of them")
    func width() {
        var two = IslandAppearance()
        two.homeWidgets = [.music, .timer]
        let all = NotchLayout.openSize(.init(tab: .home), restingHeight: 37, appearance: IslandAppearance())
        let narrow = NotchLayout.openSize(.init(tab: .home), restingHeight: 37, appearance: two)
        let editing = NotchLayout.openSize(.init(tab: .home, homeEditing: true), restingHeight: 37, appearance: two)
        #expect(narrow.width < all.width)
        #expect(editing.width == all.width)
        #expect(editing.height > narrow.height)
    }

    @Test("Stored widgets keep their order; unknown or empty lists fall back to all")
    func storage() throws {
        let order = try JSONDecoder().decode(IslandAppearance.self, from: Data(#"{"homeWidgets":["todos","music","weather"]}"#.utf8))
        #expect(order.homeWidgets == [.todos, .music])
        let empty = try JSONDecoder().decode(IslandAppearance.self, from: Data(#"{"homeWidgets":[]}"#.utf8))
        #expect(empty.homeWidgets == IslandAppearance.HomeWidget.allCases)
    }

    @Test("A connected headset's banner says Connected and shows its battery as a ring")
    func connected() {
        let banner = IslandBanner.connected(name: "Maya's AirPods Pro", symbol: "airpods.pro", battery: 82, until: Date())
        #expect(banner.eyebrow == "Connected")
        #expect(banner.title == "Maya's AirPods Pro")
        #expect(banner.ring == 0.82)
        #expect(IslandBanner.connected(name: "x", symbol: "headphones", battery: nil, until: Date()).ring == nil)
    }
}
