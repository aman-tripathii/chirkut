import CoreGraphics
import Foundation
import Testing
@testable import NotchShell

/// docs/NOTCH-V3.md phase 6: on a screen without a notch the island floats as a glass card.
@Suite("Floating island")
@MainActor
struct FloatingTests {
    @Test("A screen without a cutout resolves to the floating pill")
    func geometry() {
        let screen = CGRect(x: 0, y: 0, width: 2560, height: 1440)
        let geometry = NotchGeometry.resolve(screenFrame: screen, safeAreaTop: 0, auxiliaryLeftWidth: nil, auxiliaryRightWidth: nil)
        #expect(geometry.kind == .floatingPill)
        #expect(geometry.restingFrame.midX == screen.midX)
    }

    @Test("The floating card has no shoulders, at rest or open")
    func shoulders() {
        let state = NotchState()
        state.floating = true
        state.media = IslandMedia(title: "x", subtitle: "y", isPlaying: true, appBundleID: nil)
        #expect(state.islandShoulder == 0)
        state.mode = .expanded
        #expect(state.islandShoulder == 0)
    }

    @Test("Its shape rounds every corner; the notch shape keeps a flat top")
    func shape() {
        let rect = CGRect(x: 0, y: 0, width: 200, height: 80)
        let card = IslandShape(bottomRadius: 20, shoulder: 0, topRadius: 20).path(in: rect)
        let notch = IslandShape(bottomRadius: 20, shoulder: 0).path(in: rect)
        #expect(!card.contains(CGPoint(x: 1, y: 1)), "the card's top corner is cut away")
        #expect(notch.contains(CGPoint(x: 1, y: 1)), "the notch shape is flush with the top")
    }

    @Test("The display setting defaults to automatic and survives older stored values")
    func display() throws {
        #expect(IslandAppearance().display == .automatic)
        let decoded = try JSONDecoder().decode(IslandAppearance.self, from: Data(#"{"accent":"blue"}"#.utf8))
        #expect(decoded.display == .automatic)
    }
}
