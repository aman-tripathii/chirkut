import Foundation

// The assistant's tool-calling core (docs/ASSISTANT-PLAN.md, step A). The loop's shape follows
// FlayrLabs/max (MIT, idea and structure; written from scratch here): stream a turn, run the tool
// calls, append the results, repeat, with a step cap, output truncation and orphan repair.

/// One parameter of a tool, enough for the JSON schemas both API families take.
public struct ToolParameter: Sendable, Equatable {
    public enum Kind: String, Sendable { case string, integer, boolean }
    public let name: String
    public let kind: Kind
    public let description: String
    public let required: Bool

    public init(_ name: String, _ kind: Kind, _ description: String, required: Bool = true) {
        self.name = name; self.kind = kind; self.description = description; self.required = required
    }
}

public struct ToolSpec: Sendable, Equatable {
    /// Read tools run without asking; actions will go through the island's approval card.
    public enum Effect: Sendable { case read, action }
    public let name: String
    public let description: String
    public let parameters: [ToolParameter]
    public let effect: Effect

    public init(name: String, description: String, parameters: [ToolParameter] = [], effect: Effect = .read) {
        self.name = name; self.description = description; self.parameters = parameters; self.effect = effect
    }

    var jsonSchema: [String: Any] {
        var properties: [String: Any] = [:]
        for parameter in parameters {
            properties[parameter.name] = ["type": parameter.kind.rawValue, "description": parameter.description]
        }
        return ["type": "object", "properties": properties,
                "required": parameters.filter(\.required).map(\.name)]
    }

    /// Strict check of parsed arguments against the schema (types and required names).
    func validate(_ arguments: [String: Any]) -> String? {
        for parameter in parameters {
            guard let value = arguments[parameter.name] else {
                if parameter.required { return "missing \(parameter.name)" }
                continue
            }
            let ok: Bool = switch parameter.kind {
            case .string: value is String
            case .integer: (value as? NSNumber).map { CFGetTypeID($0) != CFBooleanGetTypeID() && $0.doubleValue == $0.doubleValue.rounded() } ?? false
            case .boolean: (value as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() } ?? false
            }
            if !ok { return "\(parameter.name) must be \(parameter.kind.rawValue)" }
        }
        return nil
    }
}

@MainActor
public protocol AgentTool: AnyObject {
    var spec: ToolSpec { get }
    /// The result as text for the model. Throw for a failure the model should hear about.
    func run(_ arguments: [String: Any]) async throws -> String
    /// For actions: what the approval card says will happen, in plain words.
    func summary(_ arguments: [String: Any]) -> String
    /// A reason to refuse before the user is asked (a stale ref, a blocked shortcut), or nil.
    func precheck(_ arguments: [String: Any]) -> String?
}

extension AgentTool {
    public func summary(_ arguments: [String: Any]) -> String { spec.description }
    public func precheck(_ arguments: [String: Any]) -> String? { nil }
}

/// Asks the user before an action runs (the island's approval card). True means go ahead.
public typealias ActionApprover = @MainActor (_ title: String, _ detail: String) async -> Bool

public struct ToolCall: Sendable, Equatable {
    public let id: String
    public let name: String
    /// The arguments as the model wrote them (JSON text).
    public let arguments: String
}

public struct ToolResult: Sendable, Equatable {
    public let callID: String
    public let name: String
    public let content: String
    public let isError: Bool
    /// A JPEG the tool took (look_at_window), for a model that can see.
    public var image: Data? = nil
}

/// A tool that may hand over a picture with its result: the runner takes it after the run.
@MainActor
protocol ShowsPicture: AnyObject {
    func takePicture() -> Data?
}

/// The conversation in a provider-neutral form.
public enum AgentMessage: Sendable, Equatable {
    case user(String)
    /// `rawAnthropic`: the turn's content blocks exactly as Claude sent them, echoed back
    /// unchanged (the claude-api reference: never edit an assistant turn).
    case assistant(text: String, calls: [ToolCall], rawAnthropic: Data?)
    case results([ToolResult])
}

/// One model turn, parsed from the stream.
public struct AgentTurn: Sendable, Equatable {
    public var text: String
    public var calls: [ToolCall]
    public var rawAnthropic: Data?
    public var stopReason: String?
}

