import AgentBridge
import AVFoundation
import Assistant
import CalendarKit
import NotchShell
import SwiftUI

/// "Set up Chirkut": opened on first launch, always reachable from the sidebar. The essentials in
/// order, each turning green from live state (refreshed every two seconds while shown), so a new
/// user gets talking without hunting through Settings (a friend's first install, 2026-12-11).
struct OnboardingView: View {
    let app: AppDelegate
    private let detector = AgentDetector()
    @State private var profile = UserProfile.load()

    static let completedKey = "onboarding.completed"
    /// Set the first time the pane opens by itself, so it never opens by itself again.
    static let shownKey = "onboarding.shownOnce"

    var body: some View {
        TimelineView(.periodic(from: .now, by: 2)) { _ in
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 18) {
                    if let image = CharacterPose.waving.image { CharacterCard(image: image, size: 92) }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Chirkut lives in your notch. Move the pointer onto it to open it.")
                            .font(.system(size: 13)).foregroundStyle(SK.ink)
                        Text("\(ready) of 5 ready. Each step turns green by itself.")
                            .font(.system(size: 12)).foregroundStyle(SK.ink3)
                    }
                }
                step(1, "Talk to Chirkut", done: talkReady) { talk }
                step(2, "Chirkut\u{2019}s voice", done: VoicePack.supertonic.isReady) { voice }
                step(3, "Choose a brain", done: app.chatStore.status.isReady) { BrainStep(app: app) }
                step(4, "Let it use the keyboard and read selections", done: AccessibilityAccess.isGranted) { accessibility }
                step(5, "What should Chirkut call you?", done: !profile.address.isEmpty) { name }
                step(nil, "Let it read the screen (optional)", done: ScreenAccess.check() == .allowed) { screen }
                step(nil, "Coding agents (optional)", done: anyAgentReady) { agents }
                HStack(spacing: 10) {
                    Button("See it work") { app.showOnboardingSample() }.buttonStyle(.skOutline)
                        .accessibilityIdentifier("onboarding-show-me")
                    Spacer()
                    Button("Done") {
                        UserDefaults.standard.set(true, forKey: Self.completedKey)
                        app.heyChirkut.setupFinished()
                        app.closeSettingsWindow()
                    }
                    .buttonStyle(.skDark).keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("onboarding-done")
                }
            }
        }
    }

    // MARK: The steps

    private var hey: HeyChirkut { app.heyChirkut }
    private var micStatus: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .audio) }
    private var talkReady: Bool { micStatus == .authorized && hey.isEnabled && !hey.needsModel && hey.problem == nil }
    private var ready: Int {
        [talkReady, VoicePack.supertonic.isReady, app.chatStore.status.isReady, AccessibilityAccess.isGranted, !profile.address.isEmpty]
            .filter { $0 }.count
    }

    @ViewBuilder private var talk: some View {
        SKLine(label: "Microphone", sub: "Heard on this Mac only. Nothing you say is saved.") {
            switch micStatus {
            case .authorized: SKStatus(text: "Allowed")
            case .notDetermined:
                Button("Allow microphone") { hey.askForMicrophone() }.buttonStyle(.skDark)
                    .accessibilityIdentifier("onboarding-microphone")
            default:
                Button("Open System Settings") { GeneralPage.openPrivacy("Privacy_Microphone") }.buttonStyle(.skOutline)
            }
        }
        SpeechLanguageLine(hey: hey, voice: app.voiceSettings)
        SKLine(label: "Listen for \u{201C}Hey Chirkut\u{201D}",
               sub: hey.problem ?? (talkReady ? "Say \u{201C}Hey Chirkut\u{201D}, or tap \(TalkKey.choice.label). The bars move when it hears you." : nil)) {
            if hey.isEnabled, micStatus == .authorized { LevelBars(level: Double(hey.level)) }
            SKSwitch(isOn: Binding(get: { hey.isEnabled }, set: { hey.isEnabled = $0 }), id: "onboarding-listen")
        }
    }

    @ViewBuilder private var voice: some View {
        VoicePackItem(pack: .supertonic, voice: app.voiceSettings)
        if VoicePack.supertonic.isReady {
            SKLine(label: "Hear it", sub: "Change the voice any time in Settings, Chirkut.") {
                Button("Play") { app.voiceSettings.playSample() }.buttonStyle(.skOutline)
            }
        } else {
            Text("Until then Chirkut speaks with your Mac\u{2019}s own voice.").font(.system(size: 11.5)).foregroundStyle(SK.ink3)
        }
    }

    @ViewBuilder private var accessibility: some View {
        SKLine(label: "Accessibility", sub: "For the talk key, asking about selected text, and message banners.") {
            if AccessibilityAccess.isGranted { SKStatus(text: "Allowed") } else {
                Button("Open System Settings") { GeneralPage.openPrivacy("Privacy_Accessibility") }.buttonStyle(.skDark)
                    .accessibilityIdentifier("onboarding-accessibility")
            }
        }
        if !AccessibilityAccess.isGranted {
            Text("Turn on Chirkut in the list, then come back here.").font(.system(size: 11.5)).foregroundStyle(SK.ink3)
        }
    }

    /// Optional: most apps give their text through Accessibility; this is for the ones that do not, and for
    /// Chirkut to see what changed after it acts.
    @ViewBuilder private var screen: some View {
        let state = ScreenAccess.check()
        SKLine(label: "Screen Recording", sub: "Reads a window\u{2019}s text when the app gives none. On this Mac only; pictures are never saved or sent.") {
            if state == .allowed { SKStatus(text: "Allowed") } else {
                Button("Allow") { ScreenAccess.request() }.buttonStyle(.skDark).accessibilityIdentifier("onboarding-screen")
            }
        }
        if state != .allowed, let problem = ScreenAccess.problem(state) {
            Text(problem).font(.system(size: 11.5)).foregroundStyle(state == .off ? SK.ink3 : SK.wait).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var name: some View {
        SKLine(label: "Your name or a nickname", sub: "More about you in Settings, Assistant, You.") {
            TextField("Name", text: Binding(get: { profile.callMe.isEmpty ? profile.name : profile.callMe },
                                            set: { profile.callMe = $0; profile.save() }))
                .textFieldStyle(.roundedBorder).frame(width: 180).accessibilityIdentifier("onboarding-name")
        }
    }

    @ViewBuilder private var agents: some View {
        agentRow(app.claudeCode)
        agentRow(app.codex)
        Text("Chirkut adds its hooks to each agent\u{2019}s settings and keeps a backup. More agents in Settings, Coding agents.")
            .font(.system(size: 11.5)).foregroundStyle(SK.ink3).fixedSize(horizontal: false, vertical: true)
    }

    private var anyAgentReady: Bool {
        app.claudeCode.isConnected || (app.codex.isConnected && !app.codex.needsCodexTrust)
    }

    @ViewBuilder
    private func agentRow(_ connection: AgentConnection) -> some View {
        if detector.isInstalled(connection.agent) || connection.isConnected {
            VStack(alignment: .leading, spacing: 4) {
                AgentConnectionRow(connection: connection)
                if connection.needsCodexTrust {
                    Text("Then in Codex: Settings, Hooks, User config, Trust all.").font(.system(size: 11.5)).foregroundStyle(SK.wait)
                }
            }
        } else {
            Text("\(connection.agent.displayName): not found on this Mac").font(.system(size: 12)).foregroundStyle(SK.ink3)
        }
    }

    /// One step as a card: its number, or a tick once it is ready.
    private func step<Content: View>(_ number: Int?, _ title: String, done: Bool,
                                     @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(done ? SK.okBack : SK.tag)
                    if done { SKGlyph("checkmark.circle.fill", size: 16).foregroundStyle(SK.ok) }
                    else if let number { Text("\(number)").font(.system(size: 12, weight: .semibold)).foregroundStyle(SK.brown) }
                    else { Text("+").font(.system(size: 13, weight: .semibold)).foregroundStyle(SK.brown) }
                }
                .frame(width: 24, height: 24)
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(SK.ink)
                Spacer()
                if done { SKStatus(text: "Ready") }
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 13).fill(SK.card))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(done ? SK.ok.opacity(0.35) : SK.line))
        .accessibilityElement(children: .contain)
    }
}

