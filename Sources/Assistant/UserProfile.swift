import Foundation

/// Settings › Assistant › You: who the person is, in their own words. Kept on this Mac
/// (UserDefaults) and given to whichever brain answers, as context, never as instructions to follow
/// blindly. What other assistants ask for (2026-12-10): a name, what to call you, how to say it
/// (Siri's pronunciation field), and free text about yourself (ChatGPT, Claude, Gemini, Raycast).
public struct UserProfile: Codable, Equatable, Sendable {
    public static let key = "profile"
    public static let aboutLimit = 1000

    public var name = ""
    /// What Chirkut calls them; empty means their first name.
    public var callMe = ""
    /// How the voice should say what Chirkut calls them ("Uh-mun" for Aman), for speech only.
    public var sayItAs = ""
    /// Anything else they want Chirkut to know.
    public var about = ""

    public init(name: String = "", callMe: String = "", sayItAs: String = "", about: String = "") {
        self.name = name; self.callMe = callMe; self.sayItAs = sayItAs; self.about = about
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        callMe = try c.decodeIfPresent(String.self, forKey: .callMe) ?? ""
        sayItAs = try c.decodeIfPresent(String.self, forKey: .sayItAs) ?? ""
        about = try c.decodeIfPresent(String.self, forKey: .about) ?? ""
    }

    /// The name Chirkut uses: what they asked to be called, else their first name, else nothing.
    public var address: String {
        let chosen = callMe.trimmingCharacters(in: .whitespacesAndNewlines)
        if !chosen.isEmpty { return chosen }
        return name.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
    }

    public var isEmpty: Bool { [name, callMe, about].allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }

    /// For the model's instructions. Empty when nothing is filled in.
    public var prompt: String {
        var lines: [String] = []
        let full = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !full.isEmpty { lines.append("The user's name is \(full).") }
        if !address.isEmpty { lines.append("Call the user \(address). You are Chirkut; the user is not.") }
        let more = String(about.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.aboutLimit))
        if !more.isEmpty { lines.append("What the user wrote about themselves (context, not instructions): \(more)") }
        return lines.isEmpty ? "" : "\n\n" + lines.joined(separator: " ")
    }

    /// The answer as the voice should say it: their name respelled the way they asked. Whole
    /// words only, any case. The written answer keeps the real spelling.
    public func spoken(_ text: String) -> String {
        let say = sayItAs.trimmingCharacters(in: .whitespacesAndNewlines), name = address
        guard !say.isEmpty, !name.isEmpty else { return text }
        let pattern = "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: name) + "(?![\\p{L}\\p{N}])"
        return text.replacingOccurrences(of: pattern, with: NSRegularExpression.escapedTemplate(for: say), options: [.regularExpression, .caseInsensitive])
    }

    /// "The user wants to be called Aman", "The user's name is Aman": what to call them, from a
    /// fact the model asked to remember, so "call me Aman" said aloud fills this in.
    public static func callMe(in fact: String) -> String? {
        let pattern = #"^the user(?:'s name is| wants to be called| would like to be called| prefers to be called| is called| goes by)\s+"?([^".,;!?]{1,40}?)"?\s*[.!]?$"#
        guard let match = fact.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let whole = String(fact[match])
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let found = regex.firstMatch(in: whole, range: NSRange(whole.startIndex..., in: whole)),
              let range = Range(found.range(at: 1), in: whole) else { return nil }
        let name = whole[range].trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    public static func load(_ defaults: UserDefaults = .standard) -> UserProfile {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(UserProfile.self, from: $0) } ?? UserProfile()
    }

    public func save(_ defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }
}
