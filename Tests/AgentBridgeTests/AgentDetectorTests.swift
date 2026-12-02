import Foundation
import Testing
@testable import AgentBridge

@Suite("Agent detection")
struct AgentDetectorTests {
    @Test("Finds an agent by its folder; a file of the same name does not count")
    func detects() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("ck-detect-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        try Data().write(to: home.appendingPathComponent(".codex"))
        let detector = AgentDetector(home: home, applications: [])
        #expect(detector.isInstalled(.claude))
        #expect(!detector.isInstalled(.codex) || ProcessInfo.processInfo.environment["CODEX_HOME"] != nil)
    }
}