/// What the runner reports while it works.
public enum AgentEvent: Sendable, Equatable {
    case text(String)
    case toolStarted(name: String, arguments: String)
    case toolFinished(name: String, ok: Bool)
    /// Something the user should know about the model itself (a retry, a fallback).
    case notice(String)
    /// An action showed new controls (a tab or a page opened): the task usually goes on from there.
    case revealed
}

/// A backend that can be told to call a tool, or to call none (the last step).
@MainActor
protocol ToolChoosing: AnyObject {
    var mustCall: Bool { get set }
    var forbidTools: Bool { get set }
}

@MainActor
public protocol AgentBackend: AnyObject {
    /// Sends the conversation with the tools and streams one turn; `onText` gets the turn's
    /// cumulative text.
    func turn(messages: [AgentMessage], tools: [ToolSpec], system: String,
              onText: @escaping (String) -> Void) async throws -> AgentTurn
}

/// The loop.
@MainActor
public final class AgentRunner {
    public static let maxSteps = 25
    /// A job's step cap (Phase 7): long chains need more than a request's 25.
    public static let jobSteps = 50
    public static let maxToolOutput = 20_000
    public static let toolTimeout: Duration = .seconds(20)
    /// This many failed or declined calls in a row end the tool use: the model answers with what it has.
    nonisolated static let failureLimit = 3

    /// Tool output allowed into the conversation: about a quarter of a small model's window,
    /// so one page cannot crowd out the question (Codex caps each result; Chirkut's 20,000 was
    /// more than Apple's whole window).
    static func outputCap(window: Int?) -> Int {
        window.map { max(2_000, $0 / 4) } ?? maxToolOutput
    }

    private let backend: AgentBackend
    let toolsByName: [String: AgentTool]
    let specs: [ToolSpec]
    public private(set) var messages: [AgentMessage] = []
    /// Characters sent to the model over the last request, every turn counted (system, examples,
    /// conversation, tool definitions): about four to a token. For the task suite.
    public private(set) var sentCharacters = 0
    /// Characters sent at each step of the last run, for the flat-context check of slice 7.2.
    public private(set) var stepSizes: [Int] = []
    /// Asked before every action tool. With none set, actions are refused.
    public var approve: ActionApprover?
    /// A job's log (Phase 7). With one set, every turn, result, approval and action is written down
    /// before the next thing happens, and `resume` can pick the job up after a crash.
    public var journal: JobJournal?
    /// An approved skill for this job (slice 7.7): its steps go with every step's request, the done ones ticked.
    public var skill: Skill?
    /// Training rows for this job (slice 8.2): each step as it was sent, with the call that came back.
    public var trace: (recorder: TraceRecorder, job: UUID)?
    /// Why the last run ended.
    public private(set) var stoppedBy: StoppedBy?
    /// A stronger model for a single stuck step of a job (slice 7.4): after `stuckAfter` failed or declined calls in
    /// a row, the next turn goes to it, at most `escalationLimit` times a job. It sees the same short view the local
    /// model does, screen readings included, so it is set only when the user switched it on.
    public var escalation: (name: String, make: () async throws -> AgentBackend)?
    public static let escalationLimit = 3
    static let stuckAfter = 2
    /// Turns the stronger model took in the last run, and the characters sent to it (about four to a token).
    public private(set) var escalations = 0
    public private(set) var escalatedCharacters = 0

    /// Each call in plain words, taken once when it runs: its refs are valid then and stale afterwards.
    private var described: [String: String] = [:]
    /// The first failed journal write: the run stops at the next step boundary.
    private var journalFailure: Error?

    public init(backend: AgentBackend, tools: [AgentTool]) {
        self.backend = backend
        self.toolsByName = Dictionary(tools.map { ($0.spec.name, $0) }, uniquingKeysWith: { first, _ in first })
        // Frozen for the whole conversation: changing tools mid-conversation invalidates history.
        self.specs = tools.map(\.spec)
    }

    init(backend: AgentBackend, tools: [AgentTool], specs: [ToolSpec]) {
        self.backend = backend
        self.toolsByName = Dictionary(tools.map { ($0.spec.name, $0) }, uniquingKeysWith: { first, _ in first })
        self.specs = specs
    }

