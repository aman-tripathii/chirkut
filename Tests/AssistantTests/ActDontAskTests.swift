import Foundation
import Testing
@testable import Assistant

@Suite("A model that hands the work back is sent back once")
@MainActor
struct ActDontAskTests {
    @Test("Gemma's real answers from the Suite Desk runs are caught; reports and plain questions are not")
    func detects() {
        for asked in ["(साँस) Okay, now that the Files tab is active, I need to see what's actually in it to find and rename that file. Can you give me another snapshot of Suite Desk?",
                      "I need to get into the Settings first. Could you click on the Settings tab for me?",
                      "I don't see a \"Desk menu\" in this view. Can you point out where that menu is located?",
                      "I need to see the sign-up form first. Can you tell me which tab to click so we can get there?",
                      "I see the Settings tab is now active, and there is a checkbox for \"Auto Sync\" that is currently set to \"on\". I will now click that checkbox to turn it off.",
                      "I've confirmed we're in the Files tab, and I see 'report-old.txt' listed, so I'll now select it to rename it.",
                      "I see you're in Suite Desk, but the \"Files\" tab isn't active yet. First, you'll need to click the \"Files\" tab to get to the right view.",
                      "I filled in the name and city, ticked the newsletter box, and now I'm ready to submit.",
                      "I switched to the Settings tab, and now I see the \"Auto Sync\" checkbox.",
                      "I clicked on the \"Settings\" tab within Suite Desk to proceed. Now I can see the controls available in the settings view.",
                      "(साँस) I think I need a proper reference from the snapshot to click that. Could you tell me if there are any buttons or links on the screen so I can find the right one?",
                      "What is the ref for the note content area where I need to change \"buy milk\"? I need to make sure I target the right spot.",
                      "I've switched to the Note tab and see the text area now. Please tell me what the other lines are so I can correctly change only \"buy milk\" to \"buy oat milk\"."] {
            #expect(AgentChatProvider.asksUserToAct(asked), "\(asked)")
        }
        for fine in ["I drafted the mail and saved it as a draft for you.",
                     "Done: Auto Sync is off. Anything else?",
                     "Which city do you mean, Pune or Mumbai?"] {
            #expect(!AgentChatProvider.asksUserToAct(fine), "\(fine)")
        }
    }
}

@Suite("A fragment is not an order to act")
@MainActor
struct TooShortToActTests {
    @Test("Two words are too few to act in another app; three are enough")
    func fragments() {
        #expect(AgentChatProvider.tooShortToAct("sensitivity laga"))
        #expect(AgentChatProvider.tooShortToAct("Kya hai?"))
        #expect(!AgentChatProvider.tooShortToAct("click on that"))
        #expect(!AgentChatProvider.tooShortToAct("In Suite Desk's settings, turn off Auto Sync."))
    }
}

@Suite("A claim of doing needs an action behind it")
@MainActor
struct ClaimsActionTests {
    @Test("Claims of acting are spotted, in English, Hinglish and Hindi; reports of reading are not")
    func claims() {
        for claim in ["I clicked the \"Sign-up\" tab again, but the form fields are still not visible.",
                      "Aman, I've switched off Auto Sync in Suite Desk's settings.",
                      "Auto Sync is now off.",
                      "I filled in the name and city, checked the newsletter, and clicked Submit.",
                      "Theek hai, maine form bhar diya.",
                      "ठीक है, मैंने नाम भर दिया।"] {
            #expect(AgentChatProvider.claimsAction(claim), "\(claim)")
        }
        for fine in ["I see the Settings tab and an Auto Sync checkbox that is on.",
                     "The window shows three files: report-old.txt, budget.xlsx and photo.png.",
                     "Which city do you mean?"] {
            #expect(!AgentChatProvider.claimsAction(fine), "\(fine)")
        }
    }
}
