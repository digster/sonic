/// A stretch of an episode to share as a file of its own. The rules and their cases
/// are shared with the phone (fixtures/clips).
public struct Clip: Sendable, Hashable {
    public let startSec: Int64
    public let endSec: Int64

    public static let shortest: Int64 = 3
    public static let longest: Int64 = 120

    /// What is proposed: as much as people remember of what they just heard.
    public static let proposed: Int64 = 30

    /// Longer than any episode, and far from overflowing.
    private static let unbounded = Int64.max / 2

    public init(startSec: Int64, endSec: Int64) {
        self.startSec = startSec
        self.endSec = endSec
    }

    /// The half minute before `momentSec`.
    public init(before momentSec: Int64, durationSec: Int64?) {
        let length = durationSec ?? Self.unbounded
        let end = min(max(momentSec, min(Self.proposed, length)), length)
        self.init(startSec: max(0, end - Self.proposed), endSec: end)
    }

    public var lengthSec: Int64 { endSec - startSec }

    /// With its start at `sec`; the end comes along when the clip would get too short or too long.
    public func starting(at sec: Int64, durationSec: Int64?) -> Clip {
        if let durationSec, durationSec < Self.shortest { return self }
        let start = min(max(sec, 0), (durationSec ?? Self.unbounded) - Self.shortest)
        return Clip(startSec: start, endSec: min(max(endSec, start + Self.shortest), start + Self.longest))
    }

    /// With its end at `sec`; the start comes along when the clip would get too short or too long.
    public func ending(at sec: Int64, durationSec: Int64?) -> Clip {
        if let durationSec, durationSec < Self.shortest { return self }
        let end = min(max(sec, Self.shortest), durationSec ?? Self.unbounded)
        return Clip(startSec: min(max(startSec, end - Self.longest, 0), end - Self.shortest), endSec: end)
    }

    /// What its file is called: the episode's title and where the clip starts.
    public func fileName(title: String?) -> String {
        // By code points, as the phone counts: a character here can be several.
        var plain = String.UnicodeScalarView()
        for scalar in (title ?? "").unicodeScalars {
            plain.append(Self.isForbidden(scalar) ? " " : scalar)
        }
        let words = String(plain).collapsingWhitespace.unicodeScalars
            .drop { $0 == "." || $0.properties.isWhitespace }
        let short = String(String.UnicodeScalarView(words.prefix(80))).trimmingWhitespace
        let moment = BookmarkedEpisode.moment(startSec).map { $0 == ":" ? "." : String($0) }.joined()
        return "\(short.isEmpty ? "Clip" : short) (\(moment)).m4a"
    }

    private static func isForbidden(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value < 0x20 || scalar.value == 0x7F || "/\\:*?\"<>|".unicodeScalars.contains(scalar)
    }
}
