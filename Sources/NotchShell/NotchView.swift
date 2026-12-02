import SwiftUI

/// The island's look: a black shape hugging the top edge with rounded bottom corners.
///
/// At rest with items: a status dot left of the cutout and a count right of it. Open: one row per
/// item, most urgent first.
struct NotchView: View {
    let state: NotchState
    let onHover: (Bool) -> Void
    let onAction: (String, String) -> Void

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
                expandedContent
                    .padding(.top, restingHeight + 10)
                    .padding(.horizontal, 18)
                    .transition(.opacity)
            } else if let headline = state.items.headlineStatus {
                compactContent(headline)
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
            StatusDot(status: headline, size: 9)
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

    // MARK: - Expanded

    @ViewBuilder
    private var expandedContent: some View {
        if let prompt = state.prompts.first {
            VStack(spacing: 6) {
                PromptCard(prompt: prompt, waitingCount: state.prompts.count - 1, onAction: onAction)
                    .frame(height: NotchController.promptHeight)
                ForEach(state.items.prefix(NotchController.maxRowsBesidePrompt)) { item in
                    ItemRow(item: item)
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
                    ItemRow(item: item)
                        .frame(height: NotchController.rowHeight)
                }
            }
        }
    }
}

private struct ItemRow: View {
    let item: IslandItem

    var body: some View {
        HStack(spacing: 10) {
            StatusDot(status: item.status, size: 8)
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
            Text(item.since, style: .timer)
                .font(.system(size: 11, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.5))
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("notch-item-\(item.id)")
    }
}

/// A question with buttons: what is asked, the exact thing (monospaced), and the actions.
private struct PromptCard: View {
    let prompt: IslandPrompt
    let waitingCount: Int
    let onAction: (String, String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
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
                        .accessibilityIdentifier("approval-warning")
                }
                if waitingCount > 0 {
                    Text("+\(waitingCount) more")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.5))
                }
            }

            Text(prompt.body)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(6)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(.white.opacity(0.07))
                        .strokeBorder(prompt.warning == nil ? .clear : .red.opacity(0.6), lineWidth: 1)
                )
                .textSelection(.enabled)
                .accessibilityIdentifier("approval-body")

            HStack(spacing: 8) {
                ForEach(prompt.actions.filter { $0.role == .secondary }) { action in
                    button(action)
                }
                Spacer(minLength: 0)
                ForEach(prompt.actions.filter { $0.role != .secondary }) { action in
                    button(action)
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.05)))
        .accessibilityIdentifier("approval-card")
    }

    private func button(_ action: IslandPrompt.Action) -> some View {
        Button {
            onAction(prompt.id, action.id)
        } label: {
            Text(action.label)
                .font(.system(size: 12, weight: action.role == .primary ? .semibold : .regular))
                .foregroundStyle(foreground(action.role))
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Capsule().fill(background(action.role)))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("approval-\(action.id)")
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
