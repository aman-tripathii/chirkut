import Foundation
import FoundationModels
import Testing
@testable import Assistant

/// macOS 27 throws LanguageModelError, macOS 26 GenerationError; both must reach the same handling
/// (on 27.3 an overflow came through as raw text, 2026-12-11).
@Suite("Apple model failures")
struct AppleFailureTests {
    @Test("Both error types map to too long, declined or busy")
    func mapping() {
        let context = LanguageModelSession.GenerationError.Context(debugDescription: "x")
        #expect(AppleIntelligenceProvider.failure(LanguageModelSession.GenerationError.exceededContextWindowSize(context)) == .tooLong)
        #expect(AppleIntelligenceProvider.failure(LanguageModelSession.GenerationError.guardrailViolation(context)) == .declined)
        #expect(AppleIntelligenceProvider.failure(LanguageModelSession.GenerationError.rateLimited(context)) == .busy)
        #expect(AppleIntelligenceProvider.failure(URLError(.timedOut)) == nil)
        #expect(AppleIntelligenceProvider.failure(LanguageModelSession.GenerationError.unsupportedLanguageOrLocale(context)) == .language)
        if #available(macOS 27, *) {
            let tooLong = LanguageModelError.contextSizeExceeded(.init(contextSize: 8192, tokenCount: 33086, debugDescription: "x"))
            #expect(AppleIntelligenceProvider.failure(tooLong) == .tooLong)
            #expect(AppleIntelligenceProvider.failure(LanguageModelError.guardrailViolation(.init(debugDescription: "x"))) == .declined)
        }
    }
}
