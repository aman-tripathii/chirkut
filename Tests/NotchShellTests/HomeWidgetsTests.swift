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
        var widest = IslandAppearance()
        widest.homeWidgets = NotchLayout.editingWidgets
        let all = NotchLayout.openSize(.init(tab: .home), restingHeight: 37, appearance: widest)
        let narrow = NotchLayout.openSize(.init(tab: .home), restingHeight: 37, appearance: two)
        let editing = NotchLayout.openSize(.init(tab: .home, homeEditing: true), restingHeight: 37, appearance: two)
        #expect(narrow.width < all.width)
        #expect(editing.width == all.width)
        #expect(editing.height > narrow.height)
    }

    @Test("Stored widgets keep their order; unknown ones drop, empty falls back, at most four")
    func storage() throws {
        let order = try JSONDecoder().decode(IslandAppearance.self, from: Data(#"{"homeWidgets":["todos","music","nonsense","weather"]}"#.utf8))
        #expect(order.homeWidgets == [.todos, .music, .weather])
        let empty = try JSONDecoder().decode(IslandAppearance.self, from: Data(#"{"homeWidgets":[]}"#.utf8))
        #expect(empty.homeWidgets == IslandAppearance.HomeWidget.defaults)
        let many = try JSONDecoder().decode(IslandAppearance.self, from: Data(#"{"homeWidgets":["music","system","agent","timer","weather"]}"#.utf8))
        #expect(many.homeWidgets.count == IslandAppearance.HomeWidget.maxShown)
    }

    @Test("A connected headset's banner says Connected and shows its battery as a ring")
    func connected() {
        let banner = IslandBanner.connected(name: "Maya's AirPods Pro", symbol: "airpods.pro", battery: 82, until: Date())
        #expect(banner.eyebrow == "Connected")
        #expect(banner.title == "Maya's AirPods Pro")
        #expect(banner.ring == 0.82)
        #expect(IslandBanner.connected(name: "x", symbol: "headphones", battery: nil, until: Date()).ring == nil)
        let parts = IslandBanner.connected(name: "x", symbol: "airpods", battery: 79, parts: [("L", 82), ("R", 79), ("Case", 140)], until: Date())
        #expect(parts.rings == [.init(label: "L", value: 0.82), .init(label: "R", value: 0.79), .init(label: "Case", value: 1)])
    }
}
