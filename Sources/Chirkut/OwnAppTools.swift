import AgentBridge
import Assistant
import Foundation
import NotchShell

/// Chirkut answers for itself: what the coding agents are doing, and its own settings.
extension AppDelegate {
    /// The agents, what waits for the user, and Chirkut's own state, in a few lines.
    func ownStatus() -> String {
        var lines: [String] = []
        let agents = sessions.tracker.ordered
        if agents.isEmpty { lines.append("No coding agent is running.") }
        for agent in agents.prefix(6) {
            let name = agent.projectName ?? agent.label ?? "An agent"
            let doing: String = switch agent.state {
            case .idle: "is idle"
            case .working: "is working" + (agent.lastStep.map { ": \($0.prefix(80))" } ?? "")
            case .needsApproval(let what): "waits for your approval" + (what.map { ": \($0.prefix(80))" } ?? "")
            case .needsAnswer: "waits for your answer"
            case .needsInput: "waits for your input"
            case .done: "has finished"
            case .failed(let why): "failed: \(why.prefix(80))"
            }
            lines.append("\(name) \(doing).")
        }
        if agents.count > 6 { lines.append("And \(agents.count - 6) more.") }
        let waiting = approvals.pending.count
        if waiting > 0 { lines.append("\(waiting) approval\(waiting == 1 ? "" : "s") waiting in the island.") }
        if quiet.isQuiet { lines.append("Quiet is on.") }
        return lines.joined(separator: "\n")
    }

    /// One setting of Chirkut itself. Looks go to the appearance; the rest is handled here.
    func setOwn(_ name: String, to value: String) throws -> String {
        let key = name.lowercased().replacingOccurrences(of: " ", with: "_"), word = value.lowercased()
        let on = ["on", "true", "yes", "enable"].contains(word), off = ["off", "false", "no", "disable"].contains(word)
        switch key {
        case "quiet", "quiet_mode", "do_not_disturb":
            guard on || off else { throw ToolFailure("quiet takes on or off.") }
            if quiet.isQuiet != on { toggleQuiet() }
            return on ? "Quiet is on for an hour." : "Quiet is off."
        case "read_aloud", "spoken_replies", "voice_answers":
            guard on || off else { throw ToolFailure("read_aloud takes on or off.") }
            voiceSettings.spokenReplies = on
            return "Reading answers aloud is \(on ? "on" : "off")."
        case "sounds", "sound":
            guard on || off else { throw ToolFailure("sounds takes on or off.") }
            attention.soundsEnabled = on
            return "Sounds are \(on ? "on" : "off")."
        case "personality":
            let wanted: Personality = ["og", "o.g", "bhidu", "mumbai", "street"].contains(where: word.contains) ? .og
                : ["chill", "calm", "relax", "shaant", "aaram"].contains(where: word.contains) ? .chill : .chirkut
            UserDefaults.standard.set(wanted.rawValue, forKey: Personality.key)
            return "The mood is now \(wanted.mood)."
        case "hey_chirkut", "wake_word":
            // It may stop listening when told; turning the microphone on stays a switch the user presses.
            guard off else { throw ToolFailure("Only the user can turn on listening: Settings, Assistant, Voice.") }
            heyChirkut.isEnabled = false
            return "I stopped listening for Hey Chirkut."
        default:
            var look = appearance.value
            let answer = try look.set(name, to: value)
            appearance.value = look
            return answer
        }
    }
}

@MainActor
final class OwnStatusTool: AgentTool {
    let spec = ToolSpec(name: "chirkut_status", description: "What the user's coding agents (Claude Code and others) are doing right now, what waits for the user's approval, and Chirkut's own state. Use for: agent status, is it done, what is waiting.")
    private let status: () -> String
    init(status: @escaping () -> String) { self.status = status }
    func run(_ arguments: [String: Any]) async throws -> String { status() }
}

/// Changes Chirkut's own settings without an approval card: they are inside this app, the user
/// asked in words, and one more sentence undoes them.
@MainActor
final class OwnSettingTool: AgentTool {
    let spec = ToolSpec(name: "chirkut_setting", description: "Changes one of Chirkut's own settings (this app only, not macOS). Settings: "
                            + IslandAppearance.spokenSettings.map { "\($0.name) (\($0.values))" }.joined(separator: "; ")
                            + "; quiet (on or off: no banners or sounds for an hour); read_aloud (on or off); sounds (on or off); hey_chirkut (off only); personality (classic, bhidu or chill).",
                        parameters: [ToolParameter("setting", .string, "The setting's name"), ToolParameter("value", .string, "The new value")])
    private let set: (String, String) throws -> String
    init(set: @escaping (String, String) throws -> String) { self.set = set }

    func run(_ arguments: [String: Any]) async throws -> String {
        do { return try set(arguments["setting"] as? String ?? "", arguments["value"] as? String ?? "") }
        catch let problem as IslandAppearance.SettingProblem { throw ToolFailure(problem.text) }
    }
}

/// Pauses, plays and skips what is playing. No approval card: the user asked, and one word undoes it.
@MainActor
final class MusicTool: AgentTool {
    let spec = ToolSpec(name: "music_control", description: "Controls the music or video that is playing on this Mac: pause (also for stop), play (also for resume), next, previous. Play also starts Spotify or Music when nothing is on; it goes on where it was. When they name a song, artist or kind of music, give it as song.",
                        parameters: [ToolParameter("action", .string, "pause, play, next or previous"), ToolParameter("player", .string, "Spotify or Music, only if they named it", required: false), ToolParameter("song", .string, "The song, artist or kind of music they named, spelled properly. \"Kesariya chala do\" means Kesariya", required: false)])
    private let control: (SpokenCommand.Music, String?, String?) -> String
    init(control: @escaping (SpokenCommand.Music, String?, String?) -> String) { self.control = control }

    func run(_ arguments: [String: Any]) async throws -> String {
        let word = (arguments["action"] as? String ?? "").lowercased()
        guard let order = SpokenCommand.Music(rawValue: ["stop": "pause", "resume": "play", "skip": "next", "back": "previous"][word] ?? word) else { throw ToolFailure("Use pause, play, next or previous.") }
        return control(order, arguments["player"] as? String, arguments["song"] as? String)
    }
}
