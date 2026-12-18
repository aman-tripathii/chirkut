import Foundation

// Phase 7, slice 7.3: a job is done when its checks are true on screen, not when the model says so.
// Published evidence: judges that read the agent's transcript catch false "done" claims barely better than
// chance (AUROC at most 0.65), and the best judge setting dropped the agent's closing message (arXiv
// 2606.09863). So each check is decided from the state of the app now: by plain text when the check names
// what must be shown, otherwise by a judge in a fresh context that sees only the check and the screen.
// The verdicts follow Hermes Agent's judge (done, continue, needs_user, blocked); browser-use's judge gives
// no partial credit, and neither does this one.

/// What a job's checks came to.
public enum Verdict: String, Codable, Sendable {
    /// Every check is true on screen.
    case done
    /// Some checks are false: the job is sent back with them.
    case `continue`
    /// Some checks could not be decided: the user has to look.
    case needsUser
    /// The model handed the job back (asked the user, or its tools kept failing).
    case blocked
}

/// One check, decided.
public struct CheckOutcome: Equatable, Sendable {
    public let check: String
    /// True or false; nil when it could not be decided.
    public let passes: Bool?
    /// Undecided because the judge said no to a bare request, where its no carries no information. Such a job is
    /// still sent back to look again: the round after a no finished jobs Gemma had stopped early (below).
    public var doubted = false

    public init(check: String, passes: Bool?, doubted: Bool = false) {
        self.check = check; self.passes = passes; self.doubted = doubted
    }

    /// Worth another round: false, or doubted.
    var open: Bool { passes == false || doubted }
}

/// A check that names what must (or must not) be shown, decided without a model:
/// `Suite Desk shows "4,650"`, `Mail does not show "Draft"`.
struct ShownCheck: Equatable {
    let app: String
    let text: String
    let shown: Bool

    static func parse(_ check: String) -> ShownCheck? {
        let pattern = #"^\s*(.+?)\s+(shows|does not show|doesn't show)\s+["“](.+?)["”]\s*\.?\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: check, range: NSRange(check.startIndex..., in: check)),
              let app = Range(match.range(at: 1), in: check), let verb = Range(match.range(at: 2), in: check),
              let text = Range(match.range(at: 3), in: check) else { return nil }
        return ShownCheck(app: String(check[app]), text: String(check[text]), shown: check[verb].lowercased() == "shows")
    }

    /// Case, spaces and digit-group commas do not matter: "4,650" is shown as "4650" in a field.
    static func normalized(_ text: String) -> String {
        text.lowercased().filter { !$0.isWhitespace && $0 != "," }
    }

    func passes(on screen: String) -> Bool {
        Self.normalized(screen).contains(Self.normalized(text)) == shown
    }
}

/// Decides a job's checks from the screen.
@MainActor
final class Verifier {
    /// The text of an app's front window now (nil for the app in front), or nil when it cannot be read.
    let observe: (String?) async -> String?
    /// A fresh-context judge: the check and the screen, nothing else. Nil when the brain has none.
    let judge: ((_ check: String, _ screen: String) async -> Bool?)?
    static let screenLimit = 6_000

    init(observe: @escaping (String?) async -> String?, judge: ((String, String) async -> Bool?)?) {
        self.observe = observe
        self.judge = judge
    }

    /// `apps`: the apps the job worked in, most recent first; their screens are what a plain check is judged on.
    /// `requestOnly`: the check is the user's request itself (no "done when" lines, no plan). A judge's no on a
    /// request is read as unsure: on nine Suite Desk screens Gemma 4 E4B answered no to all nine, the four done
    /// ones included, and kept doing so when asked the other way round or asked to quote its evidence first.
    /// On plain statements about the same screens it was right on six of eight, with no false yes (2026-12-18).
    /// A yes still counts: it never gave one to an unfinished request.
    /// The no still sends the job back (`doubted`): without that round, runs that had stopped after one to six
    /// steps were never sent on, and the first six bench tasks passed 4 of 18 runs instead of 8 of 18 (iMac,
    /// 2026-12-18). Only the final word changes: "please check", not "could not finish".
    func verify(_ checks: [String], apps: [String], requestOnly: Bool = false) async -> [CheckOutcome] {
        var screens: [String: String] = [:]
        func screen(_ app: String?) async -> String? {
            let key = app ?? ""
            if let seen = screens[key] { return seen }
            let read = await observe(app)
            if let read { screens[key] = read }
            return read
        }
        var outcomes: [CheckOutcome] = []
        for check in checks {
            if let shown = ShownCheck.parse(check) {
                outcomes.append(CheckOutcome(check: check, passes: await screen(shown.app).map(shown.passes(on:))))
                continue
            }
            var parts: [String] = []
            for app in (apps.isEmpty ? [nil] : apps.prefix(2).map(Optional.some)) {
                if let text = await screen(app) { parts.append(text) }
            }
            guard let judge, !parts.isEmpty else { outcomes.append(CheckOutcome(check: check, passes: nil)); continue }
            let seen = String(parts.joined(separator: "\n\n").prefix(Self.screenLimit))
            let said = await judge(check, seen)
            let doubted = requestOnly && said == false
            outcomes.append(CheckOutcome(check: check, passes: doubted ? nil : said, doubted: doubted))
        }
        return outcomes
    }

