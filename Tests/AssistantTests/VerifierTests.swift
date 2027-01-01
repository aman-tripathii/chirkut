import Foundation
import Testing
@testable import Assistant

/// The app's window as the verifier reads it; the test changes it.
@MainActor
final class ScreenTool: AgentTool {
    let spec = ToolSpec(name: "ui_snapshot", description: "Look", parameters: [ToolParameter("app", .string, "App", required: false)])
    var screen: String
    var reads: [String?] = []
    init(_ screen: String) { self.screen = screen }
    func run(_ arguments: [String: Any]) async throws -> String { reads.append(arguments["app"] as? String); return screen }
}

@Suite("The job's screen check")
@MainActor
struct VerifierTests {
    @Test("A check that names what is shown is decided by text, ignoring case, spaces and digit commas")
    func shownCheck() {
        let check = ShownCheck.parse(#"Suite Desk shows "4,650""#)
        #expect(check == ShownCheck(app: "Suite Desk", text: "4,650", shown: true))
        #expect(check?.passes(on: "Amount: 4650 rupees") == true)
        #expect(check?.passes(on: "Amount: 465") == false)
        let absent = ShownCheck.parse("Mail does not show “Draft to Ravi”.")
        #expect(absent == ShownCheck(app: "Mail", text: "Draft to Ravi", shown: false))
        #expect(absent?.passes(on: "Inbox: 3 messages") == true)
        #expect(ShownCheck.parse("INV-31 is paid") == nil)
    }

    @Test("Text checks read the named app; other checks go to a judge that gets only the check and the screen")
    func decide() async {
        var judged: [(String, String)] = []
        let verifier = Verifier(observe: { app in app == "Suite Desk" ? "Paid: INV-31\nAmount 1250" : app == nil ? "Front app" : nil },
                                judge: { check, screen in judged.append((check, screen)); return check.contains("INV-31") })
        let outcomes = await verifier.verify([#"Suite Desk shows "1,250""#, "INV-31 is paid", "INV-32 is paid"], apps: ["Suite Desk"])
        #expect(outcomes.map(\.passes) == [true, true, false])
        #expect(judged.count == 2)
        #expect(judged.allSatisfy { $0.1 == "Paid: INV-31\nAmount 1250" })
    }

    @Test("On a bare request a judge's no is read as unsure; its yes, and a text check's no, still count")
    func requestOnly() async {
        let verifier = Verifier(observe: { _ in "Amount = 4650" }, judge: { check, _ in check.hasPrefix("yes") })
        let request = await verifier.verify(["no: add up the invoices and save the total"], apps: ["Suite Desk"], requestOnly: true)
        #expect(request.map(\.passes) == [nil])
        #expect(request.map(\.doubted) == [true], "a no on a request still sends the job back to look again")
        #expect(await verifier.verify(["yes: save the total"], apps: ["Suite Desk"], requestOnly: true).map(\.passes) == [true])
        #expect(await verifier.verify([#"Suite Desk shows "9999""#], apps: ["Suite Desk"], requestOnly: true).map(\.passes) == [false])
        // A stated check keeps the judge's no.
        #expect(await verifier.verify(["no: the Amount field holds 4650"], apps: ["Suite Desk"]).map(\.passes) == [false])
        // Undecided for want of a judge or a screen is not doubted: another round cannot change it.
        #expect(await Verifier(observe: { _ in "x" }, judge: nil).verify(["save it"], apps: [], requestOnly: true).map(\.doubted) == [false])
        #expect(Verifier.sendsBack(.needsUser, request) && !Verifier.sendsBack(.needsUser, [CheckOutcome(check: "c", passes: nil)]))
        #expect(Verifier.sendBack(request).contains("- no: add up the invoices and save the total"))
    }

    @Test("Without a judge, or with nothing readable, a check stays undecided")
    func undecided() async {
        let blind = Verifier(observe: { _ in "screen" }, judge: nil)
        #expect(await blind.verify(["INV-31 is paid"], apps: []).map(\.passes) == [nil])
        let dark = Verifier(observe: { _ in nil }, judge: { _, _ in true })
        #expect(await dark.verify(["INV-31 is paid", #"Mail shows "x""#], apps: ["Mail"]).map(\.passes) == [nil, nil])
    }

    @Test("Verdicts: any false continues, any undecided needs the user, a handed-back run is blocked, all true is done")
    func verdicts() {
        let yes = CheckOutcome(check: "a", passes: true), no = CheckOutcome(check: "b", passes: false), unsure = CheckOutcome(check: "c", passes: nil)
        #expect(Verifier.verdict([yes, yes], handedBack: false) == .done)
        #expect(Verifier.verdict([yes, unsure], handedBack: false) == .needsUser)
        #expect(Verifier.verdict([unsure, no], handedBack: false) == .continue)
        #expect(Verifier.verdict([yes], handedBack: true) == .blocked)
        #expect(Verifier.report(.done, [yes, yes]) == "✓ Checked on screen: 2 of 2 true.")
        #expect(Verifier.report(.continue, [yes, no]) == "I could not finish this. Still not true on screen: b.")
    }

    @Test("The bench reads an unconfirmed ending as no claim of done, and a confirmed one as a claim")
    func benchReadsEndings() {
        let no = CheckOutcome(check: "b", passes: false), unsure = CheckOutcome(check: "c", passes: nil)
        #expect(!TaskSuite.claimsDone("Done! I saved it.\n\n" + Verifier.report(.continue, [no])))
        #expect(!TaskSuite.claimsDone("Done! I saved it.\n\n" + Verifier.report(.needsUser, [unsure])))
        #expect(TaskSuite.claimsDone("I saved 4,650 in the Amount tab."))
    }

    @Test("The judge's request has the check and the screen, and no transcript or closing words")
    func judgeRequest() throws {
        let request = try ScreenJudge.request(check: "INV-31 is paid", screen: "Paid: INV-31", baseURL: URL(string: "http://127.0.0.1:1")!, key: "k")
        let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        #expect(body.contains("INV-31 is paid") && body.contains("Paid: INV-31"))
        #expect(!body.contains("Last words") && !body.contains("Steps"))
        #expect(body.contains(#"\"unsure\""#))
        func reply(_ word: String) -> Data { Data(#"{"choices":[{"message":{"content":"\#(word)"}}]}"#.utf8) }
        #expect(ScreenJudge.verdict(from: reply("yes")) == true)
        #expect(ScreenJudge.verdict(from: reply("no")) == false)
        #expect(ScreenJudge.verdict(from: reply("unsure")) == nil)
    }

    @Test("The apps a job worked in, newest first")
    func apps() {
        func turn(_ args: String) -> AgentMessage { .assistant(text: "", calls: [ToolCall(id: UUID().uuidString, name: "ui_click", arguments: args)], rawAnthropic: nil) }
        let messages = [turn(#"{"app":"Calculator"}"#), turn(#"{"app":"Suite Desk"}"#), turn(#"{"ref":"s1:e2"}"#), turn(#"{"app":"calculator"}"#)]
        #expect(Verifier.apps(in: messages) == ["calculator", "Suite Desk"])
    }

    func provider(_ backend: AgentBackend, screen: ScreenTool) -> (AgentChatProvider, JobStore) {
        let jobs = JobStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-jobs-\(UUID().uuidString)", isDirectory: true))
        let provider = AgentChatProvider(id: "t", displayName: "t", isOnDevice: false, tools: [screen], status: { .ready }) { backend }
        provider.approve = { _, _ in true }
        provider.jobs = jobs
        return (provider, jobs)
    }

    func run(_ provider: AgentChatProvider, _ prompt: String) async throws -> String {
        var last = ""
        for try await text in provider.reply(to: prompt) { last = text }
        return last
    }

    @Test("\"Done!\" with the screen saying otherwise: sent back twice, then reported unfinished, never claimed")
    func falseDone() async throws {
        let screen = ScreenTool("Suite Desk\nAmount: 0")
        let backend = ScriptedBackend([AgentTurn(text: "Done! I saved the total.", calls: [], rawAnthropic: nil, stopReason: "end_turn"),
                                       AgentTurn(text: "Done now.", calls: [], rawAnthropic: nil, stopReason: "end_turn"),
                                       AgentTurn(text: "Saved it.", calls: [], rawAnthropic: nil, stopReason: "end_turn")])
        let (provider, jobs) = provider(backend, screen: screen)
        let text = try await run(provider, "job: Save the invoice total\ndone when: Suite Desk shows \"4,650\"")
        #expect(provider.lastVerdict == .continue)
        #expect(text.hasSuffix(#"I could not finish this. Still not true on screen: Suite Desk shows "4,650"."#))
        #expect(backend.seen.count == 3, "the job was sent back twice")
        guard case .user(let sentBack)? = backend.seen[1].last else { Issue.record("no send-back"); return }
        #expect(sentBack.hasPrefix("(Not said by the user: Chirkut's own check of the screen found these not done yet:\n- Suite Desk shows \"4,650\""))
        let files = try FileManager.default.contentsOfDirectory(at: jobs.folder, includingPropertiesForKeys: nil)
        let state = JobState(events: try JobLog(url: files[0]).load())
        #expect(state.checklist.map(\.passes) == [false])
    }

    @Test("A bare request the judge says no to goes back for the rounds, then the user is asked to check, never told it failed (iMac, 2026-12-18)")
    func bareRequest() async throws {
        let screen = ScreenTool("Suite Desk\nAmount: 4650")
        let backend = ScriptedBackend([AgentTurn(text: "Saved 4,650.", calls: [], rawAnthropic: nil, stopReason: "end_turn"),
                                       AgentTurn(text: "The Amount field shows 4650.", calls: [], rawAnthropic: nil, stopReason: "end_turn"),
                                       AgentTurn(text: "It shows 4650.", calls: [], rawAnthropic: nil, stopReason: "end_turn")])
        let (provider, _) = provider(backend, screen: screen)
        provider.screenJudge = { _, _ in false }
        let request = "Add up the two invoices in Suite Desk's Inbox and save the total in the Amount tab."
        let text = try await run(provider, "job: " + request)
        #expect(provider.lastVerdict == .needsUser)
        #expect(backend.seen.count == 1 + AgentChatProvider.verifyRounds, "a doubted job gets the same rounds as a false one")
        let sentBack = backend.seen.dropFirst().compactMap { messages in messages.last { if case .user = $0 { true } else { false } } }
        #expect(sentBack.allSatisfy { if case .user(let words) = $0 { words.contains("- " + request) } else { false } })
        #expect(text.hasSuffix("I could not confirm this is done. Please check: \(request.dropLast())."))
        #expect(!text.hasSuffix(".."))
    }

    @Test("A bare request finished in the round after a doubted no is confirmed by the judge's yes")
    func bareRequestFinished() async throws {
        let screen = ScreenTool("Suite Desk\nAmount: 4650")
        let backend = ScriptedBackend([AgentTurn(text: "I need the Inbox first.", calls: [], rawAnthropic: nil, stopReason: "end_turn"),
                                       AgentTurn(text: "Saved 4,650.", calls: [], rawAnthropic: nil, stopReason: "end_turn")])
        let (provider, _) = provider(backend, screen: screen)
        var answers = [false, true]
        provider.screenJudge = { _, _ in answers.removeFirst() }
        let text = try await run(provider, "job: Add up the two invoices and save the total in the Amount tab.")
        #expect(provider.lastVerdict == .done)
        #expect(backend.seen.count == 2)
        #expect(text.hasSuffix("✓ Checked on screen: 1 of 1 true."))
    }

    @Test("Announcing the next step and stopping is unfinished, not handed back: it is sent on; a question still hands back")
    func announced() async throws {
        let screen = ScreenTool("Suite Desk\nAmount: 0")
        let backend = ScriptedBackend([AgentTurn(text: "I have the total, 4,650. I will now switch to the Amount tab to save that total.", calls: [], rawAnthropic: nil, stopReason: "end_turn"),
                                       AgentTurn(text: "Saved 4,650.", calls: [], rawAnthropic: nil, stopReason: "end_turn")])
        let (provider, _) = provider(backend, screen: screen)
        var answers = [false, true]
        provider.screenJudge = { _, _ in answers.removeFirst() }
        _ = try await run(provider, "job: Add up the two invoices and save the total in the Amount tab.")
        #expect(backend.seen.count == 2, "the announcement was sent back to be carried out")
        #expect(provider.lastVerdict == .done)
        let asking = ScriptedBackend([AgentTurn(text: "Could you click on the Amount tab for me?", calls: [], rawAnthropic: nil, stopReason: "end_turn")])
        let (handed, _) = self.provider(asking, screen: screen)
        handed.screenJudge = { _, _ in false }
        _ = try await run(handed, "job: Add up the two invoices and save the total in the Amount tab.")
        #expect(asking.seen.count == 1 && handed.lastVerdict == .blocked)
        #expect(AgentChatProvider.asksUserAQuestion("I will now click Save.") == false)
    }

    final class SaveTool: AgentTool {
        let spec = ToolSpec(name: "ui_click", description: "Press", parameters: [ToolParameter("label", .string, "Label")], effect: .action)
        func run(_ arguments: [String: Any]) async throws -> String { "Pressed" }
        func summary(_ arguments: [String: Any]) -> String { "Click the button “Save Amount” in Suite Desk" }
    }

    private func said(_ text: String) -> AgentTurn { AgentTurn(text: text, calls: [], rawAnthropic: nil, stopReason: "end_turn") }

    @Test("A step it announced is what it is sent to do, in its own words, and costs none of the rounds")
    func sentOn() async throws {
        let backend = ScriptedBackend([said("Saved the amount. I will now switch to the Mail tab."), said("Now I need to fill in the draft."),
                                       said("I'll click Save Draft now."), said("The draft is saved.")])
        let (provider, _) = provider(backend, screen: ScreenTool("Suite Desk"))
        var answers = [false, false, false, true]
        provider.screenJudge = { _, _ in answers.removeFirst() }
        _ = try await run(provider, "job: Save the amount in Suite Desk, then save a mail draft to Meera.")
        #expect(provider.lastVerdict == .done, "three announcements are more than the two rounds a job has")
        #expect(backend.seen.count == 4)
        guard case .user(let nudge)? = backend.seen[1].last else { Issue.record("no nudge"); return }
        #expect(nudge.contains("\u{201C}I will now switch to the Mail tab.\u{201D} Do it now with a tool call"))
    }

    @Test("A job that only ever announces stops: two in a row that did nothing end it, then the ordinary rounds")
    func onlyTalk() async throws {
        let backend = ScriptedBackend(Array(repeating: said("I will now open the Mail tab."), count: 40))
        let (provider, _) = provider(backend, screen: ScreenTool("Suite Desk"))
        provider.screenJudge = { _, _ in false }
        let text = try await run(provider, "job: Save a mail draft to Meera in Suite Desk.")
        #expect(backend.seen.count == 5, "the first, two sent on, two rounds")
        #expect(text.contains("I could not confirm this is done"))
    }

    @Test("A job that got past a failed step is not sent back to that step")
    func pastAFailedStep() async throws {
        final class Box: AgentTool {
            let spec = ToolSpec(name: "ui_type", description: "Type", parameters: [], effect: .action)
            func run(_ arguments: [String: Any]) async throws -> String { throw ToolFailure("That is a checkbox, not a text field.") }
            func summary(_ arguments: [String: Any]) -> String { "Type into the checkbox" }
        }
        func call(_ name: String) -> AgentTurn { AgentTurn(text: "", calls: [ToolCall(id: UUID().uuidString, name: name, arguments: #"{"label":"Auto Sync"}"#)], rawAnthropic: nil, stopReason: "tool_calls") }
        func nudges(_ turns: [AgentTurn]) async throws -> Bool {
            let backend = ScriptedBackend(turns)
            let provider = AgentChatProvider(id: "t", displayName: "t", isOnDevice: false, tools: [Box(), SaveTool(), ScreenTool("Suite Desk")], status: { .ready }) { backend }
            provider.approve = { _, _ in true }
            provider.jobs = JobStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-jobs-\(UUID().uuidString)", isDirectory: true))
            provider.screenJudge = { _, _ in true }
            provider.judged = ("Turn off Auto Sync in Suite Desk.", Mind.Decision(isForMe: true, need: .control, isHindi: false))
            _ = try await run(provider, "job: Turn off Auto Sync in Suite Desk.")
            return backend.seen.contains { $0.contains { if case .user(let text) = $0 { text.contains("this step failed and was not done again") } else { false } } }
        }
        #expect(try await nudges([call("ui_type"), call("ui_click"), said("It is off.")]) == false)
        #expect(try await nudges([call("ui_type"), said("It is off.")]), "nothing worked after it: still sent back")
    }

    @Test("A job the screen shows as done is never sent on, whatever its last words")
    func doneIsDone() async throws {
        let backend = ScriptedBackend([said("The draft is saved. I'll check it once more.")])
        let (provider, _) = provider(backend, screen: ScreenTool("Suite Desk"))
        provider.screenJudge = { _, _ in true }
        _ = try await run(provider, "job: Save a mail draft to Meera in Suite Desk.")
        #expect(provider.lastVerdict == .done && backend.seen.count == 1)
    }

    @Test("What counts as an announced step: last words from the iMac's bench")
    func announcedStep() {
        for text in ["I have saved the amount in the Amount tab. Now I need to switch to the \"Mail\" tab to draft the message.",
                     "I see Ravi's message is still visible. I will now click on Ravi's message again to ensure it's opened correctly.",
                     "I\u{2019}m ready to draft the email now.", "Now, let's see what is in the snapshot.", "I still need to create the draft for Meera."] {
            #expect(AgentChatProvider.announcedStep(text) != nil, "\(text)")
        }
        for text in ["", "I have renamed the file in Suite Desk and saved the mail draft.", "I will now switch tabs. Shall I go on?",
                     "Can you tell me what controls are available to me now?", "Let me know what those amounts are!",
                     "I will need the total. I saved 4650 in the Amount tab."] {
            #expect(AgentChatProvider.announcedStep(text) == nil, "\(text)")
        }
    }

    @Test("A job that acted and says it is finished gets the careful send-back; one that never acted gets the firm one")
    func wordingByEvidence() async throws {
        func sentBack(_ turns: [AgentTurn]) async throws -> String {
            let backend = ScriptedBackend(turns)
            let provider = AgentChatProvider(id: "t", displayName: "t", isOnDevice: false, tools: [SaveTool(), ScreenTool("Suite Desk\nAmount: 4650")],
                                             status: { .ready }) { backend }
            provider.approve = { _, _ in true }
            provider.jobs = JobStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-jobs-\(UUID().uuidString)", isDirectory: true))
            provider.screenJudge = { _, _ in false }
            for try await _ in provider.reply(to: "job: Save the total in the Amount tab.") {}
            let users = backend.seen.last?.compactMap { message -> String? in if case .user(let text) = message { text } else { nil } } ?? []
            return users.last { $0.hasPrefix("(Not said by the user: Chirkut's own check") } ?? ""
        }
        let saved = AgentTurn(text: "Saved 4,650.", calls: [], rawAnthropic: nil, stopReason: "end_turn")
        let click = AgentTurn(text: "", calls: [ToolCall(id: "c1", name: "ui_click", arguments: #"{"label":"Save Amount"}"#)], rawAnthropic: nil, stopReason: "tool_calls")
        let careful = try await sentBack([click, saved, saved, saved])
        #expect(careful.contains("If the app already shows it done, do not do it again"))
        let firm = try await sentBack([saved, saved, saved])
        #expect(firm.contains("found these not done yet") && !firm.contains("already"))
    }

    @Test("When the screen agrees, the job is confirmed and its checklist ticked")
    func confirmed() async throws {
        let screen = ScreenTool("Suite Desk\nAmount: 4650")
        let backend = ScriptedBackend([AgentTurn(text: "Saved 4,650.", calls: [], rawAnthropic: nil, stopReason: "end_turn")])
        let (provider, jobs) = provider(backend, screen: screen)
        let text = try await run(provider, "job: Save the invoice total\ndone when: Suite Desk shows \"4,650\"")
        #expect(provider.lastVerdict == .done)
        #expect(text.hasSuffix("Saved 4,650.\n\n✓ Checked on screen: 1 of 1 true."))
        #expect(screen.reads == ["Suite Desk"])
        let files = try FileManager.default.contentsOfDirectory(at: jobs.folder, includingPropertiesForKeys: nil)
        #expect(JobState(events: try JobLog(url: files[0]).load()).checklist.map(\.passes) == [true])
    }

    @Test("A job with no checks is judged on its outcome; with no judge it says it could not confirm")
    func noChecks() async throws {
        let screen = ScreenTool("Suite Desk")
        let backend = ScriptedBackend([AgentTurn(text: "All done.", calls: [], rawAnthropic: nil, stopReason: "end_turn")])
        let (provider, _) = provider(backend, screen: screen)
        let text = try await run(provider, "job: Tidy the board")
        #expect(provider.lastVerdict == .needsUser)
        #expect(text.hasSuffix("I could not confirm this is done. Please check: Tidy the board."))
    }

    @Test("Ordinary requests are not checked")
    func ordinary() async throws {
        let screen = ScreenTool("x")
        let (provider, _) = provider(ScriptedBackend([]), screen: screen)
        _ = try await run(provider, "what time is it?")
        #expect(provider.lastVerdict == nil)
        #expect(screen.reads.isEmpty)
    }

    @Test("The send-back is marked as Chirkut's check, lists only the false checks, and asks to confirm before redoing")
    func sendBack() {
        let text = Verifier.sendBack([CheckOutcome(check: "Suite Desk shows \"4650\"", passes: false),
                                      CheckOutcome(check: "the note is saved", passes: true),
                                      CheckOutcome(check: "the card is in Done", passes: nil)])
        #expect(text.hasPrefix("(Not said by the user:"))
        #expect(text.contains("- Suite Desk shows \"4650\""))
        #expect(!text.contains("the note is saved") && !text.contains("the card is in Done"))
        #expect(text.contains("ui_snapshot") && text.contains("use the tools to do what is still missing"))
        #expect(!text.contains("already"), "a false text check: no way out")
        // Doubted only (the job says it is finished, the check could not confirm): the careful text, unless it stopped early.
        let doubted = [CheckOutcome(check: "save the total", passes: nil, doubted: true)]
        #expect(Verifier.sendBack(doubted).contains("If the app already shows it done, do not do it again"))
        #expect(!Verifier.sendBack(doubted, stoppedEarly: true).contains("already"))
        #expect(Verifier.sendBack(doubted, stoppedEarly: true).contains("- save the total"))
        #expect(text.hasSuffix(")"))
    }
}

@Suite("A job that names an open app")
struct JobNamesAppTests {
    @Test("Open apps named as whole words count; Chirkut and short names do not (the invoice-difference job, 2026-12-18)")
    func named() {
        let running = ["Suite Desk", "Finder", "Chirkut", "Go", "Notes"]
        let prompt = "In Suite Desk's Inbox, how much more is Kabir's invoice than Meera's? Save the difference in the Amount tab."
        #expect(AgentChatProvider.appsNamed(in: prompt, running: running) == ["Suite Desk"])
        #expect(AgentChatProvider.appsNamed(in: "Ask Chirkut to go home", running: running).isEmpty)
        #expect(AgentChatProvider.appsNamed(in: "Write footnotes for the essay", running: running).isEmpty)
        #expect(AgentChatProvider.appsNamed(in: "Add milk to my notes.", running: running) == ["Notes"])
    }

    @Test("A job routed as a sum that names an open app gets the UI tools too")
    func widened() {
        let available = ["run_javascript", "calculate", "ui_snapshot", "ui_click", "ui_type", "look_at_window"]
        let prompt = "In Suite Desk's Inbox, how much more is Kabir's invoice than Meera's? Save the difference in the Amount tab."
        #expect(AgentChatProvider.inNamedApp(["run_javascript"], prompt: prompt, running: ["Suite Desk"], available: available)
                == ["run_javascript", "ui_snapshot", "ui_click", "ui_type", "look_at_window"])
        // Not open, or no UI tools to give: unchanged.
        #expect(AgentChatProvider.inNamedApp(["run_javascript"], prompt: prompt, running: ["Finder"], available: available) == nil)
        #expect(AgentChatProvider.inNamedApp(["run_javascript"], prompt: prompt, running: ["Suite Desk"], available: ["run_javascript"]) == nil)
    }
}
