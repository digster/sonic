import Foundation

/// What was typed to search the library: words that must all be found in an
/// item, whatever their order, case or accents. The rule and its cases are
/// shared with the phone (fixtures/library-search).
public struct SearchTerms: Sendable, Equatable {
    /// Folded words. Folding leaves no marks to compose, so comparing scalars
    /// is comparing what is written.
    private let words: [String]

    public init(_ query: String) {
        words = Self.words(query)
    }

    /// How `text` reads once folded: equal for two names that differ in case,
    /// accents or dashes alone.
    static func reading(_ text: String) -> String {
        words(text).joined(separator: " ")
    }

    private static func words(_ text: String) -> [String] {
        fold(text).unicodeScalars
            .split { $0.properties.isWhitespace }
            .map { String(String.UnicodeScalarView($0)) }
    }

    /// Nothing to search for: everything matches.
    public var isEmpty: Bool { words.isEmpty }

    /// Whether every word is somewhere in one of `fields` (nil for one that is missing).
    public func matches(_ fields: String?...) -> Bool {
        guard !words.isEmpty else { return true }
        let folded = fields.compactMap { $0.map(Self.fold) }
        return words.allSatisfy { word in
            // Literal: by scalar, not by Swift's canonical equivalence.
            folded.contains { $0.range(of: word, options: .literal) != nil }
        }
    }

    /// Text as it is compared: without marks, case and apostrophes, dashes as spaces.
    private static func fold(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in text.decomposedStringWithCanonicalMapping.unicodeScalars {
            switch scalar.value {
            case 0x27, 0x60, 0x2018, 0x2019, 0x02BC: continue
            case 0x2D, 0x2010...0x2015, 0x2212: out.append(" ")
            default:
                if scalar.properties.generalCategory != .nonspacingMark { out.append(scalar) }
            }
        }
        // Lowered as a whole, a capital sigma at a word's end becomes the final form.
        return String(out).lowercased().replacingOccurrences(of: "ς", with: "σ")
    }
}
