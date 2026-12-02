import SwiftUI

/// The island's look: a black shape that hugs the top edge, with rounded bottom corners.
///
/// Phase 1 placeholder content. The slot model (agent card, now playing, assistant) replaces the
/// body of `expandedContent` as each feature lands.
struct NotchView: View {
    let state: NotchState
    let onHover: (Bool) -> Void

    private var isExpanded: Bool { state.mode == .expanded }

    var body: some View {
        ZStack(alignment: .top) {
            UnevenRoundedRectangle(
                bottomLeadingRadius: isExpanded ? 22 : 10,
                bottomTrailingRadius: isExpanded ? 22 : 10
            )
            .fill(.black)

            if isExpanded {
                expandedContent
                    .padding(.top, (state.geometry?.restingFrame.height ?? 32) + 8)
                    .padding(.horizontal, 20)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: isExpanded)
        .onHover(perform: onHover)
        .accessibilityIdentifier("notch-island")
    }

    private var expandedContent: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Chirkut")
                .font(.headline)
                .foregroundStyle(.white)
            Text("No agents running.")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.6))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
