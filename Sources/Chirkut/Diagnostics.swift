import AgentBridge
import AppKit
import AVFoundation
import Assistant
import NotchShell
import Speech
import SwiftUI

/// The text behind Settings › About › Copy report: what is needed to understand a tester's
/// problem, and nothing personal. No names, paths, projects, songs, messages or keys; displays are
/// listed by size, not by name. It only goes to the clipboard.
struct DiagnosticsReport {
    struct Screen {
        let size: CGSize, scale: CGFloat, menuBar: CGFloat, notch: CGSize?
    }

    var version = "", system = "", mac = ""
    var memoryGB = 0
    var screens: [Screen] = []
    var island = ""
    var engine = ""
    var models: [String] = []
    var agents: [String] = []
    var permissions: [String] = []
    var appearance = ""

    var text: String {
        func number(_ value: CGFloat) -> String { String(format: "%g", Double(value)) }
        let displays = screens.enumerated().map { index, screen in
            "Display \(index + 1): \(number(screen.size.width)) x \(number(screen.size.height)) @\(number(screen.scale))x, menu bar \(number(screen.menuBar)), "
                + (screen.notch.map { "notch \(number($0.width)) x \(number($0.height))" } ?? "no notch")
        }
        return (["Chirkut \(version)", "macOS \(system), \(mac), \(memoryGB) GB"] + displays + [
            "Island: \(island)",
            "Model engine: \(engine)",
            "Models: \(models.isEmpty ? "none" : models.joined(separator: ", "))",
        ] + agents + permissions + ["Appearance: \(appearance)"]).joined(separator: "\n")
    }

    @MainActor
    static func collect(_ app: AppDelegate) async -> DiagnosticsReport {
        var report = DiagnosticsReport()
        let info = Bundle.main.infoDictionary ?? [:]
        report.version = "\(info["CFBundleShortVersionString"] as? String ?? "development") (\(info["CFBundleVersion"] as? String ?? "-"))"
        let os = ProcessInfo.processInfo.operatingSystemVersion
        report.system = "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        report.mac = model()
        report.memoryGB = Int(ProcessInfo.processInfo.physicalMemory >> 30)
        report.screens = NSScreen.screens.map { screen in
            Screen(size: screen.frame.size, scale: screen.backingScaleFactor, menuBar: screen.frame.maxY - screen.visibleFrame.maxY,
                   notch: screen.hasHardwareNotch ? screen.notchGeometry.restingFrame.size : nil)
        }
        report.island = "\(app.notch.state.floating ? "floating" : "on the notch"), put back \(app.notch.timesPutBack) times since launch, \(app.notch.holdsStill ? "still while desktops slide" : "rides on the desktops")"
        report.models = app.providers.installedModels.map(\.name)
        report.agents = [app.claudeCode, app.codex, app.kiro, app.cursor, app.copilot].map(\.statusText)
        let hey = app.heyChirkut, mic = AVCaptureDevice.authorizationStatus(for: .audio)
        let micText = switch mic { case .authorized: "allowed"; case .denied: "denied"; case .restricted: "restricted"; default: "not asked" }
        let listening = !hey.isEnabled ? "off" : hey.isAsleep ? "asleep (idle)" : hey.needsModel ? "waiting for the speech model download"
            : !hey.mayStartMicrophone ? "waiting for setup" : hey.problem ?? "on"
        report.permissions = ["Use other apps: \(AccessibilityAccess.level == .allApps ? "allowed" : AccessibilityAccess.level == .someApps ? "some apps" : "off")", "Microphone: \(micText)",
                              "Screen Recording: \(ScreenAccess.check())",
                              "Echo cancelling: \(DuplexAudio.whyNotPossible.map { "not possible, \($0)" } ?? "possible")",
                              "Listening: \(listening)", "Speech language: \(VoiceInput.preferredLocale.identifier)",
                              "Speech models installed: \(await DictationTranscriber.installedLocales.map(\.identifier).sorted().joined(separator: ", "))",
                              "Speech model download: \(hey.downloadProblem ?? (hey.standIn.map { "\($0.using) standing in for \($0.for)" } ?? "-"))",
                              "Talk key: \(TalkKey.choice.rawValue)", "Voice: \(app.voiceSettings.voiceID.isEmpty ? "system" : app.voiceSettings.voiceID)",
                              "Beat meter: \(app.beatMeter.status)", "Message banners: \(app.bannerMirror.filter.title)"]
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        report.appearance = (try? encoder.encode(app.appearance.value)).map { String(decoding: $0, as: UTF8.self) } ?? "-"
        report.engine = await LlamaServer.check()
        return report
    }

    /// "Mac16,1": the model, not the serial number.
    private static func model() -> String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var value = [UInt8](repeating: 0, count: size)
        guard size > 0, sysctlbyname("hw.model", &value, &size, nil, 0) == 0 else { return "Mac" }
        return String(decoding: value.prefix { $0 != 0 }, as: UTF8.self)
    }
}

/// Holds the button's progress (the views keep no state of their own).
@MainActor
@Observable
final class DiagnosticsCopier {
    private(set) var label = "Copy report"
    private(set) var copied: String?

    /// Development (CHIRKUT_OPEN_TAB=window-about): shows the report without touching the clipboard.
    func preview(_ app: AppDelegate) { Task { copied = await DiagnosticsReport.collect(app).text } }

    func copy(_ app: AppDelegate) {
        guard label != "Checking…" else { return }
        label = "Checking…"
        Task {
            let text = await DiagnosticsReport.collect(app).text
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = text
            label = "Copied"
            try? await Task.sleep(for: .seconds(3))
            label = "Copy report"
        }
    }
}

