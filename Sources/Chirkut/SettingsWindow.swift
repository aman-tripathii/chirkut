import Assistant
import AVFoundation
import CalendarKit
import AppKit
import NotchShell
import Observation
import ServiceManagement
import SwiftUI

/// Settings › General › Look: the window's own appearance. Every Settings colour has a Cream and a
/// Dark Ink value (SK), so the appearance alone switches them.
enum SettingsLook: String, CaseIterable {
    case cream, ink, mac
    nonisolated static let key = "settings.look"
    nonisolated static var current: SettingsLook { UserDefaults.standard.string(forKey: key).flatMap(SettingsLook.init) ?? .cream }
    var title: String {
        switch self {
        case .cream: "Cream"
        case .ink: "Dark Ink"
        case .mac: "Same as Mac"
        }
    }
    /// nil follows the Mac's own light or dark setting.
    nonisolated var appearance: NSAppearance? {
        switch self {
        case .cream: NSAppearance(named: .aqua)
        case .ink: NSAppearance(named: .darkAqua)
        case .mac: nil
        }
    }
}

/// The full Settings window: everything set once (keys, models, which tabs to show). The notch's
/// Settings tab keeps only the switches flipped on the go. Drawn with SettingsKit (the approved
/// cream design, 2026-12-09).
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    enum Pane: String, CaseIterable, Identifiable {
        case general, shortcuts, notch, chirkut, listening, assistant, you, models, jobs, agents, calendar, tools, about
        // Reached from another page or from the app, not listed in the sidebar.
        case welcome, prompter, recap
        var id: String { rawValue }

        /// The Mac app, how Chirkut looks and hears, how it thinks and works, what it works with.
        static let sidebar: [[Pane]] = [[.general, .shortcuts], [.notch, .chirkut, .listening], [.assistant, .you, .models, .jobs],
                                        [.agents, .calendar, .tools], [.about]]

        /// The sidebar row lit while this page shows.
        var listed: Pane {
            switch self {
            case .prompter, .recap: .tools
            case .welcome: .general
            default: self
            }
        }

        var title: String {
            switch self {
            case .welcome: "Set up"
            case .general: "General"
            case .notch: "Notch"
            case .chirkut: "Chirkut"
            case .listening: "Listening"
            case .shortcuts: "Shortcuts"
            case .assistant: "Assistant"
            case .you: "You"
            case .models: "Models"
            case .jobs: "Jobs"
            case .agents: "Coding agents"
            case .calendar: "Calendar"
            case .tools: "Tools"
            case .prompter: "Prompter"
            case .recap: "Weekly recap"
            case .about: "About"
            }
        }

        var symbol: String {
            switch self {
            case .welcome: "hand.wave"
            case .general: "gearshape"
            case .notch: "macbook"
            case .chirkut: "face.smiling"
            case .listening: "mic"
            case .shortcuts: "command"
            case .assistant: "brain"
            case .you: "person"
            case .models: "cpu"
            case .jobs: "clock"
            case .agents: "terminal"
            case .calendar: "calendar"
            case .tools: "wrench.and.screwdriver"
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
            let size = SettingsWindowSize.ideal
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false
            )
            window.title = "Chirkut Settings"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.appearance = SettingsLook.current.appearance
            window.backgroundColor = NSColor(SK.page)
            window.contentViewController = NSHostingController(rootView: SettingsWindowView(app: app, navigation: navigation))
            window.minSize = SettingsWindowSize.minimum
            window.isReleasedWhenClosed = false
            window.delegate = self
            // Restores the frame the user left, if any; placed below.
            let restored = window.setFrameUsingName(Self.frameName)
            window.setFrameAutosaveName(Self.frameName)
            place(window, saved: restored ? window.frame : nil)
            self.window = window
        } else if let window, !(window.isVisible) {
            // Reopened, maybe on another screen than last time.
            place(window, saved: window.frame)
        }
        // A normal app while the window is open: Dock icon and ⌘-Tab, like any other Mac app.
        NSApp.setActivationPolicy(.regular)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private static let frameName = "ChirkutSettings2"

    /// On the screen it was left on; if that screen is gone or it is new, on the screen with the
    /// notch (else the main screen). Sized from that screen's usable area.
    private func place(_ window: NSWindow, saved: CGRect?) {
        let home = saved.flatMap { frame in NSScreen.screens.first { $0.visibleFrame.intersects(frame) } }
        let screen = home ?? NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        window.setFrame(SettingsWindowSize.frame(in: visible, saved: home == nil ? nil : saved), display: false)
    }

    func close() { window?.close() }

    /// The Look changed: repaint the open window.
    func applyLook() { window?.appearance = SettingsLook.current.appearance }

    func windowWillClose(_ notification: Notification) {
        // Back to a menu-bar app once the window is gone, unless Show in Dock is on.
        NSApp.setActivationPolicy(UserDefaults.standard.bool(forKey: DockPresence.key) ? .regular : .accessory)
    }
}

