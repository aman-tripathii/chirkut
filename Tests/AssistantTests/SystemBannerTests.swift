import Testing
@testable import Assistant

@Suite("System banners")
struct SystemBannerTests {
    @Test("Builds a banner from the macOS 27 layout")
    func make() throws {
        let fields: [String: String] = ["title": "Riya", "subtitle": "Family", "body": "Dinner at 8?"]
        let banner = try #require(SystemBanner.make(id: "62F7", description: "WhatsApp, Riya, Family, Dinner at 8?",
                                                    fields: fields, actions: ["AXPress", "Show Details", "Close"]))
        #expect(banner.app == "WhatsApp")
        #expect(banner.title == "Riya")
        #expect(banner.subtitle == "Family")
        #expect(banner.body == "Dinner at 8?")
        #expect(banner.replyAction == nil)
    }

    @Test("No id or no text is no banner")
    func empty() {
        let fields: [String: String] = ["title": "A"]
        let blank: [String: String] = [:]
        #expect(SystemBanner.make(id: nil, description: "X, A", fields: fields, actions: []) == nil)
        #expect(SystemBanner.make(id: "1", description: "X", fields: blank, actions: []) == nil)
    }

    @Test("Custom action records give their names")
    func actionNames() {
        #expect(SystemBanner.actionName("AXPress") == "AXPress")
        #expect(SystemBanner.actionName("Name:Show Details\nTarget:0x0\nSelector:(null)") == "Show Details")
        let banner = SystemBanner(id: "1", app: "Messages", title: "A", subtitle: "", body: "b", actions: ["AXPress", "Reply", "Close"])
        #expect(banner.replyAction == "Reply")
    }

    @Test("The filter: off shows nothing, messaging apps only, never Chirkut's own")
    func filter() {
        let whatsapp = SystemBanner(id: "1", app: "WhatsApp", title: "A", subtitle: "", body: "b", actions: [])
        let mail = SystemBanner(id: "2", app: "Mail", title: "A", subtitle: "", body: "b", actions: [])
        let own = SystemBanner(id: "3", app: "Chirkut", title: "A", subtitle: "", body: "b", actions: [])
        #expect(!BannerFilter.off.allows(whatsapp))
        #expect(BannerFilter.messages.allows(whatsapp))
        #expect(!BannerFilter.messages.allows(mail))
        #expect(BannerFilter.all.allows(mail))
        #expect(!BannerFilter.all.allows(own))
    }
}