    func restore(_ messages: [AgentMessage]) { self.messages = messages }

    public func reset() { messages = [] }

    /// Drops what tools returned, keeping what was said. A page or the clipboard, left in the
    /// conversation, goes on colouring how a small model talks.
    func forgetReadings() {
        messages = messages.compactMap { message in
            switch message {
            case .user: message
            case .assistant(let text, _, _): text.isEmpty ? nil : .assistant(text: text, calls: [], rawAnthropic: nil)
            case .results: nil
            }
        }
    }

    /// Runs one request to completion. Returns the final answer text.
    /// - Parameter window: about how many characters of earlier conversation the model can hold.
    /// - Parameter only: the tools offered for this request (by name); nil offers all of them.
    /// `note` goes with the question and is not kept; `examples` go before the conversation, and are not kept either. What changes every time belongs there: in the
    /// system prompt it makes a local model read the whole conversation again.
    public func send(_ prompt: String, system: String, only: [String]? = nil, window: Int? = nil, note: String = "", examples: [(String, String)] = [], onEvent: @escaping (AgentEvent) -> Void) async throws -> String {
        messages = Self.repaired(messages)
        // A job rebuilds its own short view every step (JobView); fitting here could cut its goal.
        if let window, journal == nil { messages = Self.fitted(messages, to: window) }
        messages.append(.user(prompt))
        journalFailure = nil
        write(.said(.user(prompt)))
        if let journalFailure { throw journalFailure }
        let answer = try await loop(prompt, system: system, only: only, window: window, note: note, examples: examples, onEvent: onEvent)
        // Even the last line (the stop) has to reach the log, or the job would look unfinished.
        if let journalFailure { throw journalFailure }
        return answer
    }

    /// Picks up the journal's job where its log ends: the last turn's calls that never got a result
    /// are finished first (an approval nobody answered is asked again; an action that was running
    /// when the job died is reported as unknown, never redone), then the loop goes on.
    public func resume(system: String, only: [String]? = nil, window: Int? = nil, note: String = "", examples: [(String, String)] = [], onEvent: @escaping (AgentEvent) -> Void) async throws -> String {
        guard let journal else { throw CocoaError(.featureUnsupported) }
        journalFailure = nil
        let before = journal.state
        write(.resumed(at: Date()))
        if let journalFailure { throw journalFailure }
        messages = before.messages
        let prompt = before.transcript.last { if case .user = $0 { true } else { false } }
            .flatMap { if case .user(let text) = $0 { text } else { nil } } ?? before.goal?.prompt ?? ""
        let pending = before.unansweredCalls
        if !pending.isEmpty {
            let cap = Self.outputCap(window: window)
            var results: [ToolResult] = []
            if case .results(let partial)? = messages.last { results = partial; messages.removeLast() }
            for call in pending {
                let result: ToolResult
                if before.inFlight[call.id] != nil {
                    result = ToolResult(callID: call.id, name: call.name, content: Self.interrupted, isError: true)
                } else {
                    onEvent(.toolStarted(name: call.name, arguments: call.arguments))
                    if described[call.id] == nil { described[call.id] = describe(call) }
                    result = await execute(call, cap: cap)
                    onEvent(.toolFinished(name: call.name, ok: !result.isError))
                }
                write(.result(JobResult(callID: result.callID, name: result.name, content: result.content, isError: result.isError)))
                if let journalFailure { throw journalFailure }
                results.append(result)
            }
            messages.append(.results(results))
        } else if case .assistant(let text, let calls, _)? = messages.last, calls.isEmpty {
            // The answer was written; only the stop was not.
            stoppedBy = .finished
            write(.stopped(.finished))
            return text
        }
        messages = Self.repaired(messages)
        let answer = try await loop(prompt, system: system, only: only, window: window, note: note, examples: examples, onEvent: onEvent)
        // Even the last line (the stop) has to reach the log, or the job would look unfinished.
        if let journalFailure { throw journalFailure }
        return answer
    }

