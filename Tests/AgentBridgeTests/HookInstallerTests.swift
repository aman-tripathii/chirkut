import Darwin
import Foundation
import Testing
@testable import AgentBridge

/// CLAUDE.md rule 5, tested on real files in a temp directory.
@Suite("HookInstaller")
struct HookInstallerTests {
    private let command = "'/Users/me/Library/Application Support/Chirkut/bin/chirkut-hook'"

    private func makeDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ck-inst-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Never the real Application Support: the status-line backup lives beside the test file.
    private func installer(_ settings: URL) -> HookInstaller {
        HookInstaller(
            settingsURL: settings,
            statusLineBackupURL: settings.deletingLastPathComponent().appendingPathComponent("statusline-original.json"),
            now: { Date(timeIntervalSince1970: 1_800_000_000) }
        )
    }

    private func read(_ url: URL) throws -> String {
        try String(contentsOf: url, encoding: .utf8)
    }

    private func backups(in directory: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { $0.contains("chirkut-backup") }
    }

    /// A user file in Claude Code's own format, with a hook of theirs and keys in a non-sorted order.
    private let userFile = """
    {
      "model": "opus",
      "hooks": {
        "PreToolUse": [
          {
            "matcher": "Bash",
            "hooks": [
              {
                "type": "command",
                "command": "~/guard.sh"
              }
            ]
          }
        ]
      },
      "env": {
        "RATE": 1.50
      }
    }

    """

    @Test("Installing into a missing file creates it with every registration")
    func installFresh() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let settings = directory.appendingPathComponent(".claude/settings.json")

