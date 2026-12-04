import AppKit
import NotchShell
import SwiftUI

/// The Home tab (docs/NOTCH-V3.md, the Nook home image): what is playing, CPU and battery graphs,
/// the Focus timer with its ruler, and to-dos, in columns with thin dividers between them.
struct HomeTab: View {
    let notch: NotchController
    let stats: SystemStats
    let timer: FocusTimer
    let todos: TodoStore
    let onMedia: (IslandMedia.Action) -> Void
    let onTyping: (Bool) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            HomeMusic(media: notch.state.media, onMedia: onMedia)
                .frame(width: 236)
            divider
            HStack(spacing: 10) {
                GraphCard(symbol: "cpu", value: "\(Int((stats.cpuNow * 100).rounded()))%", values: stats.cpu, color: .green)
                GraphCard(symbol: stats.onAdapter ? "battery.100percent.bolt" : "battery.75percent",
                          value: stats.batteryPercent.map { "\($0)%" } ?? "–", values: stats.battery,
                          color: Color(red: 0.95, green: 0.76, blue: 0.36), filled: true)
            }
            divider
            HomeTimer(timer: timer)
                .frame(width: 292)
            divider
            HomeTodos(store: todos, onTyping: onTyping)
                .frame(minWidth: 190, maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear { stats.start() }
        .onDisappear { stats.stop() }
        .accessibilityIdentifier("home-tab")
    }

    private var divider: some View {
        Rectangle().fill(.white.opacity(0.1)).frame(width: 1, height: 112).padding(.horizontal, 16).padding(.top, 8)
    }
}

/// What is playing: art with the app's badge, title, artist, and the three controls.
private struct HomeMusic: View {
    let media: IslandMedia?
    let onMedia: (IslandMedia.Action) -> Void