    /// A step in plain words for the job's recap: an action's own summary, or the reading it was.
    func describe(_ call: ToolCall) -> String {
        guard let tool = toolsByName[call.name] else { return call.name }
        guard tool.spec.effect == .action else { return "Looked with \(call.name)" }
        let parsed = (try? JSONSerialization.jsonObject(with: Data(call.arguments.utf8))) as? [String: Any] ?? [:]
        return tool.summary(parsed)
    }

    /// What the model hears for an action that was running when the job died.
    static let interrupted = "Chirkut stopped while this was running, so it may or may not have happened. Look at the screen before doing anything else."

    private func write(_ event: JobEvent) {
        guard let journal, journalFailure == nil else { return }
        do { try journal.record(event) } catch { journalFailure = error }
    }

    private func loop(_ prompt: String, system: String, only: [String]?, window: Int?, note: String, examples: [(String, String)], onEvent: @escaping (AgentEvent) -> Void) async throws -> String {
        let specs = only.map { names in names.compactMap { name in self.specs.first { $0.name == name } } } ?? self.specs
        stoppedBy = nil
        stepSizes = []
        escalations = 0
        escalatedCharacters = 0
        let steps = journal == nil ? Self.maxSteps : Self.jobSteps
        var answer = ""
        sentCharacters = 0
        (backend as? ResilientBackend)?.onNotice = { onEvent(.notice($0)) }
        let cap = Self.outputCap(window: window)
        var guardrail = LoopGuard()
        var sentOn = 0
        for step in 0..<steps {
            if let journalFailure { throw journalFailure }
            if Task.isCancelled {
                stoppedBy = .userStop
                write(.stopped(.userStop))
                throw CancellationError()
            }
            // Changes the user made to a running job go with the request, every step.
            let amendments = journal?.state.amendments ?? []
            var note = amendments.isEmpty ? note : ([note, "Changes since the job started:\n" + amendments.map { "- " + $0 }.joined(separator: "\n")].filter { !$0.isEmpty }.joined(separator: "\n\n"))
            if let skill, let journal {
                let done = SkillBook.actions(from: (try? journal.log.load()) ?? [])
                note = [note, "(Not said by the user: " + SkillBook.hint(skill, done: done) + ")"].filter { !$0.isEmpty }.joined(separator: "\n")
            }
            // The last step, or tools that keep failing: no tools are offered, so the model has to
            // answer in words with what it has (AnythingLLM's final turn) instead of stopping silently.
            let lastWord = step == steps - 1 || guardrail.failures >= Self.failureLimit
            // A job sends a short view rebuilt every step: its goal, the last steps in full, one line for each
            // older step and a recap at the end, so step 40 costs what step 10 did.
            var sent = journal.map { JobView.build(messages, goal: $0.state.opening ?? prompt, checklist: $0.state.checklist, plan: $0.state.replans > 0 ? $0.state.plan : [], describe: { [described] in described[$0.id] ?? self.describe($0) }) } ?? messages
            if !note.isEmpty, let asked = sent.lastIndex(where: { if case .user = $0 { true } else { false } }), case .user(let words) = sent[asked] {
                sent[asked] = .user(words + "\n\n" + note)
            }
            sent = examples.flatMap { [AgentMessage.user($0.0), .assistant(text: $0.1, calls: [], rawAnthropic: nil)] } + sent
            // The tools stay defined (Claude refuses tool history without them); the model is told
            // to call none, and a call it makes anyway is not run.
            let offered = specs
            (backend as? ToolChoosing)?.forbidTools = lastWord
            let size = system.count + sent.reduce(0) { $0 + Self.size($1) }
                + offered.reduce(0) { $0 + $1.name.count + $1.description.count + $1.parameters.reduce(0) { $0 + $1.name.count + $1.description.count } }
            sentCharacters += size
            stepSizes.append(size)
            let jobSystem = journal == nil ? system : system + "\n\n" + JobView.instructions
            let turnSystem = lastWord ? jobSystem + "\n\n" + Self.finalWord : jobSystem
            var turn: AgentTurn?
            var teacher: String?
            // Stuck: one step from the stronger model, then the local one carries on. A cloud error is no reason to
            // stop the job; the local model takes the turn as it would have.
            if journal != nil, !lastWord, let escalation, escalations < Self.escalationLimit, guardrail.failures >= Self.stuckAfter {
                onEvent(.notice("Asking \(escalation.name) for this step"))
                if let stronger = try? await escalation.make() {
                    (stronger as? ToolChoosing)?.mustCall = true
                    // Never a picture: one taken for the model on this Mac must not reach a cloud one unasked.
                    turn = try? await stronger.turn(messages: Self.withoutPictures(sent), tools: offered, system: turnSystem) { onEvent(.text($0)) }
                    if turn != nil { teacher = escalation.name }
                    escalations += 1
                    escalatedCharacters += size + (turn.map { $0.text.count + $0.calls.reduce(0) { $0 + $1.arguments.count } } ?? 0)
                }
            }
            if turn == nil {
                turn = try await backend.turn(messages: sent, tools: offered, system: turnSystem) { onEvent(.text($0)) }
            }
            guard let turn else { throw CancellationError() }
            if let trace { trace.recorder.record(job: trace.job, step: step, system: turnSystem, messages: sent, tools: offered, turn: turn, teacher: teacher) }
            // Claude's own blocks go back untouched; other models' text loses a "Chirkut:" label, so
            // the next turn has none to copy.
            let said = turn.rawAnthropic == nil ? SpeakerLabel.removed(turn.text) : turn.text
            messages.append(.assistant(text: said, calls: turn.calls, rawAnthropic: turn.rawAnthropic))
            answer = turn.text
            write(.said(.assistant(text: said, calls: turn.calls.map { JobCall(id: $0.id, name: $0.name, arguments: $0.arguments) }, rawAnthropic: turn.rawAnthropic)))
            if let journalFailure { throw journalFailure }
            if turn.calls.isEmpty {
                // A job that only says its next step has not ended: it is told to do it, with a call required.
                guard journal != nil, !lastWord, sentOn < Self.sendOnLimit, !Self.wasDeclined(messages),
                      offered.contains(where: { $0.effect == .action }), Self.announcesStep(turn.text) else { return stop(.finished, answer) }
                sentOn += 1
                messages.append(.user(Self.doItNow))
                write(.said(.user(Self.doItNow)))
                if let journalFailure { throw journalFailure }
                (backend as? ToolChoosing)?.mustCall = true
                continue
            }
            if lastWord {
                messages = Self.repaired(messages)
                let reason: StoppedBy = guardrail.failures >= Self.failureLimit ? .failures : .stepLimit
                return stop(reason, answer.isEmpty ? "I could not finish that. Tell me what to try differently." : answer)
            }
            var results: [ToolResult] = []
            for call in turn.calls {
                let result: ToolResult
                // Anything that is not a pure reading may be repeated on purpose (scroll, next song):
                // it gets the higher limit, with or without an approval card.
                if let refusal = guardrail.check(call, isAction: !AppleIntelligenceProvider.pureReads.contains(call.name)) {
                    result = ToolResult(callID: call.id, name: call.name, content: refusal, isError: true)
                } else {
                    onEvent(.toolStarted(name: call.name, arguments: call.arguments))
                    if described[call.id] == nil, journal != nil { described[call.id] = describe(call) }
                    result = await execute(call, cap: cap)
                    onEvent(.toolFinished(name: call.name, ok: !result.isError))
                    // The change report of ui_click and ui_menu_choose (#69): new controls appeared.
                    if !result.isError, result.content.contains("Now showing") { onEvent(.revealed) }
                }
                write(.result(JobResult(callID: result.callID, name: result.name, content: result.content, isError: result.isError)))
                if let journalFailure { throw journalFailure }
                guardrail.record(result)
                results.append(result)
                if Task.isCancelled { break }
            }
            messages.append(.results(results))
            messages = Self.repaired(messages)
            if lastWord { break }
        }
        return stop(.stepLimit, answer.isEmpty ? "I could not finish that. Tell me what to try differently." : answer)
    }

