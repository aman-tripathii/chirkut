import Assistant
import CalendarKit
import AppKit
import NotchShell
import Observation
import SwiftUI

/// The full Settings window: everything set once (keys, models, which tabs to show). The notch's
/// Settings tab keeps only the switches flipped on the go.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    enum Pane: String, CaseIterable, Identifiable {
        case welcome, general, agents, assistant, models, calendar, island, appearance, prompter, recap, about
        var id: String { rawValue }

        var title: String {
            switch self {
            case .welcome: "Get started"
            case .general: "General"
            case .agents: "Coding agents"
            case .assistant: "Assistant"
            case .models: "On-device models"
            case .calendar: "Calendar"
            case .island: "Island"
            case .appearance: "Appearance"
            case .prompter: "Prompter"
            case .recap: "Weekly recap"
            case .about: "About"
            }
        }

        var symbol: String {
            switch self {
            case .welcome: "hand.wave"
            case .general: "gearshape"
            case .agents: "sparkles"
            case .assistant: "key"
            case .models: "cpu"
            case .calendar: "calendar"
            case .island: "capsule.tophalf.filled"
            case .appearance: "paintbrush"
            case .prompter: "text.line.first.and.arrowtriangle.forward"
            case .recap: "chart.bar"
            case .about: "info.circle"
            }
        }
    }

    @Observable
    final class Navigation {
        var pane: Pane = .general
    }

    private weak var app: AppDelegate?
    private var window: NSWindow?
    private let navigation = Navigation()

    init(app: AppDelegate) {
        self.app = app
    }

    func show(_ pane: Pane? = nil) {
        guard let app else { return }
        if let pane { navigation.pane = pane }
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 760, height: 520),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false
            )
            window.title = "Chirkut Settings"
            window.contentViewController = NSHostingController(rootView: SettingsWindowView(app: app, navigation: navigation))
            window.setContentSize(NSSize(width: 760, height: 520))
            window.minSize = NSSize(width: 640, height: 420)
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            window.setFrameAutosaveName("ChirkutSettings")
            self.window = window
        }
        // A normal app while the window is open: Dock icon and ⌘-Tab, like any other Mac app.
        NSApp.setActivationPolicy(.regular)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func close() { window?.close() }

    func windowWillClose(_ notification: Notification) {
        // Back to a menu-bar app once the window is gone.
        NSApp.setActivationPolicy(.accessory)
    }
}

private struct SettingsWindowView: View {
    let app: AppDelegate
    let navigation: SettingsWindowController.Navigation

