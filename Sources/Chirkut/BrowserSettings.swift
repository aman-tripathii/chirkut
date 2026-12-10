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

