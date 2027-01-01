import AppKit
import os
import Observation
import SwiftUI

/// What the island is doing right now.
@MainActor
@Observable
public final class NotchState {
    public enum Mode: Equatable, Sendable {
        case resting
        case expanded
    }

    /// How the open island presents itself: the full panel with tabs, or only a banner (a finish,
    /// a quick permission request, a meeting) while it peeks open on its own.
    public enum Presentation: Equatable, Sendable {
        case panel
        case banner
    }

    public internal(set) var mode: Mode = .resting
    public internal(set) var presentation: Presentation = .panel
    /// The screen has no notch: the island floats as a glass card below the top edge.
    public internal(set) var floating = false
    /// The Home tab's widget editor is open.
    public internal(set) var homeEditing = false
    /// Settings › Appearance; the island re-renders when it changes.
    public internal(set) var appearance = IslandAppearance()
    /// A sideways live activity on the resting island (charging), for a few seconds.
    public internal(set) var activity: IslandActivity?
    public internal(set) var geometry: NotchGeometry?
    public internal(set) var items: [IslandItem] = []
    /// Questions waiting for the user. While any exist the island stays open.
    public internal(set) var prompts: [IslandPrompt] = []

    /// For the Agents tab's two columns: the session a prompt came from, and every other session.
    public func sessionFocus(for prompt: IslandPrompt) -> (focused: IslandItem?, others: [IslandItem]) {
        let focused = items.first { $0.id == prompt.itemID }
        return (focused, items.filter { $0.id != focused?.id })
    }

    /// The session that just finished and gets the "Done" checklist and a reply shortcut.
    public var latestDone: IslandItem? {
        items.filter { $0.status == .done }.max { $0.since < $1.since }
    }
    /// Picked options per prompt id: one index list per choice group. Lives here, not in view
    /// state, because the Command Line Tools cannot expand SwiftUI's `@State` macro.
    public internal(set) var selections: [String: [[Int]]] = [:]
    /// What the Chat tab has to show, and whether a selection or files wait above its field. Set by the app.
    @ObservationIgnored public var chatRoom: @MainActor () -> (ChatRoom, Bool) = { (.talking, false) }
    /// Meters shown across the top of the open island (plan usage).
    public internal(set) var gauges: [IslandGauge] = []
    /// What is playing, if anything.
    public internal(set) var media: IslandMedia?
    /// Another player that also has something on, under the main one in the Music tab.
    public internal(set) var secondMedia: IslandMedia?
    public internal(set) var sound: IslandSound?
    /// The Music tab shows the sound outputs instead of the volume.
    public internal(set) var choosingOutput = false
    /// Files are being dragged over the island.
    public internal(set) var isDropping = false
    /// Where the volume is being dragged to; nil when not dragging.
    public internal(set) var volumeDrag: Double?
    /// Lyrics for what is playing: loading, found or not found.
    public internal(set) var lyrics: IslandLyrics?
    /// The row under the pointer, for its hover highlight.
    public internal(set) var hoveredItemID: String?
    /// Prompts whose long body the user opened in full.
    public internal(set) var shownInFull: Set<String> = []
    /// The row whose inline reply field is open, its text, and the last send error.
    public internal(set) var replyingItemID: String?
    public internal(set) var replyText = ""
    public internal(set) var replyError: String?
    /// Typed "Other" answers per prompt: group index -> text; and which group's field is open.
    public internal(set) var customAnswers: [String: [Int: String]] = [:]
    public internal(set) var otherOpen: [String: Int] = [:]
    /// The row whose diff card is open.
    public internal(set) var diffItemID: String?
    /// A short note shown at the top of the open island ("Answered in VS Code").
    public internal(set) var note: String?
    /// The "New session" form: its choices, whether it is open, and what is picked.
    public internal(set) var launcher: IslandLauncher?
    public internal(set) var launcherOpen = false
    public internal(set) var launchAgentID: String?
    public internal(set) var launchProjectPath: String?
    public internal(set) var launchWorktree = false
    public internal(set) var launchPrompt = ""

    /// A fullscreen app covers the island's screen: no hover opening, no side wings.
    public internal(set) var fullscreen = false
    /// Calmer on battery is in effect: the level meter stands still, the character moves slower.
    public internal(set) var calm = false
    /// The row whose Compact button was pressed once and now asks to confirm.
    public internal(set) var compactArmedID: String?
    /// Safe requests that can be allowed together, and whether their review list is open.
    public internal(set) var bulkAllow: IslandBulkAllow?
    public internal(set) var bulkReviewOpen = false
    /// The ids shown when the list opened: a request arriving later is never added to it.
    public internal(set) var bulkReviewIDs: [String] = []

    /// The list as shown: what was there when it opened and is still waiting.
    public var bulkReviewEntries: [IslandBulkAllow.Entry] {
        (bulkAllow?.entries ?? []).filter { bulkReviewIDs.contains($0.id) }
    }
    /// The notice at the top of the open island, if any.
    public internal(set) var banner: IslandBanner?
    /// The open island's tab, remembered between openings.
    public internal(set) var selectedTab: IslandTab = .agents
    /// The tabs shown in the tab bar, in order.
    public internal(set) var visibleTabs: [IslandTab] = IslandTab.allCases
    /// True while the island holds the keyboard (the user is typing in it).
    public internal(set) var isKey = false
    /// Opened from the menu or a shortcut: stays open until the pointer has visited and left.
    public internal(set) var pinnedOpen = false
    /// The lyric line has stepped aside for the pointer.
    public internal(set) var stripAside = false
    /// The width of the screen the island is on.
    public internal(set) var screenWidth: CGFloat = .infinity
    /// Real sound levels are arriving (`BeatLevels`): the meters move with the music.
    public internal(set) var beatActive = false
    /// Where the user is dragging the song's bar to, 0...1; nil when not dragging.
    public internal(set) var scrub: Double?

    func isShownInFull(_ prompt: IslandPrompt) -> Bool { shownInFull.contains(prompt.id) }

    public init() {}


    func selection(for prompt: IslandPrompt) -> [[Int]] {
        selections[prompt.id] ?? Array(repeating: [], count: prompt.choices.count)
    }
}

