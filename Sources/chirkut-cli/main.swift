import AgentBridge
import Foundation

// chirkut-cli: developer and support tool.
//
//   chirkut-cli hooks status     [--settings PATH]
//   chirkut-cli hooks preview    [--settings PATH] [--hook PATH]   show the change, write nothing
//   chirkut-cli hooks install    [--settings PATH] [--hook PATH]   copy the hook binary, edit settings
//   chirkut-cli hooks uninstall  [--settings PATH]
//
// Defaults: --settings ~/.claude/settings.json
//           --hook     ~/Library/Application Support/Chirkut/bin/chirkut-hook
// `install` copies the chirkut-hook built next to this binary to --hook first.

func usage() -> Never {
    FileHandle.standardError.write(Data("""
    usage: chirkut-cli hooks <status|preview|install|uninstall> [--settings PATH] [--hook PATH]

    """.utf8))
    exit(64)
}

func option(_ name: String, in args: [String]) -> String? {
    guard let index = args.firstIndex(of: name), index + 1 < args.count else { return nil }
    return args[index + 1]
}

func expand(_ path: String) -> URL {
    URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
}

let args = Array(CommandLine.arguments.dropFirst())
guard args.count >= 2, args[0] == "hooks" else { usage() }

let settings = option("--settings", in: args).map(expand)
    ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json")
let hookBinary = option("--hook", in: args).map(expand) ?? HookInstaller.defaultBinaryURL()
let installer = HookInstaller(settingsURL: settings)
let command = HookInstaller.command(for: hookBinary)

do {
    switch args[1] {
    case "status":
        print("settings: \(settings.path)")
        switch installer.status() {
        case .installed: print("status: installed")
        case .notInstalled: print("status: not installed")
        case .partial(let missing): print("status: partial, missing \(missing.joined(separator: ", "))")
        case .unreadable(let reason): print("status: unreadable: \(reason)")
        }

    case "preview":
        let change = try installer.previewInstall(hookCommand: command)
        print("settings: \(settings.path)")
        print("hook command: \(command)")
        if change.isNoOp {
            print("no change: already installed")
        } else {
            print("--- after install ---")
            print(change.after, terminator: "")
        }

    case "install":
        let built = URL(fileURLWithPath: CommandLine.arguments[0])
            .resolvingSymlinksInPath().deletingLastPathComponent().appendingPathComponent("chirkut-hook")
        guard FileManager.default.isExecutableFile(atPath: built.path) else {
            print("error: no chirkut-hook next to chirkut-cli (\(built.path)); run swift build first")
            exit(1)
        }
        try HookInstaller.installBinary(from: built, to: hookBinary)
        print("hook binary: \(hookBinary.path)")
        let backup = try installer.install(hookCommand: command)
        print(backup.map { "installed; backup: \($0.path)" } ?? "installed (no previous file or no change)")

    case "uninstall":
        let backup = try installer.uninstall()
        print(backup.map { "removed Chirkut's hooks; backup: \($0.path)" } ?? "nothing to remove")

    default:
        usage()
    }
} catch {
    print("error: \(error)")
    exit(1)
}