    var body: some View {
        if let media {
            HStack(alignment: .top, spacing: 12) {
                MediaArtwork(media: media, size: 84, radius: 16)
                VStack(alignment: .leading, spacing: 3) {
                    Text(media.title).font(.island(15, weight: .semibold)).foregroundStyle(.white).lineLimit(2)
                    Text(media.subtitle).font(.island(13)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                    Spacer(minLength: 4)
                    HStack(spacing: 14) {
                        control("backward.fill", .previous, "Previous")
                        control(media.isPlaying ? "pause.fill" : "play.fill", .playPause, media.isPlaying ? "Pause" : "Play")
                        control("forward.fill", .next, "Next")
                    }
                }
                .frame(height: 84 + 18, alignment: .topLeading)
            }
            .padding(.top, 8)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: "music.note").font(.island(20)).foregroundStyle(.white.opacity(0.45))
                Text("Nothing playing").font(.island(14, weight: .semibold)).foregroundStyle(.white)
                Text("Play something in Music or Spotify.").font(.island(12)).foregroundStyle(.white.opacity(0.5))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private func control(_ symbol: String, _ action: IslandMedia.Action, _ label: String) -> some View {
        Button { onMedia(action) } label: {
            Image(systemName: symbol).font(.island(15, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 26, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(label)
        .accessibilityIdentifier("home-media-\(action.rawValue)")
    }
}

/// A small graph card: an icon and the current value, then the line (or filled area) of the
/// recent samples.
private struct GraphCard: View {
    let symbol: String
    let value: String
    let values: [Double]
    let color: Color
    var filled = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: symbol).font(.island(12, weight: .semibold)).foregroundStyle(.white.opacity(0.75))
                Spacer()
                Text(value).font(.island(15, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(color)
                    .contentTransition(.numericText())
            }
            Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
            GeometryReader { proxy in
                let points = Self.points(values, in: proxy.size)
                ZStack {
                    if points.count > 1 {
                        Path { path in
                            path.addLines(points)
                            path.addLine(to: CGPoint(x: points.last!.x, y: proxy.size.height))
                            path.addLine(to: CGPoint(x: points.first!.x, y: proxy.size.height))
                            path.closeSubpath()
                        }
                        .fill(LinearGradient(colors: [color.opacity(filled ? 0.45 : 0.25), color.opacity(0.02)],
                                             startPoint: .top, endPoint: .bottom))
                        Path { $0.addLines(points) }
                            .stroke(color, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 112, height: 124)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.white.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 1))
        .animation(.easeOut(duration: 0.4), value: values)
    }

    /// The samples across the width, newest on the right, 0 at the bottom and 1 at the top.
    static func points(_ values: [Double], in size: CGSize) -> [CGPoint] {
        guard values.count > 1 else { return [] }
        let step = size.width / CGFloat(SystemStats.samples - 1)
        let start = size.width - step * CGFloat(values.count - 1)
        return values.enumerated().map { index, value in
            CGPoint(x: start + step * CGFloat(index), y: size.height * (1 - CGFloat(min(max(value, 0), 1))))
        }
    }
}

/// Focus or Break, the minute ruler, then Start, sound, reset and the time left.
private struct HomeTimer: View {
    let timer: FocusTimer

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                modeButton("Focus", .focus)
                modeButton("Break", .rest)
            }
            MinuteRuler(value: timer.selectedMinutes, enabled: !timer.isRunning, onChange: timer.setMinutes,
                        onDrag: { ticks in
                            guard let ticks else { timer.dragStart = nil; return }
                            if timer.dragStart == nil { timer.dragStart = timer.selectedMinutes }
                            timer.setMinutes((timer.dragStart ?? timer.selectedMinutes) + Int(ticks.rounded()))
                        })
                .frame(height: 44)
            HStack(spacing: 8) {
                Button { timer.startOrPause() } label: {
                    Text(timer.isRunning ? "Pause" : timer.isPaused ? "Resume" : "Start Timer")
                        .font(.island(14, weight: .semibold)).foregroundStyle(Color.agentAccent)
                        .lineLimit(1).fixedSize()
                        .padding(.horizontal, 14).frame(height: 32)
                        .background(Capsule().fill(Color.agentAccent.opacity(0.18)))
                        .contentShape(Capsule())
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityIdentifier("home-timer-start")
                circle(timer.soundOn ? "speaker.wave.2.fill" : "speaker.slash.fill", tint: Color.agentAccent,
                       label: timer.soundOn ? "Sound on" : "Sound off") { timer.soundOn.toggle() }
                circle("arrow.counterclockwise", tint: .white.opacity(0.8), label: "Reset") { timer.reset() }
                Spacer(minLength: 0)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(FocusTimer.clock(timer.left(at: context.date)))
                        .font(.island(24, weight: .semibold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(Color.agentAccent)
                        .lineLimit(1).fixedSize()
                        .contentTransition(.numericText(countsDown: true))
                }
            }
        }
    }

    private func modeButton(_ title: String, _ mode: FocusTimer.Mode) -> some View {
        Button { timer.select(mode) } label: {
            Text(title)
                .font(.island(14, weight: .semibold))
                .foregroundStyle(timer.mode == mode ? Color.agentAccent : .white.opacity(0.55))
                .padding(.horizontal, 16).frame(height: 28)
                .background(Capsule().fill(timer.mode == mode ? Color.agentAccent.opacity(0.2) : .white.opacity(0.07)))
                .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .disabled(timer.isRunning)
        .accessibilityIdentifier("home-timer-\(mode.rawValue)")
    }

    private func circle(_ symbol: String, tint: Color, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.island(12, weight: .semibold)).foregroundStyle(tint)
                .frame(width: 32, height: 32)
                .background(Circle().fill(.white.opacity(0.08)))
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .help(label)
        .accessibilityLabel(label)
    }
}

/// The minute ruler: 21 ticks centred on the chosen value, numbers every 5, a marker in the middle.
/// Drag sideways or click a tick to change it.
private struct MinuteRuler: View {
    let value: Int
    let enabled: Bool
    let onChange: (Int) -> Void
    /// Ticks moved since the drag began (positive drags toward larger values); nil when it ends.
    let onDrag: (CGFloat?) -> Void

    private let spacing: CGFloat = 11

    var body: some View {
        GeometryReader { proxy in
            let mid = proxy.size.width / 2
            ZStack(alignment: .topLeading) {
                ForEach(-10...10, id: \.self) { offset in
                    let minute = value + offset
                    if FocusTimer.range.contains(minute) || minute == 0 {
                        let x = mid + CGFloat(offset) * spacing
                        let major = minute % 5 == 0
                        VStack(spacing: 3) {
                            Text(major ? "\(minute)" : " ")
                                .font(.island(11, weight: offset == 0 ? .bold : .regular, design: .rounded))
                                .foregroundStyle(.white.opacity(offset == 0 ? 1 : 0.45))
                                .fixedSize()
                            Capsule()
                                .fill(offset == 0 ? Color.white : major ? Color.agentAccent : Color.agentAccent.opacity(0.55))
                                .frame(width: offset == 0 ? 2.5 : 1.5, height: offset == 0 ? 22 : major ? 18 : 14)
                        }
                        .opacity(1 - Double(abs(offset)) / 14)
                        .position(x: x, y: 20)
                        .onTapGesture { if enabled { onChange(minute) } }
                    }
                }
                Image(systemName: "arrowtriangle.up.fill")
                    .font(.system(size: 7)).foregroundStyle(Color.agentAccent)
                    .position(x: mid, y: 40)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 4)
                .onChanged { drag in if enabled { onDrag(-drag.translation.width / spacing) } }
                .onEnded { _ in onDrag(nil) })
        }
        .opacity(enabled ? 1 : 0.6)
        .animation(.spring(duration: 0.25, bounce: 0.1), value: value)
        .accessibilityElement()
        .accessibilityLabel("Minutes")
        .accessibilityValue("\(value)")
        .accessibilityAdjustableAction { direction in
            onChange(direction == .increment ? value + 1 : value - 1)
        }
    }
}

/// To-dos: the header with the open count, up to three rows, and the add button or field.
private struct HomeTodos: View {
    let store: TodoStore
    let onTyping: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("To-dos").font(.island(13, weight: .medium)).foregroundStyle(.white.opacity(0.5)).lineLimit(1).fixedSize()
                Spacer()
                Text("\(store.openCount)").font(.island(13, weight: .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.5))
            }
            ForEach(store.items.prefix(store.draft == nil ? 3 : 2)) { item in
                HStack(spacing: 10) {
                    Button { store.toggle(item.id) } label: {
                        Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                            .font(.island(15, weight: .medium))
                            .foregroundStyle(Color.agentAccent)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(PressScaleStyle())
                    .accessibilityLabel(item.done ? "Mark not done" : "Mark done")
                    Text(item.text)
                        .font(.island(14))
                        .strikethrough(item.done, color: .white.opacity(0.5))
                        .foregroundStyle(.white.opacity(item.done ? 0.45 : 0.92))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contextMenu { Button("Delete", role: .destructive) { store.remove(item.id) } }
                .transition(.opacity.combined(with: .offset(y: -4)))
            }
            if let draft = store.draft {
                IslandTextField(placeholder: "New task, Enter to add", text: draft,
                                onChange: { store.draft = $0 },
                                onSubmit: { store.add(store.draft ?? ""); store.draft = nil; onTyping(false) },
                                onCancel: { store.draft = nil; onTyping(false) })
                    .frame(height: 20)
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(Capsule().fill(.white.opacity(0.08)))
            } else {
                Button { store.draft = ""; onTyping(true) } label: {
                    Label("Add a task", systemImage: "plus")
                        .font(.island(13, weight: .semibold)).foregroundStyle(Color.agentAccent)
                        .lineLimit(1).fixedSize()
                        .padding(.horizontal, 12).frame(height: 28)
                        .background(Capsule().fill(Color.agentAccent.opacity(0.16)))
                        .contentShape(Capsule())
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityIdentifier("home-todo-add")
            }
        }
        .padding(.top, 2)
        .animation(.easeOut(duration: 0.2), value: store.items)
    }
}
