import Assistant
import Foundation
import SwiftUI

/// Scheduled jobs as Settings shows them (slice 7.6, part 3). The file is the truth: the list reads it again when a
/// job is scheduled from the chat, after each run, and when the page opens.
@MainActor
@Observable
final class ScheduleList {
    let store: ScheduleStore
    let log: RunLog
    private(set) var jobs: [ScheduledJob] = []
    private(set) var problem: String?
    /// The last week of runs in one line ("Last 7 days: 12 runs, 11 done, …"), nil before the first run.
    private(set) var week: String?

    init(store: ScheduleStore = .standard, log: RunLog = RunLog(url: JobNotepad.standard.folder.appendingPathComponent("runs.jsonl"))) {
        self.store = store
        self.log = log
        refresh()
    }

    func refresh() {
        do { jobs = try store.load(); problem = nil } catch { problem = "The schedule file could not be read: \(error.localizedDescription)" }
        week = RunLog.summary(log.load(), since: Date().addingTimeInterval(-7 * 86_400))
    }

    func setEnabled(_ id: UUID, _ on: Bool) { change(id) { $0.enabled = on; if on { $0.nextRun = nil; $0.incident = nil } } }

    func remove(_ id: UUID) {
        guard var all = try? store.load() else { return }
        all.removeAll { $0.id == id }
        save(all)
    }

    private func change(_ id: UUID, _ edit: (inout ScheduledJob) -> Void) {
        guard var all = try? store.load(), let index = all.firstIndex(where: { $0.id == id }) else { return }
        edit(&all[index])
        save(all)
    }

    private func save(_ all: [ScheduledJob]) {
        do { try store.save(all) } catch { problem = "The schedule file could not be saved: \(error.localizedDescription)" }
        refresh()
    }

    static func when(_ date: Date?) -> String? {
        guard let date else { return nil }
        let format = DateFormatter()
        format.dateStyle = .short
        format.timeStyle = .short
        format.doesRelativeDateFormatting = true
        return format.string(from: date)
    }
}

struct JobsPage: View {
    let list: ScheduleList

    var body: some View {
        SKPage(title: "Jobs", subtitle: "Jobs Chirkut runs on its own, on a schedule.",
               pill: SKPill(text: "Never sends or deletes on its own", kind: .lock),
               tip: "Write a job in the chat with an \u{201C}every:\u{201D} line to schedule it.") {
            SKCard(title: "How to schedule a job") {
                HStack(alignment: .top, spacing: 9) {
                    SKInfo(text: "Runs while nobody watches can click and type, but anything that cannot be undone (send, delete, pay, submit, a Shortcut) is refused and you are told. They do not take pictures of the screen. A job that ends with nothing to report stays quiet; a failure always shows in the notch.")
                    Text("job: Add up today's invoices in Suite Desk\nevery: weekday at 9:30\nbetween: 9:00 and 18:00  (for \u{201C}every 2 hours\u{201D} jobs)\nwhen idle  (only while you are away)")
                        .font(.system(size: 12, design: .monospaced)).foregroundStyle(SK.ink2).textSelection(.enabled)
                }
            }
            if let problem = list.problem {
                Text(problem).font(.system(size: 12.5)).foregroundStyle(.red)
            }
            if let week = list.week {
                Text(week).font(.system(size: 12.5)).foregroundStyle(SK.ink2).accessibilityIdentifier("jobs-week")
            }
            if list.jobs.isEmpty {
                Text("No scheduled jobs yet.").font(.system(size: 12.5)).foregroundStyle(SK.ink2)
            }
            ForEach(list.jobs) { job in
                SKItem(tile: .symbol(job.incident == nil ? "clock.arrow.circlepath" : "exclamationmark.triangle"), name: job.name,
                       badge: job.enabled ? nil : "Off",
                       description: ScheduleText.describe(job.schedule),
                       meta: Self.meta(job)) {
                    SKSwitch(isOn: Binding(get: { job.enabled }, set: { list.setEnabled(job.id, $0) }), id: "job-\(job.id.uuidString)-on")
                    Button("Remove") { list.remove(job.id) }.buttonStyle(.skDanger).accessibilityIdentifier("job-\(job.id.uuidString)-remove")
                }
            }
        }
        .onAppear { list.refresh() }
    }

    static func meta(_ job: ScheduledJob) -> String {
        var parts: [String] = []
        if job.enabled, let next = ScheduleList.when(job.nextRun) { parts.append("Next: \(next)") }
        if let last = ScheduleList.when(job.lastRun) { parts.append("Last: \(last)") }
        if let incident = job.incident { parts.append("Failing since \(ScheduleList.when(incident.first) ?? "earlier"), \(incident.count) time\(incident.count == 1 ? "" : "s")") }
        return parts.isEmpty ? "Not run yet" : parts.joined(separator: "  •  ")
    }
}