/// Owns the island window: places it on the right screen, resizes it when it opens and closes,
/// and follows display changes.
@MainActor
public final class NotchController {
    /// Width of each compact slot beside the cutout.
    static let expandedWidth: CGFloat = 520
    static let rowHeight: CGFloat = 40
    static let maxVisibleRows = 5
    static let maxRowsBesidePrompt = 2
    static let sessionColumnWidth: CGFloat = 200
    static let gaugeRowHeight: CGFloat = 26
    static let mediaRowHeight: CGFloat = 46
    static let replyRowHeight: CGFloat = 52
    static let diffCardHeight: CGFloat = 230
    static let noteRowHeight: CGFloat = 22

    public let state = NotchState()
    /// Called with (prompt id, action id, selections, typed "Other" answers by group).
    public var onPromptAction: ((String, String, [[Int]], [Int: String]) -> Void)?
    /// Called with an item id when the user clicks its row.
    public var onItemTap: ((String) -> Void)?
    /// Opens a changed file (the diff card's "Open file").
    public var onOpenFile: ((String) -> Void)?
    private var noteTask: Task<Void, Never>?
    private var bannerTask: Task<Void, Never>?
    /// Start an agent session (the app opens a terminal with the command).
    public var onLaunch: ((IslandLaunch) -> Void)?
    /// "Choose folder…": the app shows a folder picker and calls `addLaunchProject`.
    public var onChooseFolder: (() -> Void)?

    public func setLauncher(_ launcher: IslandLauncher?) {
        state.launcher = launcher
        if state.launchAgentID == nil || !(launcher?.agents.contains { $0.id == state.launchAgentID } ?? false) {
            state.launchAgentID = launcher?.agents.first?.id
        }
        if state.launchProjectPath == nil { state.launchProjectPath = launcher?.projects.first?.id }
    }

    public func openLauncher() {
        guard let launcher = state.launcher, !launcher.agents.isEmpty else { return }
        selectTab(.agents)
        state.launchPrompt = ""
        state.launcherOpen = true
        state.pinnedOpen = true
        refreshMode()
    }

    func closeLauncher() {
        state.launcherOpen = false
        releaseKeyboard()
        refreshMode()
    }

    func setLaunchAgent(_ id: String) { state.launchAgentID = id }
    func setLaunchProject(_ path: String) { state.launchProjectPath = path }
    func setLaunchWorktree(_ on: Bool) { state.launchWorktree = on }
    func setLaunchPrompt(_ text: String) { state.launchPrompt = text }

    /// A folder picked in the app's dialog becomes the selected project.
    public func addLaunchProject(path: String) {
        state.launchProjectPath = path
        if let launcher = state.launcher, !launcher.projects.contains(where: { $0.id == path }) {
            let label = URL(fileURLWithPath: path).lastPathComponent
            state.launcher = IslandLauncher(agents: launcher.agents,
                                            projects: [.init(id: path, label: label)] + launcher.projects)
        }
    }

    func startLaunch() {
        guard let agent = state.launchAgentID, let project = state.launchProjectPath else { return }
        onLaunch?(IslandLaunch(agentID: agent, projectPath: project, worktree: state.launchWorktree,
                               prompt: state.launchPrompt))
        state.launcherOpen = false
        state.launchPrompt = ""
        releaseKeyboard()
        refreshMode()
    }

    /// Interrupt a working session (Escape in its terminal).
    public var onItemStop: ((String) -> Void)?
    /// Type /compact into an idle session; the second press within a few seconds sends it.
    public var onItemCompact: ((String) -> Void)?
    private var compactTask: Task<Void, Never>?

    func pressStop(itemID: String) {
        guard state.items.first(where: { $0.id == itemID })?.canStop == true else { return }
        onItemStop?(itemID)
    }