    /// Times one run of a job is told to do the step it announced.
    static let sendOnLimit = 6
    static let doItNow = "(Not said by the user: you said what you will do next, but called no tool, so it has not happened. Do that step now with a tool call.)"

    /// The reply ends by saying what the model will do next ("I will now click the Inbox tab."), with no question to
    /// the user. 29 of the 67 failed runs of a 90-job bench ended on such a reply, and 2 of the 23 that passed (iMac,
    /// 2026-12-22): being sent back from outside forced one call, spent on another look, and the job ended again.
    /// Only the last two sentences count: a plan told before a finished step is not an unfinished job.
    nonisolated static func announcesStep(_ text: String) -> Bool {
        let plain = text.replacingOccurrences(of: "\u{2019}", with: "'")
        var sentences: [String] = []
        plain.enumerateSubstrings(in: plain.startIndex..., options: .bySentences) { sentence, _, _, _ in
            if let sentence = sentence?.trimmingCharacters(in: .whitespacesAndNewlines), !sentence.isEmpty { sentences.append(sentence) }
        }
        // Lowercased after the split: a sentence is found by the capital that opens the next one.
        let end = sentences.suffix(2).joined(separator: " ").lowercased()
        guard !end.contains("?") else { return false }
        let next = #"\b(?:i will|i'll|i am going to|i'm going to|i(?: \w+)? (?:need|have) to|i'm ready to|i am ready to|let me)\b(?! (?:be|know|let you|wait|need you|assume)\b)"#
        return end.range(of: next, options: .regularExpression) != nil
    }

