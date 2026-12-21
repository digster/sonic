/// A chapter of an episode, from the publisher: a podcast:chapters JSON file
/// named in the feed, or chapters inside the audio file. It runs from
/// `startMs` to the next chapter's start (the last one to the episode's end).
/// The phone's `Chapter` (`:core:model`).
public struct Chapter: Sendable, Equatable, Hashable {
    public let startMs: Int64
    public let title: String?
    /// A link the publisher attached to the chapter (web addresses only).
    public let url: String?
    public let imageURL: String?

    public init(startMs: Int64, title: String?, url: String? = nil, imageURL: String? = nil) {
        self.startMs = startMs
        self.title = title
        self.url = url
        self.imageURL = imageURL
    }

    /// The start in seconds, as the player counts.
    public var start: Double { Double(startMs) / 1000 }
}

/// Finding one's way through a list of chapters sorted by start: the phone's
/// `Chapters` rules.
public enum Chapters {
    /// Within this much of a chapter's start, "previous chapter" goes to the
    /// one before; further in, it goes back to the start of this one, as music
    /// players do with tracks.
    public static let restartWindowMs: Int64 = 3_000

    /// The index of the chapter playing at `positionMs`; nil before the first
    /// starts, or with none.
    public static func index(in chapters: [Chapter], at positionMs: Int64) -> Int? {
        chapters.lastIndex { $0.startMs <= positionMs }
    }

    /// Where chapter `index` ends: the next one's start, else the episode's end, if known.
    public static func end(of index: Int, in chapters: [Chapter], durationMs: Int64?) -> Int64? {
        index + 1 < chapters.count ? chapters[index + 1].startMs : durationMs
    }

    /// Where "next chapter" goes from `positionMs`; nil in the last chapter.
    public static func nextStart(in chapters: [Chapter], after positionMs: Int64) -> Int64? {
        chapters.first { $0.startMs > positionMs }?.startMs
    }

    /// Where "previous chapter" goes from `positionMs`: this chapter's start,
    /// or the one before when within `restartWindowMs` of this one's start.
    public static func previousStart(in chapters: [Chapter], from positionMs: Int64) -> Int64 {
        guard let index = index(in: chapters, at: positionMs) else { return 0 }
        let start = chapters[index].startMs
        if positionMs - start > restartWindowMs || index == 0 { return start }
        return chapters[index - 1].startMs
    }

    /// A publisher's list made usable: sorted by start, one chapter per start
    /// time (the first listed wins), none before zero. A first chapter that
    /// starts a little after zero is kept as it is.
    public static func tidy(_ chapters: [Chapter]) -> [Chapter] {
        var seen = Set<Int64>()
        return
            chapters
            .filter { $0.startMs >= 0 }
            .enumerated()
            .sorted {
                $0.element.startMs != $1.element.startMs
                    ? $0.element.startMs < $1.element.startMs : $0.offset < $1.offset
            }
            .map(\.element)
            .filter { seen.insert($0.startMs).inserted }
    }
}
