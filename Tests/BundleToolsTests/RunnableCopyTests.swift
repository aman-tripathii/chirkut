import Foundation
import Testing
@testable import BundleTools

@Suite("Runnable copies of bundled helpers")
struct RunnableCopyTests {
    @Test("Only a quarantined folder is copied, without the flag, and older copies go")
    func copy() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("runnable-\(UUID().uuidString)")
        defer { try? files.removeItem(at: root) }
        let source = root.appendingPathComponent("app/llama"), support = root.appendingPathComponent("support")
        try files.createDirectory(at: source.appendingPathComponent("sub"), withIntermediateDirectories: true)
        let tool = source.appendingPathComponent("tool"), nested = source.appendingPathComponent("sub/lib")
        try Data("x".utf8).write(to: tool)
        try Data("y".utf8).write(to: nested)
        #expect(RunnableCopy.of(source, probe: "tool", name: "llama", version: "1", support: support) == source)

        let value = "0081;0;test;"
        for url in [tool, nested] { #expect(setxattr(url.path, RunnableCopy.flag, value, value.utf8.count, 0, 0) == 0) }
        let first = RunnableCopy.of(source, probe: "tool", name: "llama", version: "1", support: support)
        #expect(first.path == support.appendingPathComponent("llama-1").path)
        #expect(!RunnableCopy.isQuarantined(first.appendingPathComponent("tool")))
        #expect(!RunnableCopy.isQuarantined(first.appendingPathComponent("sub/lib")))
        #expect(RunnableCopy.isQuarantined(tool), "the app bundle is left alone")

        try files.createDirectory(at: support.appendingPathComponent("Models"), withIntermediateDirectories: true)
        _ = RunnableCopy.of(source, probe: "tool", name: "llama", version: "2", support: support)
        let left = try files.contentsOfDirectory(atPath: support.path).sorted()
        #expect(left == ["Models", "llama-2"])
    }
}
