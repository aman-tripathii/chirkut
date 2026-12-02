import Foundation
import FoundationModels

/// Apple's on-device model (macOS 26 Foundation Models): no download, no key, nothing leaves
/// the Mac. Needs an eligible Mac with Apple Intelligence turned on.
///
/// API checked against the SDK's FoundationModels.swiftinterface (macOS 27.2 SDK): the session
/// keeps the transcript, and `streamResponse(to:)` yields cumulative snapshots.
@MainActor
public final class AppleIntelligenceProvider: ChatProvider {
    public let id = "apple-intelligence"
    public let displayName = "Apple Intelligence"
    public let isOnDevice = true

    private var session: LanguageModelSession

    public init() {
        session = LanguageModelSession(instructions: AssistantInstructions.base)
    }

    public func status() -> ProviderStatus {
        switch SystemLanguageModel.default.availability {
        case .available:
            return .ready
        case .unavailable(.deviceNotEligible):
            return .unavailable("This Mac cannot run Apple's on-device model.")
        case .unavailable(.appleIntelligenceNotEnabled):
            return .unavailable("Turn on Apple Intelligence in System Settings to use it.")
        case .unavailable(.modelNotReady):
            return .unavailable("Apple's model is still downloading. Try again in a few minutes.")
        case .unavailable:
            return .unavailable("Apple's on-device model is unavailable right now.")
        }
    }

    public func reply(to prompt: String) -> AsyncThrowingStream<String, Error> {
        let stream = session.streamResponse(to: prompt)
        return AsyncThrowingStream { continuation in
            let task = Task { @MainActor in
                do {
                    for try await snapshot in stream {
                        continuation.yield(snapshot.content)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func reset() {
        session = LanguageModelSession(instructions: AssistantInstructions.base)
    }
}
