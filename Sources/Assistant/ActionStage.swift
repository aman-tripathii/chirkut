import CoreGraphics
import Foundation

/// The moment before Chirkut acts in an app: where it is about to act is shown on screen (the app draws it, Phase 3),
/// and the person can stop it there. The tools call `preview`; without an app hooked in (tests, the CLI) it passes.
@MainActor
public enum ActionStage {
    /// Shows the target and its label, waits a moment, and returns false when the person pressed Stop.
    public static var show: ((_ target: CGRect, _ label: String) async -> Bool)?
    /// After the action: true when the window changed, false when nothing did, nil when that was not checked.
    public static var finished: ((_ worked: Bool?) -> Void)?

    static func done(_ worked: Bool?) { finished?(worked) }

    /// Passes when nothing is hooked in or there is no place to show.
    static func preview(_ target: CGRect?, _ label: String) async throws {
        guard let show, let target, target.width >= 2, target.height >= 2 else { return }
        guard await show(target, label) else { throw ToolFailure("The user pressed Stop, so Chirkut did not do it. Say so and ask what to do instead.") }
    }
}

extension ActionStage {
    /// Development: where the element with this label is in the app's window (global top-left points).
    public static func frame(ofLabel label: String, in pid: pid_t) -> CGRect? { Pointer.labelled(label, in: pid)?.1 }
}
