import AppKit
import Assistant
import Foundation
import NotchShell

/// Development: CHIRKUT_OVERLAY_DEMO=<png path> opens Suite Desk (CHIRKUT_SUITE_DESK) on its Mail tab, shows the action
/// overlay on Save Draft without acting, and captures the area around Suite Desk's window to the file, for review.
@MainActor
final class OverlayDemo {
    let overlay: AgentOverlay
    init(overlay: AgentOverlay) { self.overlay = overlay }

    func start(path: String) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            guard let desk = ProcessInfo.processInfo.environment["CHIRKUT_SUITE_DESK"] else { return }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.arguments = ["--tab", "Mail"]
            configuration.createsNewApplicationInstance = true
            guard let app = try? await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: desk), configuration: configuration) else { return }
            try? await Task.sleep(for: .seconds(2))
            guard let target = ActionStage.frame(ofLabel: "Save Draft", in: app.processIdentifier),
                  let window = ScreenFeed.frontWindow(of: app.processIdentifier)?.frame else { app.terminate(); return }
            overlay.show(target: target, label: "Click \u{201C}Save Draft\u{201D}", onStop: {})
            try? await Task.sleep(for: .milliseconds(800))
            let area = window.insetBy(dx: -40, dy: -40)
            let capture = Process()
            capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            capture.arguments = ["-x", "-R", "\(Int(area.minX)),\(Int(area.minY)),\(Int(area.width)),\(Int(area.height))", path]
            try? capture.run()
            capture.waitUntilExit()
            overlay.hide()
            try? await Task.sleep(for: .milliseconds(400))
            // Stop, pressed with a real click: the preview must answer "stopped" and the action not happen.
            var result = "Stop check: "
            if let show = ActionStage.show {
                let pressing = Task { @MainActor [overlay] in
                    try? await Task.sleep(for: .milliseconds(120))
                    if let stop = overlay.stopButton {
                        try? TaggedEventPoster().post(.click(CGPoint(x: stop.midX, y: stop.midY)), to: .session)
                    }
                }
                let goOn = await show(target, "Click \u{201C}Save Draft\u{201D}")
                _ = await pressing.value
                result += goOn ? "NOT stopped (the action would have gone on)" : "stopped, the action was cancelled"
            } else { result += "no overlay hooked in" }
            try? (result + "\n").write(toFile: path + ".txt", atomically: true, encoding: .utf8)
            app.terminate()
        }
    }
}
