import Foundation
import Testing
@testable import Assistant

@Suite("Clicking and mail by voice")
struct SpokenClickTests {
    @Test("The closest words win")
    func best() {
        let labels = ["Sign in with Google", "Sign in", "Help", "Please sign in here", "SIGN IN", "Pull requests 3", "README.md"]
        #expect(SpokenClick.best("sign in", labels) == [1])
        #expect(SpokenClick.best("pull requests", labels) == [5] && SpokenClick.best("read me md", labels) == [6])
        #expect(SpokenClick.best("help me", labels).isEmpty && SpokenClick.best("", labels).isEmpty)
    }

    @Test("Only plain links and tabs are pressed without asking")
    func asks() {
        #expect(!SpokenClick.needsAsking(role: "link", label: "Pull requests") && !SpokenClick.needsAsking(role: "AXLink", label: "Documentation"))
        for label in ["Delete account", "Log out", "Buy now", "Unsubscribe", "Send money"] { #expect(SpokenClick.needsAsking(role: "link", label: label)) }
        #expect(SpokenClick.needsAsking(role: "button", label: "OK") && SpokenClick.needsAsking(role: "AXButton", label: "Next") && SpokenClick.needsAsking(role: "checkbox", label: "Dark mode"))
    }

    @Test("Unread mail from Mail and Gmail")
    func mail() throws {
        let mail = UnreadMail.parseAppleMail("5\nAsha Rao <asha@example.com>\tLunch?\nBank\tStatement\nX <x@y.z>\tHi\n")
        #expect(mail?.letters.first == .init(from: "Asha Rao", subject: "Lunch?") && mail?.words.hasSuffix("and 2 more.") == true)
        #expect(UnreadMail.parseAppleMail("0\n")?.words == "No unread email in Mail." && UnreadMail.parseAppleMail("error") == nil)
        let gmail = try UnreadMail.parseGmail(Data(#"{"count":12,"letters":[{"from":"GitHub","subject":"Run failed"}]}"#.utf8))
        #expect(gmail.count == 12 && gmail.words.contains("• GitHub: Run failed"))
    }
}
