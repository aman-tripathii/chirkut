import CoreGraphics

/// How much the Chat tab has to show.
public enum ChatRoom: Equatable, Sendable {
    /// Nothing asked yet: one line and the field.
    case empty
    /// No model to answer yet: why, and a button.
    case setup
    case talking
}

/// The island's size in every state (docs/NOTCH-V3.md, Shell). Size follows content: each tab and
/// each Agents view has its own size, so the open island never shows empty black.
///
/// Sizes include both shoulders. Figures come from the reference set at about 1.4 px per point.
@MainActor
enum NotchLayout {
    static let restingShoulder: CGFloat = 6
    static let openShoulder: CGFloat = 10
    static let openRadius: CGFloat = 32
    static let restingRadius: CGFloat = 10
    /// The floating card's distance from the top of a screen without a notch.
    static let floatGap: CGFloat = 6

    /// The menu around the notch: half of the tabs against each side of the cutout, so the open
    /// island stays narrow and no icon moves from tab to tab.
    static let menuIcon: CGFloat = 26
    static let menuSpacing: CGFloat = 1
    /// From the island's edge to the menu, and from the menu to the cutout.
    static let menuEdge: CGFloat = 14
    static let menuGap: CGFloat = 6
    /// Both usage meters and New session, where the strip has this much left over.
    static let menuExtras: CGFloat = 190
    /// The same in a line under the tab, where it does not.
    static let agentRowHeight: CGFloat = 20

    /// One side of the menu: the bigger half of `tabs` icons.
    static func menuSide(tabs: Int) -> CGFloat {
        let icons = CGFloat((tabs + 1) / 2)
        return icons * menuIcon + max(icons - 1, 0) * menuSpacing
    }

    /// The narrowest open island that holds the menu, shoulders included.
    static func menuWidth(cutout: CGFloat, tabs: Int) -> CGFloat {
        cutout + 2 * (menuSide(tabs: tabs) + menuGap + menuEdge + openShoulder)
    }
    static let outputRowHeight: CGFloat = 26
    static let secondPlayerHeight: CGFloat = 34
    /// Room under the content inside the island, and above it under the notch band.
    static let contentTop: CGFloat = 8
    static let contentBottom: CGFloat = 18

    /// What the open island has to show; everything the size depends on.
    struct Content: Equatable {
        enum Agents: Equatable {
            /// A request waits: the session column (`columnHeight`) beside its card (`cardHeight`).
            case prompt(cardHeight: CGFloat, wide: Bool, columnHeight: CGFloat)
            /// A session just finished: the Progress column ending in "Done" beside its answer card.
            case done(cardHeight: CGFloat, columnHeight: CGFloat)
            case launcher
            case diff(rows: Int)
            case empty
            /// The session list: rows, the working session's step lines, and extras.
            case list(rows: Int, stepLines: Int, doneLines: Int, doneReply: Bool = false, replying: Bool)
        }

        var tab: IslandTab = .agents
        var chat: ChatRoom = .talking
        /// Selected text or files wait above the chat's field.
        var chatHasExtra = false
        var agents: Agents = .empty
        var hasMedia = false
        /// The row of sound outputs to choose from, and the row of a second player.
        var choosesOutput = false
        var hasSecondMedia = false
        /// The Music tab shows its three lyric lines.
        var hasLyrics = false
        /// Only a one-line note instead ("Waiting for lyrics", "No lyrics for this song").
        var lyricsNoteOnly = false
        var hasBanner = false
        var hasNote = false
        /// The Home tab's widget editor is open (adds its row of tiles).
        var homeEditing = false
    }

    /// The Home tab's width for its widgets: their columns and the dividers between them.
    /// While editing: room for the widest set Home can show, so ticking one on never squeezes the row.
    static var editingWidgets: [IslandAppearance.HomeWidget] {
        Array(IslandAppearance.HomeWidget.allCases.sorted { $0.width > $1.width }.prefix(IslandAppearance.HomeWidget.maxShown))
    }

