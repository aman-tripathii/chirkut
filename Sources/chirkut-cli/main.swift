import AgentBridge
import Assistant
import Foundation

// chirkut-cli: developer and support tool.
//
//   chirkut-cli hooks status     [--settings PATH]
//   chirkut-cli hooks preview    [--settings PATH] [--hook PATH]   show the change, write nothing
//   chirkut-cli hooks install    [--settings PATH] [--hook PATH]   copy the hook binary, edit settings
//   chirkut-cli hooks uninstall  [--settings PATH]
//   any hooks command also takes --agent claude|codex|kiro|cursor|copilot (default claude)
//   chirkut-cli models list                     catalogue, fit for this Mac, what is installed
//   chirkut-cli models download <id>            same downloader and checksum check as the app
//
// Defaults: --settings ~/.claude/settings.json
//           --hook     ~/Library/Application Support/Chirkut/bin/chirkut-hook
// `install` copies the chirkut-hook built next to this binary to --hook first.

func usage() -> Never {
    FileHandle.standardError.write(Data("""
    usage: chirkut-cli hooks <status|preview|install|uninstall> [--agent NAME] [--settings PATH] [--hook PATH]
           chirkut-cli models <list|download ID|add LINK>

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
guard args.count >= 2, ["hooks", "models", "pick-tools", "voice"].contains(args[0]) else { usage() }

// chirkut-cli voice install [mithi]: the same as Settings, Assistant, Voice, Download.
if args[0] == "voice", args[1] == "install" {
    let pack = await args.last == "mithi" ? VoicePack.mithi : VoicePack.supertonic
    await pack.install()
    print(await pack.state)
    exit(0)
}

// Development (scripts/brain-test.py): prompts on stdin, one per line; the picked tool names out, as JSON lines.
if args.count >= 2, args[0] == "pick-tools" {
    let names = args[1].split(separator: ",").map(String.init)
    while let line = readLine() {
        let picked = ToolPicker.pick(for: line, from: names)
        print(String(decoding: try! JSONSerialization.data(withJSONObject: picked), as: UTF8.self))
    }
    exit(0)
}

if args[0] == "models" {
    let store = ModelStore()
    let device = DeviceProfile.current
    switch args[1] {
    case "list":
        let recommended = ModelCatalog.recommended(for: device)?.id
        for model in ModelCatalog.builtIn {
            let fit = ModelFit.of(model, on: device)
            let mark = store.isInstalled(model) ? "installed" : ""
            let star = model.id == recommended ? " (recommended)" : ""
            print(String(format: "%-22@ %-9@ %6.2f GB  %-11@ %@%@", model.id as NSString, model.tier.rawValue as NSString,
                         Double(model.sizeBytes) / 1_073_741_824, "\(fit)" as NSString, mark as NSString, star as NSString))
        }
    case "add":
        // chirkut-cli models add <Hugging Face link>: the same lookup as Settings, On-device models, Add.
        guard args.count >= 3 else { usage() }
        do {
            let model = try await HuggingFaceLookup.find(args[2])
            ModelCatalog.add(model, to: UserDefaults(suiteName: "app.chirkut.Chirkut") ?? .standard)
            print("added \(model.id): \(model.file), \(model.sizeBytes) bytes, licence \(model.license), sha256 \(model.sha256.prefix(12))…")
        } catch { print("error: \((error as? LocalizedError)?.errorDescription ?? "\(error)")") }
    case "download":
        guard args.count >= 3, let model = ModelCatalog.builtIn.first(where: { $0.id == args[2] }) else {
            print("error: unknown model id; see chirkut-cli models list")
            exit(64)
        }
        let downloader = ModelDownloader(store: store)
        downloader.download(model)
        var lastPercent = -1
        let started = Date()
        while true {
            switch downloader.state(model) {
            case .downloading(let fraction):
                let percent = Int(fraction * 100)
                if percent / 10 != lastPercent / 10 { print("  \(percent)%"); lastPercent = percent }
            case .verifying:
                if lastPercent != 101 { print("  verifying sha256…"); lastPercent = 101 }
            case .installed:
                print("installed: \(store.installedURL(model).path) in \(Int(Date().timeIntervalSince(started))) s")
                exit(0)
            case .failed(let message):
                print("error: \(message)")
                exit(1)
            case .notDownloaded, .paused:
                break
            }
            try await Task.sleep(for: .milliseconds(250))
        }
    default:
        usage()
    }
    exit(0)
}

let agent = option("--agent", in: args).flatMap(AgentKind.init(rawValue:)) ?? .claude
let settingsOverride = option("--settings", in: args).map(expand)
let hookBinary = option("--hook", in: args).map(expand) ?? HookInstaller.defaultBinaryURL()
// --settings keeps the original Claude-format installer; otherwise each agent's own.
let generic: any AgentHookInstalling = settingsOverride.map { HookInstaller(settingsURL: $0) } ?? agent.installer()
let settings = generic.settingsURL
let installer = generic as? HookInstaller
let command = HookInstaller.command(for: hookBinary)

do {
    switch args[1] {
    case "status":
        print("settings: \(settings.path)")
        switch generic.status() {
        case .installed: print("status: installed")
        case .notInstalled: print("status: not installed")
        case .partial(let missing): print("status: partial, missing \(missing.joined(separator: ", "))")
        case .unreadable(let reason): print("status: unreadable: \(reason)")
        }

    case "preview":
        guard let installer else { print("preview is available for Claude Code and Codex only"); exit(1) }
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
        let backup = try generic.install(hookCommand: command)
        print(backup.map { "installed; backup: \($0.path)" } ?? "installed (no previous file or no change)")

    case "uninstall":
        let backup = try generic.uninstall()
        print(backup.map { "removed Chirkut's hooks; backup: \($0.path)" } ?? "nothing to remove")

    default:
        usage()
    }
} catch {
    print("error: \(error)")
    exit(1)
}
