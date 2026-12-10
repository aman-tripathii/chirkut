import AVFoundation
import Foundation
import Synchronization

/// How loud Chirkut's own voice is right now, read from what is actually being played, so the
/// character's mouth moves with the sound and stops with it (2026-12-09: it kept talking after the
/// voice had ended, because it followed a timer guessed from the length of the text).
public enum VoiceMeter {
    private static let state = Mutex<(level: Float, at: Double)>((0, 0))

    /// 0 to about 0.3; 0 when nothing has played for a moment.
    public static var level: Float {
        let now = state.withLock { $0 }
        return ProcessInfo.processInfo.systemUptime - now.at > 0.15 ? 0 : now.level
    }

    /// Measures what `node` plays. Built off the main actor: the engine calls it on its own thread.
    nonisolated static func watch(_ node: AVAudioNode) {
        node.removeTap(onBus: 0)
        node.installTap(onBus: 0, bufferSize: 1024, format: nil, block: tap())
    }

    nonisolated private static func tap() -> AVAudioNodeTapBlock { { buffer, _ in
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += samples[i] * samples[i] }
        let rms = (sum / Float(buffer.frameLength)).squareRoot()
        state.withLock { $0 = (rms, ProcessInfo.processInfo.systemUptime) }
    } }
}