        let backup = try installer(settings).install(hookCommand: command)
        #expect(backup == nil)
        #expect(installer(settings).status() == .installed)
        let root = try OrderedJSON.parse(Data(contentsOf: settings))
        #expect(root["hooks"]?["PermissionRequest"] != nil)
        #expect(root["hooks"]?["SessionEnd"] != nil)
    }

    @Test("The user's keys, order, values and own hooks are kept; ours are appended")
    func preservesUserContent() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let settings = directory.appendingPathComponent("settings.json")
        try userFile.write(to: settings, atomically: true, encoding: .utf8)

        try installer(settings).install(hookCommand: command)
        let after = try read(settings)
        let root = try OrderedJSON.parse(Data(after.utf8))

        guard case .object(let members) = root else { Issue.record("not an object"); return }
        // The user's keys keep their order; Chirkut's status line is appended after them.
        #expect(members.map(\.key) == ["model", "hooks", "env", "statusLine"])
        #expect(root["env"]?["RATE"] == .number("1.50"))

        guard case .array(let preToolUse)? = root["hooks"]?["PreToolUse"] else {
            Issue.record("PreToolUse missing"); return
        }
        #expect(preToolUse.count == 2)
        #expect(preToolUse.first?["matcher"] == .string("Bash"))
        #expect(preToolUse.last?["matcher"] == .string("AskUserQuestion|ExitPlanMode"))
    }

    @Test("Installing twice changes nothing the second time")
    func idempotent() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let settings = directory.appendingPathComponent("settings.json")
        try userFile.write(to: settings, atomically: true, encoding: .utf8)

        try installer(settings).install(hookCommand: command)
        let once = try read(settings)
        let secondBackup = try installer(settings).install(hookCommand: command)
        #expect(secondBackup == nil)
        #expect(try read(settings) == once)
        #expect(try installer(settings).previewInstall(hookCommand: command).isNoOp)
    }

    @Test("Uninstall restores the original file byte for byte")
    func uninstallRestores() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let settings = directory.appendingPathComponent("settings.json")
        try userFile.write(to: settings, atomically: true, encoding: .utf8)

        let first = try installer(settings).install(hookCommand: command)
        let second = try installer(settings).uninstall()
        #expect(try read(settings) == userFile)
        #expect(installer(settings).status() == .notInstalled)
        // Same clock second: the second backup gets a suffix and the first is not overwritten.
        #expect(first?.lastPathComponent == "settings.json.chirkut-backup-20270115T080000Z")
        #expect(second?.lastPathComponent == "settings.json.chirkut-backup-20270115T080000Z-2")
        #expect(try first.map(read) == userFile)
    }

    @Test("Uninstall leaves a user hook that shares a group with ours")
    func uninstallSharedGroup() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let settings = directory.appendingPathComponent("settings.json")
        try """
        {"hooks":{"Stop":[{"hooks":[{"type":"command","command":"say done"},
          {"type":"command","command":"\(command.replacingOccurrences(of: "'", with: ""))"}]}]}}
        """.write(to: settings, atomically: true, encoding: .utf8)

        try installer(settings).uninstall()
        let root = try OrderedJSON.parse(Data(contentsOf: settings))
        guard case .array(let entries)? = root["hooks"]?["Stop"]?.firstArrayItem?["hooks"] else {
            Issue.record("Stop group missing"); return
        }
        #expect(entries.count == 1)
        #expect(entries.first?["command"] == .string("say done"))
    }

    @Test("Every change is preceded by a backup of the exact original")
    func backupFirst() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let settings = directory.appendingPathComponent("settings.json")
        try userFile.write(to: settings, atomically: true, encoding: .utf8)

        let backup = try #require(try installer(settings).install(hookCommand: command))
        #expect(backup.lastPathComponent == "settings.json.chirkut-backup-20270115T080000Z")
        #expect(try read(backup) == userFile)
    }

    @Test("A file that is not valid JSON is never touched", arguments: [
        "{ not json", "[1, 2, 3]", #"{"hooks": []}"#, #"{"hooks": {"Stop": {}}}"#,
    ])
    func refuses(_ contents: String) throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let settings = directory.appendingPathComponent("settings.json")
        try contents.write(to: settings, atomically: true, encoding: .utf8)

        #expect(throws: HookInstaller.InstallerError.self) {
            try installer(settings).install(hookCommand: command)
        }
        #expect(throws: HookInstaller.InstallerError.self) { try installer(settings).uninstall() }
        #expect(try read(settings) == contents)
        #expect(try backups(in: directory).isEmpty)
    }

    @Test("A symlinked settings file stays a symlink; its target is updated")
    func symlink() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let real = directory.appendingPathComponent("dotfiles/settings.json")
        try FileManager.default.createDirectory(at: real.deletingLastPathComponent(), withIntermediateDirectories: true)
        try userFile.write(to: real, atomically: true, encoding: .utf8)
        let link = directory.appendingPathComponent("settings.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)

        try installer(link).install(hookCommand: command)
        let attributes = try FileManager.default.attributesOfItem(atPath: link.path)
        #expect(attributes[.type] as? FileAttributeType == .typeSymbolicLink)
        #expect(installer(real).status() == .installed)
    }

    @Test("The file keeps its permissions")
    func keepsMode() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let settings = directory.appendingPathComponent("settings.json")
        try userFile.write(to: settings, atomically: true, encoding: .utf8)
        chmod(settings.path, 0o600)

        try installer(settings).install(hookCommand: command)
        var info = stat()
        stat(settings.path, &info)
        #expect(info.st_mode & 0o777 == 0o600)
    }

    @Test("Status reports a partial install by event")
    func partial() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let settings = directory.appendingPathComponent("settings.json")
        try installer(settings).install(hookCommand: command)

        var root = try OrderedJSON.parse(Data(contentsOf: settings))
        var hooks = try #require(root["hooks"])
        hooks.remove("Stop")
        root.set("hooks", hooks)
        try root.serialized().write(to: settings, atomically: true, encoding: .utf8)

        #expect(installer(settings).status() == .partial(missing: ["Stop"]))
    }

    @Test("Install adds Chirkut's status line; status counts it")
    func statusLineFresh() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let settings = directory.appendingPathComponent("settings.json")
        try installer(settings).install(hookCommand: command)

        let root = try OrderedJSON.parse(Data(contentsOf: settings))
        #expect(root["statusLine"]?["command"] == .string("\(command) statusline"))
        #expect(root["statusLine"]?["type"] == .string("command"))

        var withoutStatusLine = root
        withoutStatusLine.remove("statusLine")
        try withoutStatusLine.serialized().write(to: settings, atomically: true, encoding: .utf8)
        #expect(installer(settings).status() == .partial(missing: ["statusLine"]))
    }

    @Test("A user's own status line is saved, chained, and restored byte for byte on uninstall")
    func statusLineChained() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let settings = directory.appendingPathComponent("settings.json")
        let original = """
        {
          "statusLine": {
            "type": "command",
            "command": "~/.claude/my-status.sh",
            "padding": 2
          },
          "model": "opus"
        }

        """
        try original.write(to: settings, atomically: true, encoding: .utf8)
        let saved = directory.appendingPathComponent("statusline-original.json")

        try installer(settings).install(hookCommand: command)
        #expect(StatusLineChain.savedOriginal(at: saved)?["command"] == .string("~/.claude/my-status.sh"))
        let root = try OrderedJSON.parse(Data(contentsOf: settings))
        #expect(HookInstaller.statusLineIsOurs(in: root))

        // Reinstalling must not overwrite the saved original with Chirkut's own line.
        try installer(settings).install(hookCommand: command)
        #expect(StatusLineChain.savedOriginal(at: saved)?["command"] == .string("~/.claude/my-status.sh"))

        try installer(settings).uninstall()
        #expect(try read(settings) == original)
        #expect(!FileManager.default.fileExists(atPath: saved.path))
    }

    @Test("Commands are single-quoted for the shell, including awkward paths")
    func quoting() {
        let url = URL(fileURLWithPath: "/Users/o'brien/Library/Application Support/Chirkut/bin/chirkut-hook")
        #expect(HookInstaller.command(for: url)
            == #"'/Users/o'\''brien/Library/Application Support/Chirkut/bin/chirkut-hook'"#)
    }

    @Test("The hook binary is copied executable and replaced atomically")
    func binary() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("built")
        try Data("v1".utf8).write(to: source)
        let destination = directory.appendingPathComponent("bin/chirkut-hook")

        try HookInstaller.installBinary(from: source, to: destination)
        try Data("v2".utf8).write(to: source)
        try HookInstaller.installBinary(from: source, to: destination)

        #expect(try Data(contentsOf: destination) == Data("v2".utf8))
        #expect(FileManager.default.isExecutableFile(atPath: destination.path))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: destination.deletingLastPathComponent().path)
        #expect(leftovers == ["chirkut-hook"])
    }
}

private extension OrderedJSON {
    var firstArrayItem: OrderedJSON? {
        if case .array(let items) = self { return items.first }
        return nil
    }
}
