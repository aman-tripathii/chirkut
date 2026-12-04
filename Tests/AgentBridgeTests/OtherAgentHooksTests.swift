import Foundation
import Testing
@testable import AgentBridge

@Suite("Kiro and Cursor installers")
struct OtherAgentHooksTests {
    static func home() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-agents-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("Kiro: install writes Chirkut's own file, uninstall deletes it")
    func kiro() throws {
        let home = try Self.home()
        let installer = KiroHookInstaller(home: home)
        #expect(installer.status() == .notInstalled)
        try installer.install(hookCommand: "'/bin/chirkut-hook'")
        #expect(installer.status() == .installed)
        let text = try String(contentsOf: installer.settingsURL, encoding: .utf8)
        #expect(text.contains(#""trigger": "PermissionRequest""#))
        #expect(text.contains("--agent kiro"))
        let root = try OrderedJSON.parse(Data(text.utf8))
        let permission = try #require({ () -> OrderedJSON? in
            guard case .array(let hooks)? = root["hooks"] else { return nil }
            return hooks.first { $0["trigger"]?.stringValue == "PermissionRequest" }
        }())
        #expect(permission["timeout"] == .number("0"))
        try installer.uninstall()
        #expect(!FileManager.default.fileExists(atPath: installer.settingsURL.path))
    }

    @Test("Cursor: the user's own hooks survive install and uninstall")
    func cursorKeepsUserHooks() throws {
        let home = try Self.home()
        let installer = CursorHookInstaller(home: home)
        try FileManager.default.createDirectory(at: installer.settingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let original = """
        {
          "version": 1,
          "hooks": {
            "afterFileEdit": [
              {
                "command": "./format.sh"
              }
            ]
          }
        }

        """
        try original.write(to: installer.settingsURL, atomically: true, encoding: .utf8)
        #expect(installer.status() == .notInstalled)
        let backup = try installer.install(hookCommand: "'/bin/chirkut-hook'")
        #expect(backup != nil)
        #expect(installer.status() == .installed)
        let installed = try String(contentsOf: installer.settingsURL, encoding: .utf8)
        #expect(installed.contains("./format.sh"))
        #expect(installed.contains("--agent cursor"))
        #expect(!installed.contains("beforeShellExecution"))
        try installer.uninstall()
        #expect(installer.status() == .notInstalled)
        let after = try String(contentsOf: installer.settingsURL, encoding: .utf8)
        #expect(after == original)
    }

    @Test("Cursor: installing twice does not duplicate entries")
    func cursorIdempotent() throws {
        let home = try Self.home()
        let installer = CursorHookInstaller(home: home)
        try installer.install(hookCommand: "'/bin/chirkut-hook'")
        let once = try String(contentsOf: installer.settingsURL, encoding: .utf8)
        try installer.install(hookCommand: "'/bin/chirkut-hook'")
        let twice = try String(contentsOf: installer.settingsURL, encoding: .utf8)
        #expect(once == twice)
    }
}
