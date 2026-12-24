import Foundation
import FoundationModels
import SonicModel

/// Something that answers questions about text. The app's is the language model that comes
/// with macOS; tests answer by themselves.
public protocol TextModel: Sendable {
    /// Why it cannot answer at all, written to be shown; nil when it can.
    func problem(language: Locale.Language) -> String?

    func answer(_ instructions: String, _ prompt: String, limit: Int) async throws -> String
}

/// The language model of macOS. It runs on this Mac, and what it is given stays here.
@available(macOS 26, iOS 26, *)
public struct AppleModel: TextModel {
    /// These guardrails let a transcript through whatever it is about, since nothing is made
    /// up but what is said put shorter. They hold for answers in plain text only: asked for
    /// a structure, the model refuses the news.
    private var model: SystemLanguageModel { SystemLanguageModel(guardrails: .permissiveContentTransformations) }

    public init() {}

    public func problem(language: Locale.Language) -> String? {
        switch model.availability {
        case .available: break
        case .unavailable(.deviceNotEligible): return "This Mac does not have Apple Intelligence."
        case .unavailable(.appleIntelligenceNotEnabled): return "Apple Intelligence is turned off in System Settings."
        case .unavailable: return "Apple Intelligence is still getting ready. Try again later."
        }
        let isKnown = model.supportedLanguages.contains { $0.languageCode == language.languageCode }
        return isKnown ? nil : "Apple Intelligence does not know this episode’s language."
    }

    public func answer(_ instructions: String, _ prompt: String, limit: Int) async throws -> String {
        // A session of its own for each question: nothing of one gets into the next.
        let session = LanguageModelSession(model: model, instructions: instructions)
        let options = GenerationOptions(samplingMode: .greedy, maximumResponseTokens: limit)
        return try await session.respond(to: prompt, options: options).content
    }
}
