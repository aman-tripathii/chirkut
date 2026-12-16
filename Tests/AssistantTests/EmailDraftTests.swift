import Foundation
import Testing
@testable import Assistant

@Suite("An email draft for the person to send")
@MainActor
struct EmailDraftTests {
    @Test("The mailto link carries recipients, subject and text, spaces as %20")
    func link() throws {
        let url = try #require(EmailDraftTool.url(to: "ravi@example.com, asha@example.com", subject: "Two-week update", body: "Team, could everyone share A+B?\nThanks"))
        let text = url.absoluteString
        #expect(text.hasPrefix("mailto:ravi@example.com,asha@example.com?"))
        #expect(text.contains("subject=Two-week%20update"))
        #expect(text.contains("A%2BB") && !text.contains("+"))
        #expect(text.contains("%0AThanks"))
        #expect(try #require(EmailDraftTool.url(to: nil, subject: "Hi", body: "")).absoluteString.hasPrefix("mailto:?subject=Hi"))
    }
}

@Suite("When an email is wanted")
@MainActor
struct WantsEmailTests {
    @Test("Any mention of an email, or a short send right after one")
    func wants() {
        #expect(AgentChatProvider.wantsEmail("draft an email for my team regarding the project update", offeredBefore: false))
        #expect(AgentChatProvider.wantsEmail("write a mail to Ravi saying the meeting moved", offeredBefore: false))
        #expect(AgentChatProvider.wantsEmail("yes now send this through", offeredBefore: true))
        #expect(AgentChatProvider.wantsEmail("no send it", offeredBefore: true))
        #expect(!AgentChatProvider.wantsEmail("yes now send this through", offeredBefore: false))
        #expect(!AgentChatProvider.wantsEmail("send the file to the printer and then tell me when it is done", offeredBefore: true))
        #expect(!AgentChatProvider.wantsEmail("what is the weather in Pune", offeredBefore: false))
    }
}