    /// The user said no to the last thing asked: a job is never pushed past that.
    nonisolated static func wasDeclined(_ messages: [AgentMessage]) -> Bool {
        for case .results(let results) in messages.reversed() { return results.contains { $0.content.hasPrefix("The user declined") } }
        return false
    }

    private func stop(_ reason: StoppedBy, _ answer: String) -> String {
        stoppedBy = reason
        write(.stopped(reason))
        return answer
    }

    /// Added to the system prompt when no tools are offered any more.
    static let finalWord = "You cannot use tools now. Answer the user in plain words with what you found so far, and say what is still missing."

    func execute(_ call: ToolCall, cap: Int = maxToolOutput) async -> ToolResult {
        func failure(_ text: String) -> ToolResult { ToolResult(callID: call.id, name: call.name, content: text, isError: true) }
        guard let tool = toolsByName[call.name] else { return failure("Unknown tool \(call.name).") }
        let text = call.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed: Any? = text.isEmpty ? [String: Any]() : try? JSONSerialization.jsonObject(with: Data(text.utf8))
        guard let arguments = parsed as? [String: Any] else { return failure("The arguments were not valid JSON; send a JSON object.") }
        if let problem = tool.spec.validate(arguments) { return failure("Invalid arguments: \(problem).") }
        if let problem = tool.precheck(arguments) { return failure(problem) }
        var started = false
        if tool.spec.effect == .action {
            let title = Self.title(for: tool.spec), detail = tool.summary(arguments)
            let key = JobJournal.key(tool: call.name, arguments: call.arguments, summary: detail)
            if let refusal = journal?.refusal(forKey: key) { return failure(refusal) }
            // Outside the tool timeout: the user may take their time to decide.
            guard let approve else { return failure("Actions need the user's approval, which is not available here.") }
            write(.approvalAsked(callID: call.id, title: title, detail: detail))
            guard journalFailure == nil else { return failure(Self.unrecorded) }
            let allowed = await approve(title, detail)
            write(.approvalAnswered(callID: call.id, allow: allowed))
            guard allowed else {
                return ToolResult(callID: call.id, name: call.name,
                                  content: "The user declined. Do not retry; ask what they want instead.", isError: false)
            }
            // Written, and on disk, before the action runs: a crash after this line leaves it unknown, never repeated.
            write(.actionStarted(callID: call.id, key: key, commit: CommitGate.needsAsking(tool: call.name, detail: detail)))
            guard journalFailure == nil else { return failure(Self.unrecorded) }
            started = true
        }
        let result: ToolResult
        do {
            let output = try await Self.withTimeout(Self.toolTimeout) { try await tool.run(arguments) }
            var done = ToolResult(callID: call.id, name: call.name, content: Self.truncate(output, to: cap), isError: false)
            done.image = (tool as? ShowsPicture)?.takePicture()
            result = done
        } catch is TimeoutError {
            result = failure("The tool took too long and was stopped.")
        } catch {
            result = failure((error as? LocalizedError)?.errorDescription ?? "\(error)")
        }
        if started { write(.actionFinished(callID: call.id, ok: !result.isError)) }
        return result
    }

