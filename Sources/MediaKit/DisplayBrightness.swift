import CoreGraphics
import Foundation

/// How bright the Mac's own display is. macOS has no public call for it, so this asks the private
/// DisplayServices framework, found at run time. When the framework or the call is missing, or no
/// display has a brightness of its own (a Mac mini with an ordinary monitor), the answer is nil and
/// nothing is shown (CLAUDE.md rule 8). It only reads; it never sets the brightness.
public enum DisplayBrightness {
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Can = @convention(c) (CGDirectDisplayID) -> Bool

    private static let calls: (get: Get, can: Can)? = {
        guard let library = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY),
              let get = dlsym(library, "DisplayServicesGetBrightness"),
              let can = dlsym(library, "DisplayServicesCanChangeBrightness") else { return nil }
        return (unsafeBitCast(get, to: Get.self), unsafeBitCast(can, to: Can.self))
    }()

    /// 0...1 for the built-in display, or else the first display whose brightness macOS can change.
    public static func read() -> Double? {
        guard let calls else { return nil }
        var count: UInt32 = 0
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success else { return nil }
        let displays = ids.prefix(Int(count)).filter { calls.can($0) }
        guard let id = displays.first(where: { CGDisplayIsBuiltin($0) != 0 }) ?? displays.first else { return nil }
        var level: Float = 0
        guard calls.get(id, &level) == 0, level.isFinite else { return nil }
        return Double(min(max(level, 0), 1))
    }
}
