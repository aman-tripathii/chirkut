import AppKit
import Assistant
import MediaKit
import NotchShell
import Observation
import SwiftUI

/// The Home tab (docs/NOTCH-V3.md, the Nook home image): what is playing, CPU and battery graphs,
/// the Focus timer with its ruler, and to-dos, in columns with thin dividers between them.
struct HomeTab: View {
    let notch: NotchController
    let stats: SystemStats
    let timer: FocusTimer
    let todos: TodoStore
    let weather: WeatherStore
    let headphones: Headphones
    let takeBack: TakeBack
    let onTakeBack: (UUID) -> Void
    let appearance: AppearanceSettings
    let editor: HomeEditor
    let onMedia: (IslandMedia.Action) -> Void
    let onTyping: (Bool) -> Void

    private var widgets: [IslandAppearance.HomeWidget] {
        notch.state.fittingWidgets(notch.state.homeEditing ? editor.draft : appearance.value.homeWidgets)
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(widgets.enumerated()), id: \.element) { index, widget in
                    if index > 0 { divider }
                    column(widget)
                }
                if widgets.isEmpty {
                    Text("Pick at least one widget below.").font(.island(13)).foregroundStyle(.white.opacity(0.5))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(height: 124, alignment: .top)
            // Room for the edit button, so it never sits on a widget.
            .padding(.trailing, notch.state.homeEditing ? 0 : IslandAppearance.HomeWidget.editGutter)
            .padding(notch.state.homeEditing ? 8 : 0)
            .overlay {
                if notch.state.homeEditing {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(.white.opacity(0.35), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                }
            }
            .overlay(alignment: .topTrailing) {
                if !notch.state.homeEditing {
                    Button { editor.begin(with: appearance.value.homeWidgets); notch.setHomeEditing(true) } label: {
                        Image(systemName: "slider.horizontal.3").font(.island(10, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.45))
                            .frame(width: 22, height: 22).background(Circle().fill(.white.opacity(0.06)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(PressScaleStyle())
                    .help("Choose widgets")
                    .offset(x: 6, y: 0)
                    .accessibilityIdentifier("home-edit")
                }
            }
            if notch.state.homeEditing {
                WidgetPicker(editor: editor, onCancel: { notch.setHomeEditing(false) }, onDone: {
                    appearance.value.homeWidgets = editor.draft
                    notch.setHomeEditing(false)
                })
                .transition(.opacity.combined(with: .offset(y: 8)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(duration: 0.35, bounce: 0.1), value: widgets)
        .onAppear { stats.isVisible = true }
        .onDisappear { stats.isVisible = false }
        .accessibilityIdentifier("home-tab")
    }

    @ViewBuilder
    private func column(_ widget: IslandAppearance.HomeWidget) -> some View {
        switch widget {
        case .music:
            HomeMusic(media: notch.state.media, onMedia: onMedia).frame(width: widget.width)
        case .system:
            HStack(spacing: 10) {
                GraphCard(symbol: "cpu", value: "\(Int((stats.cpuNow * 100).rounded()))%", values: stats.cpu, color: .green)
                    .help("CPU load")
                GraphCard(symbol: "thermometer.medium", value: stats.temperatureNow.map { "\(Int($0.rounded()))°" } ?? "–",
                          values: stats.temperature.map { GraphCard.scale($0, from: 20, to: 100) },
                          color: GraphCard.heat(stats.temperatureNow), filled: true)
                    .help("CPU temperature (average of the chip's die sensors)")
                GraphCard(symbol: "memorychip", value: "\(Int((stats.memoryNow * 100).rounded()))%", values: stats.memory,
                          color: Color(red: 0.45, green: 0.85, blue: 0.75), filled: true)
                    .help("Memory in use, as Activity Monitor counts it")
            }
            .frame(width: widget.width)
        case .timer:
            HomeTimer(timer: timer).frame(width: widget.width)
        case .weather:
            HomeWeather(store: weather, onTyping: onTyping).frame(width: widget.width)
        case .agent:
            HomeAgent(items: notch.state.items).frame(width: widget.width)
        case .headphones:
            HomeHeadphones(store: headphones).frame(width: widget.width)
        case .undo:
            HomeUndo(store: takeBack, onTakeBack: onTakeBack).frame(width: widget.width)
        case .todos:
            HomeTodos(store: todos, onTyping: onTyping).frame(minWidth: 190, maxWidth: .infinity)
        }
    }

    private var divider: some View {
        Rectangle().fill(.white.opacity(0.1)).frame(width: 1, height: 112).padding(.horizontal, 16).padding(.top, 8)
    }
}

/// The widget editor's draft: which widgets, in order, until Done.
@MainActor
@Observable
final class HomeEditor {
    private(set) var draft: [IslandAppearance.HomeWidget] = []

    func begin(with widgets: [IslandAppearance.HomeWidget]) { draft = widgets }

    /// Adds a widget at the end, or takes it away.
    func toggle(_ widget: IslandAppearance.HomeWidget) {
        if let index = draft.firstIndex(of: widget) { draft.remove(at: index) }
        else if !isFull { draft.append(widget) }
    }

    /// Home shows at most `HomeWidget.maxShown`; the other tiles dim until one is taken away.
    var isFull: Bool { draft.count >= IslandAppearance.HomeWidget.maxShown }
}

/// The row of widget tiles under Home while editing (the widget editing image): a tick on the
/// chosen ones, then cancel and Done.
private struct WidgetPicker: View {
    let editor: HomeEditor
    let onCancel: () -> Void
    let onDone: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            ForEach(IslandAppearance.HomeWidget.allCases) { widget in
                let on = editor.draft.contains(widget)
                Button { editor.toggle(widget) } label: {
                    VStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(on ? Color.agentAccent.opacity(0.22) : .white.opacity(0.08))
                            .frame(width: 46, height: 46)
                            .overlay(Image(systemName: widget.symbol).font(.island(18, weight: .semibold))
                                .foregroundStyle(on ? Color.agentAccent : .white.opacity(0.6)))
                            .overlay(alignment: .bottomTrailing) {
                                if on {
                                    Image(systemName: "checkmark.circle.fill").font(.island(14))
                                        .foregroundStyle(.white, .blue).offset(x: 4, y: 4)
                                }
                            }
                        Text(widget.title).font(.island(11, weight: .medium)).foregroundStyle(.white.opacity(on ? 0.9 : 0.55))
                            .lineLimit(1).fixedSize()
                    }
                }
                .buttonStyle(PressScaleStyle())
                .opacity(!on && editor.isFull ? 0.35 : 1)
                .help(!on && editor.isFull ? "Home shows four widgets at most. Take one away first." : widget.title)
                .accessibilityIdentifier("home-widget-\(widget.rawValue)")
            }
            Spacer(minLength: 12)
            Button(action: onCancel) {
                Image(systemName: "xmark").font(.island(14, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 40, height: 40).background(Circle().fill(.white.opacity(0.14))).contentShape(Circle())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel("Cancel")
            .accessibilityIdentifier("home-edit-cancel")
            Button(action: onDone) {
                Image(systemName: "checkmark").font(.island(15, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 40, height: 40).background(Circle().fill(Color.blue)).contentShape(Circle())
            }
            .buttonStyle(PressScaleStyle())
            .disabled(editor.draft.isEmpty)
            .opacity(editor.draft.isEmpty ? 0.4 : 1)
            .accessibilityLabel("Done")
            .accessibilityIdentifier("home-edit-done")
        }
        .frame(height: 70)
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

    /// A reading mapped onto the graph's 0…1 height.
    static func scale(_ value: Double, from low: Double, to high: Double) -> Double {
        min(max((value - low) / (high - low), 0), 1)
    }

    /// Cool blue under 50 °C, amber to 75 °C, red above.
    static func heat(_ celsius: Double?) -> Color {
        guard let celsius else { return .white.opacity(0.6) }
        if celsius < 50 { return Color(red: 0.45, green: 0.7, blue: 1) }
        if celsius < 75 { return Color(red: 0.95, green: 0.76, blue: 0.36) }
        return Color(red: 1, green: 0.42, blue: 0.38)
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
                Spacer(minLength: 0)
                if timer.isRunning || timer.isPaused {
                    Button { timer.extend() } label: {
                        Text("+\(FocusTimer.extra)").font(.island(13, weight: .semibold, design: .rounded)).foregroundStyle(Color.agentAccent)
                            .frame(width: 36, height: 28).background(Capsule().fill(Color.agentAccent.opacity(0.18))).contentShape(Capsule())
                    }
                    .buttonStyle(PressScaleStyle())
                    .help("\(FocusTimer.extra) more minutes").accessibilityLabel("\(FocusTimer.extra) more minutes")
                    .accessibilityIdentifier("home-timer-extend")
                    .transition(.opacity)
                }
                circle(timer.keepsAwake ? "cup.and.saucer.fill" : "cup.and.saucer", tint: timer.keepsAwake ? Color.agentAccent : .white.opacity(0.5),
                       label: timer.keepsAwake ? "The Mac stays awake while the timer runs" : "Keep the Mac awake while the timer runs", size: 28) { timer.keepsAwake.toggle() }
                    .accessibilityIdentifier("home-timer-awake")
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

    private func circle(_ symbol: String, tint: Color, label: String, size: CGFloat = 32, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.island(12, weight: .semibold)).foregroundStyle(tint)
                .frame(width: size, height: size)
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

/// Weather for a city the user types (the dense home image): place, temperature, condition, high
/// and low, the next four days, and Open-Meteo's credit link (its licence asks for one).
private struct HomeWeather: View {
    let store: WeatherStore
    let onTyping: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let draft = store.draft {
                Text("Your city").font(.island(12, weight: .semibold)).foregroundStyle(.white.opacity(0.8))
                IslandTextField(placeholder: "Type a city, Enter", text: draft,
                                onChange: { store.draft = $0 },
                                onSubmit: {
                                    let name = store.draft ?? ""
                                    store.draft = nil
                                    onTyping(false)
                                    Task { await store.choose(name) }
                                },
                                onCancel: { store.draft = nil; onTyping(false) })
                    .frame(height: 20)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().fill(.white.opacity(0.14)))
                    .padding(.top, 8)
                Spacer(minLength: 0)
                credit
            } else if let weather = store.weather {
                let now = IslandWeather.describe(weather.code)
                HStack(spacing: 4) {
                    cityButton(weather.place)
                    Spacer()
                    Image(systemName: now.symbol).symbolRenderingMode(.multicolor).font(.island(13))
                }
                HStack(alignment: .firstTextBaseline) {
                    Text("\(Int(weather.temperature.rounded()))°").font(.island(30, weight: .light)).monospacedDigit()
                    Spacer()
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(now.text).font(.island(11, weight: .semibold))
                        if let today = weather.today {
                            Text("H:\(Int(today.high.rounded()))° L:\(Int(today.low.rounded()))°").font(.island(10)).monospacedDigit()
                        }
                    }
                }
                HStack(spacing: 0) {
                    ForEach(Array(weather.days.dropFirst().prefix(4).enumerated()), id: \.offset) { _, day in
                        VStack(spacing: 2) {
                            Text(day.date.formatted(.dateTime.weekday(.abbreviated))).font(.island(9, weight: .medium)).opacity(0.75)
                            Image(systemName: IslandWeather.describe(day.code).symbol).symbolRenderingMode(.multicolor).font(.island(11))
                            Text("\(Int(day.high.rounded()))°").font(.island(10, weight: .semibold)).monospacedDigit()
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(.top, 2)
                Spacer(minLength: 0)
                credit
            } else {
                Image(systemName: "cloud.sun.fill").symbolRenderingMode(.multicolor).font(.island(20))
                Text(store.error ?? (store.place == nil ? "Weather for your city" : "Loading weather…"))
                    .font(.island(12, weight: .medium)).foregroundStyle(.white.opacity(0.85)).padding(.top, 6)
                Button { store.draft = store.place?.name ?? ""; onTyping(true) } label: {
                    Label(store.place == nil ? "Choose a city" : "Change city", systemImage: "location.fill")
                        .font(.island(11, weight: .semibold)).padding(.horizontal, 10).frame(height: 24)
                        .background(Capsule().fill(.white.opacity(0.16))).contentShape(Capsule())
                }
                .buttonStyle(PressScaleStyle())
                .padding(.top, 8)
                .accessibilityIdentifier("home-weather-city")
                Spacer(minLength: 0)
                credit
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12).padding(.top, 9).padding(.bottom, 6)
        .frame(width: 214, height: 124, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(LinearGradient(
            colors: [Color(red: 0.42, green: 0.62, blue: 0.86), Color(red: 0.30, green: 0.48, blue: 0.78)],
            startPoint: .top, endPoint: .bottom)))
        .onAppear { store.start() }
    }

    private func cityButton(_ name: String) -> some View {
        Button { store.draft = name; onTyping(true) } label: {
            HStack(spacing: 3) {
                Text(name).font(.island(12, weight: .semibold)).lineLimit(1)
                Image(systemName: "location.fill").font(.island(8))
            }
        }
        .buttonStyle(.plain)
        .help("Change city")
        .accessibilityIdentifier("home-weather-city")
    }

    /// CC BY 4.0: a link next to the data.
    private var credit: some View {
        Link("Weather data by Open-Meteo.com", destination: URL(string: "https://open-meteo.com/")!)
            .font(.island(8)).foregroundStyle(.white.opacity(0.6))
    }
}

/// The coding agent most in need of attention (the dense home image): its app icon, name and state,
/// and its last three steps, the one it is on now in colour.
private struct HomeAgent: View {
    let items: [IslandItem]

    private var item: IslandItem? {
        items.first { $0.status == .needsYou } ?? items.first { $0.status == .failed } ?? items.first { $0.status == .working } ?? items.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let item {
                HStack(spacing: 7) {
                    if let id = item.iconBundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 18, height: 18)
                    } else {
                        Image(systemName: "sparkles").font(.island(13, weight: .semibold)).foregroundStyle(Color.agentAccent)
                    }
                    Text(item.title).font(.island(13, weight: .semibold)).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                    if items.count > 1 {
                        Text("+\(items.count - 1)").font(.island(11, weight: .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.5))
                    }
                }
                HStack(spacing: 5) {
                    Circle().fill(color(item.status)).frame(width: 6, height: 6)
                    Text(label(item.status)).font(.island(12, weight: .medium)).foregroundStyle(color(item.status))
                }
                let steps = item.status == .failed ? [] : Array(item.steps.suffix(3))
                if !steps.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                            let current = item.status == .working && index == steps.count - 1
                            HStack(spacing: 6) {
                                Image(systemName: current ? "circle.dotted" : "checkmark").font(.island(9, weight: .bold))
                                    .foregroundStyle(current ? Color.agentAccent : .green.opacity(0.8)).frame(width: 12)
                                Text(step).font(.island(11, weight: current ? .medium : .regular))
                                    .foregroundStyle(.white.opacity(current ? 0.92 : 0.5))
                                    .lineLimit(steps.count == 1 ? 2 : 1)
                            }
                        }
                    }
                    .accessibilityIdentifier("home-agent-steps")
                } else if let detail = item.detail {
                    Text(detail).font(.island(12)).foregroundStyle(.white.opacity(0.85)).lineLimit(3)
                }
            } else {
                Image(systemName: "sparkles").font(.island(18, weight: .semibold)).foregroundStyle(.white.opacity(0.4))
                Text("No coding agent running").font(.island(12, weight: .medium)).foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
                Text("Claude Code and Codex sessions show here.").font(.island(11)).foregroundStyle(.white.opacity(0.4))
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    .frame(width: 200, alignment: .leading)
            }
        }
        .padding(.top, 4)
        .frame(width: 220, height: 118, alignment: .topLeading)
    }

    private func label(_ status: IslandItem.Status) -> String {
        switch status {
        case .needsYou: "Needs you"
        case .working: "Working on your task"
        case .done: "Done"
        case .failed: "Stopped by an error"
        case .idle: "Waiting for your prompt"
        }
    }

    private func color(_ status: IslandItem.Status) -> Color {
        switch status {
        case .needsYou: .orange
        case .working: Color.agentAccent
        case .done: .green
        case .failed: .red
        case .idle: .white.opacity(0.55)
        }
    }
}
