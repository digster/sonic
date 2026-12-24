import Foundation
import NaturalLanguage
import SonicLibrary
import SonicModel

/// A sentence or so, and when it is said. Everything here is found and told by lines.
public struct SpokenLine: Sendable, Equatable {
    public let startMs: Int64
    public let endMs: Int64
    public let text: String
    /// Its words, for counting and comparing.
    let words: [String]

    public init(startMs: Int64, endMs: Int64, text: String) {
        self.startMs = startMs
        self.endMs = endMs
        self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        words = Self.words(self.text)
    }

    /// By the language's own rules: not every one puts spaces between words.
    private static func words(_ text: String) -> [String] {
        let folded = SearchTerms.fold(text)
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = folded
        return tokenizer.tokens(for: folded.startIndex..<folded.endIndex).map { String(folded[$0]) }
    }
}

extension [SpokenLine] {
    /// These lines as the model gets them, each with its number, from 1.
    func numbered(_ range: Range<Int>) -> String {
        range.map { "\($0 + 1). \(self[$0].text)" }.joined(separator: "\n")
    }

    /// The transcript, for reading.
    var paragraphs: [TranscriptParagraph] {
        TranscriptReader.joined(
            filter { !$0.text.isEmpty }.map { TranscriptParagraph(startMs: $0.startMs, speaker: nil, text: $0.text) })
    }

    /// `lines` and what is around them, some `words` on each side.
    func around(_ lines: ClosedRange<Int>, words wanted: Int) -> Range<Int> {
        var (from, words) = (lines.lowerBound, 0)
        while from > 0, words < wanted {
            from -= 1
            words += self[from].words.count
        }
        var to = lines.upperBound + 1
        words = 0
        while to < count, words < wanted {
            words += self[to].words.count
            to += 1
        }
        return from..<to
    }
}

/// What is known of an episode before anybody listens to it. The model is told, so that it
/// knows an episode about a company from one that the company pays for.
public struct EpisodeAbout: Sendable, Equatable {
    public var title: String?
    public var show: String?
    /// Plain text; only its beginning is used.
    public var notes: String?
    /// The feed's language, such as `en-gb`.
    public var language: String?

    public init(title: String? = nil, show: String? = nil, notes: String? = nil, language: String? = nil) {
        self.title = title
        self.show = show
        self.notes = notes
        self.language = language
    }

    var text: String {
        let beginning = notes?.split(whereSeparator: \.isWhitespace).prefix(90).joined(separator: " ")
        return [("Show", show), ("Episode", title), ("About", beginning)]
            .compactMap { name, value in value.flatMap { $0.isEmpty ? nil : "\(name): \($0)" } }
            .joined(separator: "\n")
    }
}