private struct SettingsWindowView: View {
    let app: AppDelegate
    let navigation: SettingsWindowController.Navigation
    /// "open", "closed", or empty: follow the window's width.
    @AppStorage("settings.sidebar") private var sidebarChoice = ""
    /// With no choice made, the sidebar folds to its rail below this width.
    private static let railBelow: CGFloat = 760

    var body: some View {
        GeometryReader { proxy in
            let rail = sidebarChoice == "closed" || (sidebarChoice.isEmpty && proxy.size.width < Self.railBelow)
            HStack(spacing: 0) {
                SKSidebar(
                    groups: SettingsWindowController.Pane.sidebar,
                    selection: Binding(get: { navigation.pane.listed }, set: { navigation.pane = $0 }),
                    title: \.title, symbol: \.symbol, id: \.rawValue,
                    collapsed: rail,
                    toggle: { withAnimation(.snappy(duration: 0.25)) { sidebarChoice = rail ? "open" : "closed" } }
                )
                Rectangle().fill(SK.line).frame(width: 1)
                page
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .id(navigation.pane)
            }
        }
        .frame(minWidth: SettingsWindowSize.minimum.width, minHeight: SettingsWindowSize.minimum.height)
        .ignoresSafeArea()
        .tint(SK.brown)
    }

    @ViewBuilder
    private var page: some View {
        switch navigation.pane {
        case .welcome:
            SKPage(title: "Set up Chirkut", subtitle: "The essentials, in order. Two minutes, once.") {
                SKBack(to: .general, navigation: navigation)
                OnboardingView(app: app)
            }
        case .general: GeneralPage(app: app)
        case .notch: NotchPage(app: app)
        case .chirkut: ChirkutPage(app: app)
        case .listening: ListeningPage(app: app)
        case .shortcuts: ShortcutsPage(app: app)
        case .assistant: AssistantPage(app: app)
        case .you: YouPage(app: app)
        case .models: ModelsPage(settings: app.providers)
        case .jobs: JobsPage(list: app.scheduleList, settings: app.providers)
        case .agents: AgentsPage(app: app)
        case .calendar: CalendarPage(store: app.calendar)
        // The recap lives on Tools: the menu's "Weekly recap" and the Monday notification open it there.
        case .tools, .recap: ToolsPage(navigation: navigation, recap: app.recap, clips: app.clips, takeBack: app.takeBack)
        case .prompter:
            SKPage(title: "Prompter", subtitle: "Your scripts, scrolled under the notch while you talk.") {
                SKBack(to: .tools, navigation: navigation)
                SKLegacy { PrompterPane(store: app.prompterStore) }
            }
        case .about: AboutPage(app: app)
        }
    }
}

/// A pane not yet redrawn, set in a card so it sits on the page. Ported one by one.
private struct SKLegacy<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 14) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 13).fill(SK.card))
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(SK.line))
    }
}

private struct SKBack: View {
    let to: SettingsWindowController.Pane
    let navigation: SettingsWindowController.Navigation
    var body: some View {
        Button { navigation.pane = to } label: {
            HStack(spacing: 5) { SKGlyph("chevron.left", size: 12); Text(to.title) }.font(.system(size: 12.5, weight: .medium))
        }
        .buttonStyle(.skOutline)
        .accessibilityIdentifier("settings-back")
    }
}

/// A switch kept in UserDefaults.
private func defaultsSwitch(_ key: String, id: String, onChange: @escaping () -> Void = {}) -> SKSwitch {
    SKSwitch(isOn: Binding(
        get: { UserDefaults.standard.bool(forKey: key) },
        set: { UserDefaults.standard.set($0, forKey: key); onChange() }
    ), id: id)
}

// MARK: - General

struct GeneralPage: View {
    let app: AppDelegate

