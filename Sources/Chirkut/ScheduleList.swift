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
    /// Skills drafted from confirmed jobs (slice 7.7): the staged ones wait here for Approve.
    let book: SkillBook
    private(set) var skills: [Skill] = []
    /// What jobs learned (slice 7.7), each lesson removable.
    let memory: JobMemory?
    private(set) var lessons: [JobLesson] = []
    /// A shorter version of the lessons, waiting for Approve.
    private(set) var proposal: [String]?
    private(set) var jobs: [ScheduledJob] = []
    private(set) var problem: String?
    /// The last week of runs in one line ("Last 7 days: 12 runs, 11 done, …"), nil before the first run.
    private(set) var week: String?

    init(store: ScheduleStore = .standard, log: RunLog = RunLog(url: JobNotepad.standard.folder.appendingPathComponent("runs.jsonl")),
         book: SkillBook = SkillBook(url: SkillBook.standardURL), memory: JobMemory? = nil) {
        self.store = store
        self.log = log
        self.book = book
        self.memory = memory
        refresh()
        book.onChange = { [weak self] in self?.skills = self?.book.skills ?? [] }
        memory?.onChange = { [weak self] in self?.lessons = self?.memory?.lessons ?? []; self?.proposal = self?.memory?.proposal }
    }

    func refresh() {
        do { jobs = try store.load(); problem = nil } catch { problem = "The schedule file could not be read: \(error.localizedDescription)" }
        week = RunLog.summary(log.load(), since: Date().addingTimeInterval(-7 * 86_400))
        skills = book.skills
        lessons = memory?.lessons ?? []
        proposal = memory?.proposal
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
                    SKInfo(text: "Runs while nobody watches can click and type, but anything that cannot be undone (send, delete, pay, submit, a Shortcut) is refused and you are told. They do not take pictures of the screen. A job that ends with nothing to report stays quiet; a failure always shows in the notch. Give a job a \u{201C}done when:\u{201D} line with text the app shows when it is finished: without one, Chirkut cannot confirm a run and asks you to check each time.")
                    Text("job: Add up today's invoices in Suite Desk\nevery: weekday at 9:30\ndone when: Suite Desk shows \"<text it shows when finished>\"\nbetween: 9:00 and 18:00  (for \u{201C}every 2 hours\u{201D} jobs)\nwhen idle  (only while you are away)")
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
                SKItem(tile: .symbol(job.incident == nil ? "clock.arrow.circlepath" : "exclamationmark.triangle"), name: Self.short(job.name),
                       badge: job.enabled ? nil : "Off",
                       description: ScheduleText.describe(job.schedule) + (job.name.count > 48 ? "\n" + job.name : ""),
                       meta: Self.meta(job)) {
                    SKSwitch(isOn: Binding(get: { job.enabled }, set: { list.setEnabled(job.id, $0) }), id: "job-\(job.id.uuidString)-on")
                    Button("Remove") { list.remove(job.id) }.buttonStyle(.skDanger).accessibilityIdentifier("job-\(job.id.uuidString)-remove")
                }
            }
            SKSection(symbol: "graduationcap", title: "Skills",
                      subtitle: "Steps that worked for a job, kept for the next job like it. None is used until you approve it.")
            if list.skills.isEmpty {
                Text("No skills yet. When the screen check confirms a job done, its steps wait here for you.").font(.system(size: 12.5)).foregroundStyle(SK.ink2)
            }
            ForEach(list.skills) { skill in
                SKItem(tile: .symbol(skill.status == .approved ? "checkmark.seal" : "hourglass"), name: Self.short(skill.name),
                       badge: skill.status == .staged ? "Waiting for you" : skill.struggling ? "Not working well" : nil,
                       description: (skill.name.count > 48 ? skill.goal + "\n" : "") + skill.steps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"),
                       meta: skill.uses == 0 ? nil : "Used \(skill.uses) time\(skill.uses == 1 ? "" : "s"), confirmed done \(skill.successes)") {
                    if skill.status == .staged {
                        Button("Approve") { list.book.approve(skill.id) }.buttonStyle(.skDark).accessibilityIdentifier("skill-\(skill.id.uuidString)-approve")
                    }
                    Button("Remove") { list.book.remove(skill.id) }.buttonStyle(.skDanger).accessibilityIdentifier("skill-\(skill.id.uuidString)-remove")
                }
            }
            SKSection(symbol: "brain.head.profile", title: "What jobs learned",
                      subtitle: "Short lessons jobs keep for later jobs, \(JobMemory.limit) characters at most. A job sees them as they were when it started.")
            if let proposal = list.proposal {
                SKItem(tile: .symbol("wand.and.stars"), name: "A shorter version", badge: "Waiting for you",
                       description: proposal.map { "- " + $0 }.joined(separator: "\n"),
                       meta: "Written on this Mac while you were away, from the lessons below only. \(proposal.reduce(0) { $0 + $1.count }) characters instead of \(list.lessons.reduce(0) { $0 + $1.text.count }).") {
                    Button("Use it") { list.memory?.acceptProposal() }.buttonStyle(.skDark).accessibilityIdentifier("memory-proposal-accept")
                    Button("Dismiss") { list.memory?.dismissProposal() }.buttonStyle(.skOutline).accessibilityIdentifier("memory-proposal-dismiss")
                }
            }
            if list.lessons.isEmpty {
                Text("Nothing yet.").font(.system(size: 12.5)).foregroundStyle(SK.ink2)
            }
            ForEach(list.lessons) { lesson in
                SKItem(tile: .symbol("lightbulb"), name: "Lesson", description: lesson.text, meta: "Learned \(ScheduleList.when(lesson.learned) ?? "")") {
                    Button("Remove") { list.memory?.remove(lesson.id) }.buttonStyle(.skDanger).accessibilityIdentifier("lesson-\(lesson.id.uuidString)-remove")
                }
            }
        }
        .onAppear { list.refresh() }
    }

    /// A card's name is one unwrapped line: long goals are cut, the full text stays in the line below or in Settings' list.
    static func short(_ text: String) -> String { text.count > 48 ? String(text.prefix(47)) + "…" : text }

    static func meta(_ job: ScheduledJob) -> String {
        var parts: [String] = []
        if job.enabled, let next = ScheduleList.when(job.nextRun) { parts.append("Next: \(next)") }
        if let last = ScheduleList.when(job.lastRun) { parts.append("Last: \(last)") }
        if let incident = job.incident { parts.append("Failing since \(ScheduleList.when(incident.first) ?? "earlier"), \(incident.count) time\(incident.count == 1 ? "" : "s")") }
        return parts.isEmpty ? "Not run yet" : parts.joined(separator: "  •  ")
    }
}