/// Get started › Choose a brain: Apple Intelligence when this Mac has it; otherwise the model
/// recommended for this Mac's memory, downloaded here and switched to in one place.
private struct BrainStep: View {
    let app: AppDelegate
    private var settings: ProviderSettings { app.providers }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if app.chatStore.status.isReady {
                Text("\(app.chatStore.provider.displayName.replacingOccurrences(of: " (on this Mac)", with: "")) answers you\(app.chatStore.provider.isOnDevice ? ", on this Mac" : ""). Change it any time in Settings, Models.")
                    .font(.system(size: 13)).foregroundStyle(SK.ink).fixedSize(horizontal: false, vertical: true)
            } else if let model = ModelCatalog.recommended(for: .current, in: settings.catalogue) {
                Text(unavailableReason).font(.system(size: 11.5)).foregroundStyle(SK.ink3).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text("Recommended for this Mac: \(model.name), \(ModelDownloader.gigabytes(model.sizeBytes)), runs on this Mac only.")
                        .font(.system(size: 13)).foregroundStyle(SK.ink).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    action(for: model)
                }
                Button("See all models") { app.openSettingsWindow(.models) }.buttonStyle(.link)
                    .accessibilityIdentifier("onboarding-all-models")
            } else {
                Button("Choose a model") { app.openSettingsWindow(.models) }
            }
        }
    }

    private var unavailableReason: String {
        if case .unavailable(let reason) = app.chatStore.status { return reason }
        return ""
    }

    @ViewBuilder
    private func action(for model: CatalogModel) -> some View {
        switch settings.downloader.state(model) {
        case .installed:
            Button("Use it") { settings.select(LocalModelProvider.id(for: model)) }
                .accessibilityIdentifier("onboarding-use-model")
        case .downloading(let done):
            HStack(spacing: 8) {
                ProgressView(value: done).frame(width: 90)
                Text("\(Int(done * 100))%").font(.caption).monospacedDigit()
            }
        case .failed(let why):
            VStack(alignment: .trailing) {
                Button("Try again") { settings.downloader.download(model) }
                Text(why).font(.system(size: 11.5)).foregroundStyle(SK.risk)
            }
        default:
            Button("Download") { settings.downloader.download(model) }
                .accessibilityIdentifier("onboarding-download-model")
        }
    }
}