    var body: some View {
        // Re-read every 2 s: macOS does not announce a permission or login item changing.
        TimelineView(.periodic(from: .now, by: 2)) { _ in
            SKPage(title: "General", subtitle: "When Chirkut starts, how it sounds and what it may use.",
                   pill: ready ? SKPill(text: "All systems ready") : SKPill(text: "A permission is missing", kind: .wait),
                   tip: "Quiet hours stop sounds and banners, and the notch stays closed.") {
                SKCard(title: "Startup") {
                    SKLine(label: "Look", info: "The Settings window in cream paper, in Dark Ink, or following your Mac\u{2019}s light and dark setting. The notch keeps its own look, in Notch.") {
                        SKSegmented(selection: Binding(get: { SettingsLook.current }, set: {
                            UserDefaults.standard.set($0.rawValue, forKey: SettingsLook.key)
                            app.applySettingsLook()
                        }), options: SettingsLook.allCases.map { ($0, $0.title) })
                        .accessibilityIdentifier("settings-look")
                    }
                    login
                    SKLine(label: "Set up Chirkut", info: "The first steps again: microphone, voice, brain, permissions and your name.") {
                        Button("Open") { app.openSettingsWindow(.welcome) }.buttonStyle(.skOutline).accessibilityIdentifier("general-set-up")
                    }
                    SKLine(label: "Sounds") { defaultsSwitch(AttentionPresenter.soundsKey, id: "toggle-sounds") }
                    SKLine(label: "Show in Dock", info: "Keeps Chirkut in the Dock and in \u{2318}-Tab, like other apps. Click its Dock icon to open Settings; right-click it for quiet and listening. Off, Chirkut lives in the menu bar and the notch.") {
                        defaultsSwitch(DockPresence.key, id: "toggle-show-in-dock") { app.applyDockPresence(settingsOpen: true) }
                    }
                    SKLine(label: "Calmer on battery",
                           sub: app.notch.state.calm ? "On battery now: calmer." : nil,
                           info: "On battery or in Low Power Mode, Chirkut does less: listening stops after 3 quiet minutes (or your shorter choice), \u{201C}Follow the real beat\u{201D} pauses so nothing records system audio (the level meter keeps moving to the song\u{2019}s own rhythm), and the character moves at half speed. Plugged in, everything is back as you chose.") {
                        defaultsSwitch(BatteryCalm.key, id: "toggle-calm-on-battery") { app.applyCalm() }
                    }
                }
                QuietCard(quiet: app.quiet, onToggle: { app.toggleQuiet() })
                SKCard(title: "Permissions") {
                    AccessibilityLine()
                    ScreenRecordingLine()
                    SKLine(label: "Microphone", info: "For \u{201C}Hey Chirkut\u{201D} and talking to Chirkut. Heard on this Mac only.") {
                        switch AVCaptureDevice.authorizationStatus(for: .audio) {
                        case .authorized: SKStatus(text: "Allowed")
                        case .notDetermined:
                            Button("Allow") { AVCaptureDevice.requestAccess(for: .audio) { _ in } }.buttonStyle(.skDark)
                        default:
                            Button("Open Privacy Settings") { Self.openPrivacy("Privacy_Microphone") }.buttonStyle(.skOutline)
                        }
                    }
                }
            }
        }
    }

    private var ready: Bool {
        AccessibilityAccess.isGranted && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    @ViewBuilder private var login: some View {
        let status = SMAppService.mainApp.status
        SKLine(label: "Open Chirkut at login",
               sub: Bundle.main.bundleURL.pathExtension != "app" ? "Only the packaged app can open at login." : nil) {
            if status == .requiresApproval {
                Button("Approve in Login Items") { SMAppService.openSystemSettingsLoginItems() }.buttonStyle(.skOutline)
            }
            SKSwitch(isOn: Binding(get: { status == .enabled || status == .requiresApproval },
                                   set: { LaunchAtLogin.set($0) }), id: "launch-at-login")
        }
    }

    static func openPrivacy(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") { NSWorkspace.shared.open(url) }
    }
}

private struct QuietCard: View {
    let quiet: QuietMode
    let onToggle: () -> Void

