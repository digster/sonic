/// The parts of an episode that are skipped: those its show's rules mean, by its chapters'
/// titles, and its ads, when they are to be (`adding(ads:durationMs:)`). The rules and
/// their cases are shared with the phone (fixtures/chapter-skips, fixtures/digests).
public struct ChapterSkips: Sendable, Equatable {
    public struct Range: Sendable, Equatable {
        public let startMs: Int64
        /// Nil when it goes on to the episode's end.
        public let endMs: Int64?

        public init(startMs: Int64, endMs: Int64?) {
            self.startMs = startMs
            self.endMs = endMs
        }

        public func contains(_ positionMs: Int64) -> Bool {
            positionMs >= startMs && endMs.map { positionMs < $0 } ?? true
        }
    }

    /// Apart from each other, in order.
    public let ranges: [Range]

    public static let none = ChapterSkips(ranges: [])

    private init(ranges: [Range]) { self.ranges = ranges }

    /// What `rules` skip of an episode with these `chapters`, sorted by their starts.
    public init(rules: [String], chapters: [Chapter]) {
        let wanted = rules.map(Self.words).filter { !$0.isEmpty }
        let meant = chapters.map { chapter in
            let title = Self.words(chapter.title ?? "")
            return wanted.contains { Self.isIn($0, title) }
        }
        // Nothing would be left of the episode.
        guard meant.contains(false) || (chapters.first?.startMs ?? 0) >= 1000 else {
            ranges = []
            return
        }
        ranges = chapters.indices.compactMap { index in
            guard meant[index], index == 0 || !meant[index - 1] else { return nil }
            let next = chapters.indices[(index + 1)...].first { !meant[$0] }
            return Range(startMs: chapters[index].startMs, endMs: next.map { chapters[$0].startMs })
        }
    }

    /// These with the `ads` of an episode of this length.
    public func adding(ads: [EpisodeDigest.Ad], durationMs: Int64) -> ChapterSkips {
        let theirs = ads.filter { $0.endMs > $0.startMs }.map { ad in
            Range(startMs: ad.startMs, endMs: ad.endMs >= durationMs - 3_000 ? nil : ad.endMs)
        }
        guard !theirs.isEmpty else { return self }
        var joined: [Range] = []
        for range in (ranges + theirs).sorted(by: { $0.startMs < $1.startMs }) {
            guard let last = joined.last else {
                joined.append(range)
                continue
            }
            // Everything after one that goes on to the end is in it.
            guard let lastEnd = last.endMs else { break }
            if range.startMs <= lastEnd + 1_000 {
                joined[joined.count - 1] = Range(startMs: last.startMs, endMs: range.endMs.map { max($0, lastEnd) })
            } else {
                joined.append(range)
            }
        }
        if let first = joined.first, first.startMs < 1_000, first.endMs == nil { return .none }
        return ChapterSkips(ranges: joined)
    }

    /// The range `positionMs` is in.
    public func range(at positionMs: Int64) -> Range? { ranges.first { $0.contains(positionMs) } }

    /// Where an episode left at `leftAtMs` goes on by itself.
    public func start(leftAtMs: Int64) -> Int64 { range(at: leftAtMs)?.endMs ?? leftAtMs }

    /// Whether `rule` means a chapter called `title`: its words, whole and one after the other.
    public static func matches(_ rule: String, title: String?) -> Bool {
        isIn(words(rule), words(title ?? ""))
    }

    private static func isIn(_ rule: [String], _ title: [String]) -> Bool {
        guard !rule.isEmpty, rule.count <= title.count else { return false }
        return (0...title.count - rule.count).contains { Array(title[$0..<$0 + rule.count]) == rule }
    }

    private static func words(_ text: String) -> [String] {
        SearchTerms.fold(text).unicodeScalars
            .split { !isLetterOrNumber($0) }
            .map { String(String.UnicodeScalarView($0)) }
    }

    /// Unicode's categories L and N.
    private static func isLetterOrNumber(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber,
            .letterNumber, .otherNumber:
            true
        default: false
        }
    }
}
