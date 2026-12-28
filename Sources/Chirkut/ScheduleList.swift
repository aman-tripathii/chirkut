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
    let settings: ProviderSettings
    @AppStorage(TraceRecorder.key) private var keepTraces = false
    @AppStorage(LlamaServer.adapterKey) private var toolAdapter = false
    @State private var showsHow = false
    @State private var showsLessons = false
    /// Approved skills whose steps are unfolded.
    @State private var unfolded: Set<UUID> = []

    var body: some View {
        SKPage(title: "Jobs", subtitle: "Jobs Chirkut runs on its own.",
               pill: SKPill(text: "Never sends or deletes on its own", kind: .lock),
               tip: "Write a job in the chat with an \u{201C}every:\u{201D} line to schedule it.") {
            scheduled
            skills
            running
        }
        .onAppear { list.refresh() }
    }

    private var scheduled: some View {
        SKCard(title: "Scheduled", action: {
            Button("How to schedule") { showsHow.toggle() }.buttonStyle(.skOutline).accessibilityIdentifier("jobs-how-to")
                .popover(isPresented: $showsHow, arrowEdge: .bottom) { how }
        }) {
            if let problem = list.problem { Text(problem).font(.system(size: 12.5)).foregroundStyle(SK.risk) }
            if let week = list.week {
                Text(week).font(.system(size: 12)).foregroundStyle(SK.ink2).accessibilityIdentifier("jobs-week")
            }
            if list.jobs.isEmpty { empty("No scheduled jobs yet.") }
            ForEach(list.jobs) { job in
                SKRow(symbol: job.incident == nil ? "clock" : "exclamationmark.triangle", name: Self.short(job.name),
                      badge: !job.enabled ? "Off" : job.incident == nil ? nil : "Needs a look",
                      detail: ScheduleText.describe(job.schedule) + "\n" + Self.meta(job), lines: job.name.count > 48 ? [job.name] : [],
                      ruled: job.id != list.jobs.first?.id) {
                    SKMore { Button("Remove job", role: .destructive) { list.remove(job.id) }.accessibilityIdentifier("job-\(job.id.uuidString)-remove") }
                    SKSwitch(isOn: Binding(get: { job.enabled }, set: { list.setEnabled(job.id, $0) }), id: "job-\(job.id.uuidString)-on")
                }
            }
        }
    }

    private var how: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Write this in the chat").font(.system(size: 13, weight: .semibold)).foregroundStyle(SK.ink)
            Text("job: Add up today's invoices in Suite Desk\nevery: weekday at 9:30\ndone when: Suite Desk shows \"<text it shows when finished>\"\nbetween: 9:00 and 18:00  (for \u{201C}every 2 hours\u{201D} jobs)\nwhen idle  (only while you are away)")
                .font(.system(size: 12, design: .monospaced)).foregroundStyle(SK.ink2).textSelection(.enabled)
            Text("Runs while nobody watches can click and type, but anything that cannot be undone (send, delete, pay, submit, a Shortcut) is refused and you are told. They do not take pictures of the screen. A job that ends with nothing to report stays quiet; a failure always shows in the notch. Give a job a \u{201C}done when:\u{201D} line with text the app shows when it is finished: without one, Chirkut cannot confirm a run and asks you to check each time.")
                .font(.system(size: 12)).foregroundStyle(SK.ink2)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 440, alignment: .leading).padding(16)
    }

    /// The ones waiting come first, their steps in full: nobody should approve what they have not read.
    private var skills: some View {
        let ordered = list.skills.filter { $0.status == .staged } + list.skills.filter { $0.status != .staged }
        return SKCard(title: "Skills", info: "Steps that worked for a job, kept for the next job like it. None is used until you approve it.") {
            if ordered.isEmpty { empty("None yet. When the screen check confirms a job done, its steps wait here for you.") }
            ForEach(ordered) { skill in
                let staged = skill.status == .staged
                let open = staged || unfolded.contains(skill.id)
                SKRow(symbol: staged ? "hourglass" : "checkmark.circle.fill", name: Self.short(skill.name),
                      badge: staged ? "Waiting for you" : skill.struggling ? "Not working well" : nil,
                      detail: staged ? "Not used until you approve it" : Self.meta(skill),
                      lines: open ? (skill.name.count > 48 ? [skill.goal] : []) + skill.steps.enumerated().map { "\($0.offset + 1). \($0.element)" } : [],
                      ruled: skill.id != ordered.first?.id) {
                    if staged {
                        Button("Approve") { list.book.approve(skill.id) }.buttonStyle(.skDark).accessibilityIdentifier("skill-\(skill.id.uuidString)-approve")
                    } else {
                        Button { withAnimation(.snappy(duration: 0.2)) { if unfolded.remove(skill.id) == nil { unfolded.insert(skill.id) } } } label: {
                            SKChevron(open: open).frame(width: 28, height: 28).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityLabel(open ? "Hide the steps" : "Show the steps")
                        .accessibilityIdentifier("skill-\(skill.id.uuidString)-steps")
                    }
                    SKMore { Button("Remove skill", role: .destructive) { list.book.remove(skill.id) }.accessibilityIdentifier("skill-\(skill.id.uuidString)-remove") }
                }
            }
        }
    }

    private var running: some View {
        SKCard(title: "Running a job") {
            SKLine(label: "Plan jobs with", info: "Before a job (a message starting \u{201C}job:\u{201D}) starts, a model writes its steps and the checks that prove it is done, and writes them again if a check fails. The steps still run on this Mac. A cloud planner receives the job's goal and, when planning again, the one-line list of steps taken and the checks still false, never the screen. Off by default.") {
                SKPopup(selection: Binding(get: { settings.plannerChoice }, set: { settings.plannerChoice = $0 }),
                        options: settings.plannerChoices)
                    .accessibilityIdentifier("settings-job-planner")
            }
            SKLine(label: "Hand a stuck step to", info: "When the model on this Mac fails a job's step twice in a row, a stronger cloud model takes that one step (at most three times a job), then the model on this Mac carries on. It receives what the local model sees for that step, including the text of the app window it is working in, never a picture of it. Off by default.") {
                SKPopup(selection: Binding(get: { settings.escalationChoice }, set: { settings.escalationChoice = $0 }),
                        options: settings.escalationChoices)
                    .accessibilityIdentifier("settings-job-escalation")
            }
            lessons
            SKFold(title: "Experiments", info: "Off for everyday use: they help to teach a future model.", id: "jobs-experiments", open: toolAdapter || keepTraces) {
                // Only where an add-on file sits beside a downloaded model (the developer's Macs for now), never a dead switch.
                if LlamaServer.anyAdapter() {
                    SKLine(label: "Tool-call add-on", info: "An experiment: a small add-on trained to help the model on this Mac use its tools. Leave it off for real work. The first version finished fewer jobs in tests: 6 of 90, against 23 of 90 without it. It applies only to the model it was trained for, and the model restarts with it on its next use. Off by default.") {
                        SKSwitch(isOn: $toolAdapter, id: "settings-tool-adapter")
                    }
                }
                SKLine(label: "Keep jobs for training", info: "When a job is confirmed done, Chirkut keeps what the model saw at each step and what it did, on this Mac only (Application Support, Chirkut, Traces), to teach a future model. Never pictures. Jobs that were not confirmed are deleted. Off by default.") {
                    SKSwitch(isOn: $keepTraces, id: "settings-keep-traces")
                }
            }
        }
    }

    @ViewBuilder private var lessons: some View {
        SKLine(label: "Lessons learned", sub: list.lessons.isEmpty ? "Nothing yet" : "\(list.lessons.count) \(list.lessons.count == 1 ? "lesson" : "lessons")",
               info: "Short lessons jobs keep for later jobs, \(JobMemory.limit) characters at most. A job sees them as they were when it started.") {
            if !list.lessons.isEmpty {
                Button(showsLessons ? "Hide" : "Show") { withAnimation(.snappy(duration: 0.2)) { showsLessons.toggle() } }.buttonStyle(.skOutline)
                    .accessibilityIdentifier("jobs-lessons-show")
            }
        }
        if let proposal = list.proposal {
            SKRow(symbol: "wand.and.stars", name: "A shorter version", badge: "Waiting for you",
                  detail: "Written on this Mac while you were away, from these lessons only. \(proposal.reduce(0) { $0 + $1.count }) characters instead of \(list.lessons.reduce(0) { $0 + $1.text.count }).",
                  lines: proposal.map { "- " + $0 }) {
                Button("Use it") { list.memory?.acceptProposal() }.buttonStyle(.skDark).accessibilityIdentifier("memory-proposal-accept")
                Button("Dismiss") { list.memory?.dismissProposal() }.buttonStyle(.skOutline).accessibilityIdentifier("memory-proposal-dismiss")
            }
        }
        if showsLessons {
            ForEach(list.lessons) { lesson in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(lesson.text).font(.system(size: 12.5)).foregroundStyle(SK.ink2).fixedSize(horizontal: false, vertical: true)
                        Text("Learned \(ScheduleList.when(lesson.learned) ?? "")").font(.system(size: 11)).foregroundStyle(SK.ink3)
                    }
                    Spacer()
                    Button { list.memory?.remove(lesson.id) } label: { SKGlyph("xmark.circle.fill", size: 15).foregroundStyle(SK.ink3) }
                        .buttonStyle(.plain).accessibilityLabel("Forget: \(lesson.text)").accessibilityIdentifier("lesson-\(lesson.id.uuidString)-remove")
                }
                .padding(.vertical, 3)
            }
        }
    }

    private func empty(_ text: String) -> some View {
        Text(text).font(.system(size: 12.5)).foregroundStyle(SK.ink2).fixedSize(horizontal: false, vertical: true).padding(.bottom, 5)
    }

    static func meta(_ skill: Skill) -> String {
        let steps = "\(skill.steps.count) step\(skill.steps.count == 1 ? "" : "s")"
        return steps + "  •  " + (skill.uses == 0 ? "Not used yet" : "Used \(skill.uses) time\(skill.uses == 1 ? "" : "s"), confirmed done \(skill.successes)")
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
