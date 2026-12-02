import CoreGraphics
import Foundation
import Testing
@testable import NotchShell

@Suite("NotchGeometry")
struct NotchGeometryTests {
    // A 14-inch MacBook Pro in default scaling: 1512 x 982 points, a 32 pt notch, menu-bar strips
    // of 662 pt either side, so the cutout is 188 pt wide.
    let macBook = CGRect(x: 0, y: 0, width: 1512, height: 982)

    @Test("A notched screen wraps the cutout exactly")
    func notchedScreen() {
        let geometry = NotchGeometry.resolve(
            screenFrame: macBook, safeAreaTop: 32,
            auxiliaryLeftWidth: 662, auxiliaryRightWidth: 662
        )
        #expect(geometry.kind == .hardwareNotch)
        #expect(geometry.restingFrame == CGRect(x: 662, y: 950, width: 188, height: 32))
    }

    @Test("A screen without a notch gets a centred pill at the top edge")
    func plainScreen() {
        let display = CGRect(x: 1512, y: 0, width: 2560, height: 1440)
        let geometry = NotchGeometry.resolve(
            screenFrame: display, safeAreaTop: 0,
            auxiliaryLeftWidth: nil, auxiliaryRightWidth: nil
        )
        #expect(geometry.kind == .floatingPill)
        #expect(geometry.restingFrame.midX == display.midX)
        #expect(geometry.restingFrame.maxY == display.maxY)
        #expect(geometry.restingFrame.size == NotchGeometry.pillSize)
    }

    @Test("A safe-area inset without both auxiliary strips is not a notch")
    func insetWithoutStrips() {
        let geometry = NotchGeometry.resolve(
            screenFrame: macBook, safeAreaTop: 32,
            auxiliaryLeftWidth: 662, auxiliaryRightWidth: nil
        )
        #expect(geometry.kind == .floatingPill)
    }

    @Test("Strips that leave no room between them fall back to the pill")
    func stripsCoverTheWidth() {
        let geometry = NotchGeometry.resolve(
            screenFrame: macBook, safeAreaTop: 32,
            auxiliaryLeftWidth: 800, auxiliaryRightWidth: 800
        )
        #expect(geometry.kind == .floatingPill)
    }

    @Test("Opening keeps the island centred and pinned to the top")
    func expanded() {
        let geometry = NotchGeometry.resolve(
            screenFrame: macBook, safeAreaTop: 32,
            auxiliaryLeftWidth: 662, auxiliaryRightWidth: 662
        )
        let open = geometry.expandedFrame(size: CGSize(width: 520, height: 180))
        #expect(open.midX == geometry.restingFrame.midX)
        #expect(open.maxY == macBook.maxY)
        #expect(open.size == CGSize(width: 520, height: 180))
    }

    @Test("Compact slots widen the island equally on both sides, same height")
    func compact() {
        let geometry = NotchGeometry.resolve(
            screenFrame: macBook, safeAreaTop: 32,
            auxiliaryLeftWidth: 662, auxiliaryRightWidth: 662
        )
        let compact = geometry.compactFrame(sideWidth: 34)
        #expect(compact == CGRect(x: 628, y: 950, width: 256, height: 32))
        #expect(compact.midX == geometry.restingFrame.midX)
        #expect(geometry.compactFrame(sideWidth: -5) == geometry.restingFrame)
    }

    @Test("The open island grows a row per item, capped at five, one row when empty")
    @MainActor
    func expandedSizing() {
        let empty = NotchController.expandedSize(itemCount: 0, restingHeight: 32)
        let one = NotchController.expandedSize(itemCount: 1, restingHeight: 32)
        let three = NotchController.expandedSize(itemCount: 3, restingHeight: 32)
        let many = NotchController.expandedSize(itemCount: 12, restingHeight: 32)
        #expect(empty == one)
        #expect(three.height - one.height == 2 * NotchController.rowHeight)
        #expect(many == NotchController.expandedSize(itemCount: 5, restingHeight: 32))

        // A prompt adds its card and keeps at most two rows beside it.
        let prompt = NotchController.expandedSize(itemCount: 0, promptHeight: 178, restingHeight: 32)
        let promptRows = NotchController.expandedSize(itemCount: 9, promptHeight: 178, restingHeight: 32)
        // Explicit CGFloat: inside #expect the bare literal sum was typed Int, and
        // `238.0 == 238` evaluated to false.
        #expect(prompt.height == CGFloat(32 + 28 + 178))
        #expect(promptRows.height - prompt.height == 2 * NotchController.rowHeight)

        // Media adds its row; with no agents it replaces the "No agents running." row.
        let mediaOnly = NotchController.expandedSize(itemCount: 0, hasMedia: true, restingHeight: 32)
        let mediaAndAgent = NotchController.expandedSize(itemCount: 1, hasMedia: true, restingHeight: 32)
        #expect(mediaOnly.height == empty.height - NotchController.rowHeight + NotchController.mediaRowHeight)
        #expect(mediaAndAgent.height == one.height + NotchController.mediaRowHeight)
    }

    @Test("The compact island headlines the most urgent status")
    func headline() {
        func item(_ status: IslandItem.Status) -> IslandItem {
            IslandItem(id: UUID().uuidString, title: "t", detail: nil, status: status, since: .now)
        }
        #expect([IslandItem]().headlineStatus == nil)
        #expect([item(.done), item(.idle)].headlineStatus == .done)
        #expect([item(.done), item(.working)].headlineStatus == .working)
        #expect([item(.working), item(.needsYou), item(.done)].headlineStatus == .needsYou)
        #expect([item(.idle)].headlineStatus == .idle)
    }

    @Test("Opening never shrinks below the island at rest")
    func expandedNeverSmaller() {
        let geometry = NotchGeometry(
            kind: .hardwareNotch, restingFrame: CGRect(x: 0, y: 0, width: 200, height: 32)
        )
        let open = geometry.expandedFrame(size: CGSize(width: 100, height: 10))
        #expect(open.size == CGSize(width: 200, height: 32))
    }
}
