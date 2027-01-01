import AppKit
import SwiftUI

/// The island's look: a black shape hugging the top edge with rounded bottom corners.
///
/// At rest with items: a status dot left of the cutout and a count right of it. Open: a prompt
/// card when something waits for the user, then one row per item, most urgent first.
struct NotchView: View {
    let state: NotchState
    let onHover: (Bool) -> Void
    let onAction: (String, String) -> Void
    let onShowInFull: (String) -> Void
    let onPick: (String, Int, Int) -> Void
    let onItemTap: (String) -> Void
    let onSelectTab: (IslandTab) -> Void
    let tabContent: (IslandTab) -> AnyView?
    let onItemReply: (String) -> Void
    let onItemDiff: (String) -> Void
    let onOpenFile: (String) -> Void
    let onReplyText: (String) -> Void
    let onReplySend: () -> Void
    let onReplyCancel: () -> Void
    let onOpenOther: (String, Int) -> Void
    let onOtherText: (String, Int, String) -> Void
    let onOtherSubmit: (String) -> Void
    let onItemHover: (String, Bool) -> Void
    let onMediaAction: (IslandMedia.Action) -> Void
    let onSecondMediaAction: (IslandMedia.Action) -> Void
    /// The volume while it is dragged, nil when let go.
    let onVolume: (Double?) -> Void
    /// A sound output, or nil to show or hide the list.
    let onOutput: (UInt32?) -> Void
    let onScrub: (Double?) -> Void
    let onScrubEnd: () -> Void
    let onToggleSetting: (WritableKeyPath<IslandAppearance, Bool>) -> Void
    let onBannerAction: (String) -> Void
    let onBulkReview: () -> Void
    let onItemMute: (String) -> Void
    let onItemStop: (String) -> Void
    let onOpenLauncher: () -> Void
    let onCloseLauncher: () -> Void
    let onLaunchAgent: (String) -> Void
    let onLaunchProject: (String) -> Void
    let onLaunchWorktree: (Bool) -> Void
    let onLaunchPrompt: (String) -> Void
    let onLaunchStart: () -> Void
    let onChooseFolder: () -> Void
    let onItemCompact: (String) -> Void
    let onBulkConfirm: () -> Void

    private var isExpanded: Bool { state.mode == .expanded }
    private var restingHeight: CGFloat { state.geometry?.restingFrame.height ?? 32 }

    private var shape: IslandShape {
        let bottom = isExpanded ? CGFloat(IslandStyle.current.cornerRadius)
            : state.showsLyricStrip ? 16 : NotchLayout.restingRadius
        guard state.floating else { return IslandShape(bottomRadius: bottom, shoulder: state.islandShoulder) }
        // The floating card: a capsule at rest, every corner round when open.
        let radius = isExpanded ? CGFloat(IslandStyle.current.cornerRadius) : restingHeight / 2
        return IslandShape(bottomRadius: state.showsLyricStrip && !isExpanded ? 16 : radius, shoulder: 0,
                           topRadius: radius)
    }

    /// Stageshow's island timing: grow 0.5 s with a slight overshoot; shrink 0.38 s, 0.12 s late,
    /// so the content has cleared first.
    private var islandAnimation: Animation? {
        switch IslandStyle.current.motion {
        case .lively: isExpanded ? .spring(duration: 0.5, bounce: 0.18) : .spring(duration: 0.38, bounce: 0).delay(0.12)
        case .calm: isExpanded ? .easeOut(duration: 0.28) : .easeIn(duration: 0.22).delay(0.08)
        case .off: nil
        }
    }

    /// Content arrives after its container and leaves before it.
    private var contentTransition: AnyTransition {
        .asymmetric(
            insertion: .opacity.combined(with: .scale(scale: 0.97, anchor: .top))
                .animation(.easeOut(duration: 0.22).delay(0.16)),
            removal: .opacity.animation(.easeOut(duration: 0.1))
        )
    }

