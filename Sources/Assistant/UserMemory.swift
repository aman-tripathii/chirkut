import Foundation
import FoundationModels
import Observation

/// What Chirkut knows about its user: short facts, kept in one file on this Mac that only this
/// user can read. Each can be seen and deleted in Settings. The facts go into the assistant's
/// instructions, so a cloud model, when one is chosen, sees them too.
@MainActor
@Observable
public final class UserMemory {
    public struct Fact: Codable, Equatable, Identifiable, Sendable {
        public var id = UUID()
        public var text: String
        public var learned = Date()
    }

    public static let enabledKey = "memory.learns"
    public static let limit = 60
    /// Characters of facts given to a model; the on-device ones have small windows.
    static let budget = 1500

    public private(set) var facts: [Fact] = []
    /// Learns by itself from what the user says. Off until the user turns it on; "remember that…" always works.
    public var learns: Bool { didSet { UserDefaults.standard.set(learns, forKey: Self.enabledKey); if !learns { heard = [] } } }
    @ObservationIgnored private let file: URL
    @ObservationIgnored private var heard: [String] = []
    @ObservationIgnored private var later: Task<Void, Never>?

    public init(file: URL, learns: Bool = UserDefaults.standard.bool(forKey: enabledKey)) {
        self.file = file
        self.learns = learns
        facts = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([Fact].self, from: $0) } ?? []
        share()
    }

    /// False when it is already known, or is something never to be kept.
    @discardableResult
    public func remember(_ text: String) -> Bool {
        let fact = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isKeepable(fact), !facts.contains(where: { WakeMatcher.plain($0.text) == WakeMatcher.plain(fact) }) else { return false }
        facts = Array((facts + [Fact(text: fact)]).suffix(Self.limit))
        save()
        return true
    }

    public func forget(_ id: UUID) { facts.removeAll { $0.id == id }; save() }
    public func forgetAll() { facts = []; heard = []; save() }

    /// Forgets the facts these words are about; returns them.
    public func forget(about words: String) -> [String] {
        let gone = facts.filter { WakeMatcher.isEcho(words, of: $0.text) }
        facts.removeAll { gone.contains($0) }
        save()
        return gone.map(\.text)
    }

    /// Never passwords, codes, or numbers long enough to be a card, account or phone.
    nonisolated static func isKeepable(_ text: String) -> Bool {
        (6...160).contains(text.count)
            && text.range(of: #"(?i)password|passcode|\bpin\b|\botp\b|\bcvv\b|secret|api key|token|aadhaar|\bssn\b|(\d[ -]?){7,}"#, options: .regularExpression) == nil
    }

    private func save() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if let data = try? JSONEncoder().encode(facts) {
            try? data.write(to: file, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        }
        share()
    }

    private func share() {
        var lines: [String] = [], size = 0
        for fact in facts.reversed() where size + fact.text.count <= Self.budget { lines.append("- " + fact.text); size += fact.text.count }
        AssistantInstructions.facts = lines.isEmpty ? "" : "\n\nWhat you know about the user (use it when it helps, do not recite it):\n" + lines.reversed().joined(separator: "\n")
    }

    // MARK: Learning

    /// Something the user said to the assistant. Looked at once they have been quiet for a while.
    public func hear(_ text: String) {
        guard learns, text.split(separator: " ").count >= 4 else { return }
        heard = Array((heard + [String(text.prefix(300))]).suffix(20))
        later?.cancel()
        later = Task { [weak self] in
            try? await Task.sleep(for: .seconds(45))
            guard !Task.isCancelled, let self else { return }
            let said = self.heard
            self.heard = []
            for fact in await Self.facts(in: said) where self.learns { self.remember(fact) }
        }
    }

    /// Apple's on-device model picks out lasting facts. Nothing leaves the Mac, whichever brain answers.
    public nonisolated static func facts(in said: [String]) async -> [String] {
        // Only sentences where the user speaks of themself: orders and questions hold no facts.
        let own = said.filter { $0.range(of: #"(?i)\b(i am|i'm|i live|i work|i like|i love|i hate|i prefer|i have a|i use|i study|i want you to|my (name|wife|husband|mom|mother|dad|father|brother|sister|friend|son|daughter|dog|cat|job|boss|company|birthday|favou?rite|office|home)|call me|from now on|always|never|mera|meri|main|mujhe .*pasand)\b|मेरा|मेरी|मैं"#, options: .regularExpression) != nil && !$0.hasSuffix("?") }
        guard !own.isEmpty, SystemLanguageModel.default.isAvailable,
              let schema = try? GenerationSchema(root: DynamicGenerationSchema(name: "Facts", properties: [
                  .init(name: "facts", description: "Lasting facts about the user; usually empty", schema: DynamicGenerationSchema(arrayOf: DynamicGenerationSchema(type: String.self), minimumElements: 0, maximumElements: 3)),
              ]), dependencies: []) else { return [] }
        let session = LanguageModelSession(instructions: """
        These sentences were spoken by the user to their assistant; speech recognition may have garbled them. \
        List only lasting facts the user clearly stated about themself that will still matter in a month: name, \
        family, work, home city, likes, how they want to be answered. Write each as a short sentence starting \
        with "The user". Skip requests, questions, passing moods, what is on the screen, and anything unclear. \
        Most of the time the list is empty.
        """)
        guard let answer = try? await session.respond(to: own.map { "- " + $0 }.joined(separator: "\n"), schema: schema, options: GenerationOptions(samplingMode: .greedy)),
              let facts = try? answer.content.value([String].self, forProperty: "facts") else { return [] }
        return facts.filter { $0.lowercased().hasPrefix("the user") }
    }
}

extension AssistantInstructions {
    /// The facts. Set by `UserMemory`.
    @MainActor static var facts = ""
    /// The question now being answered was spoken. Set by `ChatStore`.
    @MainActor static var isSpoken = false
    /// The answer being given is about something hard, so the voice slows down.
    @MainActor static var isSerious = false
    /// Added to the instructions of every brain without `Mind`.
    @MainActor static var aboutUser: String { (Personality.current == .og ? Personality.ogBrief : "") + UserProfile.load().prompt + facts + spoken }
    @MainActor static var spoken: String {
        guard isSpoken else { return "" }
        if Personality.current == .og { return "\n\nThis question was spoken and your answer is read aloud: one to three short sentences, more only for a story or an explanation. No lists, headings, emoji or symbols. The words may be slightly misheard: go by what was likely meant." }
        return "\n\nThis question was spoken and your answer is read aloud. Start with the answer itself, in one or two short spoken sentences, more only when asked to explain, summarise or tell a story. No greeting, no filler, no closing question, and do not mention the date unless asked. No lists, headings, symbols, links or email addresses. The words may be slightly misheard: go by what was likely meant."
    }
}

@MainActor
final class RememberTool: AgentTool {
    let spec = ToolSpec(name: "remember", description: "Remembers a fact about the user for later conversations, when they ask you to remember something or tell you how they want things.",
                        parameters: [ToolParameter("fact", .string, "One short sentence starting with: The user")])
    private let memory: UserMemory
    init(memory: UserMemory) { self.memory = memory }
    func run(_ arguments: [String: Any]) async throws -> String {
        let fact = arguments["fact"] as? String ?? ""
        guard UserMemory.isKeepable(fact) else { throw ToolFailure("Passwords, codes and long numbers are never kept, and a fact must be one short sentence.") }
        // "Call me Aman" also goes where Settings shows it, so every brain uses it from now on.
        if let name = UserProfile.callMe(in: fact) {
            var profile = UserProfile.load()
            profile.callMe = name
            profile.save()
        }
        return memory.remember(fact) ? "Remembered." : "Already known."
    }
}

@MainActor
final class ForgetTool: AgentTool {
    let spec = ToolSpec(name: "forget", description: "Forgets what you remembered about the user on a subject.",
                        parameters: [ToolParameter("about", .string, "The fact or its main words")])
    private let memory: UserMemory
    init(memory: UserMemory) { self.memory = memory }
    func run(_ arguments: [String: Any]) async throws -> String {
        let gone = memory.forget(about: arguments["about"] as? String ?? "")
        return gone.isEmpty ? "Nothing like that was remembered." : "Forgot: " + gone.joined(separator: " ")
    }
}

public enum MemoryTools {
    @MainActor public static func all(_ memory: UserMemory) -> [AgentTool] { [RememberTool(memory: memory), ForgetTool(memory: memory)] }
}