    var body: some View {
        SKCard(title: "Quiet hours") {
            SKLine(label: status, info: "No sounds, no message banners, and the notch does not open by itself. The closed notch still shows when an agent needs you. Shortcut: ⌃⌥Q.") {
                Button(quiet.isQuietNow ? "End quiet" : "Quiet for 1 hour", action: onToggle)
                    .buttonStyle(.skOutline).accessibilityIdentifier("quiet-toggle")
            }
            SKLine(label: "Every day") {
                HStack(spacing: 6) {
                    DatePicker("", selection: quiet.time(\.from), displayedComponents: .hourAndMinute).accessibilityIdentifier("quiet-from")
                    Text("to").font(.system(size: 12.5)).foregroundStyle(SK.ink2)
                    DatePicker("", selection: quiet.time(\.to), displayedComponents: .hourAndMinute).accessibilityIdentifier("quiet-to")
                }
                .labelsHidden().fixedSize()
                .disabled(!quiet.hours.scheduled)
                .opacity(quiet.hours.scheduled ? 1 : 0.5)
                SKSwitch(isOn: Binding(get: { quiet.hours.scheduled }, set: {
                    quiet.hours.scheduled = $0
                    quiet.hours.skipUntil = nil
                }), id: "quiet-scheduled")
            }
            SKLine(label: "While my screen is shared",
                   sub: ScreenWatch.seesSharing ? nil : "This macOS only tells Chirkut about mirrored displays.",
                   info: "In a call that shows your screen, while something records it, or with the same picture on a second display: quiet starts by itself and ends a few seconds after. Chirkut only asks macOS whether the screen is being shown, never what is on it. End quiet brings everything back for that call.") {
                SKSwitch(isOn: Binding(get: { quiet.whileSharing }, set: { quiet.whileSharing = $0 }), id: "quiet-sharing")
            }
        }
    }

    private var status: String {
        guard quiet.isQuietNow else { return "Quiet now" }
        if quiet.isSharingQuietNow { return "Quiet now, your screen is shared" }
        if let until = quiet.hours.until, until > .now { return "Quiet until \(until.formatted(date: .omitted, time: .shortened))" }
        return "Quiet now, on schedule"
    }
}

// MARK: - Shortcuts

private struct ShortcutsPage: View {
    let app: AppDelegate
    @AppStorage(TalkKey.key) private var talkKey = FirstRun.talkKey
    @AppStorage(AppDelegate.shortcutsKey) private var enabled = false
    @State private var map = ShortcutMap.load()
    @State private var recording: ShortcutAction?
    @State private var problem: (action: ShortcutAction, text: String)?
    @State private var takenElsewhere: Set<ShortcutAction> = []

    var body: some View {
        SKPage(title: "Shortcuts", subtitle: "Keys that work from any app.",
               tip: "Click a shortcut, then press the new keys. Esc cancels. Delete turns it off.") {
            SKCard(title: "Keyboard") {
                SKLine(label: "Use keyboard shortcuts") {
                    SKSwitch(isOn: Binding(get: { enabled }, set: { enabled = $0; apply() }), id: "toggle-shortcuts")
                }
                SKLine(label: "Talk key", info: "Starts talking, like saying \u{201C}Hey Chirkut\u{201D}, and wakes Chirkut when it has stopped listening. Tap again to end. Typing with the key works as before. Needs Accessibility.") {
                    SKPopup(selection: $talkKey, options: TalkKey.Choice.allCases.map { ($0.rawValue, $0.label) })
                        .onChange(of: talkKey) { TalkKey.shared.refresh() }
                        .accessibilityIdentifier("settings-talk-key")
                }
            }
            SKCard(title: "Keys") {
                ForEach(ShortcutAction.allCases, id: \.self) { action in
                    SKLine(label: action.label, sub: note(for: action)) {
                        ShortcutRecorder(combo: map.combo(for: action), isRecording: recording == action,
                                         id: "shortcut-\(action.rawValue)") {
                            recording == action ? stopRecording() : startRecording(action)
                        } onKeys: { keys in
                            record(keys, for: action)
                        }
                        if !map.isStandard(action) {
                            Button { reset(action) } label: { SKGlyph("arrow.counterclockwise", size: 13) }
                                .buttonStyle(.skOutline).help("Back to \(action.standard.display)")
                                .accessibilityIdentifier("shortcut-reset-\(action.rawValue)")
                        }
                    }
                    .disabled(!enabled)
                }
                SKLine(label: "Pick an answer") { SKKeys(keys: "⌃⌥1 to 4") }.disabled(!enabled)
                if !map.isAllStandard {
                    HStack {
                        Spacer()
                        Button("Reset all") { map.resetAll(); save() }.buttonStyle(.skOutline)
                            .accessibilityIdentifier("shortcuts-reset-all")
                    }
                }
            }
            QuickPhrasesCard()
        }
        .onAppear { if enabled { takenElsewhere = app.applyShortcuts() } }
        .onDisappear { if recording != nil { stopRecording() } }
    }

    private func note(for action: ShortcutAction) -> String? {
        if let problem, problem.action == action { return problem.text }
        if recording == action { return "Press the new keys" }
        if takenElsewhere.contains(action) { return "Another app already uses these keys. Pick others." }
        if map.combo(for: action) == nil { return "Off" }
        return nil
    }

