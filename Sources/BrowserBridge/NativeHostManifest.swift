import Foundation

/// The file that tells a Chromium browser where Chirkut's native messaging host is and which
/// extension may start it. Written per browser, only when the user presses Connect.
public enum NativeHostManifest {
    public static let name = "app.chirkut.browser"

    /// The extension's fixed ID, derived from the public key in its manifest.json `key`.
    public static let extensionID = "kaaojnnanifdniijiigilebgbamlfacg"

    public struct Browser: Sendable, Identifiable, Equatable {
        public let id: String
        public let name: String
        public let app: String
        /// The browser's support folder, relative to ~/Library/Application Support.
        let folder: String

        public var isInstalled: Bool {
            FileManager.default.fileExists(atPath: "/Applications/\(app).app")
        }

        public func manifestURL(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
            home.appendingPathComponent("Library/Application Support/\(folder)/NativeMessagingHosts/\(NativeHostManifest.name).json")
        }
    }

    public static let browsers: [Browser] = [
        Browser(id: "chrome", name: "Chrome", app: "Google Chrome", folder: "Google/Chrome"),
        Browser(id: "brave", name: "Brave", app: "Brave Browser", folder: "BraveSoftware/Brave-Browser"),
        Browser(id: "edge", name: "Edge", app: "Microsoft Edge", folder: "Microsoft Edge"),
        Browser(id: "arc", name: "Arc", app: "Arc", folder: "Arc/User Data"),
    ]

    public static func json(hostPath: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "name": name,
            "description": "Chirkut: lets the Chirkut assistant see and use web pages you open",
            "path": hostPath,
            "type": "stdio",
            "allowed_origins": ["chrome-extension://\(extensionID)/"],
        ], options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    /// The host binary, which sits next to the app's executable.
    public static func hostPath(nextTo executable: URL? = Bundle.main.executableURL) -> String? {
        guard let path = executable?.deletingLastPathComponent().appendingPathComponent("chirkut-browser-host").path,
              FileManager.default.isExecutableFile(atPath: path) else { return nil }
        return path
    }

    public static func install(for browser: Browser, hostPath: String) throws {
        let url = browser.manifestURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try json(hostPath: hostPath).write(to: url, options: .atomic)
    }

    public static func uninstall(for browser: Browser) {
        try? FileManager.default.removeItem(at: browser.manifestURL())
    }

    public static func isInstalled(for browser: Browser) -> Bool {
        FileManager.default.fileExists(atPath: browser.manifestURL().path)
    }
}
