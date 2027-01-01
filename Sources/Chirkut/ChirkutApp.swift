import CalendarKit
import AgentBridge
import AppKit
import Assistant
import BrowserBridge
import MediaKit
import NotchShell
import os
import SwiftUI

@main
struct ChirkutApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            let claude = appDelegate.claudeCode
            Text(claude.statusText)
            if let error = claude.lastError {
                Text(error)
            }
            switch claude.status {
            case .installed:
                Button("Disconnect Claude Code") { claude.disconnect() }
                    .accessibilityIdentifier("menu-disconnect-claude-code")
            case .partial:
                Button("Update Claude Code connection") { claude.connect() }
                    .accessibilityIdentifier("menu-update-claude-code")
                Button("Disconnect Claude Code") { claude.disconnect() }
                    .accessibilityIdentifier("menu-disconnect-claude-code")
            case .notInstalled, .unreadable:
                Button("Connect Claude Code") { claude.connect() }
                    .accessibilityIdentifier("menu-connect-claude-code")
            }
            Divider()
            if appDelegate.heyChirkut.isAsleep {
                Button("Listen for \u{201C}Hey Chirkut\u{201D} again") { appDelegate.heyChirkut.wakeUp() }
                    .accessibilityIdentifier("menu-listen-again")
            }
            Button("Open Chat") { appDelegate.openTab(.chat) }
                .accessibilityIdentifier("menu-open-chat")
            Button("Weekly recap") { appDelegate.openSettingsWindow(.recap) }
                .accessibilityIdentifier("menu-recap")
            Button("Settings…") { appDelegate.openSettingsWindow() }
                .keyboardShortcut(",")
                .accessibilityIdentifier("menu-settings")
            Divider()
            Toggle("Answer questions in the notch", isOn: Binding(
                get: { UserDefaults.standard.bool(forKey: AppDelegate.answerQuestionsKey) },
                set: { UserDefaults.standard.set($0, forKey: AppDelegate.answerQuestionsKey) }
            ))
            .help("Off: Claude's questions and plans appear in your terminal or editor, and the notch only tells you one is waiting.")
            .accessibilityIdentifier("menu-answer-questions")
            Toggle("Keyboard shortcuts (⌃⌥)", isOn: Binding(
                get: { UserDefaults.standard.bool(forKey: AppDelegate.shortcutsKey) },
                set: { UserDefaults.standard.set($0, forKey: AppDelegate.shortcutsKey); appDelegate.applyShortcuts() }
            ))
            .help(ShortcutMap.load().active.map { "\($0.1.display) \($0.0.label.lowercased())" }.joined(separator: " · ") + " · ⌃⌥1-4 pick an answer")
            .accessibilityIdentifier("menu-shortcuts")
            Toggle("Sounds", isOn: Binding(
                get: { appDelegate.attention.soundsEnabled },
                set: { appDelegate.attention.soundsEnabled = $0 }
            ))
            .accessibilityIdentifier("menu-sounds")
            Button(appDelegate.quiet.isQuietNow
                   ? (appDelegate.quiet.hours.until.flatMap { $0 > .now ? "End quiet (on until \($0.formatted(date: .omitted, time: .shortened)))" : nil } ?? (appDelegate.quiet.isSharingQuietNow ? "End quiet (on while your screen is shared)" : "End quiet"))
                   : "Quiet for 1 hour") { appDelegate.toggleQuiet() }
                .accessibilityIdentifier("menu-quiet")
            Divider()
            Button("Quit Chirkut") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
                .accessibilityIdentifier("menu-quit")
        } label: {
            // The "!!" while any agent is waiting for an answer.
            Image(nsImage: ChirkutMark.image(alert: appDelegate.notch.state.items.contains { $0.status == .needsYou },
                                              asleep: appDelegate.heyChirkut.isAsleep || appDelegate.quiet.isQuietNow))
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    nonisolated private static let log = Logger(subsystem: "app.chirkut", category: "hooks")
    /// Off by default: Claude Code waits for a PreToolUse hook before showing a question or plan,
    /// so holding it in the notch hides it from the terminal. Permissions are unaffected: Claude
    /// Code shows its own dialog alongside the card.
    nonisolated static let answerQuestionsKey = "prompts.answerQuestionsInNotch"
    nonisolated static let shortcutsKey = "shortcuts.enabled"
    private let hotKeys = HotKeys()

    let notch = NotchController()
    let sessions = SessionStore()
    let quiet = QuietMode()
    let recap = RecapStore()
    let diagnostics = DiagnosticsCopier()
    lazy var beatMeter = BeatMeter(notch: notch)
    lazy var attention = AttentionPresenter(notch: notch)
    let providers = ProviderSettings()
    let calendar = CalendarStore()
    static let chatHistoryKey = "assistant.keepHistory"
    private(set) lazy var chatStore = ChatStore(
        provider: providers.makeProvider(),
        archive: ChatArchive(folder: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Chirkut/Chats")),
        keepsHistory: UserDefaults.standard.object(forKey: Self.chatHistoryKey) as? Bool ?? true
    )

    let approvals = ApprovalQueue()
    let claudeCode = AgentConnection(agent: .claude)
    let codex = AgentConnection(agent: .codex)
    let kiro = AgentConnection(agent: .kiro)
    let cursor = AgentConnection(agent: .cursor)
    let copilot = AgentConnection(agent: .copilot)
    private var pruneTask: Task<Void, Never>?
    private var registryTask: Task<Void, Never>?
    private let media = MediaController(system: SystemMediaStream.bundled())
    private var mediaTask: Task<Void, Never>?
    private var usageTask: Task<Void, Never>?
    private lazy var meetings = MeetingPresenter(calendar: calendar, notch: notch, attention: attention)
    private let power = PowerMonitor()
    private(set) lazy var bannerMirror = BannerMirror(notch: notch)
    private(set) lazy var appearance = AppearanceSettings(notch: notch)
    private let systemStats = SystemStats()
    private let focusTimer = FocusTimer()
    private static let focusBanner = "focus-", focusMoreAction = "focus-more"
    private let todos = TodoStore()
    let clips = ClipStore()
    /// Apps the user closed and files they moved, to bring back.
    let takeBack = TakeBack()
    private let shelf = ShelfDesk(shelf: Shelf(in: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Chirkut")))
    let weather = WeatherStore()
    private let homeEditor = HomeEditor()
    private let lyricsClient = LyricsClient(cacheFolder: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
        .appendingPathComponent("app.chirkut.Chirkut/lyrics"))
    private let audioDevices = AudioDeviceMonitor()
    private let soundOutputs = SoundOutputs()
    private let mediaKeys = MediaKeyWatch()
    private var volumeWatch = VolumeWatch()
    private var brightnessTask: Task<Void, Never>?
    private let headphones = Headphones()
    private(set) lazy var downloads = DownloadsWatcher(notch: notch)
    let prompterStore = PrompterStore()
    private let prompter = PrompterSession()
    private var lyricsKey: String?
    private lazy var shownRomanized = appearance.value.romanizeLyrics
    private var heldMusic = false
    /// Spotify and Music were turned down for a conversation (headphones).
    private var dimmedMusic = false
    /// Asked for during a conversation: starts when that is over, or it would be heard as the user.
    private var playerToStart: MediaPlayer?
    let feedback = FeedbackNotes()
    private(set) var nowPlaying: NowPlaying?
    /// Another player that also has something on.
    private var secondPlaying: NowPlaying?

    /// Every event updates the session list and clears approval cards the session has moved past.
    /// Permission requests wait for a click on the island's card; anything else (timeout, "use
    /// terminal", the session moving on) is "no decision", so the agent shows its own dialog.
    /// Only the event type is logged: never tool input, paths or prompts.
    private lazy var hookServer = HookServer { [sessions, approvals, recap, notch] envelope in
        AppDelegate.log.debug("hook event \(envelope.hookEventName, privacy: .public)")
        await MainActor.run {
            recap.record(envelope, wasWorking: sessions.tracker.sessions.values.contains { $0.state == .working })
            sessions.apply(envelope)
            if envelope.hookEventName == "UserPromptSubmit", let banner = recap.offer() { notch.showBanner(banner) }
            approvals.dismissResolved(by: envelope)
        }
        let isQuestionOrPlan = envelope.hookEventName == "PreToolUse"
            && ["AskUserQuestion", "ExitPlanMode"].contains(envelope.toolName ?? "")
        let asksUser = envelope.hookEventName == "PermissionRequest"
            || (isQuestionOrPlan && UserDefaults.standard.bool(forKey: AppDelegate.answerQuestionsKey))
        guard asksUser else { return nil }
        return await approvals.request(envelope)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu-bar only, unless Settings › General › Show in Dock is on.
        applyDockPresence()
        // A model server left behind by a crash is stopped before anything else.
        LlamaServer.stopOrphans()
        // Start Sparkle's background update schedule. Dormant until a release build has a real feed.
        _ = ChirkutUpdater.shared
        notch.isQuiet = { [quiet] in quiet.isQuiet }
        focusTimer.isQuiet = { [quiet] in quiet.isQuiet }
        quiet.onSharingQuiet = { [weak self] in self?.hush() }
        notch.start()
        claudeCode.refreshBinaryIfConnected()
        codex.refreshBinaryIfConnected()
        kiro.refreshBinaryIfConnected()
        cursor.refreshBinaryIfConnected()
        copilot.refreshBinaryIfConnected()

        sessions.onChange = { [notch, attention, sessions] items in
            let previous = notch.state.items
            notch.setItems(items)
            attention.update(from: previous, to: items) { id in
                AttentionPresenter.isFrontmost(sessions.origin(of: id))
            }
        }
        attention.isLookingAt = { [sessions] id in AttentionPresenter.isFrontmost(sessions.origin(of: id)) }
        sessions.onGaugesChange = { [notch] gauges in notch.setGauges(gauges) }
        sessions.publishGauges()
        notch.onToggleMute = { [notch, sessions] id in
            if let result = sessions.toggleMute(id) { notch.flash("\(result.name) \(result.muted ? "muted" : "unmuted")") }
        }
        notch.onItemTap = { [sessions] sessionID in
            TerminalController.focus(sessions.origin(of: sessionID))
        }
        notch.onReplySend = { [sessions, notch] sessionID, text in
            // Re-check at send time: a dialog may have opened since the field did.
            if sessions.tracker.sessions[sessionID]?.state.needsUser == true {
                return "The agent is waiting on a question or approval. Answer that first."
            }
            // The first reply to a terminal app makes macOS ask for Automation permission.
            notch.stepAside()
            switch TerminalController.reply(text, to: sessions.origin(of: sessionID)) {
            case .success: return nil
            case .failure(let error): return error.errorDescription
            }
        }
        sessions.onRecentProjectsChange = { [weak self] in self?.refreshLauncher() }
        notch.onLaunch = { [weak self] launch in self?.startSession(launch) }
        notch.onChooseFolder = { [weak self] in
            // Next main-loop turn, notch out of the way: a dialog opened straight from a SwiftUI
            // button can trip AppKit (boring.notch 7a76533), and must not sit behind the island.
            DispatchQueue.main.async { self?.chooseProjectFolder() }
        }
        refreshLauncher()
        notch.onItemStop = { [sessions, notch] sessionID in
            switch TerminalController.interrupt(sessions.origin(of: sessionID)) {
            case .success: notch.flash("Stopped")
            case .failure(let error): notch.flash(error.errorDescription ?? "Could not stop it")
            }
        }
        notch.onItemCompact = { [sessions, notch] sessionID in
            notch.stepAside()
            switch TerminalController.reply("/compact", to: sessions.origin(of: sessionID)) {
            case .success: break
            case .failure(let error): notch.flash(error.errorDescription ?? "Could not compact it")
            }
        }
        approvals.onChange = { [weak self, notch, approvals] in
            self?.refreshPrompts()
            notch.setBulkAllow(ApprovalPresenter.bulkAllow(for: approvals.pending))
        }
        notch.onBulkAllow = { [approvals, sessions, recap] promptIDs in
            let ids = promptIDs.compactMap(UUID.init(uuidString:))
            let chosen = approvals.pending.filter { ids.contains($0.id) }
            let sessionIDs = chosen.map(\.envelope.sessionID)
            let allowed = approvals.allowAll(ids)
            // Every use is logged (roadmap): count and tool names; commands stay private.
            let tools = chosen.compactMap(\.envelope.toolName).joined(separator: ",")
            let commands = chosen.compactMap(\.envelope.summary).joined(separator: " | ")
            Self.log.notice("allow all: \(allowed.count, privacy: .public) allowed (\(tools, privacy: .public)): \(commands, privacy: .private)")
            recap.recordAnswer(allowed: true, count: allowed.count)
            for sessionID in sessionIDs { sessions.markApprovalAnswered(sessionID: sessionID) }
        }
        approvals.onSettledElsewhere = { [notch, sessions] sessionID in
            let app = AttentionPresenter.app(for: sessions.origin(of: sessionID))?.localizedName
            notch.flash(app.map { "Answered in \($0)" } ?? "Answered in the terminal")
        }
        notch.onOpenFile = { path in
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
        }
        notch.onPromptAction = { [weak self, approvals, sessions] promptID, actionID, selections, custom in
            if promptID == Self.sampleCardID {
                self?.answerSample(actionID)
                return
            }
            if promptID.hasPrefix(AssistantApprovals.prefix) {
                self?.assistantApprovals.resolve(promptID, allow: actionID == "allow")
                return
            }
            if promptID.hasPrefix(JobCards.prefix) {
                self?.answerJob(promptID, actionID)
                return
            }
            if promptID.hasPrefix(ScheduledNotices.prefix) {
                self?.scheduledNotices.dismiss(promptID)
                return
            }
            guard let id = UUID(uuidString: promptID),
                  let pending = approvals.pending.first(where: { $0.id == id }),
                  case .decide(let decision) = ApprovalPresenter.resolution(
                      for: actionID, selections: selections, custom: custom, pending: pending
                  )
            else { return }
            approvals.resolve(id, with: decision)
            if let decision {
                sessions.markApprovalAnswered(sessionID: pending.envelope.sessionID)
                self?.recap.recordAnswer(allowed: decision.allows)
            }
        }
        // Every 2 s, Claude Code's own session registry: titles from /rename, and a card is
        // released the moment its session stops waiting (answered in the terminal).
        registryTask = Task { [sessions, approvals] in
            var watch = RegistryWatch()
            while !Task.isCancelled {
                let entries = ClaudeSessionRegistry.read()
                sessions.applyRegistry(entries)
                for sessionID in watch.update(entries) { approvals.dismissAll(sessionID: sessionID) }
                try? await Task.sleep(for: .seconds(2))
            }
        }

        // Every 10 s: cheap (one kill(pid, 0) per session) and makes a closed terminal's session
        // disappear quickly.
        pruneTask = Task { [sessions, codex] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                sessions.prune()
                // Two small file reads: notices the moment the user trusts the hooks in Codex.
                if codex.isConnected { codex.refresh() }
            }
        }
        codex.onRefresh = { [weak self] in self?.codexTrustChanged() }
        codex.refresh()
        // Plan usage when no terminal sends a status line (VS Code sessions): ask Claude directly,
        // at most every 5 minutes, only when the gauges are older than 4 minutes. No tokens used.
        // Only once Claude Code is connected here: it is a call to Anthropic, and a friend who has
        // Claude Code but never connected it should not find Chirkut running it.
        usageTask = Task { [sessions, claudeCode] in
            try? await Task.sleep(for: .seconds(3))
            while !Task.isCancelled {
                if !Demo.isOn, claudeCode.isConnected, sessions.usageIsStale(olderThan: 240), let claude = ClaudeUsage.findExecutable() {
                    let reading = await Task.detached(priority: .utility) { ClaudeUsage.fetch(executable: claude) }.value
                    if let reading { sessions.applyUsage(reading) }
                }
                try? await Task.sleep(for: .seconds(300))
            }
        }
        // The Get started pane opens by itself only on the very first launch, however that
        // window is closed. Afterwards it is in the Settings sidebar.
        if !UserDefaults.standard.bool(forKey: OnboardingView.shownKey)
            && !UserDefaults.standard.bool(forKey: OnboardingView.completedKey) {
            UserDefaults.standard.set(true, forKey: OnboardingView.shownKey)
            openSettingsWindow(.welcome)
        }

        notch.onMediaAction = { [weak self] action in self?.handleMedia(action) }
        notch.onSeek = { [weak self] seconds in
            guard let self, let track = self.nowPlaying else { return }
            self.media.seek(to: seconds, in: track)
            // Show it at once; the player needs a moment before it reports the new position.
            self.nowPlaying = track.moved(to: seconds)
            self.mediaReadAt = Date()
            self.publishMedia()
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1))
                self?.refreshMedia()
            }
        }
        notch.onToggleSetting = { [weak self] setting in self?.appearance.value[keyPath: setting].toggle() }
        // Everything lives in the island (docs/ISLAND-V2.md): chat and settings are tabs.
        notch.setTabContent(.chat, AnyView(ChatView(store: chatStore, providers: providers, inIsland: true,
                                                     onVoice: { [weak self] in self?.toggleVoice() },
                                                     onChooseBrain: { [weak self] in self?.openSettingsWindow(.models) })))
        // Asking a cloud model whether it is ready reads the Keychain, so not on every frame.
        var ready = true, asked: (id: String, at: Date)?
        notch.state.chatRoom = { [chatStore] in
            let extra = chatStore.selection != nil || !chatStore.files.isEmpty
            guard chatStore.messages.isEmpty, chatStore.errorText == nil else { return (.talking, extra) }
            let provider = chatStore.provider
            if asked?.id != provider.displayName || asked!.at.timeIntervalSinceNow < -2 {
                ready = provider.status().isReady
                asked = (provider.displayName, Date())
            }
            return (ready ? .empty : .setup, extra)
        }
        notch.setTabContent(.settings, AnyView(IslandSettingsView(app: self)))
        notch.setTabContent(.calendar, AnyView(CalendarTab(store: calendar)))
        notch.setTabContent(.clipboard, AnyView(ClipsTab(
            store: clips,
            onPaste: { [weak self] clip in self?.paste(clip) },
            onTyping: { [notch] typing in if !typing { notch.releaseKeyboard() } }
        )))
        notch.setTabContent(.shelf, AnyView(ShelfTab(
            notch: notch, desk: shelf, log: undoLog,
            cloud: { [chatStore] in chatStore.provider.isOnDevice ? nil : chatStore.provider.displayName },
            onAsk: { [weak self] question in self?.askAboutShelf(question) },
            onTyping: { [notch] typing in if !typing { notch.releaseKeyboard() } }
        )))
        chatStore.shelf = { [shelf] in shelf.shelf.refresh(); return shelf.shelf.urls.map(ShelfFile.init) }
        notch.onFiles = { [shelf] board in
            shelf.say(nil)
            return ShelfDrop.take(board, onto: shelf.shelf) { shelf.say("One of them did not arrive") }
        }
        notch.setTabContent(.home, AnyView(HomeTab(
            notch: notch, stats: systemStats, timer: focusTimer, todos: todos, weather: weather, headphones: headphones,
            takeBack: takeBack, onTakeBack: { [weak self] id in self?.bringBack(id) },
            appearance: appearance, editor: homeEditor,
            onMedia: { [weak self] action in self?.handleMedia(action) },
            onTyping: { [notch] typing in if !typing { notch.releaseKeyboard() } }
        )))
        prompter.onHold = { [notch] hold in notch.setHoldOpen(hold) }
        notch.setTabContent(.prompter, AnyView(PrompterTab(
            store: prompterStore, session: prompter,
            onEditScripts: { [weak self] in self?.openSettingsWindow(.prompter) }
        )))
        focusTimer.onFinish = { [notch] finished in
            notch.showBanner(IslandBanner(
                id: Self.focusBanner + finished.rawValue, symbol: "timer",
                title: finished == .focus ? "Focus done" : "Break over",
                subtitle: finished == .focus ? "Time for a break." : "Back to it.",
                tint: .done, actions: [.init(id: Self.focusMoreAction, label: "\(FocusTimer.extra) more min")], until: Date().addingTimeInterval(12)
            ), peek: .seconds(6))
        }
        notch.onBannerAction = { [weak self] bannerID, actionID in
            guard let self, !self.meetings.handle(bannerID: bannerID, actionID: actionID),
                  !self.bannerMirror.handle(bannerID: bannerID, actionID: actionID) else { return }
            if bannerID.hasPrefix(Self.focusBanner) {
                if actionID == Self.focusMoreAction, let mode = FocusTimer.Mode(rawValue: String(bannerID.dropFirst(Self.focusBanner.count))) { self.focusTimer.goOn(with: mode) }
                return
            }
            if bannerID == RecapStore.banner {
                if actionID == RecapStore.showAction { self.recap.showsLastWeek = true; self.openSettingsWindow(.recap) }
                return
            }
            if bannerID == Self.scheduledRunBanner {
                if actionID == Self.stopAction { self.scheduledRun?.cancel() }
                return
            }
            if bannerID == Self.microphoneBanner {
                if actionID == Self.openMicrophoneAction { GeneralPage.openPrivacy("Privacy_Microphone") }
                return
            }
            if bannerID == Self.codexTrustBanner {
                if actionID == Self.openCodexAction { self.codex.openCodex() }
                return
            }
            guard let itemID = IslandBanner.finishedItemID(bannerID: bannerID) else { return }
            switch actionID {
            case IslandBanner.replyAction:
                self.notch.selectTab(.agents)
                self.notch.startReply(itemID: itemID)
            case IslandBanner.openAction:
                TerminalController.focus(self.sessions.origin(of: itemID))
            default:
                break
            }
        }
        appearance.onChange = { [weak self] value in
            guard let self else { return }
            if value.downloads && !self.downloads.isRunning { self.downloads.start() }
            if !value.downloads && self.downloads.isRunning { self.downloads.stop() }
            self.updateBeat()
            if value.romanizeLyrics != self.shownRomanized {
                self.shownRomanized = value.romanizeLyrics
                self.lyricsKey = nil // the answer is cached, so this only redraws
                self.refreshLyrics()
            }
        }
        systemStats.start() // graphs already full when Home opens; one cheap sample every 1.5 s
        meetings.start()
        bannerMirror.apply()
        power.onPluggedIn = { [notch] percent in notch.showActivity(.charging(percent: percent)) }
        power.onChange = { [weak self] _ in self?.applyCalm() }
        power.start()
        UserDefaults.standard.register(defaults: [BatteryCalm.key: true])
        NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyCalm() }
        }
        applyCalm()
        audioDevices.onConnected = { [weak self] name in
            guard let self else { return }
            Task { await self.headphones.refresh() }
            guard self.appearance.value.deviceBanners else { return }
            self.showConnected(name, for: 6, peek: .seconds(4))
        }
        if !Demo.isOn { takeBack.start() }
        audioDevices.start()
        soundOutputs.onChange = { [weak self] in
            guard let self else { return }
            self.publishSound()
            if let level = self.volumeWatch.take(device: self.soundOutputs.current, level: self.soundOutputs.volume) { self.showLevel(.volume(level)) }
        }
        soundOutputs.start()
        mediaKeys.onKey = { [weak self] key in self?.pressed(key) }
        mediaKeys.start()
        headphones.onChosen = { [weak self] name in self?.playSound(on: name) }
        notch.onSound = { [weak self] order in
            switch order {
            case .volume(let level): self?.soundOutputs.volume = level
            case .output(let id): self?.soundOutputs.select(id)
            }
        }
        notch.onSecondMediaAction = { [weak self] action in
            guard let self, let track = self.secondPlaying else { return }
            self.sendMedia(action == .next ? .next : .playPause, for: track)
        }
        if appearance.value.downloads { downloads.start() }
        UserDefaults.standard.register(defaults: [Self.shortcutsKey: true])
        applyShortcuts()
        TargetApp.start()
        // The person's own mouse and keyboard outrank Chirkut's (Phase 2): untagged input stops its acting.
        InputArbiter.shared.start()
        InputArbiter.shared.onYield = { [weak self] why in self?.heyChirkut.log("yield: " + why) }
        // Before each action in an app: where, for a moment, with Stop (Phase 3).
        ActionStage.show = { [weak self] target, label in
            guard let self else { return true }
            var stopped = false
            // With pointing on, the character goes to the target first (at most 2.5 s), so you see where before it acts.
            let top = NSScreen.screens.first?.frame.maxY ?? 0
            let place = CGRect(x: target.minX, y: top - target.maxY, width: target.width, height: target.height)
            let wanted = self.appearance.value.creaturePoints && self.notch.characterIsOut
            self.agentOverlay.show(target: target, label: label, labelOnLeft: wanted, onStop: { stopped = true })
            let points = wanted && self.notch.characterPoint(at: place, avoid: self.agentOverlay.labelFrame)
            if points { for _ in 0..<50 where !stopped && !self.notch.characterIsPointing { try? await Task.sleep(for: .milliseconds(50)) } }
            for _ in 0..<7 where !stopped { try? await Task.sleep(for: .milliseconds(50)) }
            self.agentOverlay.hideNow()
            if stopped {
                self.heyChirkut.log("overlay: stopped before \(label)")
                if points { self.notch.characterClicked(worked: nil) }
            }
            return !stopped
        }
        // Every picture of a window that goes to a cloud model is said in the notch (VisionPrivacy).
        VisionPrivacy.onSend = { [weak self] app, destination in self?.notch.flash("Sent a picture of \(app) to \(destination)", for: .seconds(3)) }
        // After the action: a nod when the window changed, a shrug when nothing did.
        ActionStage.finished = { [weak self] worked in
            guard let self, self.notch.characterAim != nil else { return }
            self.notch.characterClicked(worked: worked)
        }
        // Escape twice, anywhere: stop the answer, the acting and the speech.
        stopKey.onStop = { [weak self] in
            guard let self, self.chatStore.isResponding || self.notch.characterIsSpeaking() else { return }
            self.heyChirkut.log("stop key: Escape twice")
            self.hushAnswer()
        }
        stopKey.start()
        // Development: `open dist/Chirkut.app --env CHIRKUT_OPEN_TAB=music` opens the island on a tab,
        // for screenshots without driving the pointer or the keyboard.
        if ProcessInfo.processInfo.environment["CHIRKUT_AX_PROBE"] == "1" {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(5))
                NotificationProbe.run()
            }
        }
        if ProcessInfo.processInfo.environment["CHIRKUT_MISPLACE"] == "1" {
            Task { [notch] in try? await Task.sleep(for: .seconds(6)); notch.misplace() }
        }
        if ProcessInfo.processInfo.environment["CHIRKUT_BEAT_DEMO"] == "1" { beatMeter.startDemo() }
        // Development: CHIRKUT_FAKE_SELECTION=<text> shows it as if ⌃⌥/ had read it, 6 s after launch.
        if let text = ProcessInfo.processInfo.environment["CHIRKUT_FAKE_SELECTION"], let selection = Selection(text: text, app: "Test") {
            Task { @MainActor [weak self] in try? await Task.sleep(for: .seconds(6)); self?.show(selection) }
        }
        if let name = ProcessInfo.processInfo.environment["CHIRKUT_OPEN_TAB"] {
            NotchController.ignoresHover = ProcessInfo.processInfo.environment["CHIRKUT_NO_HOVER"] == "1"
            NotchController.forceFloating = ProcessInfo.processInfo.environment["CHIRKUT_FLOATING"] == "1"
            Task { @MainActor [weak self] in
                // Demo: long enough for Home's graphs and the weather to fill in.
                try? await Task.sleep(for: .seconds(Demo.isOn ? 20 : 2))
                self?.showDevState(name)
            }
        }
        UserDefaults.standard.register(defaults: [WebTools.searchKey: true, WebTools.wikipediaKey: true])
        providers.tools = webTools() + ReadTools.all() + [CalendarTool(store: calendar)] + ActionTools.all(log: undoLog) + ShelfTools.all(shelf: shelf.shelf, log: undoLog) + JobTools.all() + [JobMemoryTool(memory: jobMemory), PastJobsTool(index: .standard)]
            + UITools.all(log: undoLog, vision: true) + [WeatherTool(store: weather), ScrollTool(), CharacterTool(notch: notch)]
            + [OwnStatusTool(status: { [weak self] in self?.ownStatus() ?? "" }), OwnSettingTool(set: { [weak self] name, value in try self?.setOwn(name, to: value) ?? "" }),
               MusicTool(control: { [weak self] order, player, song in self?.controlMusic(order, player: player, song: song) ?? "" }), ClipHistoryTool(history: { [clips] in clips.isOn ? clips.history : nil }, appName: ClipStore.appName), TakeBackTool(store: takeBack), BatteryTool(), FeedbackTool(notes: feedback)] + MemoryTools.all(memory)
            + BrowserTools.all(call: { [browserLink] method, params in try await browserLink.request(method, params: params) },
                               log: undoLog)
        // The user's MCP servers (mcp.json), if any: started now, their approved tools added when they answer.
        if ProcessInfo.processInfo.environment["CHIRKUT_TASK_SUITE"] == nil { Task { await self.reloadToolServers() } }
        // Development: CHIRKUT_TASK_SUITE=<report path> runs the Mac task suite (TaskSuiteRunner).
        if let path = ProcessInfo.processInfo.environment["CHIRKUT_TASK_SUITE"] {
            taskSuite = TaskSuiteRunner(app: self)
            taskSuite?.start(reportPath: path)
        }
        // Development: CHIRKUT_EYES_BENCH=<report path> times window capture and OCR on Suite Desk (EyesBench).
        if let path = ProcessInfo.processInfo.environment["CHIRKUT_EYES_BENCH"] {
            eyesBench = EyesBench()
            eyesBench?.start(reportPath: path)
        }
        // Development: CHIRKUT_STREAM_BENCH=<report path> measures the live screen stream (StreamBench).
        if let path = ProcessInfo.processInfo.environment["CHIRKUT_STREAM_BENCH"] {
            streamBench = StreamBench()
            streamBench?.start(reportPath: path)
        }
        // Development: CHIRKUT_YIELD_BENCH=<report path> checks that Chirkut stops when the person moves (YieldBench).
        if let path = ProcessInfo.processInfo.environment["CHIRKUT_YIELD_BENCH"] {
            yieldBench = YieldBench()
            yieldBench?.start(reportPath: path)
        }
        // Development: CHIRKUT_POINTER_CHECK=<report path> runs the pointer fallbacks on Suite Desk (PointerCheckRun).
        if let path = ProcessInfo.processInfo.environment["CHIRKUT_POINTER_CHECK"] {
            pointerCheck = PointerCheckRun()
            pointerCheck?.start(reportPath: path)
        }
        // Development: CHIRKUT_TYPE_CHECK=<report path> checks typing into a field that refuses Accessibility (TypeCheckRun).
        if let path = ProcessInfo.processInfo.environment["CHIRKUT_TYPE_CHECK"] {
            typeCheck = TypeCheckRun()
            typeCheck?.start(reportPath: path)
        }
        // Development: CHIRKUT_STOP_CHECK=<report path> times Escape twice stopping a long answer (StopCheckRun).
        if let path = ProcessInfo.processInfo.environment["CHIRKUT_STOP_CHECK"] { StopCheckRun().start(app: self, reportPath: path) }
        // Development: CHIRKUT_DRAG_CHECK=<report path> runs ui_drag and ui_hover on Suite Desk (DragCheckRun).
        if let path = ProcessInfo.processInfo.environment["CHIRKUT_DRAG_CHECK"] { dragCheck = DragCheckRun(); dragCheck?.start(reportPath: path) }
        // Development: CHIRKUT_TOOL_SCRIPT=<steps.json> runs UI tool calls on Suite Desk (ToolScriptRun).
        if let path = ProcessInfo.processInfo.environment["CHIRKUT_TOOL_SCRIPT"] { ToolScriptRun().start(path: path) }
        // Development: CHIRKUT_OVERLAY_DEMO=<png path> captures the action overlay over Suite Desk (OverlayDemo).
        if let path = ProcessInfo.processInfo.environment["CHIRKUT_OVERLAY_DEMO"] { OverlayDemo(overlay: agentOverlay).start(path: path) }
        // Development: CHIRKUT_ASK=<request> sends one request through the chat on Suite Desk (AskRun).
        if let request = ProcessInfo.processInfo.environment["CHIRKUT_ASK"] { AskRun().start(app: self, request: request) }
        // Development: CHIRKUT_REHEARSE=<report path> clicks Suite Desk's canvas with tagged events and times it (ClickRehearsal).
        if let path = ProcessInfo.processInfo.environment["CHIRKUT_REHEARSE"] {
            clickRehearsal = ClickRehearsal()
            clickRehearsal?.start(reportPath: path)
        }
        // Development: CHIRKUT_APPLE_BENCH=<file of prompts, one per line> asks Apple's model each one with the
        // picked tools, runs nothing, and writes the first call of each to <file>.out (scripts/brain-test.py --apple).
        if let path = ProcessInfo.processInfo.environment["CHIRKUT_APPLE_BENCH"], let prompts = try? String(contentsOfFile: path, encoding: .utf8) {
            let tools = providers.tools
            Task {
                var lines: [String] = []
                for prompt in prompts.split(separator: "\n").map(String.init) {
                    let provider = AppleIntelligenceProvider(tools: tools)
                    var first: [String: Any]?
                    provider.record = { name, arguments in if first == nil { first = ["name": name, "arguments": arguments] } }
                    let began = Date()
                    var text = "", firstAt: Double?
                    do { for try await part in provider.reply(to: prompt) { if firstAt == nil { firstAt = Date().timeIntervalSince(began) }; text = part } } catch { text = "ERROR \(error)" }
                    var row: [String: Any] = ["prompt": prompt, "text": text, "first": firstAt ?? -1, "total": Date().timeIntervalSince(began)]
                    if let first { row["call"] = first }
                    lines.append(String(decoding: (try? JSONSerialization.data(withJSONObject: row)) ?? Data(), as: UTF8.self))
                    try? lines.joined(separator: "\n").write(toFile: path + ".out", atomically: true, encoding: .utf8)
                }
                try? (lines + ["DONE"]).joined(separator: "\n").write(toFile: path + ".out", atomically: true, encoding: .utf8)
            }
        }
        // Development: CHIRKUT_WEB_PROBE=1 runs one real web search 8 s after launch (about 2 credits);
        // the outcome goes to the system log under app.chirkut/web.
        if ProcessInfo.processInfo.environment["CHIRKUT_WEB_PROBE"] == "1" {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(8))
                guard let tool = self?.webTools().first(where: { $0.spec.name == "web_search" }) else {
                    Logger(subsystem: "app.chirkut", category: "web").info("probe: no web_search tool (no key, or switched off)")
                    return
                }
                do {
                    let out = try await tool.run(["query": "top news today"])
                    Logger(subsystem: "app.chirkut", category: "web").info("probe: ok, \(out.count) characters")
                } catch {
                    Logger(subsystem: "app.chirkut", category: "web").info("probe: failed: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
        // Development: CHIRKUT_MIND_BENCH=<file of sentences, one per line> asks the current brain's Mind
        // what each one needs, as if said by name, and writes "need<TAB>sentence" lines to <file>.out.
        if let path = ProcessInfo.processInfo.environment["CHIRKUT_MIND_BENCH"],
           let sentences = try? String(contentsOfFile: path, encoding: .utf8).split(separator: "\n").map(String.init) {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(20)) // the local model loads first
                guard let self, let mind = self.chatStore.provider as? AgentChatProvider else {
                    try? "NO MIND: the brain is not a tool-using model".write(toFile: path + ".out", atomically: true, encoding: .utf8)
                    return
                }
                var lines: [String] = []
                for sentence in sentences where !sentence.isEmpty {
                    let need = await mind.judge(sentence, wasCalled: true)?.need.rawValue ?? "NONE"
                    lines.append("\(need)\t\(sentence)")
                    try? lines.joined(separator: "\n").write(toFile: path + ".out", atomically: true, encoding: .utf8)
                }
                try? (lines + ["DONE"]).joined(separator: "\n").write(toFile: path + ".out", atomically: true, encoding: .utf8)
            }
        }
        // Development: CHIRKUT_DUMP_TOOLS=<file> writes what a model is sent, for scripts/brain-test.py.
        if let path = ProcessInfo.processInfo.environment["CHIRKUT_DUMP_TOOLS"] {
            try? AgentChatProvider.requestParts(tools: providers.tools).write(to: URL(fileURLWithPath: path))
        }
        do { try browserLink.start() } catch { NSLog("Chirkut: browser socket failed: \(error)") }
        browserLink.onChange = { [weak self] in self?.browserSettings.refresh() }
        assistantApprovals.onChange = { [weak self] in self?.refreshPrompts() }
        // Without a connected browser its tools only fail: do not offer them.
        providers.hiddenTools = { [browserLink] in
            let browser: Set<String> = browserLink.connectedBrowser == nil ? ["browser_tabs", "browser_snapshot", "browser_read_page", "browser_click", "browser_type"] : []
            // Pictures only for a model that can see them (its vision file loaded).
            let vision: Set<String> = LlamaServer.canSee ? [] : ["look_at_window", "click_at"]
            return browser.union(vision)
        }
        heyChirkut.isQuietAround = { [weak self] in self?.nowPlaying?.isPlaying != true }
        heyChirkut.saying = { [spokenReply] in spokenReply.lastSpoken }
        providers.approve = { [weak self] title, detail in
            guard let self else { return false }
            // Phase 4: only what cannot be undone asks; the rest runs with the overlay's outline and Stop.
            if !UserDefaults.standard.bool(forKey: CommitGate.askEveryKey), !CommitGate.needsAsking(tool: CommitGate.tool(fromTitle: title), detail: detail) {
                self.heyChirkut.log("allowed without asking: \(detail)")
                return true
            }
            // A job started by voice asks aloud too (slice 8.1): yes allows, anything else or 30 s of silence is a no.
            guard self.spokenJob != nil else {
                let allowed = await self.assistantApprovals.ask(title: title, detail: detail)
                if allowed { InputArbiter.shared.allowed() }
                return allowed
            }
            let asking = Task { @MainActor in await self.assistantApprovals.ask(title: title, detail: detail) }
            // The card goes up as the ask starts; wait the few turns that takes, never for long.
            for _ in 0..<20 where self.assistantApprovals.newest?.detail != detail { await Task.yield() }
            let card = self.assistantApprovals.newest.flatMap { $0.detail == detail ? $0.id : nil }
            self.sayToUser(SpokenJob.asks(detail))
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(30))
                guard let self, let card, self.assistantApprovals.newest?.id == card else { return }
                self.heyChirkut.log("approval by voice: no answer in 30 s, denied: \(detail)")
                self.assistantApprovals.resolve(card, allow: false)
            }
            // A stopped job still declines its card, as the queue does for the asking task.
            let allowed = await withTaskCancellationHandler { await asking.value } onCancel: { asking.cancel() }
            if allowed { InputArbiter.shared.allowed() }
            return allowed
        }
        providers.observeCall = { [weak heyChirkut] name, _ in Task { @MainActor in heyChirkut?.acted(name) } }
        providers.onProviderChange = { [weak self] provider in
            guard let self else { return }
            self.chatStore.use(self.withJobs(provider))
        }
        chatStore.use(withJobs(providers.makeProvider()))
        jobCards.onChange = { [weak self] in self?.refreshPrompts() }
        scheduledNotices.onChange = { [weak self] in self?.refreshPrompts() }
        // The task suite runs its own requests: no job cards over it, and no scheduled jobs beside it.
        if ProcessInfo.processInfo.environment["CHIRKUT_TASK_SUITE"] == nil {
            jobCards.refresh()
            startScheduler()
            startIdleWork()
            // Jobs that ended before the index existed, or while it could not be written (slice 7.7).
            Task.detached(priority: .background) {
                do { try RunIndex.standard.catchUp(.standard) } catch { NSLog("Chirkut: could not index past jobs: \(error)") }
            }
        }
        notch.characterIsSpeaking = { [spokenReply] in spokenReply.isSpeaking }
        notch.characterVoiceLevel = { [spokenReply, voiceSettings] in voiceSettings.spokenReplies ? spokenReply.voiceLevel : nil }
        chatStore.onVoiceProgress = { [weak self] text in self?.characterThinks(text); self?.speak(text, isComplete: false) }
        spokenReply.onFinished = { [weak self, spokenReply] in self?.heyChirkut.answered(spokenReply.lastSpoken) }
        chatStore.onVoiceEnd = { [weak self, spokenReply] problem in
            self?.spokenJob = nil
            spokenReply.close()
            self?.characterAnswers(problem)
            if problem != nil { self?.heyChirkut.answered() }
        }
        chatStore.onVoiceAnswer = { [weak self] answer in self?.speak(answer) }
        // A job started by voice says how it goes: one short line at most every 20 seconds.
        JobActivity.onAction = { [weak self] summary, ok in
            guard let self, var progress = self.spokenJob, let line = progress.line(for: summary, ok: ok, at: Date()) else { return }
            self.spokenJob = progress
            self.notch.characterSay(line, doing: .work, seconds: 4)
            if self.voiceSettings.spokenReplies, self.attention.soundsEnabled, !self.quiet.isQuiet, !self.voice.isListening { self.sayAloud(line) }
        }
        chatStore.onInterrupt = { [spokenReply] in spokenReply.stop() }
        chatStore.onAsked = { [memory] question in memory.hear(question) }
        startHeyChirkut()
        // Development: CHIRKUT_SAY="go sit on the left|come here" acts as if these were spoken, 9 s apart.
        if let lines = ProcessInfo.processInfo.environment["CHIRKUT_SAY"] {
            Task { [weak self] in
                for line in lines.split(separator: "|") {
                    try? await Task.sleep(for: .seconds(9))
                    self?.withCharacter = self?.notch.characterIsOut ?? false
                    self?.notch.characterSay(String(line), doing: .listen, seconds: nil)
                    try? await Task.sleep(for: .seconds(1.5))
                    _ = await self?.runSpoken(String(line))
                }
            }
        }
        // Every 2 s, and only for players that are already running (never launches one).
        // The players announce play, pause and track changes (boring.notch listens to the same
        // two notifications); the slow loop only catches seeks and anything missed.
        for name in ["com.spotify.client.PlaybackStateChanged", "com.apple.Music.playerInfo"] {
            DistributedNotificationCenter.default().addObserver(forName: .init(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshMedia() }
            }
        }
        media.system?.onChange = { [weak self] in self?.refreshMedia() }
        media.system?.start()
        mediaTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.refreshMedia()
                // The system Now Playing stream pushes every change; then polling is only a
                // safety net. Without it (AppleScript only), poll every 15 s as before.
                let pushed = self?.media.system?.isAvailable == true
                try? await Task.sleep(for: .seconds(pushed ? 60 : 15))
            }
        }

        do {
            try hookServer.start()
        } catch {
            // Agents fall back to their own prompts when the socket is missing, so this degrades
            // gracefully. Surfacing it in the island comes with the attention work (roadmap 1.10).
            Self.log.error("hook server failed to start: \(String(describing: error), privacy: .public)")
        }
    }

    func openTab(_ tab: IslandTab) { notch.open(tab: tab) }

    static let codexTrustBanner = "codex-trust"
    static let openCodexAction = "open-codex"
    static let microphoneBanner = "microphone-off"
    static let openMicrophoneAction = "open-microphone-settings"
    /// Whether the "trust the hooks" reminder has shown since the hooks last needed trust.
    private var remindedCodexTrust = false

    /// One reminder while Codex's hooks wait for trust (Codex never runs them before), and a
    /// short note once they are trusted.
    private func codexTrustChanged() {
        if codex.needsCodexTrust {
            guard !remindedCodexTrust else { return }
            remindedCodexTrust = true
            notch.showBanner(IslandBanner(
                id: Self.codexTrustBanner, symbol: "checkmark.shield",
                title: "Codex: one more step",
                subtitle: "In Codex: Settings, Hooks, User config, Trust all",
                tint: .soon,
                actions: [.init(id: Self.openCodexAction, label: "Open Codex", isPrimary: true)],
                until: Date().addingTimeInterval(60)
            ))
        } else if remindedCodexTrust, codex.isConnected {
            remindedCodexTrust = false
            notch.flash("Codex connected")
        }
    }

    private lazy var settingsWindow = SettingsWindowController(app: self)

    /// Show in Dock, or a menu-bar app; the Settings window brings the Dock icon while it is open.
    func applyDockPresence(settingsOpen: Bool = false) {
        let regular = DockPresence.isRegular(showInDock: UserDefaults.standard.bool(forKey: DockPresence.key), settingsOpen: settingsOpen)
        NSApp.setActivationPolicy(regular ? .regular : .accessory)
    }

    /// Clicking the Dock icon opens Settings when nothing of Chirkut's is on screen.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { openSettingsWindow() }
        return true
    }

    /// Right-click on the Dock icon.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(DockAction("Settings") { [weak self] in self?.openSettingsWindow() }.item)
        menu.addItem(DockAction(quiet.isQuiet ? "End quiet" : "Quiet for 1 hour") { [weak self] in self?.toggleQuiet() }.item)
        if heyChirkut.isAsleep {
            menu.addItem(DockAction("Listen for \u{201C}Hey Chirkut\u{201D} again") { [weak self] in self?.heyChirkut.wakeUp() }.item)
        }
        return menu
    }

    func openSettingsWindow(_ pane: SettingsWindowController.Pane? = nil) {
        notch.stepAside()
        settingsWindow.show(pane)
    }

    func closeSettingsWindow() { settingsWindow.close() }
    func applySettingsLook() { settingsWindow.applyLook() }

    /// The "New session" choices: agents that are installed or connected, recent folders.
    func refreshLauncher() {
        let detector = AgentDetector()
        let agents = AgentKind.allCases.filter(\.canStartFromNotch)
            .filter { detector.isInstalled($0) || ($0 == .claude ? claudeCode : codex).isConnected }
            .map { IslandLauncher.Option(id: $0.rawValue, label: $0.displayName) }
        let projects = SessionStore.recentProjects
            .filter { FileManager.default.fileExists(atPath: $0) }
            .map { IslandLauncher.Option(id: $0, label: URL(fileURLWithPath: $0).lastPathComponent) }
        notch.setLauncher(IslandLauncher(agents: agents, projects: projects))
    }

    private func startSession(_ launch: IslandLaunch) {
        guard let agent = AgentKind(rawValue: launch.agentID) else { return }
        let command = NewSession(agent: agent, folder: launch.projectPath, worktree: launch.worktree,
                                 prompt: launch.prompt).command()
        SessionStore.remember(project: launch.projectPath)
        refreshLauncher()
        notch.stepAside()
        if case .failure(let error) = TerminalController.openNewWindow(command: command) {
            notch.flash(error.errorDescription ?? "Could not open a terminal")
        }
    }

    private func chooseProjectFolder() {
        notch.stepAside()
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Pick the project folder for the new session"
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        notch.addLaunchProject(path: url.path)
        notch.openLauncher()
    }

    let assistantApprovals = AssistantApprovals()
    let jobCards = JobCards()
    let scheduler = JobScheduler()
    /// What jobs learned (slice 7.7): one memory for the tool, every job's snapshot and the Jobs page.
    let jobMemory = JobMemory(url: JobMemory.standardURL)
    lazy var scheduleList = ScheduleList(memory: jobMemory)
    /// Tidying while the user is away and the Mac is on power (slice 7.7).
    lazy var idleWork = IdleWork(index: .standard, jobs: .standard, book: scheduleList.book, memory: jobMemory)
    /// The scheduled run in progress, for its card's Stop.
    var scheduledRun: Task<Void, Error>?
    nonisolated static let scheduledRunBanner = "scheduled-run"
    nonisolated static let stopAction = "stop"
    let scheduledNotices = ScheduledNotices()
    /// MCP servers the user added (slice 7.5); only approved, unchanged tools reach the model.
    let toolServers = MCPHub()

    /// Restarts the servers in mcp.json and offers their approved tools in place of the old ones.
    func reloadToolServers() async {
        await toolServers.refresh()
        providers.replaceTools(providers.tools.filter { !$0.spec.name.hasPrefix("mcp_") } + toolServers.agentTools)
    }

    /// Approves a server's tools as they are now (Settings) and offers them.
    func approveToolServer(_ name: String) {
        toolServers.approve(server: name)
        providers.replaceTools(providers.tools.filter { !$0.spec.name.hasPrefix("mcp_") } + toolServers.agentTools)
    }

    /// Scheduled jobs (slice 7.6): checked every minute and on wake, each run in its own session with nobody to ask.
    private func startScheduler() {
        scheduler.idleSeconds = { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) }
        scheduler.isBusy = { [weak self] in self?.chatStore.isResponding ?? true }
        scheduler.tell = { [weak self] job, text, isProblem in
            self?.scheduledNotices.add(job: job, text: text, isProblem: isProblem)
            self?.scheduleList.refresh()
        }
        scheduler.energy = {
            guard let own = ProcessMemory.energyJoules() else { return nil }
            return own + (ProcessMemory.modelServer.flatMap { ProcessMemory.energyJoules(pid: $0) } ?? 0)
        }
        scheduler.run = { [weak self] job, notes, missed in
            guard let self, let agent = self.providers.makeProvider() as? AgentChatProvider else {
                return ScheduledRunReport(end: .error("The chosen brain cannot use tools. Pick one that can in Settings.", temporary: false), notes: notes)
            }
            var refused: [String] = []
            agent.jobs = .standard
            agent.schedules = .standard
            agent.scheduleOrigin = .scheduledRun
            agent.skills = self.scheduleList.book
            agent.jobMemory = self.jobMemory
            agent.pastJobs = .standard
            agent.approve = UnattendedApproval.approver(refused: { [weak self] _, detail in
                refused.append(detail)
                self?.heyChirkut.log("scheduled job refused: \(detail)")
            })
            let hidden = agent.hidden
            agent.hidden = { hidden().union(ScheduledRun.noCapture) }
            agent.context = ScheduledRun.context(notes: notes, missed: missed)
            defer { self.scheduleList.refresh() }
            // The job's card: its name and the step it is on, with Stop. It peeks the island open once.
            @MainActor func card(_ step: String) -> IslandBanner {
                IslandBanner(id: Self.scheduledRunBanner, symbol: "clock.arrow.circlepath", title: job.name, subtitle: step, tint: .now,
                             actions: [.init(id: Self.stopAction, label: "Stop", symbol: "stop.fill")], until: Date().addingTimeInterval(3600),
                             eyebrow: "Scheduled job")
            }
            self.notch.showBanner(card("Starting…"))
            defer { self.notch.dismissBanner() }
            let task = Task { @MainActor in
                for try await shown in agent.reply(to: job.goal) {
                    if let step = ScheduledRun.currentStep(from: shown) { self.notch.updateBanner(card(step)) }
                }
            }
            self.scheduledRun = task
            defer { self.scheduledRun = nil }
            // However the run ends, its log ends: the scheduler reruns the job, nobody resumes it from a card.
            defer { if let id = agent.lastJob { JobStore.standard.closeIfOpen(id) } }
            do {
                try await task.value
            } catch {
                if task.isCancelled { return ScheduledRunReport(end: .stopped, notes: notes, refused: refused, journal: agent.lastJob) }
                return ScheduledRunReport(end: .error(error.localizedDescription, temporary: ScheduledRun.isTemporary(error)), notes: notes, refused: refused,
                                          journal: agent.lastJob)
            }
            if task.isCancelled { return ScheduledRunReport(end: .stopped, notes: notes, refused: refused, journal: agent.lastJob) }
            let found = agent.lastJob.map { JobStore.standard.notes(for: $0) } ?? []
            return ScheduledRunReport(end: .finished(agent.lastVerdict ?? .needsUser, answer: agent.lastAnswer ?? ""),
                                      notes: JobNotepad.merge(notes, found), refused: refused, journal: agent.lastJob)
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.scheduler.tick() }
        }
        scheduler.start()
    }

    /// Slice 7.7: re-index, count failing skills, and propose a shorter job memory, while the user is away on power.
    private func startIdleWork() {
        idleWork.idleSeconds = { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) }
        idleWork.onPower = { PowerMonitor.read().onAdapter }
        idleWork.isBusy = { [weak self] in
            guard let self else { return true }
            return self.chatStore.isResponding || self.scheduler.running != nil
        }
        idleWork.ask = { [weak self] system, user in
            guard let ask = self?.providers.localAsk() else { throw ProviderError.badResponse }
            return try await ask(system, user)
        }
        idleWork.start()
    }

    /// Jobs ("job: …" in the chat) are logged for an agent brain; other brains answer as before.
    func withJobs(_ provider: any ChatProvider) -> any ChatProvider {
        if let agent = provider as? AgentChatProvider {
            agent.jobs = .standard
            // "job: … / every: …" in the chat saves a schedule (slice 7.6).
            agent.schedules = scheduleList.store
            agent.onScheduled = { [weak self] in self?.scheduleList.refresh() }
            // Steps from confirmed jobs wait for approval; approved ones go with jobs like theirs (slice 7.7).
            agent.skills = scheduleList.book
            agent.jobMemory = jobMemory
            agent.pastJobs = .standard
            agent.onSkillStaged = { [weak self] _ in self?.notch.flash("Chirkut kept the steps of that job. Approve them in Settings, Jobs.", for: .seconds(5)) }
            // Confirmed jobs' steps for training, only while Settings' switch is on (slice 8.2).
            agent.traces = traces
        }
        return provider
    }

    /// Resume or Discard on an unfinished job's card.
    private func answerJob(_ promptID: String, _ actionID: String) {
        guard let job = jobCards.take(promptID) else { return }
        guard actionID == "resume" else {
            jobCards.discard(job.id)
            notch.flash("Job discarded", for: .seconds(3))
            return
        }
        guard let agent = chatStore.provider as? AgentChatProvider, chatStore.status.isReady, !chatStore.isResponding else {
            // Put the card back: the brain cannot take it now.
            jobCards.refresh()
            notch.flash(chatStore.isResponding ? "Chirkut is busy, resume it in a moment" : "Pick a brain that can use tools to resume this job", for: .seconds(4))
            return
        }
        agent.resumeJob(job.id)
        notch.open(tab: .chat)
        chatStore.draft = "Continue the job: " + job.goal.headline
        chatStore.send()
    }
    let undoLog = AssistantUndoLog()
    private var taskSuite: TaskSuiteRunner?
    private var clickRehearsal: ClickRehearsal?
    private var eyesBench: EyesBench?
    private var streamBench: StreamBench?
    private var yieldBench: YieldBench?
    private var pointerCheck: PointerCheckRun?
    private var typeCheck: TypeCheckRun?
    private let stopKey = StopKey()
    /// Where Chirkut is about to act, shown over the screen (Phase 3).
    let agentOverlay = AgentOverlay()
    /// Keeps confirmed jobs' steps for training while Settings' switch is on (slice 8.2).
    lazy var traces: TraceRecorder = {
        let recorder = TraceRecorder(folder: TraceRecorder.standardFolder)
        recorder.enabled = { TraceRecorder.isOn }
        recorder.discardStale()
        return recorder
    }()
    /// A job started by voice is running: when its progress was last said (slice 8.1).
    var spokenJob: JobProgressVoice?
    private var dragCheck: DragCheckRun?

    // MARK: Voice (push-to-talk)

    let voice = VoiceInput()
    let voiceSettings = VoiceSettings()
    let heyChirkut = HeyChirkut()
    let talkKey = TalkKey.shared
    let memory = UserMemory(file: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Chirkut/Memory/facts.json"))
    private let spokenReply = SpokenReply()
    let browserLink = BrowserLink()
    lazy var browserSettings = BrowserSettings(link: browserLink)
    /// What was already typed when listening began; speech is added after it.
    private var voiceBase = ""
    /// The user is talking with the character on screen, not in the Chat tab.
    var withCharacter = false

    /// Opens Chat and starts hearing; the draft fills as the user speaks. With the character out,
    /// it listens instead and the words show beside it.
    func startVoice(heldByKey: Bool = false) {
        guard !voice.isListening else { return }
        voice.hints = NSWorkspace.shared.frontmostApplication?.localizedName.map { [$0] } ?? []
        if heldByKey { watchHeldKey() }
        spokenReply.stop() // or the microphone would hear it
        warmVoice()
        heyChirkut.isPaused = true
        withCharacter = notch.characterIsOut
        if withCharacter { notch.characterSay("Listening…", doing: .listen, seconds: nil) } else { notch.open(tab: .chat) }
        voiceBase = chatStore.draft
        let base = voiceBase
        chatStore.notice(nil)
        chatStore.isListening = true
        voice.onTimeLimit = { [weak self] in self?.finishVoice(send: true) }
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.voice.start { [weak self] text in
                    guard let self else { return }
                    if self.withCharacter { self.notch.characterSay(Hinglish.shown(text), doing: .listen, seconds: nil) } else { self.chatStore.draft = VoiceTranscript.join(base, text) }
                }
                if !self.voice.isListening { self.chatStore.isListening = false; self.heyChirkut.isPaused = false }
            } catch {
                self.chatStore.isListening = false
                self.heyChirkut.isPaused = false
                let problem = (error as? LocalizedError)?.errorDescription ?? "\(error)"
                self.chatStore.notice(problem)
                if self.withCharacter { self.notch.characterSay(problem, doing: .shock, seconds: 8) }
            }
        }
    }

    /// macOS can miss a key release (a busy main thread, an event tap switched off), and then
    /// push-to-talk would listen until its time limit. While it listens, the keys are looked at:
    /// once Control or Option is up, it is over (Clicky PR #156).
    private func watchHeldKey() {
        heldKeyWatch?.cancel()
        heldKeyWatch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, self.voice.isListening else { return }
                let flags = CGEventSource.flagsState(.combinedSessionState)
                if !flags.contains(.maskControl) || !flags.contains(.maskAlternate) { return self.finishVoice(send: true) }
            }
        }
    }
    private var heldKeyWatch: Task<Void, Never>?

    /// Stops hearing; sends the draft when anything was heard.
    func finishVoice(send: Bool) {
        guard voice.isListening else { return }
        Task { [weak self] in
            guard let self else { return }
            let heard = await self.voice.stop()
            self.heyChirkut.isPaused = false
            self.chatStore.isListening = false
            if await self.runSpoken(heard) { return }
            guard !heard.isEmpty else { return }
            self.chatStore.draft = VoiceTranscript.join(self.voiceBase, heard)
            if send { self.chatStore.send(byVoice: true) }
        }
    }

    func toggleQuiet() { setQuiet(!quiet.isQuiet) }

    private func hush() {
        spokenReply.stop()
        notch.dismissBanner()
    }

    func setQuiet(_ on: Bool) {
        quiet.set(on)
        if quiet.isQuiet { hush() }
        // Long enough to notice, with the way back: the character goes to sleep and the notch
        // stays shut, which otherwise looks like Chirkut vanished.
        let undo = ShortcutMap.load().combo(for: .quietHour).map { " · \($0.display) to end" } ?? ""
        notch.flash(quiet.isQuiet ? "Quiet for 1 hour\(undo)" : "Quiet is off", for: .seconds(quiet.isQuiet ? 6 : 3))
    }

    /// Reads an answer to a spoken question aloud, when that is on.
    /// Settings' "Hear it": says one line in Chirkut's voice, pressed on purpose, so not held back
    /// by quiet or muted sounds.
    func sayAloud(_ line: String) { spokenReply.speak(line) }

    func speak(_ answer: String, isComplete: Bool = true) {
        // Not aloud: the follow-up window still opens.
        guard voiceSettings.spokenReplies, attention.soundsEnabled, !quiet.isQuiet, !voice.isListening else { if isComplete { heyChirkut.answered(answer) }; return }
        spokenReply.hear(answer, isComplete: isComplete)
    }

    func warmVoice() {
        if voiceSettings.spokenReplies { spokenReply.warm() }
        (chatStore.provider as? JudgingProvider)?.warm()
        // A request may need the screen read: the recogniser loads now instead of in the middle of the answer.
        ScreenText.prewarmOnce()
    }

    /// Stops the answer being thought of or read out.
    func hushAnswer() {
        spokenReply.stop()
        if chatStore.isResponding { chatStore.stop() }
    }

    func toggleVoice() {
        if voice.isListening { finishVoice(send: true) } else { startVoice() }
    }

    /// Every card the island shows: the assistant's approvals, then the coding agents'.
    private func currentPrompts() -> [IslandPrompt] {
        assistantApprovals.prompts + jobCards.prompts + scheduledNotices.prompts + approvals.pending.map { pending in
            var prompt = ApprovalPresenter.prompt(for: pending, waitLimit: approvals.waitLimit)
            prompt.muted = SessionStore.isMuted(sessions.tracker.sessions[pending.envelope.sessionID])
            return prompt
        }
    }

    private func refreshPrompts() { notch.setPrompts(currentPrompts()) }

    static let sampleCardID = "onboarding-sample"

    /// Onboarding's "Show me": a pretend approval card in the island. Its buttons only explain;
    /// nothing reaches an agent.
    func showOnboardingSample() {
        var sample = IslandPrompt(
            id: Self.sampleCardID, title: "your-project", headline: "Run command", body: "npm test",
            actions: [
                .init(id: "useTerminal", label: "Use terminal", role: .secondary),
                .init(id: "deny", label: "Deny", role: .destructive),
                .init(id: "allow", label: "Allow", role: .primary),
            ]
        )
        sample.tint = .approval
        notch.stepAside(for: .zero)
        notch.setPrompts([sample] + currentPrompts())
    }

    /// A click on the sample card: say what it would have done, then put the real cards back.
    private func answerSample(_ actionID: String) {
        refreshPrompts()
        let note = switch actionID {
        case "allow": "Allow lets the agent run it"
        case "deny": "Deny tells the agent no"
        default: "Use terminal hands the question back to the agent's own prompt"
        }
        notch.flash(note, for: .seconds(4))
    }

    /// Registers or drops the ⌃⌥ shortcuts to match the menu toggle.
    /// Registers the shortcuts in Settings › Shortcuts (the standard ⌃⌥ set unless changed).
    /// Returns the actions whose keys another app already owns, so Settings can say so.
    @discardableResult
    func applyShortcuts() -> Set<ShortcutAction> {
        guard UserDefaults.standard.bool(forKey: Self.shortcutsKey) else {
            hotKeys.unregister()
            return []
        }
        let map = ShortcutMap.load()
        var shortcuts: [HotKeys.Shortcut] = []
        var actions: [ShortcutAction?] = []
        for (action, combo) in map.active {
            shortcuts.append(shortcut(for: action, combo: combo))
            actions.append(action)
        }
        for (index, combo) in ShortcutMap.answerKeys.enumerated() {
            shortcuts.append(.init(keyCode: combo.keyCode, modifiers: combo.modifiers) { [notch] in notch.pickNumbered(index + 1) })
            actions.append(nil)
        }
        let refused = hotKeys.register(shortcuts)
        return Set(refused.compactMap { actions[$0] })
    }

    /// Settings › Assistant › Web: search and page reading with the person's context.dev key,
    /// Wikipedia without one. Whether a key exists is read from its attributes, which never asks
    /// for the Keychain password; the key itself only when a search runs. Reading it here froze the
    /// app at launch behind a Keychain dialog after a rebuild (2026-12-11).
    func webTools() -> [AgentTool] {
        WebTools.all(hasKey: KeychainStore().contains(WebTools.keychainAccount),
                     key: { KeychainStore().read(WebTools.keychainAccount) },
                     search: UserDefaults.standard.bool(forKey: WebTools.searchKey),
                     wikipedia: UserDefaults.standard.bool(forKey: WebTools.wikipediaKey),
                     withoutRetention: UserDefaults.standard.bool(forKey: WebTools.withoutRetentionKey))
    }

    /// A web setting or the key changed: swap the web tools, keep the rest.
    func refreshWebTools() {
        let web = Set(["web_search", "read_web_page", "wikipedia"])
        providers.replaceTools(webTools() + providers.tools.filter { !web.contains($0.spec.name) })
    }

    /// ⌃⌥/: attaches the front app's selected text to the next question and opens Chat to ask it,
    /// typed or spoken. Read before Chirkut takes focus, while that app still has the selection.
    func askAboutSelection() {
        Self.log.info("ask about selection: shortcut pressed")
        guard AXIsProcessTrusted() else {
            Self.log.info("ask about selection: no Accessibility permission")
            notch.flash("Allow Chirkut in System Settings to read selections")
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard let selection = await SelectionReader.read() else {
                self.notch.flash("Select some text first")
                return
            }
            self.show(selection)
        }
    }

    /// Asks about the files on the shelf, in Chat. With no brain to answer, the question waits there with them.
    private func askAboutShelf(_ question: String) {
        shelf.shelf.refresh()
        guard !shelf.shelf.items.isEmpty else { return }
        chatStore.files = shelf.shelf.urls.map(ShelfFile.init)
        chatStore.draft = question
        chatStore.send()
        notch.open(tab: .chat)
    }

    /// Puts the selection above the chat field and opens Chat for the question.
    func show(_ selection: Selection) {
        chatStore.selection = selection
        let typingInChat = notch.state.mode == .expanded && notch.state.selectedTab == .chat && notch.state.isKey
        if !typingInChat { notch.toggleTyping(tab: .chat) }
    }

    /// Brings back a closed app or a moved file, the newest unless one is named, and says so.
    func bringBack(_ id: UUID?) {
        Task { [notch, takeBack] in
            do { notch.flash(try await takeBack.run(id)) } catch { notch.flash((error as? ToolFailure)?.message ?? error.localizedDescription) }
        }
    }

    /// Stops every shortcut while Settings records a new one, so the keys reach the recorder.
    func pauseShortcuts() { hotKeys.unregister() }

    private func shortcut(for action: ShortcutAction, combo: HotKeyCombo) -> HotKeys.Shortcut {
        let run: () -> Void
        var release: (() -> Void)?
        switch action {
        case .showWaiting: run = { [notch] in notch.revealWaiting() }
        case .goToTerminal:
            run = { [sessions] in
                // The session that needs the user most (ordered: waiting first, then working).
                if let session = sessions.tracker.ordered.first { TerminalController.focus(session.origin) }
            }
        case .toggleNotch: run = { [notch] in notch.toggleOpen() }
        case .pressMain: run = { [notch] in notch.pressPrimary() }
        case .quietHour: run = { [weak self] in self?.toggleQuiet() }
        case .clipboard:
            run = { [notch, clips] in
                if clips.access == .on { clips.query = ""; notch.toggleTyping(tab: .clipboard) } else { notch.open(tab: .clipboard) }
            }
        case .bringBack: run = { [weak self] in self?.bringBack(nil) }
        case .typeInChat: run = { [notch] in notch.toggleTyping(tab: .chat) }
        case .askSelection: run = { [weak self] in self?.askAboutSelection() }
        case .talkWhileHeld:
            // Hold to talk, let go to send.
            run = { [weak self] in self?.startVoice(heldByKey: true) }
            release = { [weak self] in self?.finishVoice(send: true) }
        case .stopTalking:
            // Stops Chirkut talking, nothing else: on speakers its voice cannot be talked over.
            run = { [weak self] in
                guard let self, self.spokenReply.isSpeaking || self.chatStore.isResponding else { return }
                self.hushAnswer()
                self.notch.characterHush()
            }
        case .mute:
            run = { [weak self] in
                guard let self else { return }
                attention.soundsEnabled.toggle()
                if !attention.soundsEnabled { spokenReply.stop() }
                notch.flash(attention.soundsEnabled ? "Sounds on" : "Sounds muted")
            }
        }
        return HotKeys.Shortcut(keyCode: combo.keyCode, modifiers: combo.modifiers, action: run, onRelease: release)
    }

    /// Artwork for the current track, fetched once per track.
    private var artworkKey: String?
    private var artworkData: Data?

    /// When `nowPlaying` was read, so a later republish (artwork arriving) keeps the bar in place.
    private var mediaReadAt = Date()

    private var mediaRead: Task<Void, Never>?
    private var mediaAgain = false

    /// One reading at a time; asked for meanwhile, one more follows.
    private func refreshMedia() {
        guard mediaRead == nil else { mediaAgain = true; return }
        mediaRead = Task { [weak self] in
            guard let self else { return }
            let (track, second) = await self.media.both()
            self.mediaRead = nil
            self.secondPlaying = second
            self.show(track)
            if self.mediaAgain { self.mediaAgain = false; self.refreshMedia() }
        }
    }

    private func sendMedia(_ command: MediaCommand, for track: NowPlaying) {
        Task { [weak self] in
            await self?.media.send(command, for: track)
            self?.refreshMedia()
        }
    }

    private func show(_ track: NowPlaying?) {
        nowPlaying = track
        mediaReadAt = Date()
        refreshLyrics()
        if let track = nowPlaying, track.trackKey != artworkKey {
            artworkKey = track.trackKey
            artworkData = nil
            Task { [weak self] in
                guard let self else { return }
                let data = await self.media.artwork(for: track)
                guard self.artworkKey == track.trackKey else { return }
                self.artworkData = data
                self.publishMedia()
            }
        }
        publishMedia()
    }

    /// Looks up the new track's lyrics once (Settings › Appearance › Lyrics). The island shows
    /// "Waiting for lyrics" until the answer comes, and ignores an answer for an older track.
    private func refreshLyrics() {
        guard appearance.value.lyrics, let track = nowPlaying else {
            lyricsKey = nil
            return
        }
        guard track.trackKey != lyricsKey else { return }
        lyricsKey = track.trackKey
        publishMedia()
        notch.setLyrics(IslandLyrics(title: track.title, status: .loading))
        Task { [weak self] in
            guard let self else { return }
            let result = await self.lyricsClient.lyrics(for: track, preferLatin: self.appearance.value.romanizeLyrics)
            guard self.lyricsKey == track.trackKey else { return }
            switch result {
            case .synced(let lyrics):
                let shown = self.appearance.value.romanizeLyrics ? lyrics.romanized() : lyrics
                self.notch.setLyrics(IslandLyrics(title: track.title, status: .found, lines: shown.lines.map { line in
                    IslandLyrics.Line(text: line.text, start: line.start, end: line.end,
                                      words: line.words.map { IslandLyrics.Word(text: $0.text, start: $0.start, end: $0.end) })
                }))
            case .plain(let lines):
                let shown = self.appearance.value.romanizeLyrics ? lines.map(SyncedLyrics.romanize) : lines
                self.notch.setLyrics(IslandLyrics(title: track.title, status: .plain, lines: shown.map { .init(text: $0, start: 0, end: nil) }))
            case .unavailable:
                self.notch.setLyrics(IslandLyrics(title: track.title, status: .notFound))
            case nil:
                // Offline or the service failed: try again on the next track change or refresh.
                self.lyricsKey = nil
                self.notch.setLyrics(IslandLyrics(title: track.title, status: .notFound))
            }
        }
    }

    /// Calmer on battery: on battery or in Low Power Mode, with the setting on (BatteryCalm).
    func applyCalm() {
        let calm = BatteryCalm.isCalm(setting: UserDefaults.standard.bool(forKey: BatteryCalm.key),
                                      onAdapter: PowerMonitor.read().onAdapter,
                                      lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
        notch.setCalm(calm)
        heyChirkut.calm = calm
        updateBeat()
    }

    private func updateBeat() {
        guard ProcessInfo.processInfo.environment["CHIRKUT_BEAT_DEMO"] != "1" else { return }
        // Calmer on battery: no system audio capture; the rhythm bars stand in.
        let playing = appearance.value.beatMeter && !notch.state.calm ? nowPlaying.flatMap { $0.isPlaying ? $0 : nil } : nil
        beatMeter.update(bundleID: playing?.bundleID, track: playing?.trackKey ?? "")
    }

    /// The volume or the brightness beside the closed notch, for a moment. Not while the island is open:
    /// the Music tab has its own volume bar.
    private func showLevel(_ activity: IslandActivity) {
        guard appearance.value.levelKeys, notch.state.mode == .resting else { return }
        notch.showActivity(activity, for: .milliseconds(1600))
    }

    /// A volume key at the top or the bottom changes nothing, so CoreAudio stays silent: show the level
    /// anyway. A brightness key has no listener at all: read the display a few times while it moves.
    private func pressed(_ key: MediaKey) {
        guard appearance.value.levelKeys else { return }
        if key.isVolume {
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(80))
                guard let self, let level = self.soundOutputs.volume else { return }
                self.showLevel(.volume(level))
            }
        } else {
            brightnessTask?.cancel()
            brightnessTask = Task { [weak self] in
                for wait in [40, 120, 240] {
                    try? await Task.sleep(for: .milliseconds(wait))
                    guard !Task.isCancelled, let self, let level = DisplayBrightness.read() else { return }
                    self.showLevel(.brightness(level))
                }
            }
        }
    }

    private func publishSound() {
        notch.setSound(IslandSound(outputs: soundOutputs.outputs.map { .init(id: $0.id, name: $0.name, symbol: $0.symbol) },
                                   current: soundOutputs.current, volume: soundOutputs.volume))
    }

    private func publishMedia() {
        updateBeat()
        notch.setSecondMedia(secondPlaying.map { track in
            // No position: it would make every reading look like a change.
            IslandMedia(title: track.title, subtitle: track.artist.isEmpty ? track.appName : track.artist, isPlaying: track.isPlaying,
                        appBundleID: track.bundleID, capturedAt: .distantPast)
        })
        notch.setMedia(nowPlaying.map { track in
            IslandMedia(
                title: track.title,
                subtitle: [track.artist, track.appName].filter { !$0.isEmpty }.joined(separator: " · "),
                isPlaying: track.isPlaying,
                appBundleID: track.bundleID,
                position: track.position,
                duration: track.duration,
                artwork: artworkData,
                capturedAt: mediaReadAt,
                shuffle: track.shuffle
            ).with(kind: mediaKind(track))
        })
    }

    /// Kinds looked up on Wikipedia, by title and artist, so each is asked once.
    private var mediaKinds: [String: MediaKind] = [:]

    /// A song, a film, a podcast...: from the app, the length and the title; when that says nothing,
    /// from Wikipedia, only with its switch on (Settings, Assistant, Web). Only the title and artist are sent.
    private func mediaKind(_ track: NowPlaying) -> MediaKind {
        let guess = MediaKind.guess(title: track.title, artist: track.artist, app: track.bundleID, duration: track.duration)
        guard guess == .unknown, !track.title.isEmpty else { return guess }
        let key = track.title + "|" + track.artist
        if let known = mediaKinds[key] { return known }
        guard UserDefaults.standard.bool(forKey: WebTools.wikipediaKey) else { return .unknown }
        mediaKinds[key] = .unknown   // asked once, even if the answer never comes
        let topic = [track.title, track.artist].filter { !$0.isEmpty }.joined(separator: " ")
        Task { [weak self] in
            guard let opening = await WebTools.wikipediaOpening(topic) else { return }
            let kind = MediaKind.from(article: opening)
            guard let self, kind != .unknown else { return }
            self.mediaKinds[key] = kind
            self.publishMedia()
        }
        return .unknown
    }

    /// What plays while the user talks with Chirkut. On the Mac's own speakers echo cancelling
    /// dims it (Settings) and takes it out of what Chirkut hears, so it plays on, like with Siri.
    /// With headphones the microphone cannot hear it: Spotify and Music go down to 30%. Anything
    /// else (other speakers) would be heard as the user, so it pauses and plays again after.
    func holdMusic(_ hold: Bool) {
        if !hold, let player = playerToStart {
            playerToStart = nil
            heldMusic = false
            Task { _ = await media.start(player); refreshMedia() }
            return
        }
        if hold, DuplexAudio.shared.isRunning { return }
        if DuplexAudio.headphonesOn || dimmedMusic {
            guard hold != dimmedMusic else { return }
            dimmedMusic = hold
            Task { [media] in await media.dim(to: hold ? 0.3 : nil) }
            return
        }
        if hold, let track = nowPlaying, track.isPlaying {
            heldMusic = true
            sendMedia(.playPause, for: track)
        } else if !hold, heldMusic {
            heldMusic = false
            Task { [weak self] in
                // Asked now: the user may have started it again meanwhile.
                guard let self, let track = await self.media.current(), !track.isPlaying else { return }
                self.sendMedia(.playPause, for: track)
            }
        }
    }

    /// The "Connected" banner for an audio device. Earbuds report their battery a moment after
    /// they connect, so a reading taken at once often had none and the ring was missing
    /// (2026-12-11): the banner shows straight away and the ring fills in when the level comes.
    func showConnected(_ name: String, for seconds: TimeInterval, peek: Duration) {
        let until = Date().addingTimeInterval(seconds)
        func banner(_ device: BluetoothDevice?) -> IslandBanner {
            .connected(name: name, symbol: device?.symbol ?? BluetoothReport.symbol(for: name), battery: device?.lowest, parts: device?.parts ?? [], until: until)
        }
        Task { @MainActor [notch] in
            func read() async -> BluetoothDevice? { await BluetoothReport.devices().first { $0.connected && $0.name == name } }
            var device = await read()
            notch.showBanner(banner(device), peek: peek)
            var tries = 0
            while device?.lowest == nil, tries < 4, until.timeIntervalSinceNow > 1.5 {
                tries += 1
                try? await Task.sleep(for: .seconds(1.2))
                device = await read()
            }
            if device?.lowest != nil { notch.updateBanner(banner(device)) }
        }
    }

    /// Sends the sound to headphones just picked on Home. They join the sound devices a moment after they connect.
    private func playSound(on name: String) {
        Task { [soundOutputs] in
            for _ in 0..<16 {
                if let output = soundOutputs.outputs.first(where: { $0.name == name }) { soundOutputs.select(output.id); return }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    /// Puts a copy back and pastes it into the app in front, once that app has the keyboard again.
    func paste(_ clip: Clip) {
        clips.copy(clip)
        clips.query = nil
        notch.handBack()
        Task { [notch] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                  Typing.pressPaste(in: front.processIdentifier) else { return notch.flash("Copied. Press ⌘V to paste.") }
        }
    }

    /// Development: a tab or a sample state (CHIRKUT_OPEN_TAB, or chirkut://demo/<name> in demo mode),
    /// for screenshots and recordings without driving the pointer.
    func showDevState(_ name: String) {
        let demo = IslandItem(id: "demo", title: "Claude", detail: "Battery live activity", status: .done,
                              since: Date(), iconBundleID: "com.apple.Terminal", canReply: true,
                              steps: ["Read LiveActivityView.swift", "Edit BatteryLiveActivityView.swift", "Run npm run build"],
                              answer: "Done. The battery activity now shows the charging ring and the percent in the compact wings.")
        switch name {
        case "sample": self.showOnboardingSample()
        case "charging": self.notch.showActivity(.charging(percent: PowerMonitor.read().percent ?? 81), for: .seconds(8))
        case "volume": self.notch.showActivity(.volume(self.soundOutputs.volume ?? 0.6), for: .seconds(8))
        case "brightness": self.notch.showActivity(.brightness(DisplayBrightness.read() ?? 0.7), for: .seconds(8))
        case "finished":
            if let banner = IslandBanner.finished([demo], until: Date().addingTimeInterval(20)) {
                self.notch.showBanner(banner, peek: .seconds(8))
            }
        case "failed":
            let item = IslandItem(id: "demo", title: "Claude", detail: "Rate or usage limit reached", status: .failed, since: Date(),
                                  iconBundleID: "com.apple.Terminal", canReply: true)
            self.notch.setItems([item])
            self.notch.showBanner(.failed(item, until: Date().addingTimeInterval(20)), peek: .seconds(6))
        case "done": self.notch.setItems([demo]); self.notch.selectTab(.agents); self.notch.toggleOpen()
        case "home-edit":
            self.notch.selectTab(.home); self.notch.toggleOpen()
            self.homeEditor.begin(with: self.appearance.value.homeWidgets); self.notch.setHomeEditing(true)
        case "connected":
            self.showConnected("realme Buds T310", for: 10, peek: .seconds(8))
        case "prompter-run":
            self.notch.selectTab(.prompter); self.notch.toggleOpen()
            self.prompter.toggle(script: self.prompterStore.selected?.text ?? "")
        // chirkut://demo/act-movie: the character does that activity now (for recordings).
        case "seat-on", "seat-off": self.notch.characterObey(CreatureOrder(seat: name == "seat-on"))
        case let name where name.hasPrefix("act-"):
            if let act = CreatureAct(rawValue: String(name.dropFirst(4))) { self.notch.characterObey(CreatureOrder(places: [.notch], act: act)) }
        case let name where name.hasPrefix("window-"):
            if name == "window-about" { self.diagnostics.preview(self) }
            self.openSettingsWindow(.init(rawValue: String(name.dropFirst(7))))
        default:
            if let tab = IslandTab(rawValue: name) { self.notch.selectTab(tab); self.notch.toggleOpen() }
        }
    }

    /// chirkut://talk, from the user's own shortcut.
    func application(_ application: NSApplication, open urls: [URL]) {
        // Development: CHIRKUT_DEV_TALK=1 lets a test start a conversation without changing the setting.
        let allowed = UserDefaults.standard.bool(forKey: HeyChirkut.siriKey) || ProcessInfo.processInfo.environment["CHIRKUT_DEV_TALK"] == "1"
        // Demo mode only: chirkut://demo/finished shows that state now, while a recording runs.
        if Demo.isOn, let url = urls.first(where: { $0.scheme == "chirkut" && $0.host() == "demo" }) {
            NotchController.ignoresHover = true
            return showDevState(url.lastPathComponent)
        }
        guard allowed, urls.contains(where: { $0.scheme == "chirkut" && $0.host() == "talk" }) else { return }
        heyChirkut.talk()
    }

    /// Does what was asked of the music and says what really happened.
    func controlMusic(_ order: SpokenCommand.Music, player named: String? = nil, song: String? = nil) -> String {
        if order == .play { heyChirkut.endsAfterAnswer = true }
        if order == .play, let song = song?.trimmingCharacters(in: .whitespacesAndNewlines), !song.isEmpty, let words = song.addingPercentEncoding(withAllowedCharacters: .alphanumerics) {
            // Choosing a track by name needs the user's own Spotify account; its search page needs nothing.
            let spotify = MediaController.isInstalled(.spotify)
            guard let page = URL(string: spotify ? "spotify:search:" + words : "https://www.youtube.com/results?search_query=" + words), NSWorkspace.shared.open(page) else { return "The search could not be opened." }
            heldMusic = false
            return "Nothing is playing yet. \(spotify ? "Spotify" : "YouTube") is open with the search for \(song). Tell the user to press play on the one they want."
        }
        if order == .pause { playerToStart = nil }
        let wanted: MediaPlayer? = named.flatMap { $0.lowercased().contains("spotify") ? .spotify : $0.lowercased().contains("music") ? .music : nil }
        if order == .play, !heldMusic, nowPlaying == nil || wanted != nil && nowPlaying?.player != wanted {
            guard let player = wanted ?? [.spotify, .music].first(where: MediaController.isInstalled), MediaController.isInstalled(player) else { return "That player is not installed." }
            let name = player == .spotify ? "Spotify" : "Music"
            if heyChirkut.isTalking { playerToStart = player; return "\(name) starts when this conversation is over, right after this answer." }
            Task { _ = await media.start(player); refreshMedia() }
            return "Starting \(name)."
        }
        if heldMusic {
            // It is already waiting for this conversation: decide what happens after it.
            switch order {
            case .pause: heldMusic = false; return "Paused."
            case .play: return "It plays again when we are done."
            case .next, .previous: break
            }
        }
        guard let track = nowPlaying else { return "Nothing is playing that I can control." }
        switch order {
        case .pause:
            guard track.isPlaying else { return "It is already paused." }
            sendMedia(.playPause, for: track)
        case .play:
            guard !track.isPlaying else { return "It is already playing." }
            sendMedia(.playPause, for: track)
        case .next: sendMedia(.next, for: track)
        case .previous: sendMedia(.previous, for: track)
        }
        refreshMedia()
        return ["pause": "Paused.", "play": "Playing.", "next": "Next one.", "previous": "Going back one."][order.rawValue] ?? "Done."
    }

    private func handleMedia(_ action: IslandMedia.Action) {
        guard let track = nowPlaying else { return }
        let command: MediaCommand = switch action {
        case .previous: .previous
        case .playPause: .playPause
        case .next: .next
        case .shuffle: .toggleShuffle
        case .open: .open
        }
        sendMedia(command, for: track)
    }

    func applicationWillTerminate(_ notification: Notification) {
        SecondEar.shared.shutdown()
        mediaTask?.cancel()
        media.system?.stop()
        usageTask?.cancel()
        recap.save()
        LlamaServer.shared.stop()
        for pack in VoicePack.all { pack.engine.stop() }
        browserLink.stop()
        power.stop()
        audioDevices.stop()
        soundOutputs.stop()
        downloads.stop()
        meetings.stop()
        registryTask?.cancel()
        pruneTask?.cancel()
        hookServer.stop()
        notch.stop()
    }
}

/// A Dock menu item that runs a closure.
@MainActor
final class DockAction: NSObject {
    private let run: () -> Void
    private static var alive: [DockAction] = []
    let item: NSMenuItem

    init(_ title: String, _ run: @escaping () -> Void) {
        self.run = run
        item = NSMenuItem(title: title, action: #selector(fire), keyEquivalent: "")
        super.init()
        item.target = self
        // The menu does not keep its targets; the last menu's actions stay until the next one.
        Self.alive = Self.alive.suffix(5) + [self]
    }

    @objc private func fire() { run() }
}