    private func startRecording(_ action: ShortcutAction) {
        problem = nil
        recording = action
        // Registered shortcuts would swallow the keys before the recorder sees them.
        app.pauseShortcuts()
    }

    private func stopRecording() {
        recording = nil
        apply()
    }

    private func record(_ keys: ShortcutRecorder.Keys, for action: ShortcutAction) {
        switch keys {
        case .cancel: problem = nil
        case .clear: map.turnOff(action); problem = nil; save()
        case .combo(let combo):
            do {
                try map.set(combo, for: action)
                problem = nil
                save()
            } catch {
                problem = (action, Self.explain(error, combo))
            }
        }
        stopRecording()
    }

    private func reset(_ action: ShortcutAction) {
        map.reset(action)
        problem = nil
        save()
    }

    private func save() {
        map.save()
        apply()
    }

    private func apply() { takenElsewhere = app.applyShortcuts() }

    static func explain(_ refusal: ShortcutMap.Refusal, _ combo: HotKeyCombo) -> String {
        switch refusal {
        case .needsModifier: "\(combo.display) would fire while typing. Add Control, Option or Command."
        case .taken(let other): "\(combo.display) is already \u{201C}\(other.label)\u{201D}."
        case .answerKey: "\(combo.display) picks an answer. Pick other keys."
        }
    }
}

/// A shortcut's keys as a key cap. Click it and press new keys; the press is read only while it
/// is listening, inside the Settings window, and swallowed so it does nothing else.
private struct ShortcutRecorder: View {
    enum Keys { case combo(HotKeyCombo), cancel, clear }

    let combo: HotKeyCombo?
    let isRecording: Bool
    let id: String
    let onClick: () -> Void
    let onKeys: (Keys) -> Void
    @State private var monitor: Any?

    var body: some View {
        Button(action: onClick) {
            Text(isRecording ? "Type keys" : (combo?.display ?? "Off"))
                .font(.system(size: 12)).tracking(0.5)
                .foregroundStyle(isRecording ? SK.brown : (combo == nil ? SK.ink3 : SK.ink))
                .padding(.horizontal, 9).frame(minWidth: 64).frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill(isRecording ? SK.select : SK.field))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(isRecording ? SK.brown : SK.control))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).fixedSize()
        .accessibilityLabel(isRecording ? "Press the new keys" : (combo?.display ?? "Off"))
        .accessibilityIdentifier(id)
        .onChange(of: isRecording, initial: true) { _, on in on ? listen() : stop() }
        .onDisappear(perform: stop)
    }

    private func listen() {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let keys = Self.keys(from: event)
            DispatchQueue.main.async { onKeys(keys) }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    static func keys(from event: NSEvent) -> Keys {
        let flags = event.modifierFlags.intersection([.control, .option, .shift, .command])
        if flags.isEmpty, event.keyCode == 53 { return .cancel }
        if flags.isEmpty, event.keyCode == 51 || event.keyCode == 117 { return .clear }
        var mods: UInt32 = 0
        if flags.contains(.control) { mods |= HotKeyCombo.control }
        if flags.contains(.option) { mods |= HotKeyCombo.option }
        if flags.contains(.shift) { mods |= HotKeyCombo.shift }
        if flags.contains(.command) { mods |= HotKeyCombo.command }
        return .combo(HotKeyCombo(keyCode: UInt32(event.keyCode), modifiers: mods, label: label(for: event)))
    }

    /// The key's name, as the current keyboard layout prints it with no modifiers held.
    private static func label(for event: NSEvent) -> String {
        let named: [UInt16: String] = [
            49: "Space", 36: "Return", 76: "Enter", 48: "Tab", 51: "Delete", 117: "⌦", 53: "Esc",
            123: "←", 124: "→", 125: "↓", 126: "↑", 115: "Home", 119: "End", 116: "Page Up", 121: "Page Down",
            122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
            101: "F9", 109: "F10", 103: "F11", 111: "F12",
        ]
        if let name = named[event.keyCode] { return name }
        let plain = event.characters(byApplyingModifiers: []) ?? event.charactersIgnoringModifiers ?? "?"
        return plain.uppercased()
    }
}

// MARK: - Coding agents

private struct AgentsPage: View {
    let app: AppDelegate

