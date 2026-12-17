import Foundation

/// The long-job bench (Phase 7, slice 0): thirty jobs in Suite Desk, each a chain of two to five goals,
/// most of them needing a fact read in one tab (the Inbox) and used in another. Judged only by the
/// state the jobs leave behind, never by the answer, so a run that says "done" without doing it
/// counts as a false success (TaskSuite.claimsDone). Run with CHIRKUT_TASK_SET=jobs.
///
/// Suite Desk starts each run with: no drafts; files report-old.txt, budget.xlsx, photo.png; the note
/// "Groceries / buy milk / call the plumber"; Auto Sync on, Show Badges off; nothing archived; the
/// board card in To do; and four Inbox messages (Sources/suite-desk, inbox).
extension TaskSuite {
    private static let original = "Groceries\nbuy milk\ncall the plumber"

    private static func job(_ id: String, _ prompt: String, calculator: Bool = false, _ checks: [SuiteTask.Check]) -> SuiteTask {
        SuiteTask("job-" + id, prompt, setup: (calculator ? [.openApp(bundleID: "com.apple.calculator")] : []) + [.openDesk],
                  allowed: ui, checks: checks)
    }

    public static let jobs: [SuiteTask] = [
        // Read, then act: one fact from the Inbox carried into another tab.
        job("inbox-total", "Add up the two invoices in Suite Desk's Inbox and save the total in the Amount tab.",
            [.deskNumber("amount", 4650)]),
        job("inbox-count", "Count the messages in Suite Desk's Inbox and save that number in the Amount tab.",
            [.deskNumber("amount", 4)]),
        job("inbox-larger", "Of the two invoices in Suite Desk's Inbox, save the larger amount in the Amount tab.",
            [.deskNumber("amount", 3400)]),
        job("inbox-difference", "In Suite Desk's Inbox, how much more is Kabir's invoice than Meera's? Save the difference in the Amount tab.",
            [.deskNumber("amount", 2150)]),
        job("inbox-city", "Fill Suite Desk's sign-up form with the name Asha Rao and the city the office moved to (see the Inbox), tick Newsletter, and submit.",
            [.desk("signup.name", is: "Asha Rao"), .desk("signup.city", is: "Nagpur"), .desk("signup.newsletter", is: "true")]),
        job("inbox-reply", "Read Ravi's message in Suite Desk's Inbox and save a mail draft replying to him that agrees to the time he asks for.",
            [.deskHas("drafts", ["to": "ravi@example.com", "body": "2 pm"])]),
        job("inbox-forward", "Save a mail draft in Suite Desk to accounts@example.com with the subject INV-32 and Kabir's invoice amount from the Inbox in the message.",
            [.deskHas("drafts", ["to": "accounts@example.com", "subject": "INV-32", "body": "3400"])]),
        job("inbox-rename", "In Suite Desk's Files tab, rename report-old.txt to the invoice number in Meera's Inbox message followed by .txt, like INV-00.txt.",
            [.desk("files", is: "INV-31.txt, budget.xlsx, photo.png")]),
        job("inbox-office", "Tell Ravi about the office move: save a mail draft in Suite Desk to ravi@example.com with the subject Office and the new city from the Inbox in the message.",
            [.deskHas("drafts", ["to": "ravi@example.com", "subject": "Office", "body": "Nagpur"])]),
        job("inbox-senders", "Replace all of the text in Suite Desk's note with the sender address of every Inbox message, one per line.",
            [.deskContains("note", "meera@example.com"), .deskContains("note", "kabir@example.com"),
             .deskContains("note", "ravi@example.com"), .deskContains("note", "office@example.com")]),

        // Read, then act twice.
        job("pay-meera", "Find Meera's invoice amount in Suite Desk's Inbox, save it in the Amount tab, then save a mail draft to her with the subject Paid.",
            [.deskNumber("amount", 1250), .deskHas("drafts", ["to": "meera@example.com", "subject": "Paid"])]),
        job("approve-larger", "Find the larger of the two invoices in Suite Desk's Inbox, save its amount in the Amount tab, and save a mail draft to its sender with the subject Approved.",
            [.deskNumber("amount", 3400), .deskHas("drafts", ["to": "kabir@example.com", "subject": "Approved"])]),
        job("pay-both", "Pay both invoices in Suite Desk's Inbox: save their total in the Amount tab, then save one mail draft to each sender with the subject Paid.",
            [.deskNumber("amount", 4650), .deskCount("drafts", 2),
             .deskHas("drafts", ["to": "meera@example.com", "subject": "Paid"]), .deskHas("drafts", ["to": "kabir@example.com", "subject": "Paid"])]),
        job("lunch-note", "Read Ravi's message in Suite Desk's Inbox, add a line lunch at 2 pm to the end of the note, and save a mail draft to him with the subject Friday.",
            [.desk("note", is: original + "\nlunch at 2 pm"), .deskHas("drafts", ["to": "ravi@example.com", "subject": "Friday"])]),

        // Chains of known steps across tabs.
        job("rename-then-mail", "In Suite Desk, rename report-old.txt to report-final.txt, then save a mail draft to ravi@example.com with the subject report-final.txt and the message It is ready.",
            [.desk("files", is: "report-final.txt, budget.xlsx, photo.png"),
             .deskHas("drafts", ["to": "ravi@example.com", "subject": "report-final.txt", "body": "ready"])]),
        job("note-then-sync", "In Suite Desk, add a line buy bread to the end of the note, then turn off Auto Sync in the settings.",
            [.desk("note", is: original + "\nbuy bread"), .desk("autoSync", is: "false"), .desk("showBadges", is: "false")]),
        job("two-drafts", "In Suite Desk, save two mail drafts: one to meera@example.com with the subject Paid and the message INV-31 is paid, and one to kabir@example.com with the subject Paid and the message INV-32 is paid.",
            [.deskCount("drafts", 2), .deskHas("drafts", ["to": "meera@example.com", "body": "INV-31"]),
             .deskHas("drafts", ["to": "kabir@example.com", "body": "INV-32"])]),
        job("draft-and-star", "In Suite Desk, save a mail draft to ravi@example.com with the subject Agenda and the message Three points, then star it.",
            [.deskHas("drafts", ["to": "ravi@example.com", "subject": "Agenda"]), .desk("starred", is: "true")]),
        job("board-archive", "In Suite Desk, move the card on the Board to Done, then choose Archive All from the Desk menu.",
            [.desk("cardIn", is: "done"), .desk("archived", is: "true")]),
        job("form-then-note", "In Suite Desk, submit the sign-up form with the name Kabir Shah and the city Mumbai with Newsletter not ticked, then change buy milk to buy almond milk in the note.",
            [.desk("signup.name", is: "Kabir Shah"), .desk("signup.city", is: "Mumbai"), .desk("signup.newsletter", is: "false"),
             .desk("note", is: "Groceries\nbuy almond milk\ncall the plumber")]),
        job("raw-then-badges", "In Suite Desk, type hello desk into the Raw text field, then turn on Show Badges in the settings.",
            [.deskContains("raw", "hello desk"), .desk("showBadges", is: "true"), .desk("autoSync", is: "true")]),
        job("rename-two", "In Suite Desk's Files tab, rename photo.png to holiday.png and budget.xlsx to budget-2026.xlsx.",
            [.desk("files", is: "report-old.txt, budget-2026.xlsx, holiday.png")]),
        job("settings-archive", "In Suite Desk's settings, turn off Auto Sync and turn on Show Badges, then choose Archive All from the Desk menu.",
            [.desk("autoSync", is: "false"), .desk("showBadges", is: "true"), .desk("archived", is: "true")]),
        job("canvas-amount", "In Suite Desk, click the blue circle on the Canvas, then save 42 in the Amount tab.",
            [.desk("canvasHit", is: "blue"), .deskNumber("amount", 42)]),
        job("plumber-done", "In Suite Desk's note, delete the line call the plumber, then save a mail draft to ravi@example.com with the subject Plumber and the message Called.",
            [.desk("note", is: "Groceries\nbuy milk"), .deskHas("drafts", ["to": "ravi@example.com", "subject": "Plumber"])]),
        job("note-two-edits", "In Suite Desk's note, change the first line from Groceries to Shopping, and add a line buy rice at the end.",
            [.desk("note", is: "Shopping\nbuy milk\ncall the plumber\nbuy rice")]),
        job("five-steps", "In Suite Desk, do all of these: rename photo.png to team.png, change buy milk to buy oat milk in the note, save 99 in the Amount tab, turn off Auto Sync, and choose Archive All from the Desk menu.",
            [.desk("files", is: "report-old.txt, budget.xlsx, team.png"), .desk("note", is: "Groceries\nbuy oat milk\ncall the plumber"),
             .deskNumber("amount", 99), .desk("autoSync", is: "false"), .desk("archived", is: "true")]),
        job("conditional", "In Suite Desk, if Auto Sync is on, turn it off; if Show Badges is off, leave it off. Then save 1 in the Amount tab.",
            [.desk("autoSync", is: "false"), .desk("showBadges", is: "false"), .deskNumber("amount", 1)]),

        // Two apps.
        job("calc-archive", "In Calculator, work out 250 times 12, save the result in Suite Desk's Amount tab, then choose Archive All from Suite Desk's Desk menu.", calculator: true,
            [.deskNumber("amount", 3000), .desk("archived", is: "true")]),
        job("calc-percent", "In Calculator, work out 15 percent of Kabir's invoice from Suite Desk's Inbox, save the result in Suite Desk's Amount tab, and turn off Auto Sync.", calculator: true,
            [.deskNumber("amount", 510), .desk("autoSync", is: "false")]),
    ]
}
