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

    /// Apple Intelligence plus every cloud service with a saved key.
    var choices: [(id: String, name: String)] {
        [(Self.appleID, "Apple Intelligence (on this Mac)")]
            + CloudService.allCases.filter { state($0).hasKey }.map { ("cloud-\($0.rawValue)", $0.displayName) }
    }

    func makeProvider(_ id: String? = nil) -> any ChatProvider {
        let id = id ?? selectedID
        if let service = cloudService(for: id) {
            return CloudChatProvider(service: service, model: state(service).model, keychain: keychain)
        }
        return AppleIntelligenceProvider()
    }

    func select(_ id: String) {
        guard id != selectedID else { return }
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

/// The Settings window: one section per cloud service.
@MainActor
final class SettingsWindowController {
    private let settings: ProviderSettings
    private var window: NSWindow?

    init(settings: ProviderSettings) {
        self.settings = settings
    }

    func show() {
        let window = self.window ?? {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 520, height: 560),
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered, defer: false
            )
            window.title = "Chirkut Settings"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: SettingsView(settings: settings))
            window.center()
            return window
        }()
        self.window = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    let settings: ProviderSettings

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Assistant providers")
                    .font(.title3.weight(.semibold))
                Text("Apple Intelligence runs on this Mac and needs nothing. To use a cloud model, add your own API key: it is stored in your Keychain and sent only to that provider.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(CloudService.allCases) { service in
                    ServiceSection(service: service, settings: settings)
                }
                OnDeviceModelsSection()
            }
            .padding(20)
        }
        .frame(minWidth: 480, minHeight: 420)
    }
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
    private let device = DeviceProfile.current
    private var recommendedID: String? { ModelCatalog.recommended(for: device)?.id }

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Text("Models that run entirely on this Mac (\(Self.gigabytes(device.memoryBytes)) of memory). Downloads are coming next.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(ModelCatalog.builtIn) { model in
                    row(model)
                    if model.id != ModelCatalog.builtIn.last?.id { Divider() }
                }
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
                Text("Needs \(Self.gigabytes(model.memoryNeededBytes))")
                Link(model.license.uppercased(), destination: model.pageURL)
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("model-\(model.id)")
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