    var body: some View {
        let all = [app.claudeCode, app.codex, app.cursor, app.copilot, app.kiro]
        let connected = all.filter(\.isConnected).count
        SKPage(title: "Coding agents", subtitle: "The agents Chirkut watches, and how it alerts you.",
               pill: SKPill(text: "\(connected) of \(all.count) connected", kind: connected > 0 ? .ok : .wait),
               tip: "When an agent needs you, the notch opens with Allow and Deny.") {
            agent(app.claudeCode, logo: .logo("claude"), line: "Asks you in the notch before risky steps.", file: "~/.claude/settings.json",
                  info: "Connecting adds Chirkut's hooks to ~/.claude/settings.json and keeps a backup. Disconnecting removes only Chirkut's entries.")
            agent(app.codex, logo: .logo("openai"), line: "Allow or Deny from the notch.", file: "~/.codex/hooks.json",
                  info: "Connecting adds Chirkut's hooks to ~/.codex/hooks.json and keeps a backup. Codex runs a new hook only after you trust it (Settings, Hooks in the Codex app, or /hooks in the terminal). There is no Always allow, and Codex's own prompt still works.")
            agent(app.cursor, logo: .logo("cursor"), line: "Shows its work and its finish in the notch.", file: "~/.cursor/hooks.json",
                  info: "Connecting adds Chirkut's entries to ~/.cursor/hooks.json and keeps a backup; your own hooks stay. Approvals stay in Cursor: its hooks cannot tell which commands Cursor would ask about. Cursor picks up hooks when its agent starts.")
            agent(app.copilot, logo: .logo("github-copilot"), line: "For Copilot CLI and VS Code's agent.", file: "~/.copilot/hooks/chirkut.json",
                  info: "Connecting writes Chirkut's own file (disconnecting deletes it). Approvals stay in Copilot: its hooks fire for every command, including ones it already allows. Start a new Copilot session after connecting.")
            agent(app.kiro, logo: .logo("kiro", onDark: true), line: "Allow or Deny from the notch.", file: "~/.kiro/hooks/chirkut.json",
                  info: "Connecting writes Chirkut's own file (disconnecting deletes it). Kiro CLI reads it for every session. Kiro IDE reads hooks per project, so copy the file into a project's .kiro/hooks folder to use it there. Kiro starts a new hook with its next session.")
            SKCard(title: "Agent alerts") {
                SKLine(label: "Answer questions in the notch") { defaultsSwitch(AppDelegate.answerQuestionsKey, id: "toggle-answer-questions") }
                SKLine(label: "Remind me after 2 and 5 minutes", info: "Unless you are already in that app.") { defaultsSwitch(AttentionPresenter.remindKey, id: "toggle-remind") }
            }
        }
    }

    private func agent(_ connection: AgentConnection, logo: SKTileKind, line: String, file: String, info: String) -> some View {
        let trust = connection.needsCodexTrust
        return VStack(alignment: .leading, spacing: 6) {
            SKItem(tile: logo, name: connection.agent.displayName,
                   description: trust ? "One step left: in Codex, open Settings, Hooks, User config, and click Trust all." : (connection.lastError ?? line),
                   meta: file) {
                switch connection.status {
                case .installed:
                    if trust {
                        SKStatus(text: "One step left", tone: .wait)
                        Button("Open Codex") { connection.openCodex() }.buttonStyle(.skDark).accessibilityIdentifier("open-codex")
                    } else {
                        SKStatus(text: "Connected")
                    }
                    SKMore {
                        Button("Disconnect") { connection.disconnect() }
                        Divider()
                        Text(info)
                    }
                case .partial:
                    SKStatus(text: "Needs an update", tone: .wait)
                    Button("Update") { connection.connect() }.buttonStyle(.skDark)
                case .notInstalled, .unreadable:
                    Button("Connect") { connection.connect() }.buttonStyle(.skDark)
                    SKInfo(text: info)
                }
            }
            .accessibilityIdentifier("settings-connection-\(connection.agent.rawValue)")
        }
    }
}

// MARK: - Calendar

private struct CalendarPage: View {
    let store: CalendarStore

