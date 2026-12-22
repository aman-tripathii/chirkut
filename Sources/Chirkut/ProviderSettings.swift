import AppKit
import Assistant
import Observation
import SwiftUI

/// Which assistant provider is active, which cloud keys exist, and each service's chosen model.
/// Keys live in the Keychain; only non-secret choices go to UserDefaults.
@MainActor
@Observable
final class ProviderSettings {
    struct ServiceState {
        var hasKey = false
        var keyDraft = ""
        var model: String?
        /// The model was typed by hand, so a refresh keeps it even when the provider's list lacks it.
        var typed = false
        var modelDraft = ""
        var models: [String] = []
        var loading = false
        var message: String?
    }

    static let appleID = "apple-intelligence"
    private static let selectedKey = "assistant.provider"
    private static func modelKey(_ service: CloudService) -> String { "assistant.model.\(service.rawValue)" }
    private static func typedKey(_ service: CloudService) -> String { "assistant.model.\(service.rawValue).typed" }

    private(set) var services: [CloudService: ServiceState] = [:]
    private(set) var selectedID: String
    /// Downloads for on-device models; shared so progress survives closing Settings.
    let downloader = ModelDownloader()
    private let keychain = KeychainStore()
    /// Called with the new provider whenever the active one changes.
    var onProviderChange: ((any ChatProvider) -> Void)?

    init() {
        selectedID = UserDefaults.standard.string(forKey: Self.selectedKey) ?? Self.appleID
        for service in CloudService.allCases {
            services[service] = ServiceState(
                hasKey: keychain.contains(service.rawValue),
                model: UserDefaults.standard.string(forKey: Self.modelKey(service)) ?? service.defaultModel,
                typed: UserDefaults.standard.bool(forKey: Self.typedKey(service))
            )
        }
        if let service = cloudService(for: selectedID), services[service]?.hasKey != true {
            selectedID = Self.appleID
        }
        findModels()
    }

    func state(_ service: CloudService) -> ServiceState { services[service] ?? ServiceState() }

    /// Apple Intelligence, every downloaded model, and every cloud service with a saved key.
    var choices: [(id: String, name: String)] {
        [(Self.appleID, "Apple Intelligence (on this Mac)")]
            + installedModels.map { (LocalModelProvider.id(for: $0), "\($0.name) (on this Mac)") }
            + foundChoices.map { ($0.id, "\($0.name) (\($0.origin), on this Mac)") }
            + CloudService.allCases.filter { state($0).hasKey }.map { ("cloud-\($0.rawValue)", $0.displayName) }
    }

    private let store = ModelStore()

    // MARK: Models already on this Mac

