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
        var models: [String] = []
        var loading = false
        var message: String?
    }

    static let appleID = "apple-intelligence"
    private static let selectedKey = "assistant.provider"
    private static func modelKey(_ service: CloudService) -> String { "assistant.model.\(service.rawValue)" }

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
                model: UserDefaults.standard.string(forKey: Self.modelKey(service)) ?? service.defaultModel
            )
        }
        if let service = cloudService(for: selectedID), services[service]?.hasKey != true {
            selectedID = Self.appleID
        }
    }

    func state(_ service: CloudService) -> ServiceState { services[service] ?? ServiceState() }

    /// Apple Intelligence, every downloaded model, and every cloud service with a saved key.
    var choices: [(id: String, name: String)] {
        [(Self.appleID, "Apple Intelligence (on this Mac)")]
            + installedModels.map { (LocalModelProvider.id(for: $0), "\($0.name) (on this Mac)") }
            + CloudService.allCases.filter { state($0).hasKey }.map { ("cloud-\($0.rawValue)", $0.displayName) }
    }

    private let store = ModelStore()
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
    /// Asks the user before an assistant action (set by the app: the island's card).
    var approve: ActionApprover?
    /// Tools not to offer now. Set by the app.
    var hiddenTools: () -> Set<String> = { [] }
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
                guard let key = keychain.read(service.rawValue) else { throw ProviderError.missingKey }
                return service == .anthropic
                    ? AnthropicAgentBackend(key: key, model: model)
                    : OpenAIAgentBackend(baseURL: service.baseURL, key: key, model: model)
            }
            provider.approve = approve
            provider.hidden = hiddenTools
            return provider
        }
        if let model = installedModels.first(where: { LocalModelProvider.id(for: $0) == id }) {
            let plain = LocalModelProvider(model: model, store: store)
            guard toolsEnabled, !tools.isEmpty else { return plain }
            let file = store.installedURL(model)
            let provider = AgentChatProvider(id: plain.id, displayName: plain.displayName, isOnDevice: true, tools: tools,
                                     status: { plain.status() }) {
                let endpoint = try await LlamaServer.shared.endpoint(for: file)
                return OpenAIAgentBackend(baseURL: endpoint.baseURL, key: endpoint.key, model: model.id)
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
            return provider
        }
        let provider = AppleIntelligenceProvider(tools: toolsEnabled ? tools : [])
        provider.approve = approve
        provider.hidden = hiddenTools
        return provider
    }

    func select(_ id: String) {
        guard id != selectedID else { return }
        // Leaving a downloaded model: give its memory back now, not after the idle timeout.
        if selectedID.hasPrefix("local-") { LlamaServer.shared.stop() }
        selectedID = id
        UserDefaults.standard.set(id, forKey: Self.selectedKey)
        onProviderChange?(makeProvider(id))
    }

    // MARK: - Keys and models

    func setDraft(_ text: String, for service: CloudService) {
        services[service, default: ServiceState()].keyDraft = text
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
                if state(service).model == nil || !(models.contains(state(service).model ?? "")) {
                    if let first = service.defaultModel.flatMap({ models.contains($0) ? $0 : nil }) ?? models.first {
                        setModel(first, for: service)
                    }
                }
            } catch {
                services[service]?.message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            }
            services[service]?.loading = false
        }
    }

    func setModel(_ model: String, for service: CloudService) {
        services[service]?.model = model
        UserDefaults.standard.set(model, forKey: Self.modelKey(service))
        if selectedID == "cloud-\(service.rawValue)" { onProviderChange?(makeProvider()) }
    }

    private func cloudService(for id: String) -> CloudService? {
        guard id.hasPrefix("cloud-") else { return nil }
        return CloudService(rawValue: String(id.dropFirst("cloud-".count)))
    }
}

/// The Assistant pane: cloud providers and their keys.
struct ProvidersPane: View {
    let settings: ProviderSettings
    var voice: VoiceSettings?
    var hey: HeyChirkut?
    var browser: BrowserSettings?
    var chat: ChatStore?
    var memory: UserMemory?
    var feedback: FeedbackNotes?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PersonalitySection()
            if let voice, let hey { VoiceSection(voice: voice, hey: hey) }
            if let memory { MemorySection(memory: memory) }
            if let feedback { FeedbackSection(notes: feedback) }
            if let browser { BrowserSection(settings: browser) }
            if let chat { ChatHistorySection(store: chat) }
            Text("Apple Intelligence runs on this Mac and needs nothing. To use a cloud model, add your own API key: it is stored in your Keychain and sent only to that provider.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(CloudService.allCases) { service in
                ServiceSection(service: service, settings: settings)
            }
        }
    }
}

