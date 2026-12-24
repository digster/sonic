import Foundation
import SonicModel
import Synchronization

@testable import SonicDigest

/// Answers as a test tells it to, and remembers what it was asked.
final class ScriptedModel: TextModel {
    struct Refusal: Error {}

    private let asked = Mutex<[(instructions: String, prompt: String)]>([])
    private let trouble: String?
    private let reply: @Sendable (_ instructions: String, _ prompt: String) throws -> String

    init(
        problem: String? = nil,
        _ reply: @escaping @Sendable (_ instructions: String, _ prompt: String) throws -> String = { _, _ in "none" }
    ) {
        trouble = problem
        self.reply = reply
    }

    var questions: [(instructions: String, prompt: String)] { asked.withLock { $0 } }

    func problem(language: Locale.Language) -> String? { trouble }

    func answer(_ instructions: String, _ prompt: String, limit: Int) async throws -> String {
        asked.withLock { $0.append((instructions, prompt)) }
        return try reply(instructions, prompt)
    }
}

/// The kinds of question there are, by what the instructions begin with.
enum Question {
    case ads, judgement, notes, titles, summary

    init(_ instructions: String) {
        self =
            if instructions.hasPrefix("You find the advertisements") {
                .ads
            } else if instructions.hasPrefix("You check whether") {
                .judgement
            } else if instructions.hasPrefix("You take notes") {
                .notes
            } else if instructions.hasPrefix("You write the chapter titles") {
                .titles
            } else {
                .summary
            }
    }
}

/// Hears what a test says there is.
struct ScriptedSpeech: SpeechRecognition {
    var heard = Heard(lines: [], audioMs: 0)
    var failure: DigestProblem?
    /// Runs while it listens.
    var meanwhile: @Sendable (URL) async throws -> Void = { _ in }

    func listen(
        to file: URL, language: Locale.Language, onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> Heard {
        try await meanwhile(file)
        if let failure { throw failure }
        onProgress(1)
        return heard
    }
}

/// Lines said one after another, five seconds each, with `pauses` in seconds before some of them.
func said(_ texts: [String], pauses: [Int: Double] = [:], each seconds: Double = 5) -> [SpokenLine] {
    var at = 0.0
    return texts.enumerated().map { index, text in
        at += pauses[index] ?? 0
        defer { at += seconds }
        return SpokenLine(startMs: Int64(at * 1000), endMs: Int64((at + seconds) * 1000), text: text)
    }
}
