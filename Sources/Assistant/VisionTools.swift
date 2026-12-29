import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The model's eyes (Phase 6, local): a picture of an app's window for a model that can see (Gemma 4 E4B with its
/// vision file, or a cloud model the user let see windows), for what Accessibility cannot list: drawings, canvases,
/// pictures, apps that give no text. And a click at a point the model picks in that picture. A picture goes to a cloud
/// model only under VisionPrivacy's rules: the user's consent, never an app on the never list, and a note in the
/// notch each time.
@MainActor
final class VisionStore {
    /// The window the last picture showed (global top-left points), to turn a point in it into a place on screen.
    var window: CGRect?
    /// That window's id: it may have moved by the time of the click (Suite Desk was still settling when Gemma looked).
    var windowID: CGWindowID?
    var pid: pid_t?
    var appName = ""
}

@MainActor
final class LookTool: AgentTool, ShowsPicture {
    let spec = ToolSpec(name: "look_at_window",
                        description: "Shows you a picture of an app's window. Use it for what ui_snapshot cannot list: drawings, canvases, pictures, colours, or apps that give no text. Then click_at clicks a spot you see in it.",
                        parameters: [ToolParameter("app", .string, "An open app's name; leave out for the app the user is in", required: false)])
    let store: VisionStore
    private var picture: Data?
    /// The long side of the picture sent, in pixels.
    static let longSide: CGFloat = 896

    init(store: VisionStore) { self.store = store }

    func takePicture() -> Data? { defer { picture = nil }; return picture }

    func run(_ arguments: [String: Any]) async throws -> String {
        let access = ScreenAccess.check()
        guard access == .allowed || access == .refused else { throw ToolFailure(ScreenAccess.problem(access) ?? "Chirkut cannot see the screen.") }
        let app = try TargetApp.named(arguments["app"] as? String)
        // With only chosen apps allowed, a picture follows the same list as ui_snapshot. Without the permission at all,
        // looking still works: that needs Screen Recording only.
        if AccessibilityAccess.isGranted { try AccessibilityAccess.require(app) }
        let destination = VisionPrivacy.destination
        if let refusal = VisionPrivacy.refusal(bundleID: app.bundleIdentifier, appName: app.localizedName ?? "that app", destination: destination,
                                               consent: VisionPrivacy.cloudConsent, never: VisionPrivacy.neverCapture) {
            throw ToolFailure(refusal)
        }
        guard let window = ScreenFeed.frontWindow(of: app.processIdentifier) else { throw ToolFailure("\(app.localizedName ?? "That app") has no window open.") }
        let capture = try await ScreenFeed.capture(window: window.id, frame: window.frame)
        guard let jpeg = Self.jpeg(capture.image, longSide: Self.longSide) else { throw ToolFailure("Could not make the picture.") }
        if let destination { VisionPrivacy.onSend?(app.localizedName ?? "a window", destination) }
        picture = jpeg
        store.window = capture.frame
        store.windowID = window.id
        store.pid = app.processIdentifier
        store.appName = app.localizedName ?? "the app"
        return "Here is a picture of \(store.appName)'s window (it follows). To click something in it, call click_at with its box_2d: [ymin, xmin, ymax, xmax], each from 0 to 1000. If what you need is not in the picture, it may be on another tab or page: open that first, then look again." + Self.openTab(pid: app.processIdentifier)
    }

    /// Smaller, as JPEG: what the model needs to see, at a fraction of the tokens.
    static func jpeg(_ image: CGImage, longSide: CGFloat) -> Data? {
        let scale = min(1, longSide / CGFloat(max(image.width, image.height)))
        let width = Int(CGFloat(image.width) * scale), height = Int(CGFloat(image.height) * scale)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let small = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, small, [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// Which tab is open, from Accessibility: a picture does not say it clearly (Gemma looked at the Mail tab, took it
    /// for the Canvas tab and gave up, 2026-12-16). One line only: with the window's whole listing beside the picture,
    /// Gemma clicked the blue circle when asked for the red one, 8 times in 8.
    static func openTab(pid: pid_t) -> String {
        guard AccessibilityAccess.isGranted, let window = AX.window(of: pid) else { return "" }
        let walk = UIWalk(window: window)
        let entries = UIMatching.entries(walk.identities, values: walk.values, enabled: walk.enabled)
        let tabs = entries.filter { $0.kind == "tab" && !$0.identity.label.isEmpty }
        let open = tabs.filter { $0.value == "on" }.map(\.identity.label)
        guard !open.isEmpty else { return "" }
        let others = tabs.filter { $0.value != "on" }.map(\.identity.label)
        // Told only which tab was open, Gemma said "you are on the Mail tab, not Canvas" and stopped, 5 times in 5.
        return " The open tab: " + open.joined(separator: ", ") + "."
            + (others.isEmpty ? "" : " Other tabs: " + others.joined(separator: ", ") + ". To open one, click_at its name in the tab bar, then look again.")
    }

    /// A box in the picture, "[ymin, xmin, ymax, xmax]" from 0 to 1000 (how Gemma names what it sees, steadier than a
    /// point it picks: 17 to 28 thousandths off the red circle's centre against 2 to 51 for a point), as its centre.
    static func centre(ofBox text: String) -> (x: Double, y: Double)? {
        let numbers = text.replacingOccurrences(of: "box_2d", with: "")
            .split { !"0123456789.-".contains($0) }.compactMap { Double($0) }
        guard numbers.count == 4 else { return nil }
        return ((numbers[1] + numbers[3]) / 2, (numbers[0] + numbers[2]) / 2)
    }

    /// A point in the picture (0 to 1000 each way) as a place on screen in the window it showed.
    static func place(x: Double, y: Double, in window: CGRect) -> CGPoint {
        CGPoint(x: window.minX + window.width * min(max(x, 0), 1000) / 1000, y: window.minY + window.height * min(max(y, 0), 1000) / 1000)
    }
}

@MainActor
final class ClickAtTool: AgentTool {
    let spec = ToolSpec(name: "click_at",
                        description: "Clicks the middle of something in the last picture from look_at_window, with a real pointer click.",
                        parameters: [ToolParameter("box_2d", .string, "Its box in the picture: [ymin, xmin, ymax, xmax], each from 0 to 1000"),
                                     ToolParameter("what", .string, "What is there, like the red circle", required: false)],
                        effect: .action)
    let store: VisionStore
    let poster: InputPoster
    init(store: VisionStore, poster: InputPoster = ArbitratedPoster()) { self.store = store; self.poster = poster }

    func precheck(_ arguments: [String: Any]) -> String? {
        if store.window == nil { return "Take a look_at_window first: click_at clicks a spot in its picture." }
        return LookTool.centre(ofBox: arguments["box_2d"] as? String ?? "") == nil ? "box_2d needs four numbers: [ymin, xmin, ymax, xmax], each from 0 to 1000." : nil
    }

    func summary(_ arguments: [String: Any]) -> String {
        "Click " + ((arguments["what"] as? String).map { "\u{201C}\($0)\u{201D}" } ?? "a spot") + " in \(store.appName)"
    }

    func run(_ arguments: [String: Any]) async throws -> String {
        guard let seen = store.window, let pid = store.pid else { throw ToolFailure("Take a look_at_window first.") }
        guard let app = NSRunningApplication(processIdentifier: pid) else { throw ToolFailure("\(store.appName) is not open any more.") }
        try AccessibilityAccess.require(app)
        let window = store.windowID.flatMap(ScreenFeed.frame(of:)) ?? seen
        guard let (x, y) = LookTool.centre(ofBox: arguments["box_2d"] as? String ?? "") else { throw ToolFailure("box_2d needs four numbers: [ymin, xmin, ymax, xmax].") }
        var point = LookTool.place(x: x, y: y, in: window)
        var how = "at \(Int(x)), \(Int(y)) in the picture"
        // A named control ("Canvas tab") is clicked where Accessibility says it is: Gemma's boxes for small text
        // landed anywhere along the tab bar (x from 15 to 950 for a tab at 424 to 531, 2026-12-16).
        if let what = arguments["what"] as? String, AccessibilityAccess.isGranted, let axWindow = AX.window(of: pid) {
            let walk = UIWalk(window: axWindow, frames: true)
            let entries = UIMatching.entries(walk.identities, values: walk.values, enabled: walk.enabled, frames: walk.frames)
            if let entry = Self.named(what, in: entries), let frame = entry.frame, window.insetBy(dx: -2, dy: -2).contains(CGPoint(x: frame.midX, y: frame.midY)) {
                point = CGPoint(x: frame.midX, y: frame.midY)
                how = "on the \(entry.kind) \u{201C}\(entry.identity.label)\u{201D}, found by its name"
            }
        }
        let label = (arguments["what"] as? String).map { "Click \u{201C}\($0.prefix(30))\u{201D}" } ?? "Click here"
        try await ActionStage.preview(CGRect(x: point.x - 14, y: point.y - 14, width: 28, height: 28), label)
        let clicked = try await Pointer.click(CGRect(x: point.x - 1, y: point.y - 1, width: 2, height: 2), pid: pid, expected: nil, poster: poster)
        store.window = nil   // the window may have changed: look again before the next click
        ActionStage.done(nil)
        return "Clicked \(how) (\(Int(clicked.x)), \(Int(clicked.y)) on screen). Look again to see the result."
    }

    /// The one enabled control called `what` ("Canvas tab", "the \u{201C}Save\u{201D} button"), or nil when none or several are.
    static func named(_ what: String, in entries: [UIEntry]) -> UIEntry? {
        var name = what.lowercased().filter { !"\"'\u{201C}\u{201D}\u{2018}\u{2019}".contains($0) }.trimmingCharacters(in: .whitespaces)
        if name.hasPrefix("the ") { name.removeFirst(4) }
        for kind in Set(entries.map(\.kind)).union(["tab", "button", "link", "checkbox"]) where name.hasSuffix(" " + kind) {
            name.removeLast(kind.count + 1)
        }
        name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        let matches = entries.filter { $0.enabled && $0.frame != nil && $0.identity.label.lowercased() == name }
        return matches.count == 1 ? matches[0] : nil
    }
}