    /// The widgets that fit side by side on a screen `screenWidth` wide, in order; always at least
    /// one. A 13-inch MacBook Air at its largest text setting is only 1024 pt wide.
    static func fitting(_ widgets: [IslandAppearance.HomeWidget], screenWidth: CGFloat) -> [IslandAppearance.HomeWidget] {
        var shown = widgets
        while shown.count > 1, homeWidth(shown) + 2 * openShoulder + screenMargin > screenWidth { shown.removeLast() }
        return shown
    }

    /// Kept free beside the open island, both sides together.
    static let screenMargin: CGFloat = 8

    static func homeWidth(_ widgets: [IslandAppearance.HomeWidget]) -> CGFloat {
        widgets.reduce(0) { $0 + $1.width } + CGFloat(max(widgets.count - 1, 0)) * 33 + 64 + IslandAppearance.HomeWidget.editGutter
    }

    /// The open island's shape size for `content`, with the notch band of `restingHeight` on top.
    static func openSize(_ content: Content, restingHeight: CGFloat,
                         appearance: IslandAppearance = IslandStyle.current, screenWidth: CGFloat = .infinity) -> CGSize {
        var width: CGFloat
        var body: CGFloat
        switch content.tab {
        case .agents:
            switch content.agents {
            case .prompt(let card, let wide, let column):
                width = wide ? 720 : 680
                body = max(card, column)
            case .done(let card, let column):
                width = 680; body = max(card, column)
            case .launcher:
                width = 600; body = 222
            case .diff(let rows):
                width = 640; body = 230 + CGFloat(min(rows, 2)) * 44 + 6
            case .empty:
                width = 440; body = 84
            case .list(let rows, let stepLines, let doneLines, let doneReply, let replying):
                width = 540
                body = CGFloat(min(max(rows, 1), 5)) * 44
                if stepLines > 0 { body += CGFloat(stepLines) * 17 + 8 }
                if doneLines > 0 { body += CGFloat(doneLines) * 17 + 10 }
                if doneReply { body += 24 }
                if replying { body += 52 }
            }
        case .music:
            width = content.hasMedia ? 480 : 440
            body = content.hasMedia ? 162 : 84
            if content.hasMedia && content.choosesOutput { body += outputRowHeight + 12 }
            if content.hasMedia && content.hasSecondMedia { body += secondPlayerHeight + 12 }
            if content.hasMedia && content.hasLyrics { body += content.lyricsNoteOnly ? 30 : 82 }
        case .home:
            // While editing, room for every widget, so ticking one on never squeezes the row.
            width = max(homeWidth(content.homeEditing ? editingWidgets : fitting(appearance.homeWidgets, screenWidth: screenWidth)), 460)
            body = 138
            if content.homeEditing { body += 96 }
        case .prompter:
            width = 740; body = 238
        case .chat:
            width = 500
            switch content.chat {
            case .talking: body = 300
            case .empty: body = 134
            case .setup: body = 200
            }
            if content.chat != .talking && content.chatHasExtra { body += 54 }
        case .calendar:
            width = 480; body = 270
        case .clipboard:
            width = 540; body = 300
        case .shelf:
            width = 500; body = 206
        case .settings:
            // Two agent rows, five quick settings, the Accessibility line and the button.
            width = 440; body = 336
        }
        if content.hasBanner { body += 60 }
        if content.hasNote { body += 22 }
        // Text size grows the rows a little; the width setting scales the panel.
        // Music is mostly art and buttons, which keep their size, so smaller text does not make it shorter.
        let scale = 1 + CGFloat(appearance.textOffset) * 0.04
        body *= content.tab == .music && content.hasMedia ? max(scale, 1) : scale
        // Home's columns have fixed widths, so Compact would cut them.
        width *= content.tab == .home ? max(appearance.width.scale, 1) : appearance.width.scale
        return CGSize(width: min(width.rounded() + 2 * openShoulder, screenWidth - screenMargin),
                      height: restingHeight + contentTop + body + contentBottom)
    }