    var body: some View {
        SKPage(title: "Calendar", subtitle: "Your meetings in the notch, with a Join button.",
               pill: store.access == .granted ? SKPill(text: "Calendar allowed") : SKPill(text: "Calendar not allowed", kind: .wait),
               tip: "Meetings with a Meet, Zoom, Teams, Webex or FaceTime link get a Join button.") {
            SKCard(title: "Reminders") {
                SKLine(label: "Open the notch before a meeting", info: "Shows the event with a Join button. All-day events never interrupt.") {
                    SKPopup(selection: Binding(
                        get: { UserDefaults.standard.integer(forKey: MeetingPresenter.leadKey) },
                        set: { UserDefaults.standard.set($0, forKey: MeetingPresenter.leadKey) }
                    ), options: MeetingReminder.leadChoices.map { ($0, $0 == 0 ? "Never" : "\($0) min before") })
                    .accessibilityIdentifier("calendar-reminder-lead")
                }
                if store.access != .granted {
                    SKLine(label: store.access == .denied ? "Calendar access is off" : "Chirkut cannot read your calendar yet") {
                        Button(store.access == .denied ? "Open Privacy Settings" : "Allow") {
                            store.access == .denied ? store.openPrivacySettings() : store.requestAccess()
                        }
                        .buttonStyle(.skDark).accessibilityIdentifier("calendar-pane-allow")
                    }
                }
            }
            SKItem(tile: .logo("google-calendar"), name: "Google Calendar",
                   description: store.hasGoogle ? "Synced by macOS. Chirkut never sees your password." : "Add your Google account; macOS keeps it in sync.",
                   meta: "Internet Accounts") {
                if store.hasGoogle { SKStatus(text: "Synced") }
                Button(store.hasGoogle ? "Manage accounts" : "Add account") { store.openInternetAccounts() }
                    .buttonStyle(store.hasGoogle ? .skOutline : .skDark)
                    .accessibilityIdentifier("calendar-pane-google")
            }
        }
    }
}

// MARK: - Tools

private struct ToolsPage: View {
    let navigation: SettingsWindowController.Navigation
    let recap: RecapStore
    let clips: ClipStore
    let takeBack: TakeBack

    var body: some View {
        SKPage(title: "Tools", subtitle: "Clipboard history, undo, the prompter and your weekly recap.", pill: SKPill(text: "Local & private", kind: .lock),
               tip: "The recap counts only numbers, never prompts or files.") {
            SKItem(tile: .symbol("text.line.first.and.arrowtriangle.forward"), name: "Prompter",
                   description: "Scrolls your script under the notch while you talk.") {
                Button("Open scripts") { navigation.pane = .prompter }.buttonStyle(.skOutline).accessibilityIdentifier("tools-prompter")
            }
            ClipSettings(store: clips)
            SKCard(title: "Undo") {
                SKLine(label: "Bring back closed apps and moved files",
                       info: "\(ShortcutMap.load().combo(for: .bringBack)?.display ?? "The Undo widget") reopens the app you closed, or puts back a file you moved, renamed or put in the Trash in Finder. Again for the one before. Only names and places are kept, in memory, for 24 hours. For a file in the Trash, macOS may ask once to let Chirkut control Finder. The Undo widget on Home lists them all.") {
                    SKSwitch(isOn: Binding(get: { takeBack.isOn }, set: { takeBack.setOn($0) }), id: "take-back-on")
                }
            }
            SKCard(title: "Weekly recap") {
                HStack(spacing: 9) {
                    SKInfo(text: "Counted on this Mac from your connected agents, and never sent anywhere. Only numbers are kept: no prompts, commands, files or project names. Time is when at least one agent was working. Approved and denied are answers you gave in the notch.")
                    SKSegmented(selection: Binding(get: { recap.showsLastWeek }, set: { recap.showsLastWeek = $0 }),
                                options: [(false, "This week"), (true, "Last week")])
                        .accessibilityIdentifier("recap-week")
                    Button(recap.copyLabel) { recap.copyImage() }
                        .buttonStyle(.skOutline).disabled(recap.week.isEmpty).opacity(recap.week.isEmpty ? 0.5 : 1)
                        .accessibilityIdentifier("recap-copy")
                }
            } content: {
                RecapCard(week: recap.week, title: recap.showsLastWeek ? "Last week" : "This week")
                    .frame(maxWidth: 520, alignment: .leading)
                    .padding(.vertical, 6)
            }
        }
    }
}

// MARK: - About

private struct AboutPage: View {
    let app: AppDelegate

