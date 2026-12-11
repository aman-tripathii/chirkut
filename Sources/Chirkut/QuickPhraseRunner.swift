import AppKit
import Assistant

/// Runs a quick phrase's steps in order and says how it went.
extension AppDelegate {
    func run(_ phrase: QuickPhrase) async {
        var problems: [String] = []
        for step in phrase.steps {
            if let problem = await run(step) { problems.append(problem) }
        }
        // An "Ask Chirkut" step answers by itself.
        guard !phrase.steps.contains(where: { $0.kind == .ask }) || !problems.isEmpty else { return }
        let words = "\u{201C}\(phrase.words)\u{201D}"
        let text = problems.isEmpty ? "\(words): done." : "\(words): " + problems.joined(separator: " ")
        if notch.characterIsOut { notch.characterSay(text, doing: problems.isEmpty ? nil : .think, seconds: problems.isEmpty ? 2.5 : 8) }
        else { notch.flash(text, for: .seconds(problems.isEmpty ? 3 : 8)) }
    }

    /// Does one step; returns what went wrong, in words.
    private func run(_ step: QuickPhrase.Step) async -> String? {
        switch step {
        case .open(let target):
            let target = target.trimmingCharacters(in: .whitespaces)
            if target.contains("://"), let url = URL(string: target) {
                return NSWorkspace.shared.open(url) ? nil : "\(target) did not open."
            }
            if target.hasPrefix("/") || target.hasPrefix("~") {
                let path = (target as NSString).expandingTildeInPath
                guard FileManager.default.fileExists(atPath: path) else { return "\(target) is not on this Mac." }
                return NSWorkspace.shared.open(URL(fileURLWithPath: path)) ? nil : "\(target) did not open."
            }
            let opened = (try? await open(target.lowercased())) ?? false
            return opened ? nil : "I could not find \(target)."
        case .shortcut(let name):
            return await Self.runShortcut(name)
        case .quietHour:
            if !quiet.isQuiet { toggleQuiet() }
            return nil
        case .pauseMusic:
            _ = controlMusic(.pause)
            return nil
        case .playMusic:
            _ = controlMusic(.play)
            return nil
        case .ask(let question):
            ask(question)
            return nil
        }
    }

    /// The Shortcuts app's own command line: `shortcuts run "<name>"`.
    private static func runShortcut(_ name: String) async -> String? {
        await withCheckedContinuation { done in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            process.arguments = ["run", name]
            let errors = Pipe()
            process.standardError = errors
            process.standardOutput = FileHandle.nullDevice
            process.terminationHandler = { process in
                let said = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                done.resume(returning: process.terminationStatus == 0 ? nil : "The shortcut \u{201C}\(name)\u{201D} did not run\(said.isEmpty ? "." : ": \(said)")")
            }
            do { try process.run() } catch { done.resume(returning: "The Shortcuts app could not be started.") }
        }
    }
}