    /// The job's log could not be written, so the action was not run.
    static let unrecorded = "Chirkut could not write this job's log, so it did not run the action."

    /// The card's headline for an action tool, e.g. "create_note" -> "Create note".
    public static func title(for spec: ToolSpec) -> String {
        let words = spec.name.replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// Long output keeps its start and its end (where totals and errors usually are), with a line
    /// saying how much was left out (Codex keeps head and tail with the original size).
    static func truncate(_ text: String, to limit: Int = maxToolOutput) -> String {
        guard text.count > limit else { return text }
        let lines = text.reduce(1) { $1 == "\n" ? $0 + 1 : $0 }
        let room = max(0, limit - 90)   // the header and the gap fit inside the cap
        let head = text.prefix(room * 3 / 5), tail = text.suffix(room * 2 / 5)
        return "[\(text.count) characters, \(lines) lines; the middle \(text.count - head.count - tail.count) characters are left out]\n"
            + head + "\n…\n" + tail
    }

    /// Every tool call gets a result before the next send (Max f462ec3: an orphaned tool call
    /// makes the Anthropic API refuse the conversation for good). Missing results become
    /// "Not run (interrupted)" errors, merged into the results message that follows, if any.
    /// Earlier conversation cut to about `limit` characters for a small local model: old tool
    /// results shrink first (the newest stays, for "tell me more"), then the oldest turns go.
    static func size(_ message: AgentMessage) -> Int {
        switch message {
        case .user(let text): text.count
        case .assistant(let text, let calls, _): text.count + calls.reduce(0) { $0 + $1.arguments.count }
        case .results(let results): results.reduce(0) { $0 + $1.content.count }
        }
    }

    static func fitted(_ messages: [AgentMessage], to limit: Int) -> [AgentMessage] {
        var out = messages
        let newest = out.lastIndex { if case .results = $0 { true } else { false } }
        for index in out.indices {
            guard case .results(let results) = out[index] else { continue }
            let keep = index == newest ? limit / 2 : 300
            // The picture stays: the wire sends only the newest anyway, and a nudge is a new send, so dropping it here
            // left the model with no picture right after being told to click_at in it (2026-12-16).
            out[index] = .results(results.map {
                var kept = ToolResult(callID: $0.callID, name: $0.name, content: $0.content.count > keep ? $0.content.prefix(keep) + "… (cut)" : $0.content, isError: $0.isError)
                kept.image = $0.image
                return kept
            })
        }
        while out.reduce(0, { $0 + Self.size($1) }) > limit, let next = out.indices.dropFirst().first(where: { if case .user = out[$0] { true } else { false } }) { out.removeFirst(next) }
        return out
    }

    /// Both directions (Codex's normalize): a call with no result gets "Not run (interrupted)",
    /// and a result with no call (left behind when history was cut) is dropped.
    /// The same messages with every picture taken out of the tool results (their text stays).
    static func withoutPictures(_ messages: [AgentMessage]) -> [AgentMessage] {
        messages.map { message in
            guard case .results(let results) = message, results.contains(where: { $0.image != nil }) else { return message }
            return .results(results.map { var result = $0; result.image = nil; return result })
        }
    }

    static func repaired(_ messages: [AgentMessage]) -> [AgentMessage] {
        var out: [AgentMessage] = []
        var index = 0
        while index < messages.count {
            let message = messages[index]
            if case .results = message { index += 1; continue }   // no call before it
            out.append(message)
            if case .assistant(_, let calls, _) = message, !calls.isEmpty {
                var results: [ToolResult] = []
                if index + 1 < messages.count, case .results(let existing) = messages[index + 1] {
                    let asked = Set(calls.map(\.id))
                    results = existing.filter { asked.contains($0.callID) }
                    index += 1
                }
                let answered = Set(results.map(\.callID))
                results += calls.filter { !answered.contains($0.id) }.map {
                    ToolResult(callID: $0.id, name: $0.name, content: "Not run (interrupted).", isError: true)
                }
                out.append(.results(results))
            }
            index += 1
        }
        return out
    }

    struct TimeoutError: Error {}

    /// A model turn, cancelled after `limit` (the same shape as `withTimeout`).
    static func withTimeoutTurn(_ limit: Duration, _ work: @escaping @MainActor () async throws -> AgentTurn) async throws -> AgentTurn {
        let fired = Flag()
        let task = Task { @MainActor in try await work() }
        let timer = Task { @MainActor in
            try? await Task.sleep(for: limit)
            guard !Task.isCancelled else { return }
            fired.raised = true
            task.cancel()
        }
        defer { timer.cancel() }
        do {
            return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        } catch {
            if fired.raised { throw TimeoutError() }
            throw error
        }
    }

    final class Flag { var raised = false }

    /// Runs `work`, cancelling it after `limit`. Throws `TimeoutError` when the timer fired.
    static func withTimeout(_ limit: Duration, _ work: @escaping @MainActor () async throws -> String) async throws -> String {
        let fired = Flag()
        let task = Task { @MainActor in try await work() }
        let timer = Task { @MainActor in
            try? await Task.sleep(for: limit)
            guard !Task.isCancelled else { return }
            fired.raised = true
            task.cancel()
        }
        defer { timer.cancel() }
        do {
            return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        } catch {
            if fired.raised { throw TimeoutError() }
            throw error
        }
    }
}

/// Stops a request from going round in circles (after OpenJarvis's LoopGuard, written here), with
/// a reason the model can act on. Looking again after acting (snapshot, click, snapshot) is a
/// normal way of working and is never refused (the audit of 2026-12-11). What is refused:
/// - the same reading again with no action since: it would return the same thing;
/// - one reading tool more than `readLimit` times with no action since, whatever it was asked;
/// - the same action, same arguments, `actionLimit` times in the request.
/// Counting only calls in a row missed real loops: LFM3 1.7B alternated two screen readings about
/// ten times, and clicked the same button between snapshots (2026-12-14 and 15).
/// Also counts failed or declined calls in a row.
struct LoopGuard {
    /// Readings made since the last action, and how many per tool.
    private var readSinceAction: Set<String> = []
    private var readsByTool: [String: Int] = [:]
    private var actions: [String: Int] = [:]
    private(set) var failures = 0