    var body: some View {
        VStack(spacing: NotchLayout.tabBarGap) {
            island
                .frame(width: state.islandSize.width, height: state.islandSize.height)
                .onHover(perform: onHover)
            if state.showsTabBar {
                TabBar(tabs: state.visibleTabs, selected: state.selectedTab, waiting: !state.prompts.isEmpty,
                       onSelect: onSelectTab)
                    .frame(height: NotchLayout.tabBarHeight)
                    .onHover(perform: onHover)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .offset(y: -10))
                            .animation(.spring(duration: 0.45, bounce: 0.15).delay(0.12)),
                        removal: .opacity.animation(.easeOut(duration: 0.12))))
            }
        }
        .padding(.top, state.floating ? NotchLayout.floatGap : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(islandAnimation, value: state.islandSize)
        .animation(islandAnimation, value: isExpanded)
        .animation(.easeInOut(duration: 0.2), value: state.items)
        .id(state.appearance)
        .accessibilityIdentifier("notch-island")
    }

    private var island: some View {
        ZStack(alignment: .top) {
            if isExpanded {
                IslandGlass(shape: shape, floating: state.floating, solid: !isExpanded)
                    .transition(.opacity.animation(.easeOut(duration: 0.2)))
            } else {
                shape.fill(.black)
            }

            if isExpanded && state.presentation == .banner {
                peekBanner
                    .padding(.top, restingHeight + NotchLayout.contentTop)
                    .padding(.horizontal, 20 + NotchLayout.openShoulder)
                    .padding(.bottom, NotchLayout.contentBottom)
                    .transition(contentTransition)
            } else if isExpanded {
                // The band beside the cutout: status that would otherwise leave it empty.
                NotchStrip(gauges: state.stripGauges, cutoutWidth: state.geometry?.restingFrame.width ?? 200,
                           canStartSession: state.selectedTab.showsAgentStrip && state.launcher.map { !$0.agents.isEmpty } ?? false,
                           onNewSession: onOpenLauncher)
                    .frame(height: restingHeight)
                    .padding(.horizontal, 22 + NotchLayout.openShoulder)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .transition(contentTransition)
                VStack(spacing: 6) {
                    if let note = state.note {
                        Text(note)
                            .font(.island(11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.7))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(height: NotchController.noteRowHeight)
                            .transition(.opacity)
                            .accessibilityIdentifier("island-note")
                    }
                    if let banner = state.banner {
                        BannerRow(banner: banner, onAction: onBannerAction)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    tabBody
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
                .padding(.top, restingHeight + NotchLayout.contentTop)
                .padding(.horizontal, 22 + NotchLayout.openShoulder)
                .padding(.bottom, NotchLayout.contentBottom)
                .transition(contentTransition)
                .id(state.selectedTab)
            } else if state.fullscreen {
                EmptyView()
            } else if let activity = state.activity {
                ActivityRow(activity: activity, cutoutWidth: state.geometry?.restingFrame.width ?? 200)
                    .padding(.horizontal, NotchLayout.restingShoulder + 12)
                    .frame(height: restingHeight)
                    .transition(.opacity.animation(.easeOut(duration: 0.2).delay(0.12)))
                    .id(activity.id)
            } else if state.restingContent == .both, let headline = state.items.headlineStatus, let media = state.media {
                VStack(spacing: 0) {
                    compactBoth(headline, media: media)
                        .padding(.horizontal, NotchLayout.restingShoulder + 10)
                        .frame(height: restingHeight)
                        .overlay { lyricWings(media, icons: IslandStyle.current.closedBothWing) }
                    if state.showsLyricStrip, let lyrics = state.lyrics {
                        LyricStrip(lyrics: lyrics, media: media)
                            .padding(.horizontal, 18 + NotchLayout.restingShoulder)
                            .frame(height: NotchLayout.lyricStripHeight - 6)
                            .transition(.opacity.animation(.easeOut(duration: 0.2).delay(0.15)))
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
                .transition(.opacity)
            } else if state.restingContent == .agents, let headline = state.items.headlineStatus {
                compactContent(headline)
                    .padding(.horizontal, NotchLayout.restingShoulder)
                    .frame(height: restingHeight)
                    .transition(.opacity)
            } else if state.restingContent == .music, let media = state.media {
                VStack(spacing: 0) {
                    compactMedia(media)
                        .padding(.horizontal, NotchLayout.restingShoulder)
                        .frame(height: restingHeight)
                        .overlay { lyricWings(media, icons: IslandStyle.current.closedSlot) }
                    if state.showsLyricStrip, let lyrics = state.lyrics {
                        LyricStrip(lyrics: lyrics, media: media)
                            .padding(.horizontal, 18 + NotchLayout.restingShoulder)
                            .frame(height: NotchLayout.lyricStripHeight - 6)
                            .transition(.opacity.animation(.easeOut(duration: 0.2).delay(0.15)))
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
                .transition(.opacity)
            }
        }
        .clipShape(shape)
    }

    /// The banner alone while the island peeks open on its own: a quick request first, then the
    /// current banner (finished, meeting).
    @ViewBuilder
    private var peekBanner: some View {
        if let prompt = state.quickPrompt {
            let session = state.items.first { $0.id == prompt.itemID }
            PeekRow(iconBundleID: session?.iconBundleID, symbol: "terminal.fill", badge: .needsYou,
                    title: "\(session?.title ?? prompt.title) needs your permission",
                    subtitle: prompt.body.split(separator: "\n").first.map(String.init) ?? prompt.headline,
                    monospacedSubtitle: true) {
                ForEach(prompt.actions.filter { $0.role == .destructive || $0.role == .normal }
                        + prompt.actions.filter { $0.role == .primary }) { action in
                    PeekButton(label: action.label, primary: action.role == .primary) { onAction(prompt.id, action.id) }
                        .accessibilityIdentifier("peek-\(action.id)")
                }
            }
        } else if let banner = state.banner {
            PeekRow(iconBundleID: banner.iconBundleID, symbol: banner.symbol,
                    badge: banner.tint == .failed ? .failed : banner.finishedItemID != nil ? .done : nil,
                    title: banner.title, subtitle: banner.subtitle, monospacedSubtitle: false,
                    eyebrow: banner.eyebrow, plainIcon: banner.ring != nil || banner.eyebrow != nil) {
                if !banner.rings.isEmpty {
                    HStack(spacing: 12) {
                        ForEach(banner.rings, id: \.label) { ring in
                            VStack(spacing: 2) {
                                LevelRing(value: ring.value)
                                Text(ring.label).font(.island(10, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                } else if let ring = banner.ring {
                    LevelRing(value: ring)
                } else if banner.finishedItemID != nil, banner.tint != .failed {
                    Image(systemName: "checkmark")
                        .font(.island(14, weight: .bold)).foregroundStyle(.green)
                        .frame(width: 36, height: 36)
                        .overlay(Circle().strokeBorder(.green, lineWidth: 2.5))
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                } else {
                    ForEach(banner.actions, id: \.id) { action in
                        PeekButton(label: action.label, primary: action.isPrimary) { onBannerAction(action.id) }
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { if banner.finishedItemID != nil { onBannerAction(IslandBanner.openAction) } }
        }
    }

    // MARK: - Compact

    @ViewBuilder
    private func lyricWings(_ media: IslandMedia, icons: CGFloat) -> some View {
        if state.showsLyricWings, let lyrics = state.lyrics {
            LyricWings(lyrics: lyrics, media: media, cutoutWidth: state.geometry?.restingFrame.width ?? 200)
                .padding(.horizontal, icons + NotchLayout.restingShoulder)
                .transition(.opacity.animation(.easeOut(duration: 0.2).delay(0.15)))
        }
    }

    private func compactContent(_ headline: IslandItem.Status) -> some View {
        HStack(spacing: 0) {
            CompactIcon(bundleID: state.items.first(where: { $0.status == headline })?.iconBundleID, status: headline)
                .frame(width: IslandStyle.current.closedSlot)
                .accessibilityIdentifier("notch-compact-status")
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                if state.items.count > 1 {
                    Text("\(state.items.count)")
                        .font(.island(11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.6))
                        .accessibilityIdentifier("notch-compact-count")
                }
                CompactGlyph(status: headline)
            }
            .frame(width: IslandStyle.current.closedSlot)
        }
    }

    /// Agents and music together: the session's icon and state left of the cutout, the album art
    /// and level meter right of it.
    private func compactBoth(_ headline: IslandItem.Status, media: IslandMedia) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                CompactIcon(bundleID: state.items.first(where: { $0.status == headline })?.iconBundleID, status: headline)
                CompactGlyph(status: headline)
                if state.items.count > 1 {
                    Text("\(state.items.count)").font(.island(11, weight: .semibold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Color.clear.frame(width: state.geometry?.restingFrame.width ?? 200)
            HStack(spacing: 6) {
                EqualizerBars(isPlaying: media.isPlaying, seed: media.rhythmSeed, tempo: state.lyrics?.tempo, artwork: media.artwork, beat: state.beatActive).frame(width: 14, height: 11)
                if let data = media.artwork, let art = NSImage(data: data) {
                    Image(nsImage: art).resizable().aspectRatio(contentMode: .fill)
                        .frame(width: 20, height: 20).clipShape(RoundedRectangle(cornerRadius: 5))
                } else {
                    Image(systemName: "music.note").font(.island(11, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .accessibilityIdentifier("notch-compact-both")
    }

    /// Agents own the compact slots; media shows there only when no agent does.
    private func compactMedia(_ media: IslandMedia) -> some View {
        HStack(spacing: 0) {
            Group {
                if let data = media.artwork, let art = NSImage(data: data) {
                    Image(nsImage: art).resizable().aspectRatio(contentMode: .fill)
                        .frame(width: 20, height: 20)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                } else {
                    Image(systemName: "music.note")
                        .font(.island(11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
            .frame(width: IslandStyle.current.closedSlot)
            Spacer(minLength: 0)
            EqualizerBars(isPlaying: media.isPlaying, seed: media.rhythmSeed, tempo: state.lyrics?.tempo, artwork: media.artwork, beat: state.beatActive)
                .frame(width: 14, height: 11)
                .frame(width: IslandStyle.current.closedSlot)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Now playing: \(media.title)")
        .accessibilityIdentifier("notch-compact-media")
    }

    /// The inline reply field under a session's row. Enter sends, Esc cancels.
    private func replyComposer(for item: IslandItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "arrowshape.turn.up.left.fill")
                    .font(.island(10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.5))
                IslandTextField(
                    placeholder: "Reply to \(item.title), Enter to send",
                    text: state.replyText,
                    onChange: onReplyText,
                    onSubmit: onReplySend,
                    onCancel: onReplyCancel
                )
                .frame(height: 20)
                Button("Send", action: onReplySend)
                    .buttonStyle(PressScaleStyle())
                    .font(.island(12, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 10).padding(.vertical, 3)
                    .background(Capsule().fill(.white))
                    .accessibilityIdentifier("reply-send")
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.08)))
            if let error = state.replyError {
                Text(error)
                    .font(.island(10))
                    .foregroundStyle(.orange)
                    .lineLimit(2)
                    .accessibilityIdentifier("reply-error")
            }
        }
        .frame(height: NotchController.replyRowHeight)
        .accessibilityIdentifier("reply-composer")
    }

    /// The selected tab's content. Agents and Music are drawn here; Chat, Calendar and Settings
    /// come from the app (NotchShell never imports a feature module).
    @ViewBuilder
    private var tabBody: some View {
        switch state.selectedTab {
        case .agents:
            VStack(spacing: 0) {
                if let prompt = state.prompts.first {
                    // The reference layout: the session and its steps on the left, the card on the right.
                    promptLayout(prompt)
                } else if state.launcherOpen, let launcher = state.launcher {
                    launcherCard(launcher)
                } else if let done = state.doneFocus {
                    doneLayout(done)
                } else {
                    ScrollView { expandedContent }
                        .scrollIndicators(.never)
                }
            }
        case .music:
            MusicTab(media: state.media, lyrics: IslandStyle.current.lyrics ? state.lyrics : nil, onAction: onMediaAction,
                     beat: state.beatActive, scrub: state.scrub, onScrub: onScrub, onScrubEnd: onScrubEnd, onToggle: onToggleSetting,
                     second: state.secondMedia, sound: state.sound, choosingOutput: state.choosingOutput, volumeDrag: state.volumeDrag,
                     onSecond: onSecondMediaAction, onVolume: onVolume, onOutput: onOutput)
        case .home, .chat, .calendar, .clipboard, .shelf, .prompter, .settings:
            if let view = tabContent(state.selectedTab) {
                view.environment(\.colorScheme, .dark)
            } else {
                Text("\(state.selectedTab.title) is coming soon.")
                    .font(.island(12))
                    .foregroundStyle(.white.opacity(0.5))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    /// The session whose steps the Agents tab shows: the first one working.
    private var firstWorkingID: String? { state.items.first(where: { $0.status == .working })?.id }

    // MARK: - Expanded

    @ViewBuilder
    private var expandedContent: some View {
        if let id = state.diffItemID, let item = state.items.first(where: { $0.id == id }), let diff = item.diff {
            VStack(spacing: 6) {
                DiffCard(title: item.title, diff: diff, onOpen: { onOpenFile(diff.path) }, onClose: { onItemDiff(id) })
                    .frame(height: NotchController.diffCardHeight)
                ForEach(state.items.prefix(NotchController.maxRowsBesidePrompt)) { item in
                    ItemRow(item: item, isHovered: state.hoveredItemID == item.id, onTap: onItemTap, onReply: onItemReply, onDiff: onItemDiff, onHover: onItemHover)
                        .frame(height: NotchController.rowHeight)
                }
            }
        } else if state.items.isEmpty {
            EmptyState(symbol: "sparkles", title: "No agents running",
                       hint: state.launcher.map { !$0.agents.isEmpty } ?? false
                           ? "Press + to start a session, or run an agent in a terminal."
                           : "Run Claude Code or Codex in a terminal and it shows here.")
                .frame(height: 84)
        } else {
            VStack(spacing: 0) {
                ForEach(state.items.prefix(NotchController.maxVisibleRows)) { item in
                    ItemRow(item: item, isHovered: state.hoveredItemID == item.id, onTap: onItemTap, onReply: onItemReply, onDiff: onItemDiff, onHover: onItemHover,
                            compactArmed: state.compactArmedID == item.id, onStop: onItemStop, onCompact: onItemCompact, onMute: onItemMute)
                        .frame(height: NotchController.rowHeight)
                    HelperLines(lines: item.helperLines)
                    if state.replyingItemID == item.id {
                        replyComposer(for: item)
                    } else if item.id == firstWorkingID, !item.steps.isEmpty {
                        StepChecklist(steps: Array(item.steps.suffix(4)), ending: .working)
                    } else if item.id == state.latestDone?.id {
                        doneFooter(for: item)
                    }
                }
            }
        }
    }

    /// The "New session" form: agent, project, worktree, first prompt, Start.
    private func launcherCard(_ launcher: IslandLauncher) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("New session").font(.island(13, weight: .semibold)).foregroundStyle(.white)
                Spacer()
                Button(action: onCloseLauncher) {
                    Image(systemName: "xmark").font(.island(10, weight: .bold)).foregroundStyle(.white.opacity(0.5))
                        .frame(width: 22, height: 22).contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityIdentifier("launcher-close")
            }
            HStack(spacing: 6) {
                ForEach(launcher.agents) { agent in
                    chipButton(agent.label, selected: state.launchAgentID == agent.id, id: "launcher-agent-\(agent.id)") {
                        onLaunchAgent(agent.id)
                    }
                }
            }
            FlowLayout(spacing: 6) {
                ForEach(launcher.projects.prefix(6)) { project in
                    chipButton(project.label, selected: state.launchProjectPath == project.id, id: "launcher-project") {
                        onLaunchProject(project.id)
                    }
                    .help(project.id)
                }
                chipButton("Choose folder…", selected: false, id: "launcher-choose") { onChooseFolder() }
            }
            Toggle(isOn: Binding(get: { state.launchWorktree }, set: onLaunchWorktree)) {
                Text("In a new git worktree").font(.island(12)).foregroundStyle(.white.opacity(0.85))
            }
            .toggleStyle(.switch).controlSize(.mini)
            .accessibilityIdentifier("launcher-worktree")
            HStack(spacing: 8) {
                IslandTextField(placeholder: "First prompt (optional), Enter to start", text: state.launchPrompt,
                                onChange: onLaunchPrompt, onSubmit: onLaunchStart, onCancel: onCloseLauncher)
                    .frame(height: 20)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.08)))
                Button("Start", action: onLaunchStart)
                    .buttonStyle(PressScaleStyle())
                    .font(.island(12, weight: .semibold)).foregroundStyle(.black)
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(Capsule().fill(state.launchProjectPath == nil ? .white.opacity(0.4) : .white))
                    .disabled(state.launchProjectPath == nil)
                    .accessibilityIdentifier("launcher-start")
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 4)
        .accessibilityIdentifier("launcher-card")
    }

    private func chipButton(_ label: String, selected: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.island(11, weight: .medium))
                .foregroundStyle(selected ? .black : .white.opacity(0.85))
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().fill(selected ? .white : .white.opacity(0.1)))
                .lineLimit(1)
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityIdentifier(id)
    }

    /// A finished session: its steps ticked off, then a shortcut to reply (NotchNook's "Done" card).
    private func doneFooter(for item: IslandItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if !item.steps.isEmpty {
                StepChecklist(steps: Array(item.steps.suffix(3)), ending: .done)
            }
            if item.canReply {
                Button { onItemReply(item.id) } label: {
                    Label("Reply", systemImage: "arrowshape.turn.up.left.fill")
                        .font(.island(11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Capsule().fill(.white.opacity(0.1)))
                }
                .buttonStyle(PressScaleStyle())
                .padding(.leading, 42)
                .accessibilityIdentifier("done-reply-\(item.id)")
            }
        }
        .padding(.bottom, 4)
    }

    /// The reference's "Done" view: the session's steps ending in Done, beside a card with the
    /// first lines of its answer and a reply row.
    private func doneLayout(_ item: IslandItem) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Label("Progress", systemImage: "list.bullet.indent")
                    .font(.island(13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
                HStack(spacing: 8) {
                    AppIconWithStatus(bundleID: item.iconBundleID, status: .done)
                    Text(item.title).font(.island(17, weight: .bold)).foregroundStyle(.white).lineLimit(1)
                    if let detail = item.detail {
                        Circle().fill(Color.agentAccent).frame(width: 5, height: 5)
                        Text(detail).font(.island(13, weight: .medium)).foregroundStyle(Color.agentAccent).lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { onItemTap(item.id) }
                StepChecklist(steps: Array(item.steps.suffix(4)), ending: .done, leading: 2, large: true)
                ForEach(state.items.filter { $0.id != item.id }.prefix(NotchController.maxRowsBesidePrompt)) { other in
                    HStack(spacing: 6) {
                        StatusDot(status: other.status, size: 6)
                        Text(other.title).font(.island(11)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { onItemTap(other.id) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            DoneCard(item: item, replying: state.replyingItemID == item.id, replyText: state.replyText,
                     replyError: state.replyError, onReply: { onItemReply(item.id) }, onReplyText: onReplyText,
                     onSend: onReplySend, onCancel: onReplyCancel, onOpen: { onItemTap(item.id) })
                .frame(width: 330)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(.top, 2)
        .accessibilityIdentifier("done-layout")
    }

    /// Two columns while something waits: who is asking and what it did, then the card itself.
    private func promptLayout(_ prompt: IslandPrompt) -> some View {
        let focus = state.sessionFocus(for: prompt)
        let wide = prompt.layout != .standard || state.bulkReviewOpen
        return HStack(alignment: .top, spacing: 16) {
            SessionColumn(item: focus.focused, title: prompt.title, others: focus.others,
                          waitingCount: state.prompts.count - 1, onTap: onItemTap,
                          bulk: state.bulkAllow, reviewing: state.bulkReviewOpen, onBulkReview: onBulkReview)
                .frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if state.bulkReviewOpen, let bulk = state.bulkAllow {
                    BulkAllowCard(bulk: IslandBulkAllow(entries: state.bulkReviewEntries,
                                                        leftOut: bulk.leftOut + bulk.entries.count - state.bulkReviewEntries.count),
                                  onCancel: onBulkReview, onConfirm: onBulkConfirm)
                } else if prompt.layout == .choices {
                    ScrollView { card(prompt).fixedSize(horizontal: false, vertical: true) }
                        .scrollIndicators(.never)
                } else if prompt.layout == .standard && !(prompt.gatedUntilShown && state.isShownInFull(prompt)) {
                    // A short command: the card hugs it, as in the reference.
                    card(prompt).fixedSize(horizontal: false, vertical: true)
                        .frame(maxHeight: .infinity, alignment: .top)
                } else {
                    card(prompt).frame(maxHeight: .infinity)
                }
            }
            .frame(width: wide ? 400 : 330)
        }
        .padding(.top, 2)
    }

    private func card(_ prompt: IslandPrompt) -> some View {
        PromptCard(
            prompt: prompt,
            selections: state.selection(for: prompt),
            shownInFull: state.isShownInFull(prompt),
            waitingCount: state.prompts.count - 1,
            onAction: onAction,
            onShowInFull: onShowInFull,
            onPick: onPick,
            otherOpenGroup: state.otherOpen[prompt.id],
            customAnswers: state.customAnswers[prompt.id] ?? [:],
            onOpenOther: onOpenOther,
            onOtherText: onOtherText,
            onOtherSubmit: onOtherSubmit
        )
    }
}

/// The finished session's answer and a reply row (the reference's "Done" card): the field is a
/// button until pressed, so the island takes the keyboard only when the user means to type.
private struct DoneCard: View {
    let item: IslandItem
    let replying: Bool
    let replyText: String
    let replyError: String?
    let onReply: () -> Void
    let onReplyText: (String) -> Void
    let onSend: () -> Void
    let onCancel: () -> Void
    let onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(item.answer ?? "Done. Ready for your next prompt.")
                .font(.island(13))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            HStack(spacing: 8) {
                if item.canReply {
                    Group {
                        if replying {
                            IslandTextField(placeholder: "Reply…", text: replyText, onChange: onReplyText,
                                            onSubmit: onSend, onCancel: onCancel)
                        } else {
                            Button(action: onReply) {
                                Text("Reply…").font(.island(13)).foregroundStyle(.white.opacity(0.4))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("done-reply-\(item.id)")
                        }
                    }
                    .frame(height: 20)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().fill(.white.opacity(0.08)))
                    circle("arrow.up", label: "Send", enabled: replying && !replyText.isEmpty, action: onSend)
                } else {
                    Spacer(minLength: 0)
                }
                circle("arrow.up.forward.app", label: "Open the session", enabled: true, action: onOpen)
            }
            if let replyError {
                Text(replyError).font(.island(10)).foregroundStyle(.orange).lineLimit(2)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 1))
        .accessibilityIdentifier("done-card")
    }

    private func circle(_ symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.island(12, weight: .bold))
                .foregroundStyle(.white.opacity(enabled ? 1 : 0.6))
                .frame(width: 32, height: 32)
                .background(Circle().fill(.white.opacity(enabled ? 0.22 : 0.1)))
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .help(label)
        .accessibilityLabel(label)
    }
}

/// The left column beside a waiting card: the asking session, its recent steps ending in
/// "Waiting for you", then the other sessions in one line each.
private struct SessionColumn: View {
    let item: IslandItem?
    let title: String
    let others: [IslandItem]
    let waitingCount: Int
    let onTap: (String) -> Void
    var bulk: IslandBulkAllow?
    var reviewing = false
    var onBulkReview: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Progress", systemImage: "list.bullet.indent")
                .font(.island(13, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
            HStack(spacing: 8) {
                AppIconWithStatus(bundleID: item?.iconBundleID, status: .needsYou)
                Text(item?.title ?? title)
                    .font(.island(17, weight: .bold)).foregroundStyle(.white).lineLimit(1)
                if let detail = item?.detail {
                    Circle().fill(.orange).frame(width: 5, height: 5)
                    Text(detail)
                        .font(.island(13, weight: .medium)).foregroundStyle(.orange)
                        .lineLimit(1).truncationMode(.tail)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { if let id = item?.id { onTap(id) } }
            .help("Open this session")
            StepChecklist(steps: Array((item?.steps ?? []).suffix(4)), ending: .waiting, leading: 2, large: true)
            Spacer(minLength: 0)
            if waitingCount > 0 {
                Text("\(waitingCount) more waiting")
                    .font(.island(11, weight: .medium)).foregroundStyle(.orange.opacity(0.9))
            }
            if let bulk, bulk.isOffered, !reviewing {
                Button(action: onBulkReview) {
                    Label("Review \(bulk.entries.count) safe requests", systemImage: "checklist")
                        .font(.island(11, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Capsule().fill(.white.opacity(0.12)))
                }
                .buttonStyle(PressScaleStyle())
                .help("Lists them first; nothing is allowed until you confirm")
                .accessibilityIdentifier("bulk-review")
            }
            ForEach(others.prefix(NotchController.maxRowsBesidePrompt)) { other in
                HStack(spacing: 6) {
                    StatusDot(status: other.status, size: 6)
                    Text(other.title).font(.island(11)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(other.since, style: .timer)
                        .font(.island(10, design: .rounded)).monospacedDigit()
                        .foregroundStyle(.white.opacity(0.4))
                }
                .contentShape(Rectangle())
                .onTapGesture { onTap(other.id) }
                .accessibilityIdentifier("column-item-\(other.id)")
            }
        }
        .accessibilityIdentifier("session-column")
    }
}

/// Claude's helpers inside a session, one line each, under its row.
private struct HelperLines: View {
    let lines: [String]

    var body: some View {
        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
            HStack(spacing: 7) {
                Image(systemName: "arrow.turn.down.right").font(.island(9, weight: .semibold)).foregroundStyle(.white.opacity(0.35))
                Text(line).font(.island(11)).foregroundStyle(.white.opacity(0.6)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.leading, 42)
            .frame(height: 19)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("notch-helper")
        }
    }
}

private struct ItemRow: View {
    let item: IslandItem
    let isHovered: Bool
    let onTap: (String) -> Void
    let onReply: (String) -> Void
    let onDiff: (String) -> Void
    let onHover: (String, Bool) -> Void
    var compactArmed = false
    var onStop: (String) -> Void = { _ in }
    var onCompact: (String) -> Void = { _ in }
    var onMute: ((String) -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            AppIconWithStatus(bundleID: item.iconBundleID, status: item.status)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.island(13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let detail = item.detail {
                    Text(detail)
                        .font(.island(11))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            if let diff = item.diff {
                Button { onDiff(item.id) } label: {
                    Text("+\(diff.added) \u{2212}\(diff.removed)")
                        .font(.island(10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(isHovered ? 0.9 : 0.55))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(.white.opacity(0.08)))
                }
                .buttonStyle(PressScaleStyle())
                .help("Show the latest change")
                .accessibilityIdentifier("notch-diff-\(item.id)")
            }
            if item.canStop {
                Button { onStop(item.id) } label: {
                    Image(systemName: "stop.fill")
                        .font(.island(10, weight: .semibold))
                        .foregroundStyle(.white.opacity(isHovered ? 0.9 : 0.45))
                        .frame(width: 24, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle())
                .help("Stop this turn (Escape in its terminal)")
                .accessibilityLabel("Stop")
                .accessibilityIdentifier("notch-stop-\(item.id)")
            }
            if item.canCompact {
                Button { onCompact(item.id) } label: {
                    Group {
                        if compactArmed {
                            Text("Compact?").font(.island(10, weight: .semibold)).foregroundStyle(.black)
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Capsule().fill(.white))
                        } else {
                            Image(systemName: "arrow.down.right.and.arrow.up.left")
                                .font(.island(10, weight: .semibold))
                                .foregroundStyle(.white.opacity(isHovered ? 0.9 : 0.45))
                                .frame(width: 24, height: 22)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle())
                .help(compactArmed ? "Press again to send /compact" : "Compact the conversation (/compact)")
                .accessibilityLabel(compactArmed ? "Confirm compact" : "Compact")
                .accessibilityIdentifier("notch-compact-\(item.id)")
            }
            if item.canReply {
                Button { onReply(item.id) } label: {
                    Image(systemName: "arrowshape.turn.up.left.fill")
                        .font(.island(11, weight: .semibold))
                        .foregroundStyle(.white.opacity(isHovered ? 0.9 : 0.45))
                        .frame(width: 24, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle())
                .help("Reply to this session")
                .accessibilityLabel("Reply")
                .accessibilityIdentifier("notch-reply-\(item.id)")
            }
            if let onMute, item.muted || isHovered {
                Button { onMute(item.id) } label: {
                    Image(systemName: item.muted ? "bell.slash.fill" : "bell")
                        .font(.island(10, weight: .semibold))
                        .foregroundStyle(.white.opacity(isHovered ? 0.9 : 0.45))
                        .frame(width: 24, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle())
                .help(item.muted ? "Unmute this project" : "Mute this project: no sounds, and the notch does not open for it")
                .accessibilityLabel(item.muted ? "Unmute project" : "Mute project")
                .accessibilityIdentifier("notch-mute-\(item.id)")
            }
            if let context = item.context {
                Label(context, systemImage: "gauge.with.dots.needle.50percent")
                    .labelStyle(.titleAndIcon)
                    .font(.island(11, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(item.contextHigh ? Color.orange : .white.opacity(0.5))
                    .help(context.hasSuffix("%") ? "\(context) of the context is in use" : "\(context) tokens of context in use")
                    .accessibilityLabel("Context in use: \(context)")
                    .accessibilityIdentifier("notch-context-\(item.id)")
            }
            if let trailing = item.trailing {
                Text(trailing)
                    .font(.island(11, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.5))
            }
            Text(item.since, style: .timer)
                .font(.island(11, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.5))
        }
        .padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(isHovered ? 0.07 : 0)))
        .contentShape(Rectangle())
        .onTapGesture { onTap(item.id) }
        .onHover { onHover(item.id, $0) }
        .animation(.easeOut(duration: 0.15), value: isHovered)
        .help("Open this session")
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("notch-item-\(item.id)")
    }
}

/// The session's real app icon in full colour (docs/DESIGN.md), with its status dot on the corner.
/// Falls back to the dot alone when the app is unknown.
private struct AppIconWithStatus: View {
    let bundleID: String?
    let status: IslandItem.Status

    var body: some View {
        if let bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: 22, height: 22)
                .overlay(alignment: .bottomTrailing) {
                    StatusDot(status: status, size: 8)
                        .padding(1.5)
                        .background(Circle().fill(.black))
                        .offset(x: 3, y: 3)
                }
                .frame(width: 26, height: 26)
        } else {
            StatusDot(status: status, size: 8).frame(width: 26, height: 26)
        }
    }
}

/// The resting island's left wing: the most urgent session's real app icon with its status dot,
/// or the dot alone when the app is unknown.
private struct CompactIcon: View {
    let bundleID: String?
    let status: IslandItem.Status

    var body: some View {
        if let bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: 18, height: 18)
                .overlay(alignment: .bottomTrailing) {
                    StatusDot(status: status, size: 6)
                        .padding(1)
                        .background(Circle().fill(.black))
                        .offset(x: 2, y: 2)
                }
        } else {
            StatusDot(status: status, size: 9)
        }
    }
}

/// Presses down on click (docs/DESIGN.md, Motion). A ButtonStyle reads the press itself, so no
/// view state is needed.
public struct PressScaleStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Title, artist and app, with previous, play/pause and next.
private struct MediaRow: View {
    let media: IslandMedia
    let onAction: (IslandMedia.Action) -> Void

    var body: some View {
        HStack(spacing: 10) {
            if let bundleID = media.appBundleID,
               let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable()
                    .frame(width: 28, height: 28)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(media.title)
                    .font(.island(13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(media.subtitle)
                    .font(.island(11))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            button("backward.fill", .previous, label: "Previous")
            button(media.isPlaying ? "pause.fill" : "play.fill", .playPause, label: media.isPlaying ? "Pause" : "Play")
            button("forward.fill", .next, label: "Next")
        }
        .accessibilityIdentifier("media-row")
    }

    private func button(_ symbol: String, _ action: IslandMedia.Action, label: String) -> some View {
        Button { onAction(action) } label: {
            Image(systemName: symbol)
                .font(.island(14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(label)
        .accessibilityIdentifier("media-\(action.rawValue)")
    }
}

/// A level meter beside the resting notch: the song's rhythm bars while playing (moving only when
/// chosen in Settings), low dots when paused, the real beat when "Follow the real beat" is on.
struct EqualizerBars: View {
    let isPlaying: Bool
    var seed = ""
    var tempo: Double?
    var artwork: Data?
    var beat = false

    var body: some View {
        if beat && isPlaying {
            BeatBars(artwork: IslandStyle.current.meterColours ? artwork : nil).accessibilityLabel("Playing")
        } else {
            RhythmBars(isPlaying: isPlaying, seed: seed, tempo: tempo, artwork: IslandStyle.current.meterColours ? artwork : nil, animated: IslandStyle.current.animatedMeter)
                .accessibilityLabel(isPlaying ? "Playing" : "Paused")
        }
    }
}

/// A thin bar that empties as a card's wait runs out. Redraws once a second.
private struct CountdownBar: View {
    let expiresAt: Date
    let color: Color

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            GeometryReader { proxy in
                Capsule()
                    .fill(color.opacity(0.6))
                    .frame(width: proxy.size.width * Self.fraction(until: expiresAt, now: context.date))
            }
        }
        .frame(height: 2)
        .accessibilityHidden(true)
    }

    /// Share of a 2 minute wait still left, 0...1.
    static func fraction(until expiresAt: Date, now: Date, total: TimeInterval = 120) -> Double {
        min(max(expiresAt.timeIntervalSince(now) / total, 0), 1)
    }
}

/// The latest change to a file: name, counts, coloured lines, open in its editor.
private struct DiffCard: View {
    let title: String
    let diff: IslandDiff
    let onOpen: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(diff.fileName).font(.island(13, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                Text(title).font(.island(11)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                Text("+\(diff.added)").font(.island(11, weight: .semibold, design: .monospaced)).foregroundStyle(.green)
                Text("\u{2212}\(diff.removed)").font(.island(11, weight: .semibold, design: .monospaced)).foregroundStyle(.red)
                Spacer(minLength: 0)
                Button("Open file", action: onOpen).buttonStyle(PressScaleStyle())
                    .font(.island(11)).foregroundStyle(.white.opacity(0.8))
                    .accessibilityIdentifier("diff-open")
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.island(10, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityLabel("Close")
                .accessibilityIdentifier("diff-close")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(diff.lines.enumerated()), id: \.offset) { _, line in
                        Text(Self.prefix(line.kind) + line.text)
                            .font(.island(11, design: .monospaced))
                            .foregroundStyle(Self.color(line.kind))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Self.background(line.kind))
                            .textSelection(.enabled)
                    }
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.05)))
        .accessibilityIdentifier("diff-card")
    }

    static func prefix(_ kind: IslandDiff.Kind) -> String {
        switch kind { case .added: "+ "; case .removed: "- "; case .context: "  " }
    }

    static func color(_ kind: IslandDiff.Kind) -> Color {
        switch kind { case .added: .green; case .removed: .red; case .context: .white.opacity(0.55) }
    }

    static func background(_ kind: IslandDiff.Kind) -> Color {
        switch kind { case .added: .green.opacity(0.08); case .removed: .red.opacity(0.08); case .context: .clear }
    }
}

/// A session's recent steps as a checklist: ticked off, then how it stands now (in progress,
/// waiting for you, or done).
struct StepChecklist: View {
    enum Ending: Equatable { case working, waiting, done }

    struct Row: Equatable {
        enum Mark: Equatable { case done, inProgress, waiting, finished }
        let mark: Mark
        let text: String
    }

    let steps: [String]
    let ending: Ending
    var leading: CGFloat = 42
    /// The reference's Progress column: bigger type, the agent's orange ticks.
    var large = false

    /// While working, the last step is the one in progress. Waiting and done add their own row.
    static func rows(steps: [String], ending: Ending) -> [Row] {
        switch ending {
        case .working:
            return steps.enumerated().map { index, step in
                Row(mark: index == steps.count - 1 ? .inProgress : .done, text: step)
            }
        case .waiting:
            return steps.map { Row(mark: .done, text: $0) } + [Row(mark: .waiting, text: "Waiting for you")]
        case .done:
            return steps.map { Row(mark: .done, text: $0) } + [Row(mark: .finished, text: "Done")]
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: large ? 7 : 4) {
            ForEach(Array(Self.rows(steps: steps, ending: ending).enumerated()), id: \.offset) { _, row in
                HStack(spacing: large ? 10 : 8) {
                    Image(systemName: symbol(row.mark))
                        .font(.island(large ? 11 : 9, weight: .bold))
                        .foregroundStyle(large && row.mark == .done ? .agentAccent : color(row.mark))
                        .frame(width: large ? 14 : 12)
                    Text(row.text)
                        .font(.island(large ? 13 : 11, weight: row.mark == .done ? .regular : .medium))
                        .foregroundStyle(textColor(row.mark))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .transition(.opacity.combined(with: .offset(y: 4)))
            }
        }
        .padding(.leading, leading)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("step-checklist")
    }

    private func textColor(_ mark: Row.Mark) -> Color {
        if large { return mark == .done ? .white.opacity(0.88) : .white.opacity(0.5) }
        return mark == .done ? .white.opacity(0.5) : color(mark)
    }

    private func symbol(_ mark: Row.Mark) -> String {
        switch mark {
        case .done: "checkmark"
        case .inProgress: "circle.dotted"
        case .waiting: "hand.raised.fill"
        case .finished: "checkmark.circle.fill"
        }
    }

    /// Colour only for state (docs/DESIGN.md).
    private func color(_ mark: Row.Mark) -> Color {
        switch mark {
        case .done: .green.opacity(0.8)
        case .inProgress: .blue
        case .waiting: .orange
        case .finished: .green
        }
    }
}

/// The review list for "Allow all": every request that would be allowed, then Cancel and
/// Allow N. Nothing is sent before the second click.
private struct BulkAllowCard: View {
    let bulk: IslandBulkAllow
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "checklist").foregroundStyle(.orange)
                Text("Allow these \(bulk.entries.count) together?")
                    .font(.island(13, weight: .semibold)).foregroundStyle(.white)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(bulk.entries) { entry in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(entry.title).font(.island(11, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                            Text(entry.detail)
                                .font(.island(11, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.65))
                                .lineLimit(2).truncationMode(.middle)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .scrollIndicators(.never)
            if bulk.leftOut > 0 {
                Text("\(bulk.leftOut) other \(bulk.leftOut == 1 ? "request needs" : "requests need") a closer look and stay\(bulk.leftOut == 1 ? "s" : "") waiting.")
                    .font(.island(10)).foregroundStyle(.orange.opacity(0.9))
            }
            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .buttonStyle(PressScaleStyle())
                    .font(.island(12, weight: .medium)).foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(Capsule().fill(.white.opacity(0.12)))
                    .accessibilityIdentifier("bulk-cancel")
                Button("Allow \(bulk.entries.count)", action: onConfirm)
                    .buttonStyle(PressScaleStyle())
                    .font(.island(12, weight: .semibold)).foregroundStyle(.black)
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(Capsule().fill(.white))
                    .accessibilityIdentifier("bulk-confirm")
            }
        }
        .padding(10)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.orange.opacity(0.35), lineWidth: 1))
        .accessibilityIdentifier("bulk-allow-card")
    }
}

/// The banner across the top of the open island: icon, two lines, its buttons and a close.
private struct BannerRow: View {
    let banner: IslandBanner
    let onAction: (String) -> Void

    /// Colour only for state (docs/DESIGN.md).
    private var tint: Color {
        switch banner.tint {
        case .neutral: .white.opacity(0.7)
        case .soon: .orange
        case .now, .done: .green
        case .failed: .red
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: banner.symbol)
                .font(.island(14, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(banner.title).font(.island(13, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                Text(banner.subtitle).font(.island(11)).foregroundStyle(tint).lineLimit(1)
            }
            Spacer(minLength: 8)
            ForEach(banner.actions, id: \.id) { action in
                Button { onAction(action.id) } label: {
                    HStack(spacing: 4) {
                        if let symbol = action.symbol { Image(systemName: symbol) }
                        Text(action.label)
                    }
                    .font(.island(12, weight: .semibold))
                    .foregroundStyle(action.isPrimary ? .black : .white)
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(Capsule().fill(action.isPrimary ? tint : .white.opacity(0.12)))
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityIdentifier("banner-\(action.id)")
            }
            Button { onAction(IslandBanner.dismissID) } label: {
                Image(systemName: "xmark")
                    .font(.island(10, weight: .bold))
                    .foregroundStyle(.white.opacity(0.5))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel("Dismiss")
            .accessibilityIdentifier("banner-dismiss")
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(tint.opacity(0.35), lineWidth: 1))
        .accessibilityIdentifier("island-banner")
    }
}

/// The tab bar floating under the open island (docs/NOTCH-V3.md, Shell): a glass capsule of icons,
/// the selected one with its title in a lighter capsule.
private struct TabBar: View {
    let tabs: [IslandTab]
    let selected: IslandTab
    /// Something waits on the user: the Agents tab gets a dot.
    let waiting: Bool
    let onSelect: (IslandTab) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(tabs) { tab in
                Button { onSelect(tab) } label: {
                    HStack(spacing: 7) {
                        Image(systemName: tab.symbol)
                            .font(.island(13, weight: .semibold))
                        if tab == selected && IslandStyle.current.tabLabels {
                            Text(tab.title).font(.island(13, weight: .semibold))
                                .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .leading)))
                        }
                    }
                    .foregroundStyle(.white.opacity(tab == selected ? 1 : 0.72))
                    .padding(.horizontal, tab == selected && IslandStyle.current.tabLabels ? 13 : 11)
                    .frame(height: 26)
                    .background(Capsule().fill(.white.opacity(tab == selected ? 0.13 : 0)))
                    .overlay(alignment: .topTrailing) {
                        if tab == .agents && waiting && tab != selected {
                            Circle().fill(.orange).frame(width: 6, height: 6).offset(x: -5, y: 3)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(PressScaleStyle())
                .help(tab.title)
                .accessibilityLabel(tab.title)
                .accessibilityIdentifier("tab-\(tab.rawValue)")
            }
        }
        .padding(4)
        .background {
            ZStack {
                Color.clear.glassEffect(.regular.tint(.black.opacity(0.45)), in: Capsule())
                Capsule().fill(.black.opacity(0.55))
                Capsule().strokeBorder(.white.opacity(0.1), lineWidth: 1)
            }
        }
        .animation(.spring(duration: 0.32, bounce: 0.12), value: selected)
    }
}

/// The Music tab (docs/NOTCH-V3.md, the Music image): art with the app's badge, title and artist,
/// a live level meter, the progress bar, then one centred row of controls.
private struct MusicTab: View {
    let media: IslandMedia?
    let lyrics: IslandLyrics?
    let onAction: (IslandMedia.Action) -> Void
    let beat: Bool
    let scrub: Double?
    let onScrub: (Double?) -> Void
    let onScrubEnd: () -> Void
    let onToggle: (WritableKeyPath<IslandAppearance, Bool>) -> Void
    let second: IslandMedia?
    let sound: IslandSound?
    let choosingOutput: Bool
    let volumeDrag: Double?
    let onSecond: (IslandMedia.Action) -> Void
    let onVolume: (Double?) -> Void
    let onOutput: (UInt32?) -> Void

    var body: some View {
        if let media {
            VStack(spacing: 12) {
                HStack(spacing: 14) {
                    MediaArtwork(media: media, size: 76, radius: 14)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(media.title).font(.island(17, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                        Text(media.subtitle).font(.island(14)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Group {
                        if beat && media.isPlaying { BeatBars(artwork: IslandStyle.current.meterColours ? media.artwork : nil) } else { RhythmBars(isPlaying: media.isPlaying, seed: media.rhythmSeed, tempo: lyrics?.tempo, artwork: IslandStyle.current.meterColours ? media.artwork : nil, animated: IslandStyle.current.animatedMeter) }
                    }
                        .frame(width: 26, height: 14)
                        .padding(.trailing, 4)
                }
                progress(media)
                // Play stays in the middle, whatever stands beside it.
                HStack(spacing: 0) {
                    HStack(spacing: 14) {
                        control("list.bullet", .open, "Open the player", size: 15, dim: true)
                        control("shuffle", .shuffle, media.shuffle == true ? "Shuffle on" : "Shuffle off", size: 15,
                                dim: media.shuffle != true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 26) {
                        control("backward.fill", .previous, "Previous", size: 19)
                        Button { onAction(.playPause) } label: {
                            Image(systemName: media.isPlaying ? "pause.fill" : "play.fill")
                                .font(.island(20, weight: .bold)).foregroundStyle(.white)
                                .contentTransition(.symbolEffect(.replace))
                                .frame(width: 46, height: 46)
                                .background(Circle().fill(.white.opacity(0.12)))
                                .contentShape(Circle())
                        }
                        .buttonStyle(PressScaleStyle())
                        .accessibilityLabel(media.isPlaying ? "Pause" : "Play")
                        .accessibilityIdentifier("music-playPause")
                        control("forward.fill", .next, "Next", size: 19)
                    }
                    .fixedSize()
                    HStack(spacing: 8) {
                        if let volume = volumeDrag ?? sound?.volume { volumePill(volume) }
                        Button { onOutput(nil) } label: {
                            Image(systemName: sound?.output?.symbol ?? "hifispeaker.fill").font(.island(15, weight: .semibold))
                                .foregroundStyle(choosingOutput ? IslandStyle.current.accent.color : .white.opacity(0.75))
                                .frame(width: 36, height: 36).contentShape(Rectangle())
                        }
                        .buttonStyle(PressScaleStyle())
                        .help(sound?.output.map { "Playing on \($0.name)\(sound?.volume == nil ? ", which has its own volume control" : ""). Click to choose another output" } ?? "Sound output")
                        .accessibilityLabel("Sound output")
                        .accessibilityValue(sound?.output?.name ?? "")
                        .accessibilityIdentifier("music-output")
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .frame(height: 46)
                if let sound, choosingOutput { outputs(sound).frame(height: NotchLayout.outputRowHeight) }
                if let second { secondRow(second).frame(height: NotchLayout.secondPlayerHeight) }
                if let lyrics {
                    HStack(spacing: 6) {
                        toggle(\.lyricsUnderNotch, "Lyrics on the closed notch", id: "music-lyric-line") {
                            Image(systemName: "quote.bubble").font(.island(14, weight: .semibold))
                        }
                        if lyrics.status == .plain { PlainLyrics(lines: lyrics.lines.map(\.text)) } else { LyricLines(lyrics: lyrics, media: media) }
                        toggle(\.romanizeLyrics, "Lyrics in English letters", id: "music-english-letters") {
                            Text("Aa").font(.island(14, weight: .semibold))
                        }
                    }
                    .frame(height: lyrics.status == .found || lyrics.status == .plain ? 70 : 18)
                        .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .accessibilityIdentifier("music-tab")
        } else {
            EmptyState(symbol: "music.note", title: "Nothing is playing",
                       hint: "Play something in Music or Spotify and it shows here.")
        }
    }

    @ViewBuilder
    private func progress(_ media: IslandMedia) -> some View {
        if media.position != nil, let duration = media.duration, duration > 0 {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let position = scrub.map { $0 * duration } ?? media.position(at: context.date) ?? 0
                HStack(spacing: 10) {
                    Text(Self.time(position)).foregroundStyle(.white.opacity(scrub == nil ? 0.5 : 1))
                    GeometryReader { proxy in
                        let filled = proxy.size.width * min(max(position / duration, 0), 1)
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.16)).frame(height: scrub == nil ? 5 : 8)
                            Capsule().fill(.white.opacity(scrub == nil ? 0.7 : 1))
                                .frame(width: filled, height: scrub == nil ? 5 : 8)
                        }
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                        // A click jumps there; a drag moves the song when let go.
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { onScrub($0.location.x / max(proxy.size.width, 1)) }
                            .onEnded { _ in onScrubEnd() })
                    }
                    Text("-" + Self.time(max(duration - position, 0)))
                }
                .font(.island(11, weight: .medium, design: .rounded)).monospacedDigit()
                .foregroundStyle(.white.opacity(0.5))
                .animation(scrub == nil ? .linear(duration: 1) : nil, value: position)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Song position")
                .accessibilityValue("\(Self.time(position)) of \(Self.time(duration))")
                .accessibilityAdjustableAction { direction in
                    onScrub((position + (direction == .increment ? 10 : -10)) / duration)
                    onScrubEnd()
                }
                .accessibilityIdentifier("music-position")
            }
            .frame(height: 16)
            .onDisappear { onScrub(nil) }
        } else {
            Color.clear.frame(height: 16)
        }
    }

    /// The outputs to choose from.
    private func outputs(_ sound: IslandSound) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(sound.outputs) { output in
                    let on = output.id == sound.current
                    Button { onOutput(output.id) } label: {
                        Label(output.name, systemImage: output.symbol).font(.island(12, weight: .medium)).lineLimit(1)
                            .foregroundStyle(on ? IslandStyle.current.accent.color : .white.opacity(0.85))
                            .padding(.horizontal, 11).frame(height: 26)
                            .background(Capsule().fill(.white.opacity(on ? 0.16 : 0.08))).contentShape(Capsule())
                    }
                    .buttonStyle(PressScaleStyle())
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .accessibilityIdentifier("music-output-choice")
                }
            }
            .frame(minWidth: 0)
        }
        .scrollIndicators(.never)
    }

    /// The volume: a short pill, so it is never taken for a second song bar. Click or drag anywhere in it.
    private func volumePill(_ volume: Double) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Rectangle().fill(.white.opacity(0.1))
                Rectangle().fill(.white.opacity(volumeDrag == nil ? 0.24 : 0.36)).frame(width: proxy.size.width * volume)
                Image(systemName: volume == 0 ? "speaker.slash.fill" : volume < 0.34 ? "speaker.wave.1.fill" : volume < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.85)).padding(.leading, 9)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { onVolume($0.location.x / max(proxy.size.width, 1)) }
                .onEnded { _ in onVolume(nil) })
        }
        .clipShape(Capsule())
        .frame(width: 74, height: 26)
        .onDisappear { onVolume(nil) }
        .help("Volume \(Int((volume * 100).rounded()))%")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Volume")
        .accessibilityValue("\(Int((volume * 100).rounded())) percent")
        .accessibilityAdjustableAction { direction in
            onVolume(volume + (direction == .increment ? 0.0625 : -0.0625))
            onVolume(nil)
        }
        .accessibilityIdentifier("music-volume")
    }

    /// The other player: its song, play or pause, and next.
    private func secondRow(_ media: IslandMedia) -> some View {
        HStack(spacing: 10) {
            MediaArtwork(media: media, size: 20, radius: 5)
            Text(media.title).font(.island(12, weight: .semibold)).foregroundStyle(.white.opacity(0.9)).lineLimit(1)
            Text(media.subtitle).font(.island(12)).foregroundStyle(.white.opacity(0.45)).lineLimit(1).layoutPriority(-1)
            Spacer(minLength: 6)
            ForEach([IslandMedia.Action.playPause, .next], id: \.self) { action in
                let label = action == .next ? "Next" : media.isPlaying ? "Pause" : "Play"
                Button { onSecond(action) } label: {
                    Image(systemName: action == .next ? "forward.fill" : media.isPlaying ? "pause.fill" : "play.fill")
                        .font(.island(12, weight: .semibold)).foregroundStyle(.white)
                        .contentTransition(.symbolEffect(.replace)).frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle())
                .help(label)
                .accessibilityLabel("\(label), \(media.title)")
                .accessibilityIdentifier("music-second-\(action.rawValue)")
            }
        }
        .padding(.leading, 10).padding(.trailing, 6)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(.white.opacity(0.07)))
    }

    /// A lyrics setting beside the lyrics: lit while on, the same value as in Settings.
    private func toggle(_ setting: WritableKeyPath<IslandAppearance, Bool>, _ name: String, id: String,
                        @ViewBuilder icon: () -> some View) -> some View {
        let isOn = IslandStyle.current[keyPath: setting]
        return Button { onToggle(setting) } label: {
            icon()
                .foregroundStyle(isOn ? IslandStyle.current.accent.color : .white.opacity(0.45))
                .frame(width: 36, height: 24)
                .background(Capsule().fill(.white.opacity(isOn ? 0.12 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .help("\(name): \(isOn ? "on" : "off")")
        .accessibilityLabel(name)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityIdentifier(id)
    }

    private func control(_ symbol: String, _ action: IslandMedia.Action, _ label: String,
                         size: CGFloat, dim: Bool = false) -> some View {
        Button { onAction(action) } label: {
            Image(systemName: symbol).font(.island(size, weight: .semibold))
                .foregroundStyle(.white.opacity(dim ? 0.45 : 1))
                .frame(width: 36, height: 36).contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .help(label)
        .accessibilityLabel(label)
        .accessibilityIdentifier("music-\(action.rawValue)")
    }

    static func time(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Album art with the playing app's icon on its corner; the app icon alone when there is no art.
public struct MediaArtwork: View {
    let media: IslandMedia
    let size: CGFloat
    let radius: CGFloat

    public init(media: IslandMedia, size: CGFloat, radius: CGFloat) {
        self.media = media
        self.size = size
        self.radius = radius
    }

    private var appIcon: NSImage? {
        guard let id = media.appBundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else {
            return nil
        }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    public var body: some View {
        Group {
            if let data = media.artwork, let art = NSImage(data: data) {
                Image(nsImage: art).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                    .overlay(alignment: .bottomTrailing) {
                        if let icon = appIcon {
                            Image(nsImage: icon).resizable()
                                .frame(width: size * 0.34, height: size * 0.34)
                                .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
                                .offset(x: size * 0.08, y: size * 0.08)
                        }
                    }
            } else if let icon = appIcon {
                Image(nsImage: icon).resizable().frame(width: size, height: size)
            } else {
                RoundedRectangle(cornerRadius: radius, style: .continuous).fill(.white.opacity(0.08))
                    .frame(width: size, height: size)
                    .overlay(Image(systemName: "music.note").font(.island(size * 0.35)).foregroundStyle(.white.opacity(0.4)))
            }
        }
        .accessibilityHidden(true)
    }
}

/// What a tab shows when it has nothing yet: an icon, one bold line, and what to do next
/// (the Prompter image's empty state).
struct EmptyState: View {
    let symbol: String
    let title: String
    let hint: String

    var body: some View {
        Group {
            if IslandStyle.current.character, let image = CharacterPose.sleeping.image {
                HStack(spacing: 16) {
                    CharacterCard(image: image, size: 76)
                    VStack(alignment: .leading, spacing: 4) { words.multilineTextAlignment(.leading) }
                }
            } else {
                VStack(spacing: 6) {
                    Image(systemName: symbol).font(.island(20, weight: .medium)).foregroundStyle(.white.opacity(0.55))
                    words.multilineTextAlignment(.center)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var words: some View {
        Text(title).font(.island(14, weight: .semibold)).foregroundStyle(.white)
        Text(hint).font(.island(12)).foregroundStyle(.white.opacity(0.5)).fixedSize(horizontal: false, vertical: true)
    }
}

/// Plan meters side by side: label, bar, caption.
/// The top strip of the open island: the 5-hour meter left of the notch, the 7-day meter right.
/// Each keeps its side when the other is missing.
private struct NotchStrip: View {
    let gauges: [IslandGauge]
    let cutoutWidth: CGFloat
    var canStartSession = false
    var onNewSession: () -> Void = {}

    var body: some View {
        HStack(spacing: 0) {
            if canStartSession {
                Button(action: onNewSession) {
                    Image(systemName: "plus")
                        .font(.island(10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(.white.opacity(0.12)))
                }
                .buttonStyle(PressScaleStyle())
                .help("New session")
                .accessibilityLabel("New session")
                .accessibilityIdentifier("new-session")
                .padding(.trailing, 8)
            }
            side(gauges.first { $0.id == "five-hour" }, alignment: .leading)
            Color.clear.frame(width: cutoutWidth + 16)
            side(gauges.first { $0.id == "seven-day" }, alignment: .trailing)
        }
    }

    private func side(_ gauge: IslandGauge?, alignment: Alignment) -> some View {
        Group {
            if let gauge { CompactGauge(gauge: gauge) }
        }
        .frame(maxWidth: .infinity, alignment: alignment)
    }
}

private struct CompactGauge: View {
    let gauge: IslandGauge

    var body: some View {
        HStack(spacing: 5) {
            Text(gauge.label)
                .font(.island(10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.6))
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.12))
                    Capsule()
                        .fill(GaugeRow.color(for: gauge.fraction))
                        .frame(width: proxy.size.width * min(max(gauge.fraction, 0), 1))
                }
            }
            .frame(width: 40, height: 4)
            Text(gauge.caption)
                .font(.island(10, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.55))
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .help(gauge.caption)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("gauge-\(gauge.id)")
    }
}

private struct GaugeRow: View {
    let gauges: [IslandGauge]

    var body: some View {
        HStack(spacing: 16) {
            ForEach(gauges) { gauge in
                HStack(spacing: 6) {
                    Text(gauge.label)
                        .font(.island(10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.12))
                            Capsule()
                                .fill(Self.color(for: gauge.fraction))
                                .frame(width: proxy.size.width * min(max(gauge.fraction, 0), 1))
                        }
                    }
                    .frame(width: 70, height: 5)
                    Text(gauge.caption)
                        .font(.island(10, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("gauge-\(gauge.id)")
            }
            Spacer(minLength: 0)
        }
    }

    /// Calm until the window is mostly used.
    static func color(for fraction: Double) -> Color {
        switch fraction {
        case ..<0.7: .white.opacity(0.75)
        case ..<0.9: .orange
        default: .red
        }
    }
}

/// A question with buttons: a header, then a body (command, diff or plan) or choice chips, then
/// the actions.
private struct PromptCard: View {
    let prompt: IslandPrompt
    let selections: [[Int]]
    let shownInFull: Bool
    let waitingCount: Int
    let onAction: (String, String) -> Void
    let onShowInFull: (String) -> Void
    let onPick: (String, Int, Int) -> Void
    let otherOpenGroup: Int?
    let customAnswers: [Int: String]
    let onOpenOther: (String, Int) -> Void
    let onOtherText: (String, Int, String) -> Void
    let onOtherSubmit: (String) -> Void

    private var gated: Bool { prompt.gatedUntilShown && !shownInFull }

    private var tintColor: Color {
        switch prompt.tint {
        case .approval: .agentAccent
        case .question: .cyan
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            switch prompt.layout {
            case .standard where prompt.gatedUntilShown && shownInFull:
                ScrollView { bodyText }.frame(maxHeight: .infinity)
            case .standard: bodyText.lineLimit(12)
            case .long: ScrollView { bodyText }.frame(maxHeight: .infinity)
            case .choices: choices
            }
            actions
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(tintColor.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(tintColor.opacity(0.4), lineWidth: 1))
        .overlay(alignment: .bottom) {
            if let expiresAt = prompt.expiresAt {
                CountdownBar(expiresAt: expiresAt, color: tintColor).padding(.horizontal, 16)
            }
        }
        .accessibilityIdentifier("prompt-card")
    }

    private var header: some View {
        HStack(spacing: 7) {
            Image(systemName: prompt.tint == .approval ? "hand.raised.fill" : "questionmark.bubble.fill")
                .font(.island(12, weight: .semibold))
                .foregroundStyle(tintColor)
            Text(prompt.headline + (prompt.tint == .approval && !prompt.headline.hasSuffix("?") ? "?" : ""))
                .font(.island(14, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
            Spacer(minLength: 6)
            if let warning = prompt.warning {
                Text(warning.uppercased())
                    .font(.island(9, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(.red.opacity(0.85)))
                    .accessibilityIdentifier("prompt-warning")
            }
            if waitingCount > 0 {
                Text("1 of \(waitingCount + 1)")
                    .font(.island(11))
                    .foregroundStyle(.white.opacity(0.5))
            }
        }
    }

    private var bodyText: some View {
        Text(prompt.body)
            .font(.island(12.5, design: prompt.layout == .long ? .default : .monospaced))
            .foregroundStyle(prompt.layout == .long ? .white.opacity(0.9) : tintColor.opacity(0.95))
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(prompt.warning == nil ? 0 : 6)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(prompt.warning == nil ? .clear : .red.opacity(0.6), lineWidth: 1)
            )
            .textSelection(.enabled)
            .accessibilityIdentifier("prompt-body")
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(prompt.choices.enumerated()), id: \.offset) { groupIndex, group in
                VStack(alignment: .leading, spacing: 5) {
                    Text(group.text + (group.allowsMultiple ? "  (pick any)" : ""))
                        .font(.island(12, weight: .medium))
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    FlowLayout(spacing: 6) {
                        ForEach(Array(group.options.enumerated()), id: \.offset) { optionIndex, option in
                            chip(option, selected: isSelected(groupIndex, optionIndex),
                                 number: optionIndex < 4 ? optionIndex + 1 : nil) {
                                onPick(prompt.id, groupIndex, optionIndex)
                            }
                            .accessibilityIdentifier("prompt-option-\(groupIndex)-\(optionIndex)")
                        }
                        chip(.init(label: "Other…", detail: "Type your own answer"),
                             selected: otherOpenGroup == groupIndex || !(customAnswers[groupIndex] ?? "").isEmpty) {
                            onOpenOther(prompt.id, groupIndex)
                        }
                        .accessibilityIdentifier("prompt-other-\(groupIndex)")
                    }
                    if otherOpenGroup == groupIndex {
                        IslandTextField(
                            placeholder: "Your answer",
                            text: customAnswers[groupIndex] ?? "",
                            onChange: { onOtherText(prompt.id, groupIndex, $0) },
                            onSubmit: { onOtherSubmit(prompt.id) },
                            onCancel: { onOtherText(prompt.id, groupIndex, "") }
                        )
                        .frame(height: 20)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 6).fill(.white.opacity(0.08)))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func isSelected(_ group: Int, _ option: Int) -> Bool {
        selections.indices.contains(group) && selections[group].contains(option)
    }

    private func chip(_ option: IslandPrompt.ChoiceGroup.Option, selected: Bool, number: Int? = nil,
                      tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            HStack(spacing: 6) {
                if let number {
                    Text("\(number)")
                        .font(.island(10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(selected ? Color.black.opacity(0.5) : Color.white.opacity(0.4))
                }
                Text(option.label)
                    .font(.island(12, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.black : Color.white)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(selected ? Color.white : Color.white.opacity(0.15)))
        }
        .buttonStyle(PressScaleStyle())
        .help(option.detail ?? option.label)
    }

    private var actions: some View {
        // The reference row: every answer the same width, the primary last and filled.
        HStack(spacing: 8) {
            ForEach(prompt.actions.filter { $0.role == .secondary } + prompt.actions.filter { $0.role != .secondary }) { action in
                button(action)
            }
        }
    }

    private func button(_ action: IslandPrompt.Action) -> some View {
        let enabled = !action.needsCompleteSelection || prompt.isComplete(selections, custom: customAnswers)
        // A cut-off command: the first press shows all of it, the second press allows.
        let reveals = action.needsFullView && gated
        return Button {
            if reveals { onShowInFull(prompt.id) } else { onAction(prompt.id, action.id) }
        } label: {
            Text(reveals ? "Review & \(action.label.lowercased())" : action.label)
                .font(.island(13, weight: .semibold))
                .foregroundStyle(foreground(action.role))
                .lineLimit(1).minimumScaleFactor(0.75)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 28)
                .background(Capsule().fill(background(action.role)))
                .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .help(reveals ? "The command is cut off. This shows all of it; press again to allow." : action.label)
        .accessibilityIdentifier("prompt-\(action.id)")
    }

    private func foreground(_ role: IslandPrompt.Action.Role) -> Color {
        switch role {
        case .primary: .black.opacity(0.85)
        case .destructive, .normal: .white
        case .secondary: .white.opacity(0.85)
        }
    }

    private func background(_ role: IslandPrompt.Action.Role) -> Color {
        switch role {
        case .primary: tintColor
        case .destructive, .normal, .secondary: .white.opacity(0.12)
        }
    }
}

/// Lays children out left to right, wrapping to a new line when the width runs out, so option
/// labels are shown whole instead of truncated.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indexes {
                let size = subviews[index].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
                subviews[index].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row {
        var indexes: [Int] = []
        var y: CGFloat = 0
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil))
            if !current.indexes.isEmpty, current.width + spacing + size.width > width {
                rows.append(current)
                current = Row(y: current.y + current.height + spacing)
            }
            current.width += (current.indexes.isEmpty ? 0 : spacing) + size.width
            current.height = max(current.height, size.height)
            current.indexes.append(index)
        }
        if !current.indexes.isEmpty { rows.append(current) }
        return rows
    }
}

/// A coloured dot; pulses while the agent needs the user.
///
/// Uses `TimelineView` rather than `@State`: the Command Line Tools ship no SwiftUI macro plugin
/// (CLAUDE.md, Conventions). The timeline is paused unless the dot pulses, so a calm island costs
/// no redraws.
struct StatusDot: View {
    let status: IslandItem.Status
    let size: CGFloat

    private var pulses: Bool { status == .needsYou }

    private var color: Color {
        switch status {
        case .needsYou: .orange
        case .working: .blue
        case .idle: .gray
        case .done: .green
        case .failed: .red
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !pulses)) { context in
            Circle()
                .fill(color)
                .frame(width: size, height: size)
                .opacity(pulses ? Self.pulseOpacity(at: context.date) : 1)
        }
    }

    /// Eases between 1.0 and 0.35 every 1.4 s.
    static func pulseOpacity(at date: Date) -> Double {
        let phase = date.timeIntervalSinceReferenceDate * .pi / 0.7
        return 0.35 + 0.65 * (0.5 + 0.5 * cos(phase))
    }
}

extension Color {
    /// The island's accent (Settings › Appearance; the reference's warm orange by default): Allow,
    /// ticks, the session's title.
    @MainActor public static var agentAccent: Color { IslandStyle.current.accent.color }
}

/// The right slot of the resting island: a turning arc while working, a hand while waiting, a
/// check once done (the collapsed agent image).
private struct CompactGlyph: View {
    let status: IslandItem.Status

    var body: some View {
        symbol
    }

    @ViewBuilder
    private var symbol: some View {
        switch status {
        case .working:
            // macOS's own spinner (Core Animation): no per-frame SwiftUI redraws at rest.
            ProgressView()
                .progressViewStyle(.circular)
                .controlSize(.small)
                .tint(Color.agentAccent)
                .scaleEffect(0.62)
                .frame(width: 13, height: 13)
                .accessibilityLabel("Working")
        case .needsYou:
            // A slow pulse: 10 redraws a second is plenty.
            TimelineView(.animation(minimumInterval: 1.0 / 10)) { context in
                Image(systemName: "hand.raised.fill")
                    .font(.island(12, weight: .semibold))
                    .foregroundStyle(.orange)
                    .opacity(StatusDot.pulseOpacity(at: context.date))
            }
            .accessibilityLabel("Needs you")
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(.island(13, weight: .semibold))
                .foregroundStyle(.green)
                .accessibilityLabel("Done")
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.island(12, weight: .semibold))
                .foregroundStyle(.red)
                .accessibilityLabel("Stopped by an error")
        case .idle:
            Circle().fill(.gray).frame(width: 7, height: 7).accessibilityLabel("Idle")
        }
    }
}

/// A sideways live activity: its label left of the cutout, its value right of it.
struct ActivityRow: View {
    let activity: IslandActivity
    let cutoutWidth: CGFloat

    private var color: Color {
        switch activity.tint {
        case .neutral: .white
        case .green: .green
        case .orange: .orange
        case .blue: .blue
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                if let level = activity.level {
                    BatteryGlyph(level: level, color: color)
                }
                if let symbol = activity.leadingSymbol {
                    Image(systemName: symbol).font(.island(12, weight: .bold)).foregroundStyle(color)
                        .contentTransition(.symbolEffect(.replace))
                }
                if let text = activity.leadingText {
                    Text(text).font(.island(13, weight: .semibold)).foregroundStyle(.white)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Color.clear.frame(width: cutoutWidth)
            HStack(spacing: 6) {
                if let bar = activity.bar {
                    LevelBar(fraction: bar)
                }
                if let text = activity.trailingText {
                    Text(text).font(.island(activity.isCompact ? 14 : 13, weight: .semibold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(color)
                        .contentTransition(.numericText())
                }
                if let symbol = activity.trailingSymbol {
                    Image(systemName: symbol).font(.island(15, weight: .medium))
                        .foregroundStyle(color, .white.opacity(0.4))
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("notch-activity-\(activity.id)")
    }
}

/// The volume or the brightness as a thin bar that follows each key press.
private struct LevelBar: View {
    let fraction: Double
    static let width: CGFloat = 40

    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(.white.opacity(0.25))
            Capsule().fill(.white).frame(width: Self.width * min(max(fraction, 0), 1))
        }
        .frame(width: Self.width, height: 5)
        .animation(.easeOut(duration: 0.12), value: fraction)
        .accessibilityLabel("\(Int((fraction * 100).rounded())) percent")
    }
}

/// A battery outline filling to `level` from empty when it appears, with a bolt across it.
private struct BatteryGlyph: View {
    let level: Double
    let color: Color
    @State private var shown = 0.0

    var body: some View {
        HStack(spacing: 1.5) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                    .strokeBorder(.white.opacity(0.45), lineWidth: 1.2)
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(color)
                    .frame(width: max(2, 22 * shown))
                    .padding(2)
            }
            .frame(width: 27, height: 13)
            .overlay {
                Image(systemName: "bolt.fill").font(.system(size: 8, weight: .heavy))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.5), radius: 1)
            }
            RoundedRectangle(cornerRadius: 1, style: .continuous).fill(.white.opacity(0.45)).frame(width: 2, height: 5)
        }
        .onAppear { withAnimation(.easeOut(duration: 0.8).delay(0.15)) { shown = min(max(level, 0), 1) } }
        .onChange(of: level) { _, new in withAnimation(.easeOut(duration: 0.4)) { shown = min(max(new, 0), 1) } }
        .accessibilityHidden(true)
    }
}

/// One banner row (the Claude finished, AirPods and permission images): a 46 pt icon with a
/// status badge, a bold title and one grey line, then its trailing part.
private struct PeekRow<Trailing: View>: View {
    let iconBundleID: String?
    let symbol: String
    let badge: IslandItem.Status?
    let title: String
    let subtitle: String
    let monospacedSubtitle: Bool
    var eyebrow: String? = nil
    /// A device: its symbol drawn large and white, no tile behind it.
    var plainIcon = false
    @ViewBuilder let trailing: () -> Trailing

    /// The character for this news, when it is shown: it takes the icon's place, and the app's icon
    /// moves to the corner.
    private var character: NSImage? {
        guard IslandStyle.current.character, let badge else { return nil }
        return switch badge {
        case .done: CharacterPose.saluting.image
        case .failed: CharacterPose.shocked.image
        case .needsYou: CharacterPose.guarding.image
        case .working, .idle: nil
        }
    }

    private var appIcon: NSImage? {
        guard let id = iconBundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    var body: some View {
        HStack(spacing: 14) {
            Group {
                if let character {
                    CharacterCard(image: character, size: 56)
                } else if let icon = appIcon {
                    Image(nsImage: icon).resizable().frame(width: 46, height: 46)
                } else if plainIcon {
                    Image(systemName: symbol).font(.system(size: 30, weight: .regular)).foregroundStyle(.white)
                        .frame(width: 46, height: 46)
                } else {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.agentAccent.gradient)
                        .frame(width: 44, height: 44)
                        .overlay(Image(systemName: symbol).font(.island(20, weight: .semibold)).foregroundStyle(.white))
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if character != nil, let icon = appIcon {
                    Image(nsImage: icon).resizable().frame(width: 22, height: 22).offset(x: 6, y: 5)
                } else if let badge {
                    Image(systemName: badge == .done ? "checkmark" : badge == .failed ? "exclamationmark" : "hand.raised.fill")
                        .font(.island(8, weight: .heavy)).foregroundStyle(badge == .needsYou ? .orange : .white)
                        .frame(width: 17, height: 17)
                        .background(Circle().fill(badge == .done ? Color.green : badge == .failed ? .red : .black))
                        .overlay(Circle().strokeBorder(.black, lineWidth: 2))
                        .offset(x: 4, y: 4)
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                if let eyebrow {
                    Text(eyebrow).font(.island(13, weight: .medium)).foregroundStyle(.white.opacity(0.55))
                }
                Text(title).font(.island(16, weight: .semibold)).foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.8)
                if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.island(monospacedSubtitle ? 13 : 13, design: monospacedSubtitle ? .monospaced : .default))
                    .foregroundStyle(monospacedSubtitle ? Color.agentAccent : .white.opacity(0.55))
                    .lineLimit(1).truncationMode(.tail)
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 8) { trailing() }
        }
        .frame(maxHeight: .infinity)
        .accessibilityIdentifier("peek-row")
    }
}

/// A capsule answer in a banner: grey, or filled with the agent's orange when primary.
private struct PeekButton: View {
    let label: String
    let primary: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.island(14, weight: .semibold))
                .foregroundStyle(primary ? Color.black.opacity(0.85) : .white)
                .padding(.horizontal, 18).frame(height: 34)
                .background(Capsule().fill(primary ? Color.agentAccent : .white.opacity(0.12)))
                .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
    }
}

/// A lyric line that fills from grey to white as it is sung (the lyrics images' sweep).
struct SweepText: View {
    let text: String
    let progress: Double
    let size: CGFloat

    var body: some View {
        let p = min(max(progress, 0), 1)
        Text(text)
            .font(.island(size, weight: .semibold))
            .foregroundStyle(.white.opacity(0.38))
            .overlay {
                Text(text)
                    .font(.island(size, weight: .semibold))
                    .foregroundStyle(.white)
                    .mask {
                        LinearGradient(stops: [
                            .init(color: .white, location: 0),
                            .init(color: .white, location: max(0, p - 0.015)),
                            .init(color: .clear, location: min(1, p + 0.015)),
                        ], startPoint: .leading, endPoint: .trailing)
                    }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
    }
}

/// Lyrics nobody has timed yet: the words to scroll through.
private struct PlainLyrics: View {
    let lines: [String]

    var body: some View {
        ScrollView {
            VStack(spacing: 5) {
                Text("Not timed yet. Scroll to read.").font(.island(11)).foregroundStyle(.white.opacity(0.4))
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line).font(.island(13, weight: .medium)).foregroundStyle(.white.opacity(0.8))
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.never)
        .accessibilityIdentifier("music-plain-lyrics")
    }
}

/// The Music tab's lyrics: the previous line, the one being sung with its sweep, the next; or
/// what the lookup is doing ("Waiting for lyrics", "No lyrics for this song").
private struct LyricLines: View {
    let lyrics: IslandLyrics
    let media: IslandMedia

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !media.isPlaying)) { context in
            let time = media.position(at: context.date) ?? 0
            switch lyrics.status {
            case .loading: note("Waiting for lyrics…")
            case .notFound, .plain: note("No lyrics for this song")
            case .found:
                let index = lyrics.index(at: time)
                VStack(spacing: 5) {
                    dim(index.map { $0 - 1 })
                    if let index {
                        SweepText(text: lyrics.lines[index].text.isEmpty ? "♪" : lyrics.lines[index].text,
                                  progress: lyrics.progress(index, at: time), size: 15)
                            .id(index)
                            .transition(.asymmetric(insertion: .offset(y: 14).combined(with: .opacity),
                                                    removal: .offset(y: -14).combined(with: .opacity)))
                    } else {
                        Text("♪").font(.island(15, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
                    }
                    dim((index ?? -1) + 1)
                }
                .frame(maxWidth: .infinity)
                .animation(.spring(duration: 0.4, bounce: 0.1), value: index)
            }
        }
        .accessibilityIdentifier("music-lyrics")
    }

    @ViewBuilder
    private func dim(_ index: Int?) -> some View {
        if let index, lyrics.lines.indices.contains(index) {
            Text(lyrics.lines[index].text.isEmpty ? "♪" : lyrics.lines[index].text)
                .font(.island(13, weight: .medium)).foregroundStyle(.white.opacity(0.4))
                .lineLimit(1).minimumScaleFactor(0.8)
                .id(index)
                .transition(.opacity)
        } else {
            Text(" ").font(.island(13))
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.island(13, weight: .medium)).foregroundStyle(.white.opacity(0.45))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The line being sung, under the resting notch (the lyrics Highlight image).
private struct LyricStrip: View {
    let lyrics: IslandLyrics
    let media: IslandMedia

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !media.isPlaying)) { context in
            let time = media.position(at: context.date) ?? 0
            let index = lyrics.index(at: time)
            Group {
                if let index, !lyrics.lines[index].text.isEmpty {
                    SweepText(text: lyrics.lines[index].text, progress: lyrics.progress(index, at: time), size: 14)
                        .id(index)
                        .transition(.asymmetric(insertion: .offset(y: 10).combined(with: .opacity),
                                                removal: .offset(y: -10).combined(with: .opacity)))
                } else {
                    Text("♪").font(.island(14, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
                }
            }
            .frame(maxWidth: .infinity)
            .animation(.spring(duration: 0.35, bounce: 0.1), value: index)
        }
        .accessibilityIdentifier("notch-lyric-strip")
    }
}

/// A battery level as a ring with its number (the AirPods image): green, orange under 20%.
private struct LevelRing: View {
    let value: Double

    var body: some View {
        let color: Color = value < 0.2 ? .orange : .green
        ZStack {
            Circle().stroke(color.opacity(0.22), lineWidth: 3)
            Circle().trim(from: 0, to: min(max(value, 0), 1))
                .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(Int((value * 100).rounded()))")
                .font(.island(14, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(color)
        }
        .frame(width: 38, height: 38)
        .accessibilityLabel("Battery \(Int((value * 100).rounded())) percent")
    }
}
