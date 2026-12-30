import Foundation
import Testing
@testable import AgentBridge

@Suite("StepDescriber")
struct StepDescriberTests {
    private func step(_ tool: String, _ input: [String: JSONValue]) -> String? {
        StepDescriber.describe(toolName: tool, input: .object(input))
    }

    static let cases: [(String, [String: JSONValue], String?)] = [
        ("Read", ["file_path": .string("/x/package.json")], "Read package.json"),
        ("Edit", ["file_path": .string("/x/Auth.swift"), "old_string": .string("a\nb"), "new_string": .string("a\nb\nc")],
         "Edited Auth.swift +3 \u{2212}2"),
        ("Write", ["file_path": .string("/x/new.md"), "content": .string("1\n2\n3\n4")], "Wrote new.md +4"),
        ("Bash", ["command": .string("npm test\necho done")], "Ran npm test"),
        ("Bash", ["command": .string("gh pr view 12"), "description": .string("Check the pull request state")], "Check the pull request state"),
        ("Bash", ["command": .string("npm test"), "description": .string("")], "Ran npm test"),
        ("Bash", ["command": .string("cd /x/app && npm test")], "Ran npm test"),
        ("Bash", ["command": .string("S=/tmp/x; cd \"/x/my app\"; export TOKEN=$(gh auth token) && gh pr view 12")], "Ran gh pr view 12"),
        ("Bash", ["command": .string("# look first\nset -e\nKEY='a b' node run.js")], "Ran node run.js"),
        ("Bash", ["command": .string("cd /x/app")], "Ran cd /x/app"),
        ("Bash", ["command": .string("cdk deploy --set=a")], "Ran cdk deploy --set=a"),
        ("Grep", ["pattern": .string("rateLimit")], "Searched \u{201C}rateLimit\u{201D}"),
        ("WebFetch", ["url": .string("https://docs.example.com/page")], "Fetched docs.example.com"),
        ("mcp__github__create_issue", ["title": .string("x")], "Used github"),
        ("AskUserQuestion", ["questions": .array([])], nil),
    ]

    @Test("Each tool gets a short label", arguments: cases)
    func labels(_ testCase: (String, [String: JSONValue], String?)) {
        #expect(step(testCase.0, testCase.1) == testCase.2)
    }

    @Test("Long labels are cut to fit the row")
    func truncates() throws {
        let label = try #require(step("Bash", ["command": .string(String(repeating: "x", count: 200))]))
        #expect(label.count == StepDescriber.maxLength)
        #expect(label.hasSuffix("…"))
    }
}