    /// The verdict, given the outcomes and how the run ended.
    /// Whether the job goes back for another round: a check is false, or one is doubted and nothing was handed back.
    static func sendsBack(_ verdict: Verdict, _ outcomes: [CheckOutcome]) -> Bool {
        verdict == .continue || (verdict == .needsUser && outcomes.contains(where: \.doubted))
    }

    static func verdict(_ outcomes: [CheckOutcome], handedBack: Bool) -> Verdict {
        if handedBack { return .blocked }
        if outcomes.contains(where: { $0.passes == false }) { return .continue }
        if outcomes.contains(where: { $0.passes == nil }) { return .needsUser }
        return .done
    }

    /// What the job is sent back with when checks are false or doubted. Marked as not from the user, like the runner's
    /// other nudges: sent as "I checked the screen…", Gemma took it for the user complaining and argued back ("Hold on
    /// there, Chirkut is a little confused by your prompt!", job-inbox-total, iMac 2026-12-18).
    ///
    /// Two wordings, by how sure it is that work is missing:
    /// - Firm, when a check is false (a text check, or the judge's no on a stated check), or the job stopped early (`stoppedEarly`:
    ///   it announced a next step, or never acted). In the bench run before the verifier, 17 of 18 such stops were
    ///   unfinished jobs. It says to act, with no way out.
    /// - Careful, when the job says it is finished and the check only could not confirm it (a doubted bare request):
    ///   34 of 68 such jobs were in fact finished. It allows "already done: name the text that shows it", because
    ///   doing a finished step again can undo it (a switch toggled back, a line added twice).
    /// Replaying a 90-run bench's send-backs on Gemma 4 E4B (3 samples each): the firm text acted on 54 of 60
    /// unfinished jobs and 29 of 51 finished ones; the careful text on 33 of 60 and 8 of 51.
    static func sendBack(_ outcomes: [CheckOutcome], stoppedEarly: Bool = false) -> String {
        let open = outcomes.filter(\.open).map { "- " + $0.check }.joined(separator: "\n")
        if stoppedEarly || outcomes.contains(where: { $0.passes == false }) {
            return "(Not said by the user: Chirkut's own check of the screen found these not done yet:\n\(open)\n"
                + "Take a fresh ui_snapshot, then use the tools to do what is still missing. Then say in one sentence what you did. "
                + "Do not answer the user about this check.)"
        }
        return "(Not said by the user: Chirkut's own check of the screen could not see these as true yet:\n\(open)\n"
            + "Take a fresh ui_snapshot of the app. Do with the tools whatever is still missing. If the app already shows "
            + "it done, do not do it again: name the text on screen that shows it. Then say in one sentence what you did. "
            + "Do not answer the user about this check.)"
    }

    /// The line that ends the reply, so what the user is told matches what was checked.
    static func report(_ verdict: Verdict, _ outcomes: [CheckOutcome]) -> String {
        let total = outcomes.count
        switch verdict {
        case .done:
            return "✓ Checked on screen: \(total) of \(total) true."
        case .continue:
            let open = outcomes.filter { $0.passes == false }.map(\.check).map(Self.clause)
            return "I could not finish this. Still not true on screen: " + open.joined(separator: "; ") + "."
        case .needsUser:
            let unsure = outcomes.filter { $0.passes == nil }.map(\.check).map(Self.clause)
            return "I could not confirm this is done. Please check: " + unsure.joined(separator: "; ") + "."
        case .blocked:
            return ""
        }
    }

    /// A check as part of a sentence: without its own closing full stop ("…Amount tab.." in the iMac run).
    static func clause(_ check: String) -> String {
        var text = check.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// The apps a job worked in, most recent first, from its calls' "app" arguments.
    static func apps(in messages: [AgentMessage]) -> [String] {
        var apps: [String] = []
        for case .assistant(_, let calls, _) in messages.reversed() {
            for call in calls.reversed() {
                guard let object = try? JSONSerialization.jsonObject(with: Data(call.arguments.utf8)) as? [String: Any],
                      let app = (object["app"] as? String)?.trimmingCharacters(in: .whitespaces), !app.isEmpty,
                      !apps.contains(where: { $0.caseInsensitiveCompare(app) == .orderedSame }) else { continue }
                apps.append(app)
            }
        }
        return apps
    }
}

/// The fresh-context judge on the local model: one constrained word, as DoneCheck asks it, but given only the check
/// and the screen as it is now. Never the transcript, never the closing message.
public enum ScreenJudge {
    static let instructions = """
    You check one statement about a Mac app against the text of its window right now. Answer yes only if the window \
    text shows the statement is true. Answer no if it shows the statement is false. Answer unsure if the window text \
    does not show enough to tell (for example, the part it is about is on another tab). One word: yes, no or unsure.
    """

    static func request(check: String, screen: String, baseURL: URL, key: String) throws -> URLRequest {
        var request = URLRequest(url: baseURL.appendingPathComponent("chat/completions"), timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let body: [String: Any] = [
            "temperature": 0, "max_tokens": 3, "grammar": #"root ::= "yes" | "no" | "unsure""#,
            "messages": [["role": "system", "content": instructions],
                         ["role": "user", "content": "Window text:\n\(screen)\n\nStatement: \(check.prefix(400))\n\nIs the statement true?"]],
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    /// true for yes, false for no, nil for unsure or an answer that could not be read.
    static func verdict(from data: Data) -> Bool? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let message = ((object["choices"] as? [[String: Any]])?.first?["message"]) as? [String: Any],
              let word = (message["content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return nil }
        return word.hasPrefix("yes") ? true : word.hasPrefix("no") ? false : nil
    }
}
