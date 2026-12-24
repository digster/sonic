import Foundation
import SonicModel

/// Hears nothing and says so: for tests and previews of the app, which must neither load
/// models nor listen to anything.
public struct NoSpeech: SpeechRecognition {
    public init() {}

    public func listen(
        to file: URL, language: Locale.Language, onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> Heard {
        throw DigestProblem("Sonic does not listen while it is tested.")
    }
}

/// Knows nothing.
public struct NoModel: TextModel {
    public init() {}

    public func problem(language: Locale.Language) -> String? { "There is no model while Sonic is tested." }

    public func answer(_ instructions: String, _ prompt: String, limit: Int) async throws -> String { "" }
}