    /// The card height of a request in the Agents tab (the reference's "Run command?" card): a short
    /// command's card hugs its lines; long bodies and choices get a fixed, scrolling height.
    static func cardHeight(layout: IslandPrompt.Layout, choiceGroups: Int, shownInFull: Bool, gated: Bool,
                           bodyLines: Int = 1) -> CGFloat {
        if gated && shownInFull { return 250 }
        switch layout {
        case .standard: return 96 + CGFloat(min(max(bodyLines, 1), 12)) * 17
        case .long: return 250
        case .choices: return min(330, 70 + CGFloat(choiceGroups) * 92)
        }
    }

    /// Lines a monospaced command takes in the card (about 38 characters a line at 330 pt).
    static func bodyLines(_ text: String, perLine: Int = 38) -> Int {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .reduce(0) { $0 + max(1, ($1.count + perLine - 1) / perLine) }
    }

    /// The banner alone (the Claude finished, AirPods and permission images): one row, no tabs.
    static func bannerSize(restingHeight: CGFloat) -> CGSize {
        CGSize(width: (460 * IslandStyle.current.width.scale).rounded() + 2 * openShoulder,
               height: restingHeight + contentTop + 58 + contentBottom)
    }

    /// The resting island with the current lyric line under it (the lyrics Highlight image).
    static let lyricStripHeight: CGFloat = 30

    /// Each side of a sideways live activity (the Charging image).
    static let activityWing: CGFloat = 150
    /// Each side of a compact activity (charging): just room for a battery or a percent.
    static let compactActivityWing: CGFloat = 58

    /// The finished card: up to three lines of the answer, then the reply row.
    static func doneCardHeight(answerLines: Int) -> CGFloat {
        24 + CGFloat(min(max(answerLines, 1), 3)) * 18 + 10 + 32
    }

    /// The Progress column: its label, the session's title row, the step rows, the other sessions.
    static func columnHeight(stepRows: Int, otherRows: Int) -> CGFloat {
        17 + 8 + 24 + 8 + CGFloat(stepRows) * 24 + CGFloat(otherRows) * 22
    }
}

extension NotchState {
    /// What the open island currently shows, reduced to what its size depends on.
    var openContent: NotchLayout.Content {
        var content = NotchLayout.Content(tab: selectedTab, hasMedia: media != nil, choosesOutput: choosingOutput && sound != nil, hasSecondMedia: secondMedia != nil,
                                          hasLyrics: appearance.lyrics && lyrics != nil,
                                          lyricsNoteOnly: lyrics?.status != .found && lyrics?.status != .plain,
                                          hasBanner: banner != nil, hasNote: note != nil,
                                          homeEditing: homeEditing)
        if selectedTab == .chat { (content.chat, content.chatHasExtra) = chatRoom() }
        guard selectedTab == .agents else { return content }
        if let done = doneFocus {
            let others = items.filter { $0.id != done.id }.count
            content.agents = .done(
                cardHeight: NotchLayout.doneCardHeight(answerLines: NotchLayout.bodyLines(done.answer ?? "", perLine: 44)),
                columnHeight: NotchLayout.columnHeight(stepRows: min(done.steps.count, 4) + 1,
                                                       otherRows: min(others, NotchController.maxRowsBesidePrompt)))
        } else if let prompt = prompts.first {
            let card = NotchLayout.cardHeight(layout: prompt.layout, choiceGroups: prompt.choices.count,
                                              shownInFull: isShownInFull(prompt), gated: prompt.gatedUntilShown,
                                              bodyLines: NotchLayout.bodyLines(prompt.body))
            let focus = sessionFocus(for: prompt)
            let column = NotchLayout.columnHeight(
                stepRows: min(focus.focused?.steps.count ?? 0, 4) + 1,
                otherRows: min(focus.others.count, NotchController.maxRowsBesidePrompt) + (prompts.count > 1 ? 1 : 0)
                    + (bulkAllow?.isOffered == true ? 1 : 0))
            content.agents = .prompt(cardHeight: bulkReviewOpen ? 250 : card,
                                     wide: prompt.layout != .standard || bulkReviewOpen, columnHeight: column)
        } else if launcherOpen, launcher != nil {
            content.agents = .launcher
        } else if let id = diffItemID, items.contains(where: { $0.id == id && $0.diff != nil }) {
            content.agents = .diff(rows: items.count)
        } else if items.isEmpty {
            content.agents = .empty
        } else {
            let visible = items.prefix(NotchController.maxVisibleRows)
            let working = visible.first { $0.status == .working }
            let stepLines = (working.map { min($0.steps.count, 4) } ?? 0) + visible.reduce(0) { $0 + $1.helperLines.count }
            var doneLines = 0, doneReply = false
            if let done = latestDone, visible.contains(where: { $0.id == done.id }) {
                doneLines = done.steps.isEmpty ? 0 : min(done.steps.count, 3) + 1
                doneReply = done.canReply
            }
            content.agents = .list(rows: visible.count, stepLines: stepLines, doneLines: doneLines, doneReply: doneReply,
                                   replying: replyingItemID != nil)
        }
        return content
    }

