import AgentBridge
import AppKit
import NotchShell
import Observation
import SwiftUI

/// Keeps the recap's daily counts on this Mac and offers last week's recap once a week.
@MainActor
@Observable
final class RecapStore {
    static let key = "recap.log"
    static let offeredKey = "recap.offeredWeek"
    static let banner = "weekly-recap"
    static let showAction = "show-recap"

    private(set) var log: RecapLog
    var showsLastWeek = false
    private(set) var copyLabel = "Copy image"
    @ObservationIgnored private var savedAt = Date.distantPast
    /// Development (CHIRKUT_RECAP_DEMO=1): a made-up week for screenshots; nothing is saved.
    @ObservationIgnored private let demo = ProcessInfo.processInfo.environment["CHIRKUT_RECAP_DEMO"] == "1"

    init() {
        log = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(RecapLog.self, from: $0) } ?? RecapLog()
    }

    var week: RecapLog.Week {
        let week = log.week(of: .now, ago: showsLastWeek ? 1 : 0)
        guard demo else { return week }
        let hours = [4.2, 6.1, 3.4, 7.3, 5.2, 1.1, 0.4]
        return RecapLog.Week(start: week.start, days: hours.enumerated().map { index, hours in
            var day = RecapLog.Day()
            day.seconds = hours * 3600
            day.sessions = Set((0..<Int(hours + 1)).map { "\(index)-\($0)" })
            day.prompts = Int(hours * 11); day.added = Int(hours * 412); day.removed = Int(hours * 137)
            day.allowed = Int(hours * 9); day.denied = index % 2
            return day
        })
    }

    func record(_ event: HookEnvelope, wasWorking: Bool) {
        log.record(event, wasWorking: wasWorking, at: .now)
        if Date().timeIntervalSince(savedAt) > 30 { save() }
    }

    func recordAnswer(allowed: Bool, count: Int = 1) {
        log.recordAnswer(allowed: allowed, count: count, at: .now)
    }

    func save() {
        guard !demo, let data = try? JSONEncoder().encode(log) else { return }
        savedAt = .now
        UserDefaults.standard.set(data, forKey: Self.key)
    }

    /// Last week's banner, the first time the user prompts an agent in a new week; nil when already
    /// offered or last week had under an hour.
    func offer() -> IslandBanner? {
        let key = RecapLog.key(log.week(of: .now).start), last = log.week(of: .now, ago: 1)
        guard !demo, UserDefaults.standard.string(forKey: Self.offeredKey) != key else { return nil }
        UserDefaults.standard.set(key, forKey: Self.offeredKey)
        guard last.seconds >= 3600 else { return nil }
        return IslandBanner(id: Self.banner, symbol: "chart.bar.fill", title: "Your week with agents",
                            subtitle: "\(RecapCard.duration(last.seconds)), \(last.prompts) prompts",
                            actions: [.init(id: Self.showAction, label: "Show", isPrimary: true)], until: Date().addingTimeInterval(30))
    }

    /// The card as a picture on the clipboard.
    func copyImage() {
        let renderer = ImageRenderer(content: RecapCard(week: week, title: showsLastWeek ? "Last week" : "This week").padding(24))
        renderer.scale = 2
        guard let image = renderer.nsImage else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
        copyLabel = "Copied"
        Task {
            try? await Task.sleep(for: .seconds(2))
            copyLabel = "Copy image"
        }
    }
}

/// The recap as a card, made to be shared: numbers only, no project or file names.
struct RecapCard: View {
    let week: RecapLog.Week
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(title) with coding agents").font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                    Text(Self.duration(week.seconds)).font(.system(size: 40, weight: .bold, design: .rounded)).foregroundStyle(.white)
                }
                Spacer()
                Text(dates).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.5))
            }
            bars
            HStack(alignment: .top, spacing: 0) {
                stat(week.sessions.formatted(), "sessions")
                stat(week.prompts.formatted(), "prompts")
                stat("+\(week.added.formatted())", "\u{2212}\(week.removed.formatted()) lines")
                stat(week.allowed.formatted(), week.denied == 0 ? "approved" : "approved, \(week.denied.formatted()) denied")
            }
            HStack(spacing: 6) {
                Image(nsImage: ChirkutMark.image(size: 15)).renderingMode(.template)
                Text("Chirkut")
            }
            .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.45))
        }
        .padding(24)
        .frame(width: 500)
        .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(.black))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(.white.opacity(0.12)))
        .accessibilityIdentifier("recap-card")
    }

    private var bars: some View {
        let most = max(week.days.map(\.seconds).max() ?? 0, 1)
        return HStack(alignment: .bottom, spacing: 12) {
            ForEach(Array(week.days.enumerated()), id: \.offset) { index, day in
                VStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(day.seconds > 0 ? Color.agentAccent : .white.opacity(0.1))
                        .frame(height: max(6, 90 * day.seconds / most))
                    Text(["M", "T", "W", "T", "F", "S", "S"][index])
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.5))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(Calendar.current.weekdaySymbols[(index + 1) % 7]): \(Self.duration(day.seconds))")
            }
        }
        .frame(height: 112, alignment: .bottom)
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 20, weight: .semibold, design: .rounded)).foregroundStyle(.white)
            Text(label).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var dates: String {
        let end = Calendar.current.date(byAdding: .day, value: 6, to: week.start) ?? week.start
        return (week.start..<end).formatted(.interval.day().month(.abbreviated))
    }

    static func duration(_ seconds: Double) -> String {
        let minutes = Int(seconds / 60)
        return minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
    }
}

/// Settings › Weekly recap.
struct RecapPane: View {
    let store: RecapStore

    var body: some View {
        HStack {
            Picker("", selection: Binding(get: { store.showsLastWeek }, set: { store.showsLastWeek = $0 })) {
                Text("This week").tag(false)
                Text("Last week").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .accessibilityIdentifier("recap-week")
            Spacer()
            Button(store.copyLabel) { store.copyImage() }
                .disabled(store.week.isEmpty)
                .accessibilityIdentifier("recap-copy")
        }
        .frame(maxWidth: 500)
        RecapCard(week: store.week, title: store.showsLastWeek ? "Last week" : "This week")
        Text("Counted on this Mac from your connected agents, and never sent anywhere. Only numbers are kept: no prompts, commands, files or project names. Time is when at least one agent was working. Approved and denied are answers you gave in the notch.")
            .font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 500, alignment: .leading)
    }
}