    var body: some View {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "development build"
        let build = info?["CFBundleVersion"] as? String
        SKPage(title: "About", subtitle: "Chirkut \(version)\(build.map { ", build \($0)" } ?? "").",
               pill: SKPill(text: "Local & private", kind: .lock),
               tip: "Problem reports hold no names, files, songs, messages or keys.") {
            if ChirkutUpdater.shared.isConfigured {
                SKCard(title: "Updates") {
                    SKLine(label: "Check for updates", info: "Chirkut updates are signed. Chirkut checks the signature and the download before it installs anything.") {
                        Button("Check now") { ChirkutUpdater.shared.checkForUpdates() }
                            .buttonStyle(.skOutline).accessibilityIdentifier("about-check-updates")
                    }
                }
            }
            SKCard(title: "Help") {
                SKLine(label: "Copy a problem report", info: "Your Mac's model, screen sizes and Chirkut's settings. Send it with a screenshot to the person who shared Chirkut with you.") {
                    Button(app.diagnostics.label) { app.diagnostics.copy(app) }.buttonStyle(.skOutline).accessibilityIdentifier("about-copy-report")
                }
                SKLine(label: "Feedback for the developer", sub: app.feedback.lines.isEmpty ? "Say \u{201C}give this feedback to your developer\u{201D}" : "\(app.feedback.lines.count) \(app.feedback.lines.count == 1 ? "note" : "notes")",
                       info: "Chirkut writes your feedback down here. Nothing is sent.") {
                    if !app.feedback.lines.isEmpty {
                        SKMore { Button("Clear notes", role: .destructive) { app.feedback.clear() }.accessibilityIdentifier("settings-feedback-clear") }
                        Button("Copy feedback") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(app.feedback.lines.joined(separator: "\n"), forType: .string)
                        }
                        .buttonStyle(.skOutline).accessibilityIdentifier("settings-feedback-copy")
                    }
                }
                if let text = app.diagnostics.copied {
                    ScrollView {
                        Text(text).font(.system(size: 11, design: .monospaced)).foregroundStyle(SK.ink2)
                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                    }
                    .frame(height: 150)
                    .background(RoundedRectangle(cornerRadius: 8).fill(SK.page))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(SK.line))
                    .padding(.vertical, 6)
                    .accessibilityIdentifier("about-report-text")
                }
            }
            SKItem(tile: .logo("hugging-face"), name: "Models and voices",
                   description: "Downloaded from their makers and run on this Mac.",
                   meta: "Gemma, Qwen, Supertonic, Mithi, CAM++") { EmptyView() }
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
                        Label(AccessibilityAccess.level == .someApps ? "Some apps allowed" : "Allowed to use other apps", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Label("Not allowed to use other apps", systemImage: "exclamationmark.circle").foregroundStyle(.orange)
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

/// Screen Recording in Settings, Permissions: allowed, off, or taken back by macOS (with what to do).
/// "Allowed" only when Chirkut may use every app; macOS 27.3 can also allow chosen ones.
struct AccessibilityStatus: View {
    var body: some View {
        if AccessibilityAccess.level == .someApps { SKStatus(text: "Some apps", tone: .wait) } else { SKStatus(text: "Allowed") }
    }
}

private struct AccessibilityLine: View {
    var body: some View {
        // Re-read every 2 s: macOS does not announce the change.
        TimelineView(.periodic(from: .now, by: 2)) { _ in
            let level = AccessibilityAccess.level
            VStack(alignment: .leading, spacing: 4) {
                SKLine(label: "Use other apps", info: "Lets Chirkut press other apps\u{2019} buttons for you and read message banners. Nothing is stored or sent. In System Settings this is Privacy & Security, \(AccessibilityAccess.listName()).") {
                    HStack(spacing: 8) {
                        if level != .none { AccessibilityStatus() }
                        if level == .someApps {
                            Button("Choose apps") { AccessibilityAccess.openSettings() }.buttonStyle(.skOutline).accessibilityIdentifier("settings-accessibility-apps")
                        } else if level == .none {
                            Button("Allow") { AccessibilityAccess.request() }.buttonStyle(.skDark).accessibilityIdentifier("quick-accessibility")
                        }
                    }
                }
                if level == .none {
                    Text(AccessibilityAccess.howToAllow()).font(.system(size: 11.5)).foregroundStyle(SK.ink3).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

private struct ScreenRecordingLine: View {
    var body: some View {
        // Re-read every 2 s: macOS does not announce the change.
        TimelineView(.periodic(from: .now, by: 2)) { _ in
            let state = ScreenAccess.check()
            VStack(alignment: .leading, spacing: 4) {
                SKLine(label: "Screen Recording", info: "Lets Chirkut read a window\u{2019}s text when the app gives none to Accessibility, and see what changed after it acts. Captured on this Mac only; pictures are never saved or sent.") {
                    if state == .allowed { SKStatus(text: "Allowed") } else {
                        Button("Allow") { ScreenAccess.request() }.buttonStyle(.skDark).accessibilityIdentifier("settings-screen-recording")
                    }
                }
                if state == .lost || state == .refused, let problem = ScreenAccess.problem(state) {
                    Text(problem).font(.system(size: 11.5)).foregroundStyle(SK.wait).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
