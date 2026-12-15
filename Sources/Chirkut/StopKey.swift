import AppKit
import Assistant
import Carbon.HIToolbox

/// Escape twice, anywhere: stops Chirkut's answer, its acting and its speech. Watches only (every Escape still
/// reaches the app in front). Global and local monitors, so it works with Chirkut's own window in front too.
@MainActor
final class StopKey {
    private var monitors: [Any] = []
    private var detector = DoubleTapDetector()
    var onStop: (() -> Void)?

    func start() {
        guard monitors.isEmpty else { return }
        let handle: (NSEvent) -> Void = { [weak self] event in self?.handle(event) }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown], handler: handle) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.keyDown], handler: { handle($0); return $0 }) { monitors.append(local) }
    }

    private func handle(_ event: NSEvent) {
        guard event.keyCode == UInt16(kVK_Escape), !event.isARepeat else { detector.other(); return }
        if detector.press(at: event.timestamp) { onStop?() }
    }
}
