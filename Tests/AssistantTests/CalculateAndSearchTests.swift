import Foundation
import Testing
@testable import Assistant

/// Both caught by the task suite's first run (2026-12-11).
@Suite("Calculator and Spotlight forms")
@MainActor
struct CalculateAndSearchTests {
    @Test("Percent the way people say it becomes plain arithmetic, with the right answer")
    func percent() async throws {
        let tool = CalculateTool()
        for (said, value) in [("17% of 2340", "397.8"), ("17 percent of 2,340", "397.8"), ("15%", "0.15"), ("2 x 3 + 1", "7"), ("4500 * 18 / 100", "810"), ("100 + 10%", "110"), ("200 - 25%", "150")] {
            let out = try await tool.run(["expression": said])
            #expect(out.hasSuffix("= " + value), "\(said) -> \(out)")
        }
        await #expect(throws: ToolFailure.self) { try await tool.run(["expression": "alert(1)"]) }
        // Which number a percent belongs to in a chain is a guess: refused with a hint, not answered wrong.
        await #expect(throws: ToolFailure.self) { try await tool.run(["expression": "50 + 100 + 10%"]) }
        await #expect(throws: ToolFailure.self) { try await tool.run(["expression": "17% of 200 + 5%"]) }
        await #expect(throws: ToolFailure.self) { try await tool.run(["expression": "50 ÷ 2 + 10%"]) }
    }

    @Test("Each word is searched on its own, so hyphens and order do not matter")
    func words() {
        let predicate = SpotlightTool.predicate(for: "chirkut suite-invoice")
        #expect((predicate as? NSCompoundPredicate)?.compoundPredicateType == .and)
        #expect((predicate as? NSCompoundPredicate)?.subpredicates.count == 3)
        #expect((SpotlightTool.predicate(for: "resume") as? NSCompoundPredicate)?.compoundPredicateType == .or)
    }
}
