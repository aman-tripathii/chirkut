import AppKit
import BrowserBridge
import Foundation
import Observation
import SwiftUI

/// Which browsers can reach Chirkut, and whether the extension is connected right now.
@MainActor
@Observable
final class BrowserSettings {
    private let link: BrowserLink
    private(set) var connected: String?
    private(set) var registered: Set<String> = []
    private(set) var problem: String?

    init(link: BrowserLink) {
        self.link = link
        refresh()
    }

    var browsers: [NativeHostManifest.Browser] { NativeHostManifest.browsers.filter(\.isInstalled) }

    func refresh() {
        connected = link.connectedBrowser
        registered = Set(NativeHostManifest.browsers.filter(NativeHostManifest.isInstalled(for:)).map(\.id))
    }

    /// Writes the host manifest for one browser: only from the Connect button.
    func connect(_ browser: NativeHostManifest.Browser) {
        guard let host = NativeHostManifest.hostPath() else {
            problem = "chirkut-browser-host is missing next to the app. Build it with swift build."
            return
        }
        do {
            try NativeHostManifest.install(for: browser, hostPath: host)
            problem = nil
        } catch {
            problem = "Could not connect \(browser.name): \(error.localizedDescription)"
        }
        refresh()
    }

    func disconnect(_ browser: NativeHostManifest.Browser) {
        NativeHostManifest.uninstall(for: browser)
        refresh()
    }
}

struct BrowserSection: View {
    let settings: BrowserSettings

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Text("With the Chirkut extension, the assistant can read the pages you open and click or type in them after you approve. A link you ask for by voice opens at once; buttons ask first. Password and card fields are never touched.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let browser = settings.connected {
                    Label("\(browser) is connected", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                } else {
                    Text("No browser connected yet. Connect your browser below, then load the extension (chirkut-chrome) in it.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                ForEach(settings.browsers) { browser in
                    HStack {
                        Text(browser.name)
                        Spacer()
                        if settings.registered.contains(browser.id) {
                            Text("Ready").foregroundStyle(.secondary)
                            Button("Disconnect") { settings.disconnect(browser) }
                                .accessibilityIdentifier("settings-browser-disconnect-\(browser.id)")
                        } else {
                            Button("Connect") { settings.connect(browser) }
                                .accessibilityIdentifier("settings-browser-connect-\(browser.id)")
                        }
                    }
                }
                if let problem = settings.problem {
                    Text(problem).font(.callout).foregroundStyle(.red)
                }
            }
            .padding(4)
        } label: {
            Text("Browser")
        }
        .onAppear { settings.refresh() }
    }
}
