import CoreGraphics
import Foundation
import Testing
@testable import Assistant

@Suite("The moment before acting", .serialized)
@MainActor
struct ActionStageTests {
    @Test("No overlay hooked in, or nowhere to show: the action goes on")
    func passes() async throws {
        ActionStage.show = nil
        try await ActionStage.preview(CGRect(x: 0, y: 0, width: 40, height: 20), "Click")
        var asked = false
        ActionStage.show = { _, _ in asked = true; return true }
        defer { ActionStage.show = nil }
        try await ActionStage.preview(nil, "Click")
        try await ActionStage.preview(CGRect(x: 0, y: 0, width: 1, height: 1), "Click")
        #expect(!asked)
        try await ActionStage.preview(CGRect(x: 0, y: 0, width: 40, height: 20), "Click")
        #expect(asked)
    }

    @Test("Stop pressed: the action is refused and the model is told")
    func stopped() async {
        ActionStage.show = { _, _ in false }
        defer { ActionStage.show = nil }
        await #expect(throws: ToolFailure.self) { try await ActionStage.preview(CGRect(x: 0, y: 0, width: 40, height: 20), "Click") }
    }
}
