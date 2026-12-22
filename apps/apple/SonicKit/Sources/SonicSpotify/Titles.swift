import Foundation

/// How titles are compared across Spotify, the podcast directory and feeds, by
/// the rules of `fixtures/spotify-import/README.md` ("Titles"). A port of
/// `matching.normalise` and `matching.similarity` in tools/.
struct FoldedTitle: Sendable, Equatable {
    /// The folded text as code points: Swift's characters would join what the rules count apart.
    let scalars: [Unicode.Scalar]
    /// The numbers in it, in order, without leading zeros.
    let numbers: [String]

    /// Folds case, accents, punctuation and spacing, and drops a leading "the".
    init(_ title: String) {
        var folded: [Unicode.Scalar] = []
        var isWordOver = false
        func append(_ scalar: Unicode.Scalar) {
            if isWordOver && !folded.isEmpty { folded.append(" ") }
            isWordOver = false
            folded.append(scalar)
        }
        for scalar in title.decomposedStringWithCompatibilityMapping.unicodeScalars {
            if scalar.properties.canonicalCombiningClass != .notReordered { continue }
            if scalar == "&" {
                isWordOver = true
                "and".unicodeScalars.forEach(append)
                isWordOver = true
            } else if Self.isWordScalar(scalar) {
                Self.small(scalar).forEach(append)
            } else {
                isWordOver = true
            }
        }
        if folded.starts(with: Self.article) { folded.removeFirst(Self.article.count) }
        scalars = folded
        numbers = folded.split { !("0"..."9").contains($0) }.map { digits in
            String(String.UnicodeScalarView(digits.drop { $0 == "0" }))
        }
    }

    var text: String { String(String.UnicodeScalarView(scalars)) }

    private static let article = Array("the ".unicodeScalars)

    /// A letter, a number of any kind, or an underscore; anything else parts words.
    private static func isWordScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: true
        default: scalar.properties.numericType != nil || scalar == "_"
        }
    }

    /// The scalar's small form, whatever is around it, with sharp s as "ss" and
    /// the sigma that ends words as the usual one.
    private static func small(_ scalar: Unicode.Scalar) -> String.UnicodeScalarView {
        switch scalar {
        case "ß", "ẞ": "ss".unicodeScalars
        case "ς": "σ".unicodeScalars
        default: scalar.properties.lowercaseMapping.unicodeScalars
        }
    }

    // MARK: - Comparing

    /// How alike two titles are, from 0 to 1. The order matters: Spotify's is the left one.
    func similarity(to other: FoldedTitle) -> Double {
        if scalars.isEmpty || other.scalars.isEmpty { return 0 }
        if scalars == other.scalars { return 1 }
        let shared = Self.shared(scalars[...], other.scalars[...])
        return 2 * Double(shared) / Double(scalars.count + other.scalars.count)
    }

    /// Whether two titles can be one episode's, going by their numbers: "Part 1"
    /// and "Part 2" are nearly the same text and never the same episode. A title
    /// without numbers may have lost them ("#412: …"), so it agrees with any.
    func hasSameNumbers(as other: FoldedTitle) -> Bool {
        numbers.isEmpty || other.numbers.isEmpty || numbers == other.numbers
    }

    /// The code points two texts share: the longest run in both, then the same
    /// on each side of it (Ratcliff and Obershelp).
    private static func shared(_ left: ArraySlice<Unicode.Scalar>, _ right: ArraySlice<Unicode.Scalar>) -> Int {
        var total = 0
        var pending = [(left, right)]
        while let (left, right) = pending.popLast() {
            let run = longestRun(left, right)
            guard run.length > 0 else { continue }
            total += run.length
            pending.append((left[..<run.left], right[..<run.right]))
            pending.append((left[(run.left + run.length)...], right[(run.right + run.length)...]))
        }
        return total
    }

    /// The longest run of code points in both texts: the earliest in `left`
    /// among equals, then the earliest in `right`.
    private static func longestRun(
        _ left: ArraySlice<Unicode.Scalar>, _ right: ArraySlice<Unicode.Scalar>
    ) -> (left: Int, right: Int, length: Int) {
        var best = (left: left.startIndex, right: right.startIndex, length: 0)
        // The length of the run ending at each place in `right`, for the row above and this one.
        var above = [Int](repeating: 0, count: right.count + 1)
        var row = above
        for i in left.indices {
            for (offset, j) in right.indices.enumerated() {
                guard left[i] == right[j] else {
                    row[offset + 1] = 0
                    continue
                }
                let length = above[offset] + 1
                row[offset + 1] = length
                if length > best.length { best = (i - length + 1, j - length + 1, length) }
            }
            swap(&above, &row)
        }
        return best
    }
}
