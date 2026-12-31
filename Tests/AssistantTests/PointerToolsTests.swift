import CoreGraphics
import Foundation
import Testing
@testable import Assistant

@Suite("Clicking text found on screen")
struct PointerToolsTests {
    let lines = [ScreenText.Line(text: "Save Draft", frame: CGRect(x: 100, y: 200, width: 80, height: 20)),
                 ScreenText.Line(text: "To: ravi@example.com", frame: CGRect(x: 100, y: 100, width: 200, height: 20)),
                 ScreenText.Line(text: "Draft saved yesterday", frame: CGRect(x: 100, y: 300, width: 210, height: 20))]

    @Test("An exact line wins over lines that only contain the words")
    func exact() throws {
        let (frame, text) = try ScreenText.target("save draft", in: lines).get()
        #expect(text == "Save Draft" && frame == CGRect(x: 100, y: 200, width: 80, height: 20))
    }

    @Test("Inside a longer line, the click goes to where the words sit")
    func narrowed() throws {
        let (frame, _) = try ScreenText.target("ravi@example.com", in: lines).get()
        // "to: ravi@example.com" is 20 characters; the address starts at 4 and is 16 long.
        #expect(abs(frame.minX - 140) < 0.001 && abs(frame.width - 160) < 0.001)
    }

    @Test("Text that is missing or appears twice is refused, with what was seen")
    func refused() {
        #expect(throws: ToolFailure.self) { try ScreenText.target("Send", in: lines).get() }
        #expect(throws: ToolFailure.self) { try ScreenText.target("draft", in: lines + [ScreenText.Line(text: "Old draft", frame: .zero)]).get() }
        #expect(throws: ToolFailure.self) { try ScreenText.target("  ", in: lines).get() }
    }

    @Test("A click on plain text that changed nothing says so and where to look instead; an unclear one claims nothing")
    func outcome() throws {
        let nothing = ClickTextTool.outcome(change: nil, isSame: true, closedTabs: ["Mail", "Files", ""])
        #expect(nothing.hasPrefix(ClickTextTool.nothingChanged))
        #expect(nothing.contains("(\u{201C}Mail\u{201D}, \u{201C}Files\u{201D}) with ui_click") && JobView.didNothing(nothing))
        #expect(ClickTextTool.outcome(change: nil, isSame: true, closedTabs: []).hasSuffix("look in ui_menus."))
        // Pixels changed though Accessibility shows nothing (a canvas app): not called useless.
        let unclear = ClickTextTool.outcome(change: nil, isSame: false, closedTabs: ["Mail"])
        #expect(unclear == "Take a ui_snapshot or read the screen to see the result." && !JobView.didNothing(unclear))
        #expect(ClickTextTool.outcome(change: "Changed: button.", isSame: false, closedTabs: []).hasPrefix("Changed: button."))
    }

    @Test("Two pictures are the same only to the last pixel")
    func samePicture() throws {
        func picture(_ width: Int, dot: Bool) throws -> CGImage {
            let context = try #require(CGContext(data: nil, width: width, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                                                 space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: width, height: 20))
            if dot { context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1)); context.fill(CGRect(x: 3, y: 3, width: 1, height: 1)) }
            return try #require(context.makeImage())
        }
        #expect(ScreenFeed.isSame(try picture(30, dot: false), try picture(30, dot: false)))
        #expect(!ScreenFeed.isSame(try picture(30, dot: false), try picture(30, dot: true)))
        #expect(!ScreenFeed.isSame(try picture(30, dot: false), try picture(31, dot: false)))
    }
}