    /// What the resting island shows beside the cutout (Settings: "When closed, show").
    public enum RestingContent: Equatable, Sendable { case none, agents, music, both }

    public var restingContent: RestingContent {
        let hasAgents = !items.isEmpty, hasMusic = media != nil
        switch appearance.resting {
        case .automatic: return hasAgents ? .agents : hasMusic ? .music : .none
        case .agents: return hasAgents ? .agents : .none
        case .music: return hasMusic ? .music : .none
        case .both: return hasAgents && hasMusic ? .both : hasAgents ? .agents : hasMusic ? .music : .none
        }
    }

    /// The lyric line hangs under the resting island. It steps aside while the pointer is there,
    /// so what it covers (browser tabs) can be clicked.
    public var showsLyricStrip: Bool { showsClosedLyrics && (appearance.lyricPlace == .under || floating) && !stripAside }

    /// The lyric line sits beside the cutout. A screen without a notch has no cutout to sit beside.
    public var showsLyricWings: Bool { showsClosedLyrics && appearance.lyricPlace == .beside && !floating }

    /// The resting island shows the current lyric line: music showing and playing with lyrics
    /// found, no activity using the space, and the setting on.
    private var showsClosedLyrics: Bool {
        mode == .resting && !fullscreen && activity == nil
            && (restingContent == .music || restingContent == .both) && appearance.lyricsUnderNotch
            && media?.isPlaying == true && lyrics?.status == .found
    }


    /// The plan usage meters beside the notch on the selected tab.
    var stripGauges: [IslandGauge] { appearance.showMeters && selectedTab.showsAgentStrip ? gauges : [] }

    /// New session shows on the tabs about agents, when there is one to start.
    var canStartSession: Bool { selectedTab.showsAgentStrip && launcher.map { !$0.agents.isEmpty } ?? false }

    /// The menu has room for the meters and New session on an island this wide.
    func menuHoldsExtras(width: CGFloat) -> Bool {
        let inner = width - 2 * (NotchLayout.menuEdge + NotchLayout.openShoulder)
        let side = NotchLayout.menuSide(tabs: visibleTabs.count)
        // Without a notch the strip is one line, with the open tab's name in it.
        if floating { return inner - 2 * side - 80 >= NotchLayout.menuExtras }
        let cutout = (geometry?.restingFrame.width ?? 200) + 2 * NotchLayout.menuGap
        return (inner - cutout) / 2 - side >= NotchLayout.menuExtras
    }

