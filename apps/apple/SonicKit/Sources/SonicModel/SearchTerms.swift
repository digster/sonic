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
    package static func reading(_ text: String) -> String {
        words(text).joined(separator: " ")
    }

    private static func words(_ text: String) -> [String] {
        fold(text).unicodeScalars
            .split { $0.properties.isWhitespace }
            .map { String(String.UnicodeScalarView($0)) }
    }

    /// Nothing to search for: everything matches.
    public var isEmpty: Bool { words.isEmpty }

    /// How many characters the words come to.
    var length: Int { words.reduce(0) { $0 + $1.unicodeScalars.count } }

    /// Whether every word is somewhere in one of `fields` (nil for one that is missing).
    public func matches(_ fields: String?...) -> Bool {
        words.isEmpty || matches(fields.map { SearchText($0) })
    }

    /// The same, for text that is searched again and again.
    public func matches(_ fields: [SearchText]) -> Bool {
        words.allSatisfy { word in fields.contains { $0.contains(word) } }
    }

    /// Whether any word at all is in `field`.
    func touches(_ field: SearchText) -> Bool { words.contains(where: field.contains) }

    /// Text as it is compared: without marks, case and apostrophes, dashes as spaces.
    package static func fold(_ text: String) -> String {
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

/// Text to be searched, folded once. Folding takes far longer than looking for a
/// word, so what is searched with every keystroke is kept this way. Several fields
/// are kept on lines of their own: words hold no white space, so none is found
/// across two of them.
public struct SearchText: Sendable, Equatable {
    private let folded: String

    public init(_ fields: String?...) {
        // Native UTF-8, which `contains` below reads directly.
        var folded = fields.compactMap { $0.map(SearchTerms.fold) }.joined(separator: "\n")
        folded.makeContiguousUTF8()
        self.folded = folded
    }

    /// Whether the folded `word` is in the text: byte for byte, not by Swift's
    /// canonical equivalence.
    fileprivate func contains(_ word: String) -> Bool {
        var word = word
        return folded.utf8.withContiguousStorageIfAvailable { text in
            word.withUTF8 { word in
                guard let first = word.first, let start = text.baseAddress else { return true }
                var at = 0
                // `memchr` finds the next place the word could start, `memcmp` says whether it does.
                while at + word.count <= text.count {
                    let rest = text.count - word.count - at + 1
                    guard let next = memchr(start + at, Int32(first), rest) else { return false }
                    at = UnsafeRawPointer(next) - UnsafeRawPointer(start)
                    if memcmp(start + at, word.baseAddress!, word.count) == 0 { return true }
                    at += 1
                }
                return false
            }
        } ?? (folded.range(of: word, options: .literal) != nil)
    }
}