/// What Chirkut knows about the user, all of it, each line deletable.
private struct MemorySection: View {
    @Bindable var memory: UserMemory

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Learn about me from what I say", isOn: $memory.learns).accessibilityIdentifier("settings-memory-learns")
                Text("Picked out on this Mac and kept only here. Never passwords or long numbers. If you choose a cloud model, it sees these facts with your questions. You can always say \u{201C}remember that…\u{201D} or \u{201C}forget…\u{201D}.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if memory.facts.isEmpty { Text("Nothing yet.").font(.callout).foregroundStyle(.secondary) }
                ForEach(memory.facts) { fact in
                    HStack {
                        Text(fact.text).font(.callout).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button { memory.forget(fact.id) } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Forget: \(fact.text)")
                    }
                }
                if memory.facts.count > 1 { Button("Forget everything", role: .destructive) { memory.forgetAll() }.accessibilityIdentifier("settings-memory-clear") }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        } label: {
            Text("Memory")
        }
    }
}

private struct ChatHistorySection: View {
    let store: ChatStore

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Keep past chats", isOn: Binding(get: { store.keepsHistory }, set: {
                    UserDefaults.standard.set($0, forKey: AppDelegate.chatHistoryKey)
                    store.keepsHistory = $0
                }))
                .accessibilityIdentifier("settings-keep-chats")
                HStack {
                    Text("The last \(ChatArchive.limit) chats are saved on this Mac only. Reopen one from the clock in Chat. Turning this off stops saving and hides them; it does not delete them.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Delete all…", role: .destructive, action: confirmDelete)
                        .accessibilityIdentifier("settings-delete-chats")
                }
            }
            .padding(4)
        } label: {
            Text("Chat history")
        }
    }

    private func confirmDelete() {
        let alert = NSAlert()
        alert.messageText = "Delete all past chats?"
        alert.informativeText = "They are removed from this Mac and cannot be brought back."
        alert.addButton(withTitle: "Delete").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { store.deleteHistory() }
    }
}

/// The Models pane: on-device models to download.
struct ModelsPane: View {
    let settings: ProviderSettings

    var body: some View { OnDeviceModelsSection(settings: settings, downloader: settings.downloader) }
}

private struct ServiceSection: View {
    let service: CloudService
    let settings: ProviderSettings

