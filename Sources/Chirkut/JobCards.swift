import Assistant
import Foundation
import NotchShell

/// Jobs a crash or a quit cut off, as island cards with Resume and Discard (Phase 7, slice 7.1).
/// A job the user stopped is finished and never shows here.
@MainActor
final class JobCards {
    static let prefix = "job-"

    let store: JobStore
    private(set) var jobs: [(id: UUID, state: JobState)] = []
    var onChange: (() -> Void)?

    init(store: JobStore = .standard) { self.store = store }

    /// Reads the job folder again.
    func refresh() {
        jobs = store.unfinished()
        onChange?()
    }

    var prompts: [IslandPrompt] {
        jobs.map { job in
            let steps = job.state.results.count
            var prompt = IslandPrompt(
                id: Self.prefix + job.id.uuidString, title: "Unfinished job",
                headline: job.state.goal?.headline ?? "A job",
                body: steps == 0 ? "Chirkut stopped before the first step." : "Chirkut stopped after \(steps) step\(steps == 1 ? "" : "s"). Resume checks the screen first and never repeats a send or a delete.",
                actions: [.init(id: "discard", label: "Discard", role: .destructive),
                          .init(id: "resume", label: "Resume", role: .primary)]
            )
            prompt.tint = .question
            return prompt
        }
    }

    /// The job a card's id names, taken off the list.
    func take(_ promptID: String) -> (id: UUID, goal: GoalContract)? {
        guard let id = UUID(uuidString: String(promptID.dropFirst(Self.prefix.count))),
              let index = jobs.firstIndex(where: { $0.id == id }), let goal = jobs[index].state.goal else { return nil }
        jobs.remove(at: index)
        onChange?()
        return (id, goal)
    }

    func discard(_ id: UUID) {
        do { try store.discard(id) } catch { NSLog("Chirkut: could not close job \(id): \(error)") }
    }
}