    /// Models other tools put on this Mac (Ollama, LM Studio, the terminal), found by `findModels`.
    private(set) var found: [FoundModel] = []
    private(set) var isFinding = false
    private static let foundKey = "assistant.foundModel"
    /// The found model in use, kept so it answers at launch before the next search finishes.
    private var chosenFound: FoundModel? {
        get { UserDefaults.standard.data(forKey: Self.foundKey).flatMap { try? JSONDecoder().decode(FoundModel.self, from: $0) } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.foundKey) }
    }
    /// The found models, plus the one in use even when this search missed it (its app is closed).
    private var foundChoices: [FoundModel] {
        guard let chosen = chosenFound, selectedID == chosen.id, !found.contains(where: { $0.id == chosen.id }) else { return found }
        return found + [chosen]
    }

    func findModels() {
        guard !isFinding else { return }
        isFinding = true
        Task {
            found = await FoundModels.find()
            isFinding = false
        }
    }
    var installedModels: [CatalogModel] { catalogue.filter(store.isInstalled) }

    /// The built-in models and the ones the user added by link.
    private(set) var catalogue = ModelCatalog.all()
    /// What each model was measured to cost on this Mac.
    private(set) var stats = ModelStatsStore.all()
    private(set) var measuring: String?
    var linkDraft = ""
    private(set) var linkMessage: String?
    private(set) var isLooking = false

    /// Loads the model and asks it one short question, to show its real memory and speed.
    func measure(_ model: CatalogModel) {
        guard measuring == nil else { return }
        measuring = model.id
        Task {
            let measured = try? await LlamaServer.shared.measure(store.installedURL(model))
            ModelStatsStore.save(measured, for: model.id)
            stats = ModelStatsStore.all()
            measuring = nil
            // Not the brain in use: give its memory back now.
            if LocalModelProvider.id(for: model) != selectedID { LlamaServer.shared.stop() }
        }
    }

    func addFromLink() {
        let text = linkDraft
        isLooking = true
        linkMessage = nil
        Task {
            do {
                let model = try await HuggingFaceLookup.find(text)
                ModelCatalog.add(model)
                catalogue = ModelCatalog.all()
                downloader.catalogue = catalogue
                linkDraft = ""
                linkMessage = "Added \(model.name). Press Download below."
            } catch { linkMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
            isLooking = false
        }
    }

    func removeCustom(_ model: CatalogModel) {
        downloader.delete(model)
        ModelCatalog.remove(model.id)
        ModelStatsStore.save(nil, for: model.id)
        catalogue = ModelCatalog.all()
        downloader.catalogue = catalogue
    }

    /// Read-only tools the assistant may use (docs/ASSISTANT-PLAN.md). Set by the app.
    var tools: [AgentTool] = []

    /// Replaces the tools and rebuilds the provider with them (a web setting changed).
    func replaceTools(_ tools: [AgentTool]) {
        self.tools = tools
        onProviderChange?(makeProvider())
    }
    /// Asks the user before an assistant action (set by the app: the island's card).
    var approve: ActionApprover?
    /// Told of every tool call as it starts (set by the app: the conversation log's timing).
    var observeCall: ((_ name: String, _ arguments: String) -> Void)?
    /// Tools not to offer now. Set by the app.
    var hiddenTools: () -> Set<String> = { [] }
    static let visionTools: Set<String> = ["look_at_window", "click_at"]
    /// Who plans jobs (slice 7.4): "off", "local" (the model on this Mac) or "cloud-<service>". Off by default:
    /// a cloud planner is used only after the user picks it here, which is the consent for sending it job goals.
    static let plannerKey = "jobs.planner"

    var plannerChoice: String {
        get { UserDefaults.standard.string(forKey: Self.plannerKey) ?? "off" }
        set { UserDefaults.standard.set(newValue, forKey: Self.plannerKey); onProviderChange?(makeProvider()) }
    }

    /// Off, this Mac's model when one is installed, and each cloud service with a key.
    var plannerChoices: [(id: String, name: String)] {
        [("off", "No plan")]
            + (installedModels.isEmpty ? [] : [("local", "The model on this Mac")])
            + CloudService.allCases.filter { state($0).hasKey }.map { ("cloud-\($0.rawValue)", $0.displayName + " (cloud)") }
    }

    /// One request to the first installed model on this Mac, without tools; nil when none is installed. For work done
    /// while the user is away (IdleWork): never a cloud model, which would send their lessons off the Mac unasked.
    func localAsk() -> ((_ system: String, _ user: String) async throws -> String)? {
        guard let model = installedModels.first else { return nil }
        let file = store.installedURL(model)
        return { system, user in
            let endpoint = try await LlamaServer.shared.endpoint(for: file)
            return try await OpenAIAgentBackend(baseURL: endpoint.baseURL, key: endpoint.key, model: model.id, callText: false)
                .turn(messages: [.user(user)], tools: [], system: system) { _ in }.text
        }
    }

    /// The planner for `choice` (the saved one when nil). `localFile`: the model file the brain runs on, when local.
    func jobPlanner(_ choice: String? = nil, localFile: URL?, localModel: String?) -> JobPlanner? {
        let choice = choice ?? plannerChoice
        if choice == "local" {
            // The brain's own model, or the first installed one, through the same local server.
            guard let file = localFile ?? installedModels.first.map(store.installedURL),
                  let model = localModel ?? installedModels.first?.id else { return nil }
            return JobPlanner(name: "the model on this Mac", isCloud: false) { system, user in
                let endpoint = try await LlamaServer.shared.endpoint(for: file)
                return try await OpenAIAgentBackend(baseURL: endpoint.baseURL, key: endpoint.key, model: model, callText: false)
                    .turn(messages: [.user(user)], tools: [], system: system) { _ in }.text
            }
        }
        guard choice.hasPrefix("cloud-"), let service = CloudService(rawValue: String(choice.dropFirst(6))),
              state(service).hasKey, let model = state(service).model else { return nil }
        let keychain = keychain
        return JobPlanner(name: service.displayName + " in the cloud", isCloud: true) { system, user in
            let account = service.rawValue
            guard let key = try await Task.detached(operation: { try keychain.readChecked(account) }).value else { throw ProviderError.missingKey }
            let backend: AgentBackend = service == .anthropic
                ? AnthropicAgentBackend(key: key, model: model)
                : OpenAIAgentBackend(baseURL: service.baseURL, key: key, model: model)
            return try await backend.turn(messages: [.user(user)], tools: [], system: system) { _ in }.text
        }
    }

    /// Who takes a job's stuck step (slice 7.4): "off" or "cloud-<service>". Off by default. Unlike the planner,
    /// the stronger model sees the job's short view, screen readings included: picking one is the consent for that.
    static let escalationKey = "jobs.escalation"

    var escalationChoice: String {
        get { UserDefaults.standard.string(forKey: Self.escalationKey) ?? "off" }
        set { UserDefaults.standard.set(newValue, forKey: Self.escalationKey); onProviderChange?(makeProvider()) }
    }

    var escalationChoices: [(id: String, name: String)] {
        [("off", "Nobody")] + CloudService.allCases.filter { state($0).hasKey }.map { ("cloud-\($0.rawValue)", $0.displayName + " (cloud)") }
    }

    func jobEscalation(_ choice: String? = nil) -> (name: String, make: () async throws -> AgentBackend)? {
        let choice = choice ?? escalationChoice
        guard choice.hasPrefix("cloud-"), let service = CloudService(rawValue: String(choice.dropFirst(6))),
              state(service).hasKey, let model = state(service).model else { return nil }
        let keychain = keychain
        return (service.displayName + " in the cloud", {
            let account = service.rawValue
            guard let key = try await Task.detached(operation: { try keychain.readChecked(account) }).value else { throw ProviderError.missingKey }
            return service == .anthropic
                ? AnthropicAgentBackend(key: key, model: model)
                : OpenAIAgentBackend(baseURL: service.baseURL, key: key, model: model)
        })
    }

    /// What the tool-call check said about the last pick, shown under the brain in Settings.
    private(set) var selectionNote: String?
    /// A pick that failed the check, which the user may still choose ("Use anyway").
    private(set) var failedPick: String?

    static let toolsKey = "assistant.toolsEnabled"
    var toolsEnabled: Bool {
        get { UserDefaults.standard.object(forKey: Self.toolsKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.toolsKey); onProviderChange?(makeProvider()) }
    }

    func makeProvider(_ id: String? = nil) -> any ChatProvider {
        let id = id ?? selectedID
        if let service = cloudService(for: id) {
            let plain = CloudChatProvider(service: service, model: state(service).model, keychain: keychain)
            guard toolsEnabled, !tools.isEmpty, let model = state(service).model else { return plain }
            let keychain = keychain
            let provider = AgentChatProvider(id: plain.id, displayName: plain.displayName, isOnDevice: false, tools: tools,
                                     status: { plain.status() }) {
                // Off the main thread: a Keychain dialog must not freeze the notch while it waits.
                let account = service.rawValue
                guard let key = try await Task.detached(operation: { try keychain.readChecked(account) }).value else { throw ProviderError.missingKey }
                return service == .anthropic
                    ? AnthropicAgentBackend(key: key, model: model)
                    : OpenAIAgentBackend(baseURL: service.baseURL, key: key, model: model)
            }
            provider.approve = approve
            // Pictures of windows for a cloud model only with the user's yes (VisionPrivacy; LookTool checks again).
            provider.hidden = { [hiddenTools] in
                VisionPrivacy.cloudConsent ? hiddenTools().subtracting(Self.visionTools) : hiddenTools().union(Self.visionTools)
            }
            provider.observeCall = observeCall
            provider.fallback = localFallback()
            provider.planner = jobPlanner(localFile: nil, localModel: nil)
            return provider
        }
        if let model = installedModels.first(where: { LocalModelProvider.id(for: $0) == id }) {
            let plain = LocalModelProvider(model: model, store: store)
            guard toolsEnabled, !tools.isEmpty else { return plain }
            let file = store.installedURL(model)
            let provider = AgentChatProvider(id: plain.id, displayName: plain.displayName, isOnDevice: true, tools: tools,
                                     status: { plain.status() }) {
                let endpoint = try await LlamaServer.shared.endpoint(for: file)
                return OpenAIAgentBackend(baseURL: endpoint.baseURL, key: endpoint.key, model: model.id, callText: false)
            }
            // Smaller ones decide worse than the word matching they would replace.
            if model.sizeBytes > 4_000_000_000 {
                provider.mind = {
                    let endpoint = try await LlamaServer.shared.endpoint(for: file)
                    return (endpoint.baseURL, endpoint.key)
                }
            }
            provider.approve = approve
            provider.hidden = hiddenTools
            provider.observeCall = observeCall
            provider.planner = jobPlanner(localFile: file, localModel: model.id)
            provider.escalation = jobEscalation()
            return provider
        }
        if let model = foundChoices.first(where: { $0.id == id }) {
            let plain = FoundModelProvider(found: model)
            guard toolsEnabled, !tools.isEmpty else { return plain }
            let provider = AgentChatProvider(id: plain.id, displayName: plain.displayName, isOnDevice: true, tools: tools,
                                             status: { plain.status() }) {
                let endpoint = try await FoundModelProvider.endpoint(model)
                return OpenAIAgentBackend(baseURL: endpoint.baseURL, key: endpoint.key, model: endpoint.model, callText: false)
            }
            provider.explainError = { FoundModelProvider.explain($0, model) }
            provider.escalation = jobEscalation()
            provider.approve = approve
            provider.hidden = hiddenTools
            provider.observeCall = observeCall
            return provider
        }
        let provider = AppleIntelligenceProvider(tools: toolsEnabled ? tools : [])
        provider.approve = approve
        provider.hidden = hiddenTools
        provider.observeCall = observeCall
        return provider
    }

    /// The model on this Mac a cloud model hands a turn to when it keeps failing: a downloaded
    /// model that fits this Mac first, then a model file another app left (not a server, which
    /// may be closed). Nil when there is none.
    private func localFallback() -> ResilientBackend.Fallback? {
        // Only a model that fits comfortably: a rate limit must not load one that needs most of the memory.
        let device = DeviceProfile.current
        if let model = installedModels.first(where: { ModelFit.of($0, on: device) == .comfortable }) {
            let file = store.installedURL(model)
            return .init(name: model.name) {
                let endpoint = try await LlamaServer.shared.endpoint(for: file)
                return OpenAIAgentBackend(baseURL: endpoint.baseURL, key: endpoint.key, model: model.id, callText: false)
            }
        }
        if let found = found.first(where: { if case .file = $0.source, let bytes = $0.bytes { ModelFit.of(bytes: bytes, on: device) == .comfortable } else { false } }) {
            return .init(name: found.name) {
                let endpoint = try await FoundModelProvider.endpoint(found)
                return OpenAIAgentBackend(baseURL: endpoint.baseURL, key: endpoint.key, model: endpoint.model, callText: false)
            }
        }
        return nil
    }

    /// Switches the brain. A brain that will act (tools on) must first make one working tool call (slice 7.4): if it
    /// cannot, the previous brain comes back and Settings says why, with "Use anyway". `checked: false` skips the test.
    func select(_ id: String, checked: Bool = true) {
        guard id != selectedID else { return }
        let previous = selectedID
        switchTo(id)
        selectionNote = nil
        failedPick = nil
        guard checked, toolsEnabled, let agent = makeProvider(id) as? AgentChatProvider else { return }
        let name = choices.first { $0.id == id }?.name ?? id
        selectionNote = "Checking that \(name) can use tools…"
        Task { @MainActor [weak self] in
            let problem = await agent.checkToolCalls()
            guard let self, self.selectedID == id else { return }
            if let problem {
                self.switchTo(previous)
                self.failedPick = id
                self.selectionNote = "\(name) did not make a working tool call in a test (\(problem)), so Chirkut kept its previous brain."
            } else {
                self.selectionNote = "✓ \(name) made a working tool call."
            }
        }
    }

    /// Takes the pick that failed the check anyway.
    func useFailedPick() {
        guard let id = failedPick else { return }
        failedPick = nil
        select(id, checked: false)
        selectionNote = "Using it anyway: it may answer, but acting in apps may fail."
    }

    private func switchTo(_ id: String) {
        guard id != selectedID else { return }
        // Leaving a downloaded model: give its memory back now, not after the idle timeout.
        if selectedID.hasPrefix("local-") || selectedID.hasPrefix("found-file:") { LlamaServer.shared.stop() }
        if let model = foundChoices.first(where: { $0.id == id }) { chosenFound = model }
        selectedID = id
        UserDefaults.standard.set(id, forKey: Self.selectedKey)
        onProviderChange?(makeProvider(id))
    }

    // MARK: - Keys and models

    func setDraft(_ text: String, for service: CloudService) {
        services[service, default: ServiceState()].keyDraft = text
    }

    /// A bench machine's key (CHIRKUT_TASK_IMPORT_KEY): read once from a file, saved to the Keychain from this logged-in
    /// session (over SSH the login keychain is locked), and the file deleted whatever happens. Never logged.
    func importKey(_ service: CloudService, from url: URL) -> Bool {
        defer { try? FileManager.default.removeItem(at: url) }
        guard let key = try? String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else { return false }
        do {
            try keychain.save(key, for: service.rawValue)
            services[service]?.hasKey = true
            return true
        } catch {
            return false
        }
    }

    func saveKey(_ service: CloudService) {
        let key = state(service).keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        do {
            try keychain.save(key, for: service.rawValue)
            services[service]?.keyDraft = ""
            services[service]?.hasKey = true
            services[service]?.message = "Key saved in your Keychain."
            loadModels(service)
        } catch {
            services[service]?.message = "Could not save the key (\(error))."
        }
    }

    func removeKey(_ service: CloudService) {
        try? keychain.delete(service.rawValue)
        services[service]?.hasKey = false
        services[service]?.models = []
        services[service]?.message = "Key removed."
        if selectedID == "cloud-\(service.rawValue)" { select(Self.appleID) }
    }

    func loadModels(_ service: CloudService) {
        services[service]?.loading = true
        services[service]?.message = nil
        Task {
            do {
                let models = try await CloudChatProvider.availableModels(for: service, keychain: keychain)
                services[service]?.models = models
                services[service]?.message = models.isEmpty ? "No models returned for this key." : nil
                let current = state(service)
                if let keep = TypedModel.afterRefresh(current: current.model, typed: current.typed, listed: models, fallback: service.defaultModel),
                   keep != current.model {
                    setModel(keep, for: service)
                }
            } catch {
                services[service]?.message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            }
            services[service]?.loading = false
        }
    }

    /// Bedrock's region: its chat endpoint and its model list both live there.
    var bedrockRegion: String = Bedrock.region

    func setBedrockRegion(_ region: String) {
        guard region != Bedrock.region, Bedrock.valid(region) != nil else { return }
        Bedrock.region = region
        bedrockRegion = region
        if state(.bedrock).hasKey { loadModels(.bedrock) }
        if selectedID == "cloud-\(CloudService.bedrock.rawValue)" { onProviderChange?(makeProvider()) }
    }

    func setModelDraft(_ text: String, for service: CloudService) {
        services[service, default: ServiceState()].modelDraft = text
    }

    /// Uses the typed model id. Not checked against the list: the provider answers with an error
    /// on the first message if it does not know the id.
    func useTypedModel(_ service: CloudService) {
        guard let id = TypedModel.normalize(state(service).modelDraft) else {
            services[service]?.message = "A model id has no spaces, for example accounts/fireworks/models/name."
            return
        }
        services[service]?.modelDraft = ""
        setModel(id, for: service, typed: true)
        services[service]?.message = "Using \(id). If the provider does not know it, the first reply says so."
    }

    func setModel(_ model: String, for service: CloudService, typed: Bool = false) {
        services[service]?.model = model
        services[service]?.typed = typed
        UserDefaults.standard.set(model, forKey: Self.modelKey(service))
        UserDefaults.standard.set(typed, forKey: Self.typedKey(service))
        if selectedID == "cloud-\(service.rawValue)" { onProviderChange?(makeProvider()) }
    }

    private func cloudService(for id: String) -> CloudService? {
        guard id.hasPrefix("cloud-") else { return nil }
        return CloudService(rawValue: String(id.dropFirst("cloud-".count)))
    }
}

