/// What Sonic made of an episode by listening to it, on a Mac: a summary, chapters, and
/// where the ads are. The phone's `EpisodeDigest`; how both use one is in fixtures/digests.
public struct EpisodeDigest: Sendable, Equatable {
    public struct Ad: Sendable, Equatable, Hashable {
        public let startMs: Int64
        /// Where the episode goes on.
        public let endMs: Int64

        public init(startMs: Int64, endMs: Int64) {
            self.startMs = startMs
            self.endMs = endMs
        }
    }

    /// The length of the audio it was made from.
    public var audioMs: Int64
    public var summary: String?
    /// Things said in it that are worth knowing.
    public var points: [String]
    public var chapters: [Chapter]
    public var ads: [Ad]
    /// Whether a transcript was made too: the publisher gives none.
    public var hasTranscript: Bool

    public init(
        audioMs: Int64, summary: String? = nil, points: [String] = [], chapters: [Chapter] = [], ads: [Ad] = [],
        hasTranscript: Bool = false
    ) {
        self.audioMs = audioMs
        self.summary = summary
        self.points = points
        self.chapters = chapters
        self.ads = ads
        self.hasTranscript = hasTranscript
    }

    /// How far two lengths of the same audio may be apart.
    static let toleranceMs: Int64 = 2_000

    /// Whether its times are places in audio of this length. Ads that are put in at
    /// download differ from copy to copy, and move everything after them.
    public func fits(durationMs: Int64?) -> Bool {
        durationMs.map { abs($0 - audioMs) <= Self.toleranceMs } ?? false
    }

    /// The ad at `positionMs`.
    public func ad(at positionMs: Int64) -> Ad? {
        ads.first { $0.startMs <= positionMs && positionMs < $0.endMs }
    }
}