    var body: some View {
        NavigationSplitView {
            List(SettingsWindowController.Pane.allCases, selection: Binding(
                get: { Optional(navigation.pane) },
                set: { if let pane = $0 { navigation.pane = pane } }
            )) { pane in
                Label(pane.title, systemImage: pane.symbol)
                    .tag(pane)
                    .accessibilityIdentifier("settings-pane-\(pane.rawValue)")
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 190, max: 240)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(navigation.pane.title).font(.title2.weight(.semibold))
                    pane
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private var pane: some View {
        switch navigation.pane {
        case .welcome: OnboardingView(app: app)
        case .general: GeneralPane(app: app)
        case .agents: AgentsPane(app: app)
        case .assistant: ProvidersPane(settings: app.providers, voice: app.voiceSettings, hey: app.heyChirkut, browser: app.browserSettings, chat: app.chatStore, memory: app.memory, feedback: app.feedback)
        case .models: ModelsPane(settings: app.providers)
        case .calendar: CalendarPane(store: app.calendar)
        case .island: IslandPane(notch: app.notch)
        case .appearance: AppearancePane(settings: app.appearance, beat: app.beatMeter)
        case .prompter: PrompterPane(store: app.prompterStore)
        case .recap: RecapPane(store: app.recap)
        case .about: AboutPane(app: app)
        }
    }
}

/// Switches shared by the notch's Settings tab and the window's General pane.
struct QuickToggles: View {
    let app: AppDelegate

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            toggle("Sounds", key: AttentionPresenter.soundsKey, id: "toggle-sounds")
            toggle("Keyboard shortcuts (⌃⌥)", key: AppDelegate.shortcutsKey, id: "toggle-shortcuts") { app.applyShortcuts() }
            toggle("Answer questions in the notch", key: AppDelegate.answerQuestionsKey, id: "toggle-answer-questions")
            HStack(spacing: 10) {
                Text("When closed, show")
                Picker("", selection: app.appearance.binding(\.resting)) {
                    ForEach(IslandAppearance.Resting.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
                .controlSize(.small)
                .fixedSize()
                .accessibilityIdentifier("quick-resting")
            }
            .help("Auto shows agents when any run, otherwise music. Both puts agents left of the notch and music right.")
            if app.appearance.value.resting != .agents {
                HStack(spacing: 10) {
                    Toggle("Lyrics on the closed notch", isOn: app.appearance.binding(\.lyricsUnderNotch))
                        .accessibilityIdentifier("quick-lyrics")
                    LyricPlacePicker(settings: app.appearance)
                }
                Toggle("Lyrics in English letters", isOn: app.appearance.binding(\.romanizeLyrics))
                    .accessibilityIdentifier("quick-romanize")
                    .help("Hindi, Punjabi and other scripts in Latin letters, converted on this Mac")
            }
            HStack(spacing: 10) {
                Text("Message banners")
                Picker("", selection: Binding(get: { app.bannerMirror.filter }, set: { app.bannerMirror.filter = $0 })) {
                    ForEach(BannerFilter.allCases) { Text($0.shortTitle).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
                .controlSize(.small)
                .fixedSize()
                .accessibilityIdentifier("quick-banners")
            }
            .help("Shows WhatsApp, Messages and other notifications in the notch, with Open and Reply. Reads the banner's text through Accessibility; nothing is stored or sent.")
            // Re-read every 2 s: macOS does not announce the change when the switch is turned on.
            TimelineView(.periodic(from: .now, by: 2)) { _ in
                HStack(spacing: 8) {
                    if AccessibilityAccess.isGranted {
                        Label("Accessibility allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Label("Accessibility is off", systemImage: "exclamationmark.circle").foregroundStyle(.orange)
                        Button("Allow…") { AccessibilityAccess.request() }
                            .accessibilityIdentifier("quick-accessibility")
                    }
                }
                .help("Needed to use other apps' buttons for you and, later, to reply to messages from the notch")
            }
        }
    }

    private func toggle(_ title: String, key: String, id: String, onChange: @escaping () -> Void = {}) -> some View {
        Toggle(title, isOn: Binding(
            get: { UserDefaults.standard.bool(forKey: key) },
            set: { UserDefaults.standard.set($0, forKey: key); onChange() }
        ))
        .accessibilityIdentifier(id)
    }
}

/// One agent's connection: status and the one button that fits it.
struct AgentConnectionRow: View {
    let connection: AgentConnection

    var body: some View {
        HStack {
            Text(connection.statusText)
            Spacer()
            switch connection.status {
            case .installed:
                if connection.needsCodexTrust {
                    Button("Open Codex") { connection.openCodex() }
                        .accessibilityIdentifier("open-codex")
                }
                Button("Disconnect") { connection.disconnect() }
            case .partial:
                Button("Update") { connection.connect() }
            case .notInstalled, .unreadable:
                Button("Connect \(connection.agent.displayName)") { connection.connect() }
            }
        }
        .accessibilityIdentifier("settings-connection-\(connection.agent.rawValue)")
    }
}

private struct GeneralPane: View {
    let app: AppDelegate

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                LaunchAtLoginRow()
                Divider()
                QuickToggles(app: app)
                Toggle("Remind me when an agent keeps waiting", isOn: Binding(
                    get: { UserDefaults.standard.bool(forKey: AttentionPresenter.remindKey) },
                    set: { UserDefaults.standard.set($0, forKey: AttentionPresenter.remindKey) }
                ))
                .help("After 2 minutes and again after 5, unless you are already in that app")
                .accessibilityIdentifier("toggle-remind")
                Text("Shortcuts: ⌃⌥A waiting card · ⌃⌥T terminal · ⌃⌥Space open or close · ⌃⌥C type in Chat · hold ⌃⌥V to talk · ⌃⌥S stop talking · ⌃⌥1 to 4 pick an answer · ⌃⌥Return main button · ⌃⌥M mute · ⌃⌥Q quiet")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        QuietSection(quiet: app.quiet, onToggle: { app.toggleQuiet() })
    }
}

private struct AgentsPane: View {
    let app: AppDelegate

    var body: some View {
        agentBox(app.claudeCode,
                 note: "Connecting adds Chirkut's hooks to ~/.claude/settings.json and keeps a backup. Disconnecting removes only Chirkut's entries.")
        agentBox(app.codex,
                 note: "Connecting adds Chirkut's hooks to ~/.codex/hooks.json and keeps a backup. Codex runs a new hook only after you trust it (Settings, Hooks in the Codex app, or /hooks in the terminal). Codex takes Allow or Deny from the notch; there is no Always allow, and its own prompt still works.")
        agentBox(app.kiro,
                 note: "Connecting writes Chirkut's own file, ~/.kiro/hooks/chirkut.json (disconnecting deletes it). Kiro CLI reads it for every session; Kiro IDE reads hooks per project, so copy the file into a project's .kiro/hooks folder to use it there. When Kiro would ask your permission, the notch asks instead: Allow or Deny. Kiro starts a new hook with its next session.")
        agentBox(app.cursor,
                 note: "Connecting adds Chirkut's entries to ~/.cursor/hooks.json and keeps a backup; your own hooks stay. The notch shows Cursor agent sessions, when they work and when they finish. Approvals stay in Cursor: its hooks cannot tell which commands Cursor would ask about. Cursor picks up hooks when its agent starts.")
        agentBox(app.copilot,
                 note: "For Copilot CLI and VS Code's Copilot agent. Connecting writes Chirkut's own file, ~/.copilot/hooks/chirkut.json (disconnecting deletes it). The notch shows Copilot sessions, when they work and when they finish. Approvals stay in Copilot: its hooks fire for every command, including ones it already allows. Start a new Copilot session after connecting.")
    }

    private func agentBox(_ connection: AgentConnection, note: String) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Text(connection.agent.displayName).font(.headline)
                AgentConnectionRow(connection: connection)
                if let error = connection.lastError {
                    Text(error).font(.caption).foregroundStyle(.orange)
                }
                if connection.needsCodexTrust {
                    Label("One more step: in Codex, open Settings, then Hooks, then User config, and click Trust all. Codex runs a hook only after you trust it. Chirkut checks every few seconds and turns this row to connected.",
                          systemImage: "exclamationmark.circle")
                        .font(.callout).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(note)
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct IslandPane: View {
    let notch: NotchController

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Text("Tabs in the island").font(.headline)
                ForEach(IslandTab.allCases) { tab in
                    Toggle(isOn: Binding(
                        get: { notch.state.visibleTabs.contains(tab) },
                        set: { notch.setTab(tab, visible: $0) }
                    )) {
                        Label(tab.title, systemImage: tab.symbol)
                    }
                    .disabled(!tab.canHide)
                    .accessibilityIdentifier("island-tab-\(tab.rawValue)")
                }
                Text("Agents and Settings always stay.").font(.caption).foregroundStyle(.secondary)
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct CalendarPane: View {
    let store: CalendarStore

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Before a meeting, open the island", selection: Binding(
                    get: { UserDefaults.standard.integer(forKey: MeetingPresenter.leadKey) },
                    set: { UserDefaults.standard.set($0, forKey: MeetingPresenter.leadKey) }
                )) {
                    ForEach(MeetingReminder.leadChoices, id: \.self) { minutes in
                        Text(minutes == 0 ? "Never" : "\(minutes) min before").tag(minutes)
                    }
                }
                .frame(maxWidth: 360)
                .accessibilityIdentifier("calendar-reminder-lead")
                Text("Shows the event with a Join button when it has a Meet, Zoom, Teams, Webex or FaceTime link. All-day events never interrupt.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if store.access != .granted {
                    HStack {
                        Text(store.access == .denied ? "Calendar access is off for Chirkut." : "Chirkut cannot read your calendar yet.")
                            .font(.caption).foregroundStyle(.orange)
                        Button(store.access == .denied ? "Open Privacy Settings" : "Allow Calendar access") {
                            store.access == .denied ? store.openPrivacySettings() : store.requestAccess()
                        }
                        .accessibilityIdentifier("calendar-pane-allow")
                    }
                }
                Divider()
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Google Calendar").font(.headline)
                        Text(store.hasGoogle ? "Your Google calendars show in the island."
                             : "Add your Google account in Internet Accounts; its calendars then show here, kept in sync by macOS. Chirkut never sees your password.")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button(store.hasGoogle ? "Manage accounts…" : "Add Google account…") { store.openInternetAccounts() }
                        .accessibilityIdentifier("calendar-pane-google")
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct AboutPane: View {
    let app: AppDelegate

    var body: some View {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development build"
        VStack(alignment: .leading, spacing: 6) {
            Text("Chirkut \(version)").font(.headline)
            Text("A notch companion for coding agents, music, your calendar and an assistant.")
                .foregroundStyle(.secondary)
        }
        DiagnosticsSection(app: app)
    }
}
