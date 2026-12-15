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
}
