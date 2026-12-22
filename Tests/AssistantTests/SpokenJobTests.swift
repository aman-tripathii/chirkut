import Testing
@testable import Assistant

@Suite("A job started by voice")
struct SpokenJobTests {
    @Test("A clear request for a job becomes the typed form", arguments: [
        ("Start a job to fill the signup form in Suite Desk", "job: Fill the signup form in Suite Desk"),
        ("start a new job: rename the invoice file to INV-31", "job: Rename the invoice file to INV-31"),
        ("Job, fill the signup form in Suite Desk.", "job: Fill the signup form in Suite Desk"),
        ("Okay, run a job that archives the done card on the board", "job: Archives the done card on the board"),
        ("Do this as a job: add milk to the grocery note", "job: Add milk to the grocery note"),
        ("new job reply to Ravi that 2 pm works", "job: Reply to Ravi that 2 pm works"),
        ("जॉब, सूट डेस्क में फ़ॉर्म भर दो", "job: सूट डेस्क में फ़ॉर्म भर दो"),
    ])
    func starts(heard: String, typed: String) {
        #expect(SpokenJob.typed(heard) == typed)
    }

    @Test("A spoken check becomes the done-when line", arguments: [
        ("Start a job to fill the form in Suite Desk, and it's done when Suite Desk shows Saved",
         "job: Fill the form in Suite Desk\ndone when: Suite Desk shows Saved"),
        ("Job: add milk to the note. Done when the note says buy milk.",
         "job: Add milk to the note\ndone when: the note says buy milk"),
        ("start a job to sync the note, you're done once it shows Synced",
         "job: Sync the note\ndone when: it shows Synced"),
    ])
    func check(heard: String, typed: String) {
        #expect(SpokenJob.typed(heard) == typed)
    }

    @Test("Everyday talk about jobs is not a job", arguments: [
        "Job interview tomorrow at 5", "I got the job", "how was the job today", "is the job done yet",
        "start a job", "job, please", "what's on my calendar", "jobs near me in Pune",
    ])
    func ordinary(heard: String) {
        #expect(SpokenJob.typed(heard) == nil)
    }

    @Test("The typed form parses into the same goal the chat would make")
    func parses() throws {
        let typed = try #require(SpokenJob.typed("Start a job to fill the form, and it's done when Suite Desk shows Saved"))
        let goal = try #require(GoalContract.parse(typed))
        #expect(goal.outcome == "Fill the form")
        #expect(goal.verification == ["Suite Desk shows Saved"])
    }

    @Test("The read-back says the goal and how it will be checked, or that there is no check")
    func readBack() {
        #expect(SpokenJob.readBack(GoalContract(outcome: "Fill the form", verification: ["Suite Desk shows Saved"]))
                == "Starting a job: Fill the form. Done when Suite Desk shows Saved.")
        #expect(SpokenJob.readBack(GoalContract(outcome: "Fill the form"))
                == "Starting a job: Fill the form. There is no check, so you confirm it at the end.")
    }
}

@Suite("Approving a card by voice")
struct VoiceApprovalTests {
    @Test("A clear yes allows", arguments: ["yes", "Yes.", "yeah", "Yes, go ahead", "allow it", "do it", "haan", "Haan, kar do", "हाँ", "हाँ कर दो", "ji haan"])
    func yes(heard: String) { #expect(SpokenJob.approves(heard)) }

    @Test("Anything else is a no, including okay and a yes inside a longer sentence", arguments: [
        "no", "nahi", "wait", "okay", "hmm", "", "yes but not to Ravi", "I said yes yesterday", "let's get lunch", "Say yes or no",
    ])
    func no(heard: String) { #expect(!SpokenJob.approves(heard)) }

    @Test("The question names the action and the answer wanted")
    func asks() {
        #expect(SpokenJob.asks("Send the mail to ravi@example.com") == "Allow: Send the mail to ravi@example.com? Say yes or no.")
        #expect(SpokenJob.asks(String(repeating: "x", count: 200)).count < 120)
    }
}
