import Foundation
import Testing
@testable import AgentBridge

/// Chirkut's entries in ~/.codex/hooks.json, on real files in a temp directory.
@Suite("Codex installer")
struct CodexInstallerTests {
    private let command = "'/Users/me/Library/Application Support/Chirkut/bin/chirkut-hook'"

    private func setUp() throws -> (HookInstaller, URL, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ck-codex-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("hooks.json")
        let backup = dir.appendingPathComponent("statusline-original.json")
        return (HookInstaller(settingsURL: file, statusLineBackupURL: backup, agent: .codex), file, backup)
    }

    @Test("Creates hooks.json with Codex's events, tagged, and no status line")
    func install() throws {
        let (installer, file, _) = try setUp()
        #expect(installer.status() == .notInstalled)
        try installer.install(hookCommand: command)
        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        #expect(Set(root.keys) == ["hooks"], "Codex's hooks.json allows only description and hooks")
        let hooks = try #require(root["hooks"] as? [String: Any])
        #expect(Set(hooks.keys) == Set(HookInstaller.codexRegistrations.map(\.event)))
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text.contains("chirkut-hook' --agent codex"))
        #expect(text.contains(HookInstaller.codexWaitingMessage), "Codex shows where to answer while it waits")
        #expect(installer.status() == .installed)
    }

    @Test("Keeps the user's own hooks, and uninstall leaves Claude's saved status line alone")
    func uninstall() throws {
        let (installer, file, backup) = try setUp()
        try Data(#"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"say done"}]}]}}"#.utf8).write(to: file)
        try Data("{\"command\":\"mine\"}".utf8).write(to: backup)
        try installer.install(hookCommand: command)
        try installer.uninstall()
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text.contains("say done"))
        #expect(!text.contains("chirkut-hook"))
        #expect(FileManager.default.fileExists(atPath: backup.path))
    }
}