    func pressCompact(itemID: String) {
        guard state.items.first(where: { $0.id == itemID })?.canCompact == true else { return }
        if state.compactArmedID == itemID {
            state.compactArmedID = nil
            compactTask?.cancel()
            onItemCompact?(itemID)
            return
        }
        state.compactArmedID = itemID
        compactTask?.cancel()
        compactTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, self?.state.compactArmedID == itemID else { return }
            self?.state.compactArmedID = nil
        }
    }

    /// Called with the prompt ids the user allowed together from the review list.
    public var onBulkAllow: (([String]) -> Void)?

    /// What "Allow all" would cover; nil or fewer than two entries hides it.
    public func setBulkAllow(_ bulk: IslandBulkAllow?) {
        state.bulkAllow = bulk
        if state.bulkReviewOpen && state.bulkReviewEntries.count < IslandBulkAllow.minimum {
            state.bulkReviewOpen = false
        }
    }

    func toggleBulkReview() {
        if state.bulkReviewOpen {
            state.bulkReviewOpen = false
            return
        }
        guard let bulk = state.bulkAllow, bulk.isOffered else { return }
        state.bulkReviewIDs = bulk.entries.map(\.id)
        state.bulkReviewOpen = true
    }

    /// Sends exactly the listed requests, then closes the list.
    func confirmBulkAllow() {
        guard state.bulkReviewOpen else { return }
        let ids = state.bulkReviewEntries.map(\.id)
        state.bulkReviewOpen = false
        if !ids.isEmpty { onBulkAllow?(ids) }
    }
    /// Called with (banner id, action id) when a banner button is pressed; the banner then closes.
    public var onBannerAction: ((String, String) -> Void)?

    /// How long a new banner holds the island open; after that it stays until `until` on hover.
    public static let bannerPeek: Duration = .seconds(12)

    /// Shows `banner` above the current tab and peeks the island open. A newer banner replaces it.
    /// `asked`: an answer to something the user just did, so it shows even while quiet.
    public func showBanner(_ banner: IslandBanner, peek duration: Duration = bannerPeek, asked: Bool = false) {
        state.banner = banner
        peek(for: duration, asked: asked)
        bannerTask?.cancel()
        let id = banner.id
        let remaining = max(1, banner.until.timeIntervalSinceNow)
        bannerTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(remaining))
            guard !Task.isCancelled, self?.state.banner?.id == id else { return }
            self?.dismissBanner()
        }
    }

    /// Replaces the banner on show with a newer version of itself (same id), without peeking the
    /// island open again. Nothing happens once that banner has gone.
    public func updateBanner(_ banner: IslandBanner) {
        guard state.banner?.id == banner.id else { return }
        state.banner = banner
    }

    public func dismissBanner() {
        bannerTask?.cancel()
        state.banner = nil
        refreshMode()
    }

    func pressBanner(_ actionID: String) {
        guard let banner = state.banner else { return }
        onBannerAction?(banner.id, actionID)
        dismissBanner()
    }

    /// Shows a short note at the top of the island for a few seconds, peeking it open.
    public func flash(_ text: String, for duration: Duration = .seconds(3)) {
        state.note = text
        peek(for: duration, asked: true)
        noteTask?.cancel()
        noteTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.state.note = nil
            self?.applyFrame()
        }
        applyFrame()
    }

    // MARK: Keyboard (global shortcuts)

    /// Opens the island on whatever waits, or the session list.
    public func revealWaiting() { peek(for: .seconds(10), panel: true) }

    public var isOpen: Bool { state.mode == .expanded }

    /// Opens the island if it is resting, closes it if it is open.
    public func toggleOpen() {
        if state.mode == .expanded {
            peekUntil = nil
            peekTask?.cancel()
            state.pinnedOpen = false
            state.replyingItemID = nil
            state.diffItemID = nil
            refreshMode()
        } else {
            peek(for: .seconds(15), panel: true)
        }
    }

    /// Picks option `number` (1-based) on the first question card, in its first unanswered
    /// question. Returns false when there is no such option.
    @discardableResult
    public func pickNumbered(_ number: Int) -> Bool {
        guard let prompt = state.prompts.first(where: { !$0.choices.isEmpty }) else { return false }
        let selections = state.selection(for: prompt)
        let custom = state.customAnswers[prompt.id] ?? [:]
        let group = prompt.choices.indices.first { index in
            (selections.indices.contains(index) ? selections[index].isEmpty : true) && (custom[index] ?? "").isEmpty
        } ?? 0
        guard prompt.choices[group].options.indices.contains(number - 1) else { return false }
        peek(for: .seconds(8), asked: true)
        pick(promptID: prompt.id, group: group, option: number - 1)
        return true
    }

    /// Presses the first card's primary button, only if it is enabled: a long command still
    /// needs "Show all" first, and a question still needs its answers.
    @discardableResult
    public func pressPrimary() -> Bool {
        guard let prompt = state.prompts.first,
              let action = prompt.actions.first(where: { $0.role == .primary }),
              isEnabled(action, in: prompt)
        else { return false }
        act(promptID: prompt.id, actionID: action.id)
        return true
    }

    func isEnabled(_ action: IslandPrompt.Action, in prompt: IslandPrompt) -> Bool {
        let complete = !action.needsCompleteSelection
            || prompt.isComplete(state.selection(for: prompt), custom: state.customAnswers[prompt.id] ?? [:])
        // A cut-off command stays pressable: `act` reveals it in full first.
        return complete
    }

    func toggleDiff(itemID: String) {
        state.diffItemID = state.diffItemID == itemID ? nil : itemID
        refreshMode()
    }

    /// Sends an inline reply: (item id, text) -> an error to show, or nil when it went through.
    public var onReplySend: ((String, String) -> String?)?
    /// Called when the user presses a media button.
    public var onMediaAction: ((IslandMedia.Action) -> Void)?
    /// The same for the second player.
    public var onSecondMediaAction: ((IslandMedia.Action) -> Void)?
    public var onSound: ((IslandSound.Order) -> Void)?
    /// Called with an item's id when the user mutes or unmutes its project.
    public var onToggleMute: ((String) -> Void)?
    /// Called with the position, in seconds, the user moved the song to.
    public var onSeek: ((Double) -> Void)?
    /// Called when the user flips a setting from the island (the Music tab's lyrics buttons).
    public var onToggleSetting: ((WritableKeyPath<IslandAppearance, Bool>) -> Void)?

    private var panel: NotchPanel?
    private var screenObserver: NSObjectProtocol?
    private var isHovering = false
    private var peekUntil: Date?
    private var peekTask: Task<Void, Never>?
    private var keyObservers: [NSObjectProtocol] = []
    /// Content the app provides for tabs NotchShell cannot draw itself (chat, settings, calendar).
    private(set) var tabViews: [IslandTab: AnyView] = [:]

    /// Provides the view for `tab`.
    public func setTabContent(_ tab: IslandTab, _ view: AnyView) {
        tabViews[tab] = view
    }

    /// The song's bar is being dragged: the island stays open and the bar follows the pointer.
    /// Nil drops the drag without seeking.
    func setScrub(_ fraction: Double?) {
        let fraction = fraction.map { min(max($0, 0), 1) }
        guard fraction != state.scrub else { return }
        let edge = (fraction == nil) != (state.scrub == nil)
        state.scrub = fraction
        if edge { refreshMode() }
    }

    /// The drag ended: move the song there.
    func finishScrub() {
        guard let fraction = state.scrub else { return }
        if let duration = state.media?.duration, duration > 0 { onSeek?(fraction * duration) }
        setScrub(nil)
    }

    public func selectTab(_ tab: IslandTab) {
        if tab != .music { state.scrub = nil; state.volumeDrag = nil; state.choosingOutput = false }
        // Leaving a typing tab with nothing else typing: the keyboard goes back.
        if !Self.tabTypes(tab) && state.replyingItemID == nil && !state.launcherOpen && state.otherOpen.isEmpty {
            releaseKeyboard()
        }
        state.selectedTab = tab
        UserDefaults.standard.set(tab.rawValue, forKey: Self.tabKey)
    }

    /// Opens the island on `tab` and keeps it open until the pointer has been over it and left.
    public func open(tab: IslandTab) {
        selectTab(tab)
        state.pinnedOpen = true
        refreshMode()
    }

    /// Opens `tab` with the cursor in its text field, from a shortcut. Pressed again while typing
    /// there, or on Escape, the island closes and the keyboard goes back.
    public func toggleTyping(tab: IslandTab) {
        if state.mode == .expanded, state.selectedTab == tab, state.isKey {
            openedForTyping = true
            escape()
            return
        }
        open(tab: tab)
        openedForTyping = true
        typingTask?.cancel()
        typingTask = Task { [weak self] in
            // The tab's content arrives with the opening animation.
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled, let self, self.openedForTyping, self.state.selectedTab == tab else { return }
                if let panel = self.panel, let field = panel.contentView.flatMap(Self.textInput) {
                    panel.makeKey()
                    panel.makeFirstResponder(field)
                    return
                }
            }
        }
    }

    /// The first editable text view or field under `view`.
    static func textInput(in view: NSView) -> NSView? {
        if let field = view as? NSTextField, field.isEditable { return field }
        if let text = view as? NSTextView, text.isEditable { return text }
        for child in view.subviews where !child.isHidden {
            if let found = textInput(in: child) { return found }
        }
        return nil
    }

    /// Files dropped on the island; false when there was nothing to take. With none set, drags are not wanted.
    public var onFiles: ((NSPasteboard) -> Bool)?
    var tabBeforeDrop: IslandTab?
    var dropTask: Task<Void, Never>?
    func dropChanged() { refreshMode() }

    private var openedForTyping = false
    private var typingTask: Task<Void, Never>?

    /// Shows `tabs` in their usual order. Agents and Settings always stay. Remembered.
    public func setVisibleTabs(_ tabs: [IslandTab]) {
        state.visibleTabs = IslandTab.allCases.filter { !$0.canHide || tabs.contains($0) }
        UserDefaults.standard.set(IslandTab.allCases.filter { !state.visibleTabs.contains($0) }.map(\.rawValue),
                                  forKey: Self.hiddenTabsKey)
        if !state.visibleTabs.contains(state.selectedTab) { selectTab(.agents) }
    }

    /// Shows or hides one tab, for the Island pane's switches.
    public func setTab(_ tab: IslandTab, visible: Bool) {
        var tabs = state.visibleTabs.filter { $0 != tab }
        if visible { tabs.append(tab) }
        setVisibleTabs(tabs)
    }

    // MARK: Keyboard ownership

    /// The app that was in front when the island took the keyboard; it gets it back when typing
    /// ends (Atoll a2638a4: a notch that keeps the keyboard leaves the user's app deaf, and over
    /// fullscreen apps leaves the menu bar showing).
    private var keyboardOwner: NSRunningApplication?

    private func rememberFrontApp() {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        keyboardOwner = front
    }

    /// Tabs whose content types (the island keeps the keyboard there).
    static func tabTypes(_ tab: IslandTab) -> Bool { tab == .chat }

    /// Typing is over: give the keyboard back to the app it came from.
    public func releaseKeyboard() {
        guard let panel, panel.isKeyWindow else { return }
        if let owner = keyboardOwner, !owner.isTerminated {
            // Cooperative activation (macOS 14+): yield first, or the system ignores the request.
            NSApp.yieldActivation(to: owner)
            owner.activate()
        }
        if panel.isKeyWindow { panel.resignKey() }
        keyboardOwner = nil
        state.isKey = false
        refreshMode()
    }

    /// Escape anywhere in the island: close what is typing and hand the keyboard back.
    func escape() {
        if state.replyingItemID != nil { cancelReply() }
        if state.launcherOpen { closeLauncher() }
        state.otherOpen = [:]
        releaseKeyboard()
        if openedForTyping {
            openedForTyping = false
            state.pinnedOpen = false
            refreshMode()
        }
    }

    /// Something was picked for the app in front: close, and give it the keyboard.
    public func handBack() {
        openedForTyping = true
        escape()
    }

    static let tabKey = "island.selectedTab"
    static let hiddenTabsKey = "island.hiddenTabs"

    public init() {}

    public func start() {
        let hidden = Set(UserDefaults.standard.stringArray(forKey: Self.hiddenTabsKey) ?? [])
        state.visibleTabs = IslandTab.allCases.filter { !$0.canHide || !hidden.contains($0.rawValue) }
        if let saved = UserDefaults.standard.string(forKey: Self.tabKey), let tab = IslandTab(rawValue: saved) {
            state.selectedTab = tab
        } else if state.visibleTabs.contains(.home) {
            state.selectedTab = .home // the first launch
        }
        layout()
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            keyObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let window = (note.object as AnyObject?).map(ObjectIdentifier.init)
                MainActor.assumeIsolated {
                    guard let self, let panel = self.panel, window == ObjectIdentifier(panel) else { return }
                    self.state.isKey = panel.isKeyWindow
                    if panel.isKeyWindow { self.rememberFrontApp() }
                    self.refreshMode()
                }
            })
        }
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            keyObservers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                // The window list settles a moment after a Space switch or the fullscreen animation.
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(700))
                    self?.refreshFullscreen()
                    self?.keepStill()
                }
            })
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.layout() }
        }
        // A click anywhere outside the island closes it at once. A global monitor only sees
        // clicks in other apps' windows, never inside the island, and mouse clicks need no
        // Accessibility permission (only keystrokes do).
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.clickedOutside() }
        }
        swipeMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            MainActor.assumeIsolated { self?.swiped(event) }
            return event
        }
    }

    private var outsideClickMonitor: Any?
    private var swipeMonitor: Any?
    private var swipe = SwipeSkip()

    /// Closes the open island after a click elsewhere, unless something holds it open (the
    /// prompter running or locked, the widget editor).
    func clickedOutside() {
        guard state.mode == .expanded, !holdOpen else { return }
        if let panel, panel.frame.contains(NSEvent.mouseLocation) { return }
        peekUntil = nil
        peekTask?.cancel()
        peekShowsPanel = false
        hoverTask?.cancel()
        isHovering = false
        pointerInside = false
        state.pinnedOpen = false
        state.replyingItemID = nil
        state.diffItemID = nil
        openedForTyping = false
        if state.isKey { releaseKeyboard() }
        refreshMode()
    }

    public func stop() {
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        outsideClickMonitor = nil
        if let swipeMonitor { NSEvent.removeMonitor(swipeMonitor) }
        swipeMonitor = nil
        panel?.orderOut(nil)
        panel = nil
        still = nil
        triedStill = false
    }

    /// nil: macOS did not allow it, so the island rides on the desktops as before.
    private var still: StillSpace?
    private var triedStill = false
    /// Whether the island is in a space of its own, so a swipe between desktops leaves it in place.
    public private(set) var holdsStill = false
    /// `defaults write app.chirkut.Chirkut notch.still -bool NO` turns it off, should a macOS update break it.
    static let stillKey = "notch.still"

    /// Puts the island in its still space, once it is on screen, and again whenever macOS took it out.
    private func keepStill() {
        guard let panel, UserDefaults.standard.object(forKey: Self.stillKey) as? Bool ?? true else { return }
        if !triedStill, panel.isVisible {
            triedStill = true
            still = StillSpace()
        }
        holdsStill = still?.hold(panel) ?? false
    }

    /// Replaces what the island shows. The resting island grows its side slots when there is
    /// something to show and shrinks back to the bare cutout when there is not.
    public func setItems(_ items: [IslandItem]) {
        guard items != state.items else { return }
        state.items = items
        if let id = state.diffItemID, !items.contains(where: { $0.id == id && $0.diff != nil }) { state.diffItemID = nil }
        refreshMode()
    }

    /// Replaces what is playing. At rest, media shows beside the cutout only when no agent does.
    /// Sets the playing track's lyrics; ignored when they are for a different title.
    public func setLyrics(_ lyrics: IslandLyrics?) {
        guard lyrics == nil || lyrics?.title == state.media?.title else { return }
        state.lyrics = lyrics
    }

    public func setMedia(_ media: IslandMedia?) {
        guard media != state.media else { return }
        state.media = media
        if state.lyrics?.title != media?.title { state.lyrics = nil }
        applyFrame()
    }

    public func setSecondMedia(_ media: IslandMedia?) {
        guard media != state.secondMedia else { return }
        state.secondMedia = media
        applyFrame()
    }

    public func setSound(_ sound: IslandSound) {
        guard sound != state.sound else { return }
        state.sound = sound
        applyFrame()
    }

    /// The volume follows the drag; nil when it is let go. Holds the island open like a song drag.
    func dragVolume(_ fraction: Double?) {
        let value = fraction.map { min(max($0, 0), 1) }
        guard value != state.volumeDrag else { return }
        let edge = (value == nil) != (state.volumeDrag == nil)
        state.volumeDrag = value
        if let value { onSound?(.volume(value)) }
        if edge { refreshMode() }
    }

    func pickOutput(_ id: UInt32?) {
        if let id { onSound?(.output(id)) }
        state.choosingOutput = id == nil && !state.choosingOutput
    }

    private func swiped(_ event: NSEvent) {
        // The row of outputs scrolls sideways itself.
        guard state.mode == .expanded, state.selectedTab == .music, state.media != nil, !state.choosingOutput, event.window === panel else { return }
        if let action = swipe.take(event) { onMediaAction?(action) }
    }

    /// Calmer on battery started or ended (BatteryCalm).
    public func setCalm(_ calm: Bool) {
        if calm != state.calm { state.calm = calm }
    }

    public func setBeatActive(_ active: Bool) {
        if active != state.beatActive { state.beatActive = active }
    }

    /// Replaces the meters across the top of the open island.
    public func setGauges(_ gauges: [IslandGauge]) {
        guard gauges != state.gauges else { return }
        state.gauges = gauges
        applyFrame()
    }

    /// How long a new prompt holds the island open before it folds back to the notch. The prompt
    /// stays reachable on hover; the island never blocks the screen until answered.
    public static let promptPeek: Duration = .seconds(8)

    /// Replaces the open questions. A new prompt opens the island briefly (see `promptPeek`).
    public func setPrompts(_ prompts: [IslandPrompt]) {
        guard prompts != state.prompts else { return }
        let known = Set(state.prompts.map(\.id))
        let arrived = prompts.contains { !known.contains($0.id) && !$0.muted }
        state.prompts = prompts
        if arrived {
            selectTab(.agents) // an alert always wins
            peek(for: Self.promptPeek)
        }
        let live = Set(prompts.map(\.id))
        state.selections = state.selections.filter { live.contains($0.key) }
        state.shownInFull = state.shownInFull.intersection(live)
        state.customAnswers = state.customAnswers.filter { live.contains($0.key) }
        state.otherOpen = state.otherOpen.filter { live.contains($0.key) }
        // A typed answer just closed its card: nothing else types, so the keyboard goes back.
        if state.otherOpen.isEmpty && state.replyingItemID == nil && !state.launcherOpen
            && !Self.tabTypes(state.selectedTab) {
            releaseKeyboard()
        }
        refreshMode()
    }

    // MARK: - User input

    func pick(promptID: String, group: Int, option: Int) {
        guard let prompt = state.prompts.first(where: { $0.id == promptID }) else { return }
        let updated = prompt.toggling(state.selection(for: prompt), group: group, option: option)
        state.selections[promptID] = updated
        if let action = prompt.actionOnPick, prompt.isComplete(updated) {
            onPromptAction?(promptID, action, updated, state.customAnswers[promptID] ?? [:])
        }
    }

    // MARK: Inline reply

    public func startReply(itemID: String) {
        state.replyingItemID = itemID
        state.replyText = ""
        state.replyError = nil
        refreshMode()
    }

    func setReplyText(_ text: String) { state.replyText = text }

    func cancelReply() {
        state.replyingItemID = nil
        state.replyError = nil
        releaseKeyboard()
        refreshMode()
    }

    func sendReply() {
        guard let id = state.replyingItemID else { return }
        let text = state.replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if let error = onReplySend?(id, text) {
            state.replyError = error
        } else {
            cancelReply()
        }
    }

    // MARK: "Other" answers

    func openOther(promptID: String, group: Int) {
        state.otherOpen[promptID] = group
    }

    func setOther(promptID: String, group: Int, text: String) {
        state.customAnswers[promptID, default: [:]][group] = text
    }

    func submitOther(promptID: String) {
        guard let prompt = state.prompts.first(where: { $0.id == promptID }) else { return }
        let custom = state.customAnswers[promptID] ?? [:]
        let selections = state.selection(for: prompt)
        if let action = prompt.actionOnPick, prompt.isComplete(selections, custom: custom) {
            onPromptAction?(promptID, action, selections, custom)
        }
    }

    /// Drops the island behind ordinary windows for a moment, so a macOS permission prompt (for
    /// example Automation, the first time Chirkut scripts Terminal) is never hidden under it.
    /// OpenNotch's `yieldForSystemPrompt` idea (MIT).
    public func stepAside(for duration: Duration = .seconds(8)) {
        guard let panel else { return }
        panel.level = .normal
        panel.orderBack(nil)
        Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard let panel = self?.panel else { return }
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
            panel.orderFrontRegardless()
            self?.keepStill()
        }
    }

    func showInFull(promptID: String) {
        state.shownInFull.insert(promptID)
        applyFrame()
    }

    func act(promptID: String, actionID: String) {
        guard let prompt = state.prompts.first(where: { $0.id == promptID }) else { return }
        // Never allow a command the user has not seen whole: the first press reveals it.
        if let action = prompt.actions.first(where: { $0.id == actionID }), action.needsFullView,
           prompt.gatedUntilShown, !state.isShownInFull(prompt) {
            showInFull(promptID: promptID)
            return
        }
        onPromptAction?(promptID, actionID, state.selection(for: prompt), state.customAnswers[promptID] ?? [:])
    }

    /// Opens the island briefly (for example when a session finishes), then lets it rest again.
    /// A newer peek extends the current one.
    /// `panel`: the user asked for it (a shortcut), so it opens as the full panel, never a banner.
    /// `asked`: an answer to something the user just did, so it shows even while quiet.
    public func peek(for duration: Duration = .seconds(3), panel: Bool = false, asked: Bool = false) {
        guard panel || asked || !isQuiet() else { return }
        let seconds = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        peekUntil = Date().addingTimeInterval(seconds)
        peekShowsPanel = panel || (peekShowsPanel && state.mode == .expanded)
        refreshMode()
        peekTask?.cancel()
        peekTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.peekUntil = nil
            self?.peekShowsPanel = false
            self?.refreshMode()
        }
    }

    /// While true the island never opens by itself.
    public var isQuiet: () -> Bool = { false } { didSet { creature.isQuiet = isQuiet } }

    private lazy var creature = CreatureController(state: state)

    // The character, for voice (Chirkut's VoiceCommands).
    public var characterIsOn: Bool { creature.isOn }
    public var characterIsOut: Bool { creature.isOut }
    public var onCharacterCall: (() -> Void)? { get { creature.onCall } set { creature.onCall = newValue } }
    public var characterIsSpeaking: () -> Bool { get { creature.isSpeaking } set { creature.isSpeaking = newValue } }
    /// The loudness of the voice being played, for the mouth; nil when there is none to follow.
    public var characterVoiceLevel: () -> Float? { get { CreaturePuppet.voiceLevel } set { CreaturePuppet.voiceLevel = newValue } }
    public func characterObey(_ order: CreatureOrder) { creature.obey(order) }
    /// Sends the character beside `target` (AppKit screen points) to point at it, its window off `avoid`; false when it cannot.
    public func characterPoint(at target: CGRect, avoid: CGRect? = nil) -> Bool { creature.point(at: target, avoid: avoid) }
    public var characterAim: CGRect? { creature.aim }
    public var characterIsPointing: Bool { creature.isPointing }
    /// A nod when it worked, a shrug when nothing changed, nil when unknown.
    public func characterClicked(worked: Bool?) { creature.clicked(worked: worked) }
    public func characterHush() { creature.hush() }
    /// Shows words beside it while it does `act`; `seconds` nil keeps them until the next call.
    public func characterSay(_ text: String, doing act: CreatureAct?, seconds: Double?, choices: [(String, () -> Void)] = [], onPress: (() -> Void)? = nil) {
        creature.say(text, doing: act, seconds: seconds, choices: choices, onPress: onPress)
    }

    /// The current peek was asked for by the user and shows the full panel.
    private var peekShowsPanel = false

    /// Hover timing from the reference research (OpenNotch, boring.notch): a short dwell before
    /// opening, so passing through the menu bar does not pop the island, and a grace period
    /// before closing, so overshooting its edge does not snap it shut.
    public static var hoverOpenDelay: Duration = .milliseconds(250)
    public static var hoverCloseDelay: Duration = .milliseconds(600)
    private var hoverTask: Task<Void, Never>?
    private var pointerInside = false

    /// Development screenshots only: draw the floating card even on a notched screen.
    public static var forceFloating = false

    /// Development screenshots only (CHIRKUT_OPEN_TAB): the pointer never opens the panel.
    public static var ignoresHover = false

    func setHovering(_ hovering: Bool) {
        guard !Self.ignoresHover else { return }
        if hovering, moveLyricsAside(for: NSEvent.mouseLocation) { return }
        pointerInside = hovering
        hoverTask?.cancel()
        if hovering {
            // Over a fullscreen app the island stays shut on hover; alerts still peek.
            guard !state.fullscreen, !isHovering else { return }
            hoverTask = Task { [weak self] in
                try? await Task.sleep(for: Self.hoverOpenDelay)
                guard !Task.isCancelled, let self, self.pointerInside else { return }
                self.isHovering = true
                self.refreshMode()
            }
        } else {
            guard isHovering else { return }
            hoverTask = Task { [weak self] in
                try? await Task.sleep(for: Self.hoverCloseDelay)
                guard !Task.isCancelled, let self, !self.pointerInside else { return }
                self.isHovering = false
                self.state.pinnedOpen = false
                self.refreshMode()
            }
        }
    }

    /// How long the pointer must be away before the lyric line returns.
    static let asideReturn: Duration = .milliseconds(1200)
    private var asideTask: Task<Void, Never>?

    /// The pointer reached the lyric line hanging under the notch, not the notch itself: the line
    /// leaves at once, window included, so a browser tab behind it can be clicked. It returns when
    /// the pointer has been away for a moment. False when the pointer is elsewhere.
    @discardableResult
    func moveLyricsAside(for point: CGPoint) -> Bool {
        guard state.showsLyricStrip, let band = state.geometry?.restingFrame, let frame = currentFrame(),
              point.y < band.minY - (state.floating ? NotchLayout.floatGap : 0) else { return false }
        let zone = frame.insetBy(dx: -12, dy: 0).union(frame.insetBy(dx: -12, dy: 0).offsetBy(dx: 0, dy: -16))
        hoverTask?.cancel()
        pointerInside = false
        state.stripAside = true
        shrinkTask?.cancel()
        if let panel, let target = currentFrame() { panel.setFrame(target, display: true) }
        asideTask?.cancel()
        asideTask = Task { [weak self] in
            var awaySince: ContinuousClock.Instant?
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled, let self else { return }
                if zone.contains(NSEvent.mouseLocation) { awaySince = nil; continue }
                let since = awaySince ?? .now
                awaySince = since
                if since.duration(to: .now) >= Self.asideReturn {
                    self.state.stripAside = false
                    return
                }
            }
        }
        return true
    }

    /// Re-checks whether a fullscreen app covers the island's screen.
    func refreshFullscreen() {
        guard let screen = NSScreen.islandScreen else { return }
        let fullscreen = FullscreenDetector.frontAppIsFullscreen(on: screen)
        guard fullscreen != state.fullscreen else { return }
        state.fullscreen = fullscreen
        applyFrame()
    }

    /// Open while hovered or peeking; resting otherwise. A waiting prompt does not hold it open.
    /// Opened only by a peek, with a banner or a quick request to show, it is that banner alone;
    /// the pointer arriving turns it into the full panel.
    private func refreshMode() {
        let peeking = peekUntil.map { $0 > Date() } ?? false
        let held = isHovering || holdOpen || state.pinnedOpen || state.isKey || state.isDropping || state.scrub != nil || state.volumeDrag != nil
            || state.replyingItemID != nil || state.diffItemID != nil
        let open = held || peeking
        if !open { peekShowsPanel = false }
        state.mode = open ? .expanded : .resting
        state.presentation = open && !held && !peekShowsPanel && (state.banner != nil || state.quickPrompt != nil)
            ? .banner : .panel
        applyFrame()
    }

    private var activityTask: Task<Void, Never>?

    /// Something the user is in the middle of keeps the island open: the prompter while it runs
    /// or is locked. The pointer leaving does not close it.
    private var holdOpen = false

    public func setHomeEditing(_ editing: Bool) {
        state.homeEditing = editing
        setHoldOpen(editing)
    }

    public func setHoldOpen(_ hold: Bool) {
        guard hold != holdOpen else { return }
        holdOpen = hold
        refreshMode()
    }

    /// Applies Settings › Appearance: type, colour, theme, size, motion and hover delay.
    public func setAppearance(_ appearance: IslandAppearance) {
        let displayChanged = appearance.display != IslandStyle.current.display
        IslandStyle.current = appearance
        creature.setOn(appearance.creature && panel != nil)
        if displayChanged && panel != nil { layout() }
        Self.hoverOpenDelay = appearance.hoverDuration
        state.appearance = appearance
    }

    /// Shows a sideways live activity on the resting island for `duration`.
    public func showActivity(_ activity: IslandActivity, for duration: Duration = .seconds(4)) {
        state.activity = activity
        activityTask?.cancel()
        activityTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled, self?.state.activity?.id == activity.id else { return }
            self?.state.activity = nil
        }
    }

    private func layout() {
        guard let screen = NSScreen.islandScreen else { return }
        state.geometry = screen.notchGeometry
        state.screenWidth = screen.frame.width
        state.floating = Self.forceFloating || state.geometry?.kind == .floatingPill

        if panel == nil {
            let panel = NotchPanel(contentRect: currentFrame() ?? .zero)
            panel.onDrag = { [weak self] drag in self?.drag(drag) ?? false }
            panel.onEscape = { [weak self] in self?.escape() }
            let root = NotchView(
                state: state,
                onHover: { [weak self] hovering in self?.setHovering(hovering) },
                onAction: { [weak self] promptID, actionID in self?.act(promptID: promptID, actionID: actionID) },
                onShowInFull: { [weak self] promptID in self?.showInFull(promptID: promptID) },
                onPick: { [weak self] promptID, group, option in
                    self?.pick(promptID: promptID, group: group, option: option)
                },
                onItemTap: { [weak self] itemID in self?.onItemTap?(itemID) },
                onSelectTab: { [weak self] tab in self?.selectTab(tab) },
                tabContent: { [weak self] tab in self?.tabViews[tab] },
                onItemReply: { [weak self] itemID in self?.startReply(itemID: itemID) },
                onItemDiff: { [weak self] itemID in self?.toggleDiff(itemID: itemID) },
                onOpenFile: { [weak self] path in self?.onOpenFile?(path) },
                onReplyText: { [weak self] text in self?.setReplyText(text) },
                onReplySend: { [weak self] in self?.sendReply() },
                onReplyCancel: { [weak self] in self?.cancelReply() },
                onOpenOther: { [weak self] promptID, group in self?.openOther(promptID: promptID, group: group) },
                onOtherText: { [weak self] promptID, group, text in self?.setOther(promptID: promptID, group: group, text: text) },
                onOtherSubmit: { [weak self] promptID in self?.submitOther(promptID: promptID) },
                onItemHover: { [weak self] itemID, hovering in
                    guard let self else { return }
                    if hovering { self.state.hoveredItemID = itemID }
                    else if self.state.hoveredItemID == itemID { self.state.hoveredItemID = nil }
                },
                onMediaAction: { [weak self] action in self?.onMediaAction?(action) },
                onSecondMediaAction: { [weak self] action in self?.onSecondMediaAction?(action) },
                onVolume: { [weak self] fraction in self?.dragVolume(fraction) },
                onOutput: { [weak self] id in self?.pickOutput(id) },
                onScrub: { [weak self] fraction in self?.setScrub(fraction) },
                onScrubEnd: { [weak self] in self?.finishScrub() },
                onToggleSetting: { [weak self] setting in self?.onToggleSetting?(setting) },
                onBannerAction: { [weak self] actionID in self?.pressBanner(actionID) },
                onBulkReview: { [weak self] in self?.toggleBulkReview() },
                onItemMute: { [weak self] id in self?.onToggleMute?(id) },
                onItemStop: { [weak self] id in self?.pressStop(itemID: id) },
                onOpenLauncher: { [weak self] in self?.openLauncher() },
                onCloseLauncher: { [weak self] in self?.closeLauncher() },
                onLaunchAgent: { [weak self] id in self?.setLaunchAgent(id) },
                onLaunchProject: { [weak self] path in self?.setLaunchProject(path) },
                onLaunchWorktree: { [weak self] on in self?.setLaunchWorktree(on) },
                onLaunchPrompt: { [weak self] text in self?.setLaunchPrompt(text) },
                onLaunchStart: { [weak self] in self?.startLaunch() },
                onChooseFolder: { [weak self] in self?.onChooseFolder?() },
                onItemCompact: { [weak self] id in self?.pressCompact(itemID: id) },
                onBulkConfirm: { [weak self] in self?.confirmBulkAllow() }
            )
            panel.contentView = NSHostingView(rootView: root)
            panel.orderFrontRegardless()
            self.panel = panel
            keepStill()
            creature.setOn(IslandStyle.current.creature)
            observeSize()
            watchPosition()
        }
        applyFrame()
    }

    /// The open island's size: a prompt card of `promptHeight` (if any) plus item rows, or the
    /// item rows alone (one row for the empty message).
    static func expandedSize(
        itemCount: Int, promptHeight: CGFloat? = nil, hasGauges: Bool = false, hasMedia: Bool = false,
        isReplying: Bool = false, hasDiff: Bool = false, hasNote: Bool = false, restingHeight: CGFloat
    ) -> CGSize {
        var height: CGFloat
        if let promptHeight {
            let rows = CGFloat(min(itemCount, maxRowsBesidePrompt))
            height = restingHeight + 14 + promptHeight + rows * rowHeight + 14
        } else {
            let rows = CGFloat(min(max(itemCount, 1), maxVisibleRows))
            height = restingHeight + 14 + rows * rowHeight + 14
        }
        if hasGauges { height += gaugeRowHeight }
        if isReplying { height += replyRowHeight }
        if hasDiff { height += diffCardHeight }
        if hasNote { height += noteRowHeight }
        if hasMedia {
            height += mediaRowHeight
            // With media but no agents, drop the "No agents running." row.
            if itemCount == 0 && promptHeight == nil { height -= rowHeight }
        }
        return CGSize(width: expandedWidth, height: height)
    }

    /// The window: the island's shape, plus the floating tab bar under it when open.
    private func currentFrame() -> CGRect? {
        guard let geometry = state.geometry else { return nil }
        let island = state.islandSize
        let tabBar = state.showsTabBar
        let size = CGSize(
            width: max(island.width, tabBar ? 440 : 0),
            height: island.height + (tabBar ? NotchLayout.tabBarGap + NotchLayout.tabBarHeight + 6 : 0)
                + (state.floating ? NotchLayout.floatGap : 0)
        )
        return geometry.expandedFrame(size: size)
    }

    // MARK: Position

    private static let log = Logger(subsystem: "app.chirkut", category: "position")
    private var positionTask: Task<Void, Never>?

    /// macOS sometimes leaves the island lower than where Chirkut put it, by the menu bar's height
    /// (logged 2026-12-07 on macOS 27.3: the panel's own frame had moved). A move is undone at once;
    /// in case one comes without an event, the window server is also asked where the window really
    /// is every 3 s: one small query.
    private func watchPosition() {
        keyObservers.append(NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.moved() }
        })
        positionTask = Task { [weak self] in
            var misplaced = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3), tolerance: .seconds(1))
                guard let self else { return }
                misplaced = self.positionOffset() == nil ? 0 : misplaced + 1
                // Twice in a row: never mid-animation.
                if misplaced >= 2 { self.putBack(attempt: misplaced - 1) }
            }
        }
    }

    private var lastFix = Date.distantPast
    /// For the tester's report.
    public private(set) var timesPutBack = 0

    /// At most twice a second, so nothing that insists on the move can start a fight; the 3 s check
    /// still follows up.
    private func moved() {
        guard !state.fullscreen, let panel, let target = currentFrame(), abs(panel.frame.maxY - target.maxY) > 1,
              Date().timeIntervalSince(lastFix) > 0.5 else { return }
        lastFix = Date()
        Task { [weak self] in self?.putBack(attempt: 1) }
    }

    /// How far below its place the window really is; nil when it is right, or over a fullscreen app,
    /// where macOS moves it with the menu bar on purpose.
    private func positionOffset() -> CGFloat? {
        guard !state.fullscreen, let panel, panel.isVisible, let target = currentFrame(), let primary = NSScreen.screens.first,
              let info = (CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(panel.windowNumber)) as? [[String: Any]])?.first,
              let bounds = (info[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) })
        else { return nil }
        return Self.offset(windowTop: bounds.minY, targetTop: primary.frame.maxY - target.maxY)
    }

    /// Both measured down from the top of the main screen.
    static func offset(windowTop: CGFloat, targetTop: CGFloat) -> CGFloat? {
        abs(windowTop - targetTop) > 1 ? windowTop - targetTop : nil
    }

    /// AppKit ignores a frame it believes is already set, so move away by a point and back; if that
    /// was not enough, take the window off screen and show it again.
    private func putBack(attempt: Int) {
        guard let panel, let target = currentFrame() else { return }
        timesPutBack += 1
        Self.log.notice("island misplaced, attempt \(attempt); AppKit frame \(panel.frame.debugDescription, privacy: .public), wanted \(target.debugDescription, privacy: .public)")
        if attempt > 1 { panel.orderOut(nil) }
        panel.setFrame(target.offsetBy(dx: 0, dy: -1), display: false)
        panel.setFrame(target, display: true)
        if attempt > 1 { panel.orderFrontRegardless(); keepStill() }
    }

    /// Development (CHIRKUT_MISPLACE=1): drops the window by the menu bar's height, to see it return.
    public func misplace() { panel.map { $0.setFrameOrigin(CGPoint(x: $0.frame.minX, y: $0.frame.minY - 33)) } }

    private var shrinkTask: Task<Void, Never>?

    /// Grows the window at once and shrinks it only after the shape's animation has finished, so
    /// the island animates inside a window that is always big enough (the shape is centred and
    /// pinned to the top, so a union of frames keeps it in place).
    private func applyFrame() {
        guard let panel, let target = currentFrame() else { return }
        shrinkTask?.cancel()
        let current = panel.frame
        if current.isEmpty || target.contains(current) {
            panel.setFrame(target, display: true, animate: false)
            return
        }
        panel.setFrame(current.union(target), display: true, animate: false)
        shrinkTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(560))
            guard !Task.isCancelled, let self, let panel = self.panel, let frame = self.currentFrame() else { return }
            panel.setFrame(frame, display: true, animate: false)
        }
    }

    /// Re-applies the frame whenever what the island shows changes its size.
    private func observeSize() {
        withObservationTracking {
            _ = state.islandSize
            _ = state.showsTabBar
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.applyFrame()
                self?.observeSize()
            }
        }
    }
}
