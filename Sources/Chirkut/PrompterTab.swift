import Assistant
import NotchShell
import SwiftUI

/// The Prompter tab (docs/NOTCH-V3.md, the Prompter image): the script picker, Scroll or Voice,
/// the lock; the reading area; then restart, Start, speed and text size.
struct PrompterTab: View {
    let store: PrompterStore
    let session: PrompterSession
    let onEditScripts: () -> Void

    private var script: String { store.selected?.text ?? "" }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                scriptMenu
                Spacer(minLength: 8)
                modePicker
                Button { session.locked.toggle() } label: {
                    Image(systemName: session.locked ? "lock.fill" : "lock.open.fill")
                        .font(.island(12, weight: .semibold))
                        .foregroundStyle(session.locked ? Color.blue : .white.opacity(0.7))
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(.white.opacity(0.08)))
                        .contentShape(Circle())
                }
                .buttonStyle(PressScaleStyle())
                .help(session.locked ? "The island stays open. Click to let it close." : "Keep the island open")
                .accessibilityIdentifier("prompter-lock")
            }
            ReadingArea(session: session, script: script)
                .frame(maxHeight: .infinity)
            HStack(spacing: 10) {
                Button { session.restart(script: script) } label: {
                    Image(systemName: "backward.end.fill").font(.island(11, weight: .bold)).foregroundStyle(.white.opacity(0.85))
                        .frame(width: 30, height: 30).background(Circle().fill(.white.opacity(0.08))).contentShape(Circle())
                }
                .buttonStyle(PressScaleStyle())
                .help("Back to the start")
                .accessibilityIdentifier("prompter-restart")
                Button { session.toggle(script: script) } label: {
                    Label(startLabel, systemImage: session.phase == .running ? "pause.fill" : "play.fill")
                        .font(.island(14, weight: .semibold)).foregroundStyle(.black)
                        .padding(.horizontal, 18).frame(height: 30)
                        .background(Capsule().fill(.white))
                        .contentShape(Capsule())
                        .fixedSize()
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityIdentifier("prompter-start")
                if let error = session.error {
                    Text(error).font(.island(11)).foregroundStyle(.orange).lineLimit(2)
                }
                Spacer(minLength: 8)
                Stepper2(minus: { session.changeSpeed(by: -1) }, plus: { session.changeSpeed(by: 1) },
                         symbol: "gauge.with.dots.needle.33percent",
                         label: Self.speedLabel(session.speed))
                    .disabled(session.mode == .voice)
                    .opacity(session.mode == .voice ? 0.4 : 1)
                    .help(session.mode == .voice ? "Voice mode follows your pace" : "Scroll speed")
                Stepper2(minus: { session.changeSize(by: -1) }, plus: { session.changeSize(by: 1) },
                         symbol: "textformat.size", label: "\(session.size + 1)/\(PrompterSession.sizes)")
                    .help("Text size")
            }
        }
        .accessibilityIdentifier("prompter-tab")
    }

    /// 1.0×, 0.75×, 1.5×, 2.0×.
    static func speedLabel(_ speed: Double) -> String {
        var text = String(format: "%.2f", speed)
        while text.hasSuffix("0"), !text.hasSuffix(".0") { text.removeLast() }
        return text + "×"
    }

    private var startLabel: String {
        switch session.phase {
        case .running: "Pause"
        case .paused: "Resume"
        case .countdown: "Cancel"
        case .idle, .finished: "Start"
        }
    }

    private var scriptMenu: some View {
        Menu {
            ForEach(store.scripts) { item in
                Button(item.title) { store.selectedID = item.id; session.restart(script: item.text) }
            }
            Divider()
            Button("Edit scripts…", action: onEditScripts)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "doc.text").font(.island(12, weight: .medium))
                Text(store.selected?.title ?? "No script").font(.island(14, weight: .semibold)).lineLimit(1)
                Image(systemName: "chevron.down").font(.island(10, weight: .bold)).foregroundStyle(.white.opacity(0.6))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12).frame(height: 30)
            .background(Capsule().fill(.white.opacity(0.08)))
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityIdentifier("prompter-script")
    }

    private var modePicker: some View {
        HStack(spacing: 2) {
            modeButton("Scroll", symbol: "arrow.up.and.down.text.horizontal", mode: .scroll)
            modeButton("Voice", symbol: "waveform", mode: .voice)
        }
        .padding(3)
        .background(Capsule().fill(.white.opacity(0.08)))
    }

    private func modeButton(_ title: String, symbol: String, mode: PrompterSession.Mode) -> some View {
        Button { session.mode = mode } label: {
            Label(title, systemImage: symbol)
                .font(.island(13, weight: .semibold))
                .foregroundStyle(session.mode == mode ? .black : .white.opacity(0.75))
                .padding(.horizontal, 12).frame(height: 26)
                .background(Capsule().fill(session.mode == mode ? .white : .clear))
                .contentShape(Capsule())
                .fixedSize()
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityIdentifier("prompter-mode-\(mode.rawValue)")
    }
}

/// A − value + pill (speed, text size).
private struct Stepper2: View {
    let minus: () -> Void
    let plus: () -> Void
    let symbol: String
    let label: String

