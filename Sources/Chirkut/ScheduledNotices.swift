import Assistant
import Foundation
import NotchShell

/// What scheduled jobs have to say, as island cards that stay until dismissed (slice 7.6). A job may run while the
/// user is away, so a flash would be missed; a failure must reach them. One card per job: a newer word replaces
/// the older one.
@MainActor
final class ScheduledNotices {
    static let prefix = "sched-"
    private(set) var notices: [(job: UUID, name: String, text: String, isProblem: Bool)] = []
    var onChange: (() -> Void)?

    func add(job: ScheduledJob, text: String, isProblem: Bool) {
        notices.removeAll { $0.job == job.id }
        notices.append((job.id, job.name, text, isProblem))
        onChange?()
    }

    var prompts: [IslandPrompt] {
        notices.map { notice in
            var prompt = IslandPrompt(id: Self.prefix + notice.job.uuidString,
                                      title: notice.isProblem ? "Scheduled job needs a look" : "Scheduled job",
                                      headline: notice.name, body: notice.text,
                                      actions: [.init(id: "dismiss", label: "OK", role: .primary)])
            prompt.tint = .question
            return prompt
        }
    }

    func dismiss(_ promptID: String) {
        notices.removeAll { Self.prefix + $0.job.uuidString == promptID }
        onChange?()
    }
}