    var body: some View {
        let state = settings.state(service)
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                if state.hasKey {
                    HStack {
                        Label("Key saved", systemImage: "checkmark.seal.fill")
                            .foregroundStyle(.green)
                        Spacer()
                        Button("Remove key") { settings.removeKey(service) }
                            .accessibilityIdentifier("settings-remove-\(service.rawValue)")
                    }
                    HStack {
                        Picker("Model", selection: Binding(
                            get: { state.model ?? "" },
                            set: { settings.setModel($0, for: service) }
                        )) {
                            if state.models.isEmpty, let model = state.model { Text(model).tag(model) }
                            ForEach(state.models, id: \.self) { Text($0).tag($0) }
                        }
                        .accessibilityIdentifier("settings-model-\(service.rawValue)")
                        Button(state.loading ? "Loading…" : "Refresh models") { settings.loadModels(service) }
                            .disabled(state.loading)
                    }
                } else {
                    HStack {
                        SecureField("Paste your \(service.displayName) API key", text: Binding(
                            get: { state.keyDraft },
                            set: { settings.setDraft($0, for: service) }
                        ))
                        .onSubmit { settings.saveKey(service) }
                        .accessibilityIdentifier("settings-key-\(service.rawValue)")
                        Button("Save") { settings.saveKey(service) }
                            .disabled(state.keyDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    Link("Get a key", destination: service.keyPage)
                        .font(.caption)
                }
                if let message = state.message {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(4)
        } label: {
            Text(service.displayName).font(.headline)
        }
    }
}

/// The downloadable catalogue, with how each model fits this Mac.
private struct OnDeviceModelsSection: View {
    @Bindable var settings: ProviderSettings
    let downloader: ModelDownloader
    private let device = DeviceProfile.current
    private var recommendedID: String? { ModelCatalog.recommended(for: device)?.id }

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Text("Models that run entirely on this Mac (\(Self.gigabytes(device.memoryBytes)) of memory). Downloads are checked against their published checksum before use.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(CatalogModel.Tier.allCases, id: \.self) { tier in
                    let models = settings.catalogue.filter { $0.tier == tier }
                    if !models.isEmpty {
                        Text(tier.title.uppercased())
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.top, 4)
                        ForEach(models) { model in
                            row(model)
                            Divider()
                        }
                    }
                }
                Text("ADD A MODEL").font(.caption2.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 4)
                HStack {
                    TextField("Paste a Hugging Face link to a GGUF model", text: $settings.linkDraft)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { settings.addFromLink() }
                        .accessibilityIdentifier("model-link")
                    if settings.isLooking { ProgressView().controlSize(.small) }
                    Button("Add") { settings.addFromLink() }
                        .disabled(settings.isLooking || settings.linkDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityIdentifier("model-link-add")
                }
                Text(settings.linkMessage ?? "New models come out often. Chirkut reads the model's public page (file size, checksum, licence) and nothing else. Text models only.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(4)
        } label: {
            Text("On-device models").font(.headline)
        }
    }

    private func row(_ model: CatalogModel) -> some View {
        let fit = ModelFit.of(model, on: device)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(model.name).font(.system(size: 13, weight: .semibold))
                Text(model.maker).font(.caption).foregroundStyle(.secondary)
                if model.id == recommendedID {
                    Text("Recommended")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Capsule().fill(Color.accentColor.opacity(0.2)))
                }
                Spacer()
                Text(Self.label(fit))
                    .font(.caption)
                    .foregroundStyle(Self.color(fit))
            }
            Text(model.summary).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Text("Download \(Self.gigabytes(model.sizeBytes))")
                if settings.stats[model.id] == nil { Text("Needs about \(Self.gigabytes(model.memoryNeededBytes))") }
                Link(model.license.uppercased(), destination: model.pageURL)
                if !ModelCatalog.openLicenses.contains(model.license.lowercased()) {
                    Text("Read the licence before selling anything built on it").foregroundStyle(.orange)
                }
                Spacer()
                actions(model, fit: fit)
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            if settings.measuring == model.id {
                Label("Measuring on this Mac…", systemImage: "gauge.with.dots.needle.33percent").font(.caption2).foregroundStyle(.secondary)
            } else if let stats = settings.stats[model.id] {
                Label("Measured on this Mac: " + stats.summary, systemImage: "gauge.with.dots.needle.67percent")
                    .font(.caption2).foregroundStyle(.primary)
                    .accessibilityIdentifier("model-stats-\(model.id)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("model-\(model.id)")
    }

    @ViewBuilder
    private func actions(_ model: CatalogModel, fit: ModelFit) -> some View {
        switch downloader.state(model) {
        case .notDownloaded:
            if model.id.hasPrefix("hf-") { Button("Remove") { settings.removeCustom(model) }.accessibilityIdentifier("remove-\(model.id)") }
            Button("Download") { downloader.download(model) }
                .disabled(fit == .tooLarge)
                .accessibilityIdentifier("download-\(model.id)")
        case .downloading(let fraction):
            ProgressView(value: fraction).frame(width: 80)
            Text("\(Int(fraction * 100))%").monospacedDigit()
            Button("Pause") { downloader.pause(model) }
                .accessibilityIdentifier("pause-\(model.id)")
        case .paused(let fraction):
            if fraction > 0 { Text("Paused at \(Int(fraction * 100))%") } else { Text("Paused") }
            Button("Resume") { downloader.download(model) }
                .accessibilityIdentifier("resume-\(model.id)")
            Button("Cancel") { downloader.cancel(model) }
        case .verifying:
            ProgressView().controlSize(.small)
            Text("Checking…")
        case .installed:
            Label("Installed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            Button(settings.stats[model.id] == nil ? "Measure" : "Measure again") { settings.measure(model) }
                .disabled(settings.measuring != nil)
                .help("Loads the model and asks it one short question, to show its real memory and speed on this Mac.")
                .accessibilityIdentifier("measure-\(model.id)")
            Button("Delete") { downloader.delete(model) }
                .accessibilityIdentifier("delete-\(model.id)")
        case .failed(let message):
            Text(message).foregroundStyle(.red).lineLimit(2)
            Button("Retry") { downloader.download(model) }
        }
    }

    static func gigabytes(_ bytes: Int64) -> String {
        String(format: "%.1f GB", Double(bytes) / 1_073_741_824)
    }

    static func label(_ fit: ModelFit) -> String {
        switch fit {
        case .comfortable: "Fits well"
        case .tight: "Fits if you close other apps"
        case .tooLarge: "Too large for this Mac"
        }
    }

    static func color(_ fit: ModelFit) -> Color {
        switch fit {
        case .comfortable: .green
        case .tight: .orange
        case .tooLarge: .secondary
        }
    }
}