    /// One reading tool this many times between actions; the same action, same arguments, one
    /// less than this in a request (7 7 7 7 on a keypad, scroll down four times).
    static let readLimit = 3, actionLimit = 5

    /// A refusal for this call, or nil to run it.
    mutating func check(_ call: ToolCall, isAction: Bool = false) -> String? {
        let key = call.name + "|" + Self.normalized(call.arguments)
        if isAction {
            actions[key, default: 0] += 1
            guard actions[key]! >= Self.actionLimit else { readSinceAction = []; readsByTool = [:]; return nil }
            return "You made this exact call \(actions[key]! - 1) times already. Do not repeat it: try something different, or answer the user."
        }
        if readSinceAction.contains(key) {
            return "You already made this call and nothing has changed since. Use what it returned, or answer the user."
        }
        readsByTool[call.name, default: 0] += 1
        guard readsByTool[call.name]! <= Self.readLimit else {
            return "You used \(call.name) \(Self.readLimit) times already. Answer the user with what you found."
        }
        readSinceAction.insert(key)
        return nil
    }

    mutating func record(_ result: ToolResult) {
        let declined = result.content.hasPrefix("The user declined")
        failures = result.isError || declined ? failures + 1 : 0
    }

    /// Arguments with keys sorted, so {"a":1,"b":2} and {"b":2,"a":1} count as the same call.
    static func normalized(_ arguments: String) -> String {
        let text: String
        if let object = try? JSONSerialization.jsonObject(with: Data(arguments.utf8)),
           let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) {
            text = String(decoding: data, as: UTF8.self)
        } else {
            text = arguments.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // A ref names the same element across snapshots by its number: "s5ph:e5" and "s5d6:e5" are one button,
        // pressed again (LFM3 pressed Calculator's 7 eleven times, each with a fresh snapshot, 2026-12-15).
        return text.replacingOccurrences(of: #"s[a-z0-9]{3}:(e\d+)"#, with: "$1", options: .regularExpression)
    }
}