    /// The meters and New session get their own line under the tab.
    func showsAgentRow(width: CGFloat) -> Bool {
        (!stripGauges.isEmpty || canStartSession) && !menuHoldsExtras(width: width)
    }

    /// Home's widgets that fit this screen.
    public func fittingWidgets(_ widgets: [IslandAppearance.HomeWidget]) -> [IslandAppearance.HomeWidget] {
        NotchLayout.fitting(widgets, screenWidth: screenWidth)
    }

    /// True while the open island shows its menu beside the cutout.
    var showsMenu: Bool { mode == .expanded && presentation == .panel && visibleTabs.count > 1 }

    /// The session the Agents tab centres on once it finished (the reference's "Done" view): the
    /// latest finish, while nothing else is working or waiting and no other view is open.
    public var doneFocus: IslandItem? {
        guard prompts.isEmpty, !launcherOpen, diffItemID == nil,
              !items.contains(where: { [.working, .needsYou, .failed].contains($0.status) }) else { return nil }
        return latestDone
    }

    /// A request simple enough to answer from the banner (the permission image): a short command
    /// with a primary answer, nothing to pick, nothing cut off.
    public var quickPrompt: IslandPrompt? {
        guard let prompt = prompts.first, prompt.layout == .standard, !prompt.gatedUntilShown,
              prompt.choices.isEmpty, prompt.actions.contains(where: { $0.role == .primary }) else { return nil }
        return prompt
    }

    /// The island's shape size right now, shoulders included.
    var islandSize: CGSize {
        let resting = geometry?.restingFrame.size ?? NotchGeometry.pillSize
        switch mode {
        case .expanded:
            if presentation == .banner { return NotchLayout.bannerSize(restingHeight: resting.height) }
            var size = NotchLayout.openSize(openContent, restingHeight: resting.height, screenWidth: screenWidth)
            if showsMenu {
                size.width = min(max(size.width, NotchLayout.menuWidth(cutout: resting.width, tabs: visibleTabs.count)), screenWidth - NotchLayout.screenMargin)
                if showsAgentRow(width: size.width) { size.height += NotchLayout.agentRowHeight + 6 }
            }
            return size
        case .resting:
            if fullscreen { return resting }
            if let activity {
                let wing = activity.isCompact ? NotchLayout.compactActivityWing : NotchLayout.activityWing
                return CGSize(width: resting.width + 2 * wing + 2 * NotchLayout.restingShoulder,
                              height: resting.height)
            }
            if showsLyricStrip && restingContent == .music {
                return CGSize(width: resting.width + 2 * appearance.closedLyricWing + 2 * NotchLayout.restingShoulder,
                              height: resting.height + NotchLayout.lyricStripHeight)
            }
            if showsLyricWings {
                let icons = restingContent == .both ? appearance.closedBothWing : appearance.closedSlot
                return CGSize(width: resting.width + 2 * (icons + appearance.closedLyricText) + 2 * NotchLayout.restingShoulder,
                              height: resting.height)
            }
            switch restingContent {
            case .none: return resting
            case .both:
                return CGSize(width: resting.width + 2 * (showsLyricStrip ? appearance.closedLyricWing : appearance.closedBothWing)
                                  + 2 * NotchLayout.restingShoulder,
                              height: resting.height + (showsLyricStrip ? NotchLayout.lyricStripHeight : 0))
            case .agents, .music:
                return CGSize(width: resting.width + 2 * appearance.closedSlot + 2 * NotchLayout.restingShoulder,
                              height: resting.height)
            }
        }
    }

    /// The shoulder and bottom radius for the current mode. The floating card has none.
    var islandShoulder: CGFloat {
        if floating { return 0 }
        return switch mode {
        case .expanded: NotchLayout.openShoulder
        case .resting: (fullscreen || (restingContent == .none && activity == nil)) ? 0 : NotchLayout.restingShoulder
        }
    }
}
