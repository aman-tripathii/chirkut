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
    let onBannerAction: (String) -> Void
    let onBulkReview: () -> Void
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

    var body: some View {
        ZStack(alignment: .top) {
            UnevenRoundedRectangle(
                bottomLeadingRadius: isExpanded ? 22 : 10,
                bottomTrailingRadius: isExpanded ? 22 : 10
            )
            .fill(.black)

            if isExpanded {
                // Usage meters at notch level, either side of the cutout: space that was empty,
                // so the tabs below keep all their height.
                NotchStrip(gauges: state.gauges, cutoutWidth: state.geometry?.restingFrame.width ?? 200,
                           canStartSession: state.launcher.map { !$0.agents.isEmpty } ?? false,
                           onNewSession: onOpenLauncher)
                    .frame(height: restingHeight)
                    .padding(.horizontal, 18)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .transition(.opacity)
                VStack(spacing: 6) {
                    if let note = state.note {
                        Text(note)
                            .font(.system(size: 11, weight: .medium))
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
                    TabBar(tabs: state.visibleTabs, selected: state.selectedTab, waiting: !state.prompts.isEmpty,
                           onSelect: onSelectTab)
                        .frame(height: NotchController.tabBarHeight)
                }
                    .padding(.top, restingHeight + 8)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                    .transition(.opacity)
            } else if state.fullscreen {
                EmptyView()
            } else if let headline = state.items.headlineStatus {
                compactContent(headline)
                    .frame(height: restingHeight)
                    .transition(.opacity)
            } else if let media = state.media {
                compactMedia(media)
                    .frame(height: restingHeight)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: isExpanded)
        .animation(.easeInOut(duration: 0.2), value: state.items)
        .onHover(perform: onHover)
        .accessibilityIdentifier("notch-island")
    }

    // MARK: - Compact

    private func compactContent(_ headline: IslandItem.Status) -> some View {
        HStack(spacing: 0) {
            CompactIcon(bundleID: state.items.first(where: { $0.status == headline })?.iconBundleID, status: headline)
                .frame(width: NotchController.sideSlotWidth)
                .accessibilityIdentifier("notch-compact-status")
            Spacer(minLength: 0)
            Text("\(state.items.count)")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: NotchController.sideSlotWidth)
                .accessibilityIdentifier("notch-compact-count")
        }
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
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
            .frame(width: NotchController.sideSlotWidth)
            Spacer(minLength: 0)
            EqualizerBars(isPlaying: media.isPlaying)
                .frame(width: 14, height: 11)
                .frame(width: NotchController.sideSlotWidth)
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
                    .font(.system(size: 10, weight: .semibold))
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
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 10).padding(.vertical, 3)
                    .background(Capsule().fill(.white))
                    .accessibilityIdentifier("reply-send")
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.08)))
            if let error = state.replyError {
                Text(error)
                    .font(.system(size: 10))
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
                } else {
                    ScrollView { expandedContent }
                        .scrollIndicators(.never)
                }
            }
        case .music:
            MusicTab(media: state.media, onAction: onMediaAction)
        case .chat, .calendar, .settings:
            if let view = tabContent(state.selectedTab) {
                view.environment(\.colorScheme, .dark)
            } else {
                Text("\(state.selectedTab.title) is coming soon.")
                    .font(.system(size: 12))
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
            Text("No agents running.")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.6))
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(spacing: 0) {
                ForEach(state.items.prefix(NotchController.maxVisibleRows)) { item in
                    ItemRow(item: item, isHovered: state.hoveredItemID == item.id, onTap: onItemTap, onReply: onItemReply, onDiff: onItemDiff, onHover: onItemHover,
                            compactArmed: state.compactArmedID == item.id, onStop: onItemStop, onCompact: onItemCompact)
                        .frame(height: NotchController.rowHeight)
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
                Text("New session").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                Spacer()
                Button(action: onCloseLauncher) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.5))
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
                Text("In a new git worktree").font(.system(size: 12)).foregroundStyle(.white.opacity(0.85))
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
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(.black)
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
                .font(.system(size: 11, weight: .medium))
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
                        .font(.system(size: 11, weight: .semibold))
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

    /// Two columns while something waits: who is asking and what it did, then the card itself.
    private func promptLayout(_ prompt: IslandPrompt) -> some View {
        let focus = state.sessionFocus(for: prompt)
        return HStack(alignment: .top, spacing: 12) {
            SessionColumn(item: focus.focused, title: prompt.title, others: focus.others,
                          waitingCount: state.prompts.count - 1, onTap: onItemTap,
                          bulk: state.bulkAllow, reviewing: state.bulkReviewOpen, onBulkReview: onBulkReview)
                .frame(width: NotchController.sessionColumnWidth)
            Group {
                if state.bulkReviewOpen, let bulk = state.bulkAllow {
                    BulkAllowCard(bulk: IslandBulkAllow(entries: state.bulkReviewEntries,
                                                        leftOut: bulk.leftOut + bulk.entries.count - state.bulkReviewEntries.count),
                                  onCancel: onBulkReview, onConfirm: onBulkConfirm)
                } else if prompt.layout == .choices {
                    ScrollView { card(prompt).fixedSize(horizontal: false, vertical: true) }
                        .scrollIndicators(.never)
                } else {
                    card(prompt).frame(maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.top, 4)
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
            HStack(spacing: 8) {
                AppIconWithStatus(bundleID: item?.iconBundleID, status: .needsYou)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item?.title ?? title)
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                    if let item {
                        Text(item.since, style: .timer)
                            .font(.system(size: 11, design: .rounded)).monospacedDigit()
                            .foregroundStyle(.white.opacity(0.5))
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { if let id = item?.id { onTap(id) } }
            .help("Open this session")
            StepChecklist(steps: Array((item?.steps ?? []).suffix(5)), ending: .waiting, leading: 4)
            Spacer(minLength: 0)
            if waitingCount > 0 {
                Text("\(waitingCount) more waiting")
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(.orange.opacity(0.9))
            }
            if let bulk, bulk.isOffered, !reviewing {
                Button(action: onBulkReview) {
                    Label("Review \(bulk.entries.count) safe requests", systemImage: "checklist")
                        .font(.system(size: 11, weight: .semibold))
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
                    Text(other.title).font(.system(size: 11)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(other.since, style: .timer)
                        .font(.system(size: 10, design: .rounded)).monospacedDigit()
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

    var body: some View {
        HStack(spacing: 10) {
            AppIconWithStatus(bundleID: item.iconBundleID, status: item.status)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let detail = item.detail {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            if let diff = item.diff {
                Button { onDiff(item.id) } label: {
                    Text("+\(diff.added) \u{2212}\(diff.removed)")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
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
                        .font(.system(size: 10, weight: .semibold))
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
                            Text("Compact?").font(.system(size: 10, weight: .semibold)).foregroundStyle(.black)
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Capsule().fill(.white))
                        } else {
                            Image(systemName: "arrow.down.right.and.arrow.up.left")
                                .font(.system(size: 10, weight: .semibold))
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
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(isHovered ? 0.9 : 0.45))
                        .frame(width: 24, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle())
                .help("Reply to this session")
                .accessibilityLabel("Reply")
                .accessibilityIdentifier("notch-reply-\(item.id)")
            }
            if let trailing = item.trailing {
                Text(trailing)
                    .font(.system(size: 11, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.5))
            }
            Text(item.since, style: .timer)
                .font(.system(size: 11, design: .rounded))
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
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(media.subtitle)
                    .font(.system(size: 11))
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
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(label)
        .accessibilityIdentifier("media-\(action.rawValue)")
    }
}

/// Three bars that bounce while playing and rest flat when paused. `TimelineView`, not `@State`
/// (no SwiftUI macros under the Command Line Tools); paused when not playing.
struct EqualizerBars: View {
    let isPlaying: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !isPlaying)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<3, id: \.self) { index in
                    Capsule()
                        .fill(.white.opacity(0.85))
                        .frame(height: Self.height(index: index, time: t, playing: isPlaying))
                }
            }
        }
    }

    /// 0.3...1.0 of the full height, each bar on its own rhythm; 0.3 when paused.
    static func height(index: Int, time: Double, playing: Bool) -> CGFloat {
        guard playing else { return 11 * 0.3 }
        let speeds = [5.1, 3.7, 4.4]
        let level = 0.65 + 0.35 * sin(time * speeds[index] + Double(index))
        return 11 * level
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
                Text(diff.fileName).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                Text(title).font(.system(size: 11)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                Text("+\(diff.added)").font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(.green)
                Text("\u{2212}\(diff.removed)").font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(.red)
                Spacer(minLength: 0)
                Button("Open file", action: onOpen).buttonStyle(PressScaleStyle())
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.8))
                    .accessibilityIdentifier("diff-open")
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityLabel("Close")
                .accessibilityIdentifier("diff-close")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(diff.lines.enumerated()), id: \.offset) { _, line in
                        Text(Self.prefix(line.kind) + line.text)
                            .font(.system(size: 11, design: .monospaced))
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
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(Self.rows(steps: steps, ending: ending).enumerated()), id: \.offset) { _, row in
                HStack(spacing: 8) {
                    Image(systemName: symbol(row.mark))
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(color(row.mark))
                        .frame(width: 12)
                    Text(row.text)
                        .font(.system(size: 11, weight: row.mark == .done ? .regular : .medium))
                        .foregroundStyle(row.mark == .done ? .white.opacity(0.5) : color(row.mark))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
        .padding(.leading, leading)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("step-checklist")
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
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(bulk.entries) { entry in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(entry.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                            Text(entry.detail)
                                .font(.system(size: 11, design: .monospaced))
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
                    .font(.system(size: 10)).foregroundStyle(.orange.opacity(0.9))
            }
            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .buttonStyle(PressScaleStyle())
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(Capsule().fill(.white.opacity(0.12)))
                    .accessibilityIdentifier("bulk-cancel")
                Button("Allow \(bulk.entries.count)", action: onConfirm)
                    .buttonStyle(PressScaleStyle())
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(.black)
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
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: banner.symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(banner.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                Text(banner.subtitle).font(.system(size: 11)).foregroundStyle(tint).lineLimit(1)
            }
            Spacer(minLength: 8)
            ForEach(banner.actions, id: \.id) { action in
                Button { onAction(action.id) } label: {
                    HStack(spacing: 4) {
                        if let symbol = action.symbol { Image(systemName: symbol) }
                        Text(action.label)
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(action.isPrimary ? .black : .white)
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(Capsule().fill(action.isPrimary ? tint : .white.opacity(0.12)))
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityIdentifier("banner-\(action.id)")
            }
            Button { onAction(IslandBanner.dismissID) } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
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

/// The tab bar under the open island: icons, the selected one with its title.
private struct TabBar: View {
    let tabs: [IslandTab]
    let selected: IslandTab
    /// Something waits on the user: the Agents tab gets a dot.
    let waiting: Bool
    let onSelect: (IslandTab) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(tabs) { tab in
                Button { onSelect(tab) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 12, weight: .semibold))
                        if tab == selected {
                            Text(tab.title).font(.system(size: 12, weight: .semibold))
                        }
                    }
                    .foregroundStyle(.white.opacity(tab == selected ? 1 : 0.55))
                    .padding(.horizontal, tab == selected ? 12 : 10)
                    .frame(height: 26)
                    .background(Capsule().fill(.white.opacity(tab == selected ? 0.14 : 0)))
                    .overlay(alignment: .topTrailing) {
                        if tab == .agents && waiting && tab != selected {
                            Circle().fill(.orange).frame(width: 6, height: 6).offset(x: -4, y: 3)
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
        .background(Capsule().fill(.white.opacity(0.06)))
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: selected)
    }
}

/// The Music tab: a large player.
private struct MusicTab: View {
    let media: IslandMedia?
    let onAction: (IslandMedia.Action) -> Void

    var body: some View {
        if let media {
            HStack(spacing: 16) {
                if let data = media.artwork, let art = NSImage(data: data) {
                    Image(nsImage: art)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 110, height: 110)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .accessibilityHidden(true)
                } else if let id = media.appBundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                        .resizable()
                        .frame(width: 96, height: 96)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(media.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                        Text(media.subtitle).font(.system(size: 13)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                    }
                    if media.position != nil, let duration = media.duration, duration > 0 {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                        let position = media.position(at: context.date) ?? 0
                        VStack(spacing: 3) {
                            GeometryReader { proxy in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(.white.opacity(0.15))
                                    Capsule().fill(.white.opacity(0.85))
                                        .frame(width: proxy.size.width * min(max(position / duration, 0), 1))
                                }
                            }
                            .frame(height: 4)
                            HStack {
                                Text(Self.time(position))
                                Spacer()
                                Text("-" + Self.time(max(duration - position, 0)))
                            }
                            .font(.system(size: 10, design: .rounded)).monospacedDigit()
                            .foregroundStyle(.white.opacity(0.5))
                        }
                        }
                    }
                    HStack(spacing: 22) {
                        control("backward.fill", .previous, "Previous")
                        control(media.isPlaying ? "pause.fill" : "play.fill", .playPause, media.isPlaying ? "Pause" : "Play", size: 22)
                        control("forward.fill", .next, "Next")
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .accessibilityIdentifier("music-tab")
        } else {
            VStack(spacing: 6) {
                Image(systemName: "music.note").font(.system(size: 22)).foregroundStyle(.white.opacity(0.4))
                Text("Nothing is playing in Music or Spotify.")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func control(_ symbol: String, _ action: IslandMedia.Action, _ label: String, size: CGFloat = 16) -> some View {
        Button { onAction(action) } label: {
            Image(systemName: symbol).font(.system(size: size, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 34, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(label)
        .accessibilityIdentifier("music-\(action.rawValue)")
    }

    static func time(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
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
                        .font(.system(size: 10, weight: .bold))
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
                .font(.system(size: 10, weight: .semibold))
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
                .font(.system(size: 10, design: .rounded))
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
                        .font(.system(size: 10, weight: .semibold))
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
                        .font(.system(size: 10, design: .rounded))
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
        case .approval: .orange
        case .question: .cyan
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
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
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(tintColor.opacity(0.35), lineWidth: 1))
        .overlay(alignment: .bottom) {
            if let expiresAt = prompt.expiresAt {
                CountdownBar(expiresAt: expiresAt, color: tintColor).padding(.horizontal, 12)
            }
        }
        .accessibilityIdentifier("prompt-card")
    }

    private var header: some View {
        HStack(spacing: 8) {
            StatusDot(status: .needsYou, size: 8)
            Text(prompt.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
            Text(prompt.headline)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.6))
                .lineLimit(1)
            Spacer(minLength: 6)
            if let warning = prompt.warning {
                Text(warning.uppercased())
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(.red.opacity(0.85)))
                    .accessibilityIdentifier("prompt-warning")
            }
            if waitingCount > 0 {
                Text("1 of \(waitingCount + 1)")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.5))
            }
        }
    }

    private var bodyText: some View {
        Text(prompt.body)
            .font(.system(size: 11.5, design: prompt.layout == .long ? .default : .monospaced))
            .foregroundStyle(.white.opacity(0.9))
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, maxHeight: prompt.layout == .long ? nil : .infinity, alignment: .topLeading)
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(.white.opacity(0.07))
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
                        .font(.system(size: 12, weight: .medium))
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
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(selected ? Color.black.opacity(0.5) : Color.white.opacity(0.4))
                }
                Text(option.label)
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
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
        HStack(spacing: 8) {
            ForEach(prompt.actions.filter { $0.role == .secondary }) { action in
                button(action)
            }
            if gated {
                Button { onShowInFull(prompt.id) } label: {
                    Text("Read it all to allow")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(.orange.opacity(0.15)))
                }
                .buttonStyle(PressScaleStyle())
                .help("The command is cut off here. Allow unlocks once you have seen all of it.")
                .accessibilityIdentifier("prompt-show-all")
            }
            Spacer(minLength: 0)
            ForEach(prompt.actions.filter { $0.role != .secondary }) { action in
                button(action)
            }
        }
    }

    private func button(_ action: IslandPrompt.Action) -> some View {
        let enabled = (!action.needsCompleteSelection || prompt.isComplete(selections, custom: customAnswers))
            && !(action.needsFullView && gated)
        return Button {
            onAction(prompt.id, action.id)
        } label: {
            Text(action.label)
                .font(.system(size: 12, weight: action.role == .primary ? .semibold : .regular))
                .foregroundStyle(foreground(action.role))
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Capsule().fill(background(action.role)))
        }
        .buttonStyle(PressScaleStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityIdentifier("prompt-\(action.id)")
    }

    private func foreground(_ role: IslandPrompt.Action.Role) -> Color {
        switch role {
        case .primary: .black
        case .destructive, .normal: .white
        case .secondary: .white.opacity(0.6)
        }
    }

    private func background(_ role: IslandPrompt.Action.Role) -> Color {
        switch role {
        case .primary: .white
        case .destructive: .red.opacity(0.7)
        case .normal: .white.opacity(0.15)
        case .secondary: .clear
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