    var body: some View {
        HStack(spacing: 8) {
            button("minus", action: minus)
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.island(10, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                Text(label).font(.island(13, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(.white)
                    .fixedSize()
            }
            button("plus", action: plus)
        }
        .padding(.horizontal, 6).frame(height: 30)
        .background(Capsule().fill(.white.opacity(0.08)))
    }

    private func button(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.island(11, weight: .bold)).foregroundStyle(.white.opacity(0.85))
                .frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
    }
}

/// The box the script reads in: what to do before starting, the countdown, the moving lines with
/// the current one bright, or Done; a thin progress line at the bottom.
private struct ReadingArea: View {
    let session: PrompterSession
    let script: String

    private var fontSize: CGFloat { [19, 23, 29][min(session.size, 2)] }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.white.opacity(0.04))
            RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 1)
            content
                .padding(.horizontal, 22)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            if session.totalWords > 0, session.phase != .idle {
                TimelineView(.periodic(from: .now, by: 0.25)) { context in
                    GeometryReader { proxy in
                        Capsule().fill(.white.opacity(0.35))
                            .frame(width: proxy.size.width * min(session.position(at: context.date) / Double(session.totalWords), 1), height: 2)
                    }
                    .frame(height: 2)
                }
                .padding(.horizontal, 30)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 10)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch session.phase {
        case .idle:
            VStack(spacing: 6) {
                Image(systemName: "play.circle").font(.island(22, weight: .light)).foregroundStyle(.white.opacity(0.7))
                Text("Press Start and read along").font(.island(15, weight: .semibold)).foregroundStyle(.white)
                Text(session.mode == .voice ? "A 3-second countdown, then the text follows your voice."
                                            : "A 3-second countdown gives you time to get ready.")
                    .font(.island(12)).foregroundStyle(.white.opacity(0.5))
            }
        case .countdown(let n):
            Text("\(n)")
                .font(.island(46, weight: .bold, design: .rounded)).foregroundStyle(Color.agentAccent)
                .id(n)
                .transition(.scale(scale: 1.4).combined(with: .opacity))
                .animation(.spring(duration: 0.4, bounce: 0.2), value: n)
        case .finished:
            VStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill").font(.island(22)).foregroundStyle(.green)
                Text("That's the end").font(.island(15, weight: .semibold)).foregroundStyle(.white)
                Text("Press Start to read it again.").font(.island(12)).foregroundStyle(.white.opacity(0.5))
            }
        case .running, .paused:
            GeometryReader { proxy in
                let maxChars = max(12, Int(proxy.size.width / (fontSize * 0.5)))
                let lines = PrompterText.lines(script, maxChars: maxChars)
                TimelineView(.animation(minimumInterval: 1.0 / 60, paused: session.phase != .running)) { context in
                    let position = session.position(at: context.date)
                    let current = lines.lastIndex { $0.firstWord <= Int(position) && !$0.text.isEmpty } ?? 0
                    let line = lines.indices.contains(current) ? lines[current] : nil
                    let within = line.map { min(max((position - Double($0.firstWord)) / Double(max($0.wordCount, 1)), 0), 1) } ?? 0
                    let lineHeight = fontSize * 1.45
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { index, item in
                            Text(item.text.isEmpty ? " " : item.text)
                                .font(.island(fontSize, weight: .semibold))
                                .foregroundStyle(.white.opacity(index == current ? 1 : index < current ? 0.3 : 0.55))
                                .lineLimit(1)
                                .frame(height: lineHeight, alignment: .leading)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // The current line sits on the reading line, a third of the way down.
                    .offset(y: proxy.size.height * 0.3 - (CGFloat(current) + CGFloat(session.mode == .scroll ? within : 0)) * lineHeight)
                    .animation(session.mode == .voice ? .spring(duration: 0.5, bounce: 0) : nil, value: current)
                }
            }
            // Lines fade in at the top and out above the progress line.
            .mask(LinearGradient(stops: [
                .init(color: .clear, location: 0), .init(color: .black, location: 0.14),
                .init(color: .black, location: 0.72), .init(color: .clear, location: 0.9),
            ], startPoint: .top, endPoint: .bottom))
        }
    }
}

/// Settings › Prompter: the scripts on the left, the chosen one's title and text on the right.
struct PrompterPane: View {
    let store: PrompterStore

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 6) {
                List(selection: Binding(get: { store.selectedID }, set: { store.selectedID = $0 })) {
                    ForEach(store.scripts) { script in
                        Text(script.title.isEmpty ? "Untitled script" : script.title).tag(Optional(script.id))
                    }
                }
                .frame(width: 180)
                HStack {
                    Button { store.add() } label: { Image(systemName: "plus") }
                        .help("New script")
                        .accessibilityIdentifier("prompter-add")
                    Button { if let id = store.selected?.id { store.remove(id) } } label: { Image(systemName: "minus") }
                        .help("Delete this script")
                        .accessibilityIdentifier("prompter-remove")
                    Spacer()
                }
            }
            if let script = store.selected {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Title", text: Binding(get: { script.title }, set: { store.update(script.id, title: $0) }))
                        .textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("prompter-title")
                    TextEditor(text: Binding(get: { script.text }, set: { store.update(script.id, text: $0) }))
                        .font(.system(size: 13))
                        .frame(minHeight: 260)
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
                        .accessibilityIdentifier("prompter-text")
                    Text("\(PrompterText.normalize(script.text).count) words, about \(max(1, Int((Double(PrompterText.normalize(script.text).count) / (PrompterSession.wordsPerSecond * 60)).rounded(.up)))) min at 1.0×")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .id(script.id)
            }
        }
    }
}
