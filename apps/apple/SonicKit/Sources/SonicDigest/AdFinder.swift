import Foundation
import SonicModel

/// Finds an episode's ads in what is said.
///
/// The model alone cannot: asked about a whole episode it takes half of one on infomercials
/// for ads, and misses the second of three in a row. So it is asked little, and never alone:
///
/// 1. The lines with a cue (`AdCues`) say where to look; those near each other are one place.
/// 2. The model says which lines around a place are ads. Cues that no answer covers are
///    asked about again, closer up.
/// 3. Rules put the edges right (`edges`), and drop what says too little to be an ad.
/// 4. The model is asked of each that is left whether a sponsor paid for it, and the same of
///    a short gap between two ads.
///
/// To skip what the episode is about is worse than to play an ad, so every doubt keeps it.
struct AdFinder {
    let model: any TextModel
    let lines: [SpokenLine]
    let about: EpisodeAbout
    let audioMs: Int64

    /// Cues at most this far apart are one place to look at.
    private static let near: Int64 = 120_000
    /// An ad that goes on for longer says where to go, and not only who pays.
    private static let long: Int64 = 60_000
    /// Less than this is somebody quoting one.
    private static let shortest: Int64 = 10_000
    /// A gap between two ads that a third may fill.
    private static let gap: Int64 = 90_000

    func ads() async throws -> [EpisodeDigest.Ad] {
        var found: [ClosedRange<Int>] = []
        for place in Self.places(lines, within: Self.near) {
            found += try await ask(lines.around(place, words: 350))
        }
        let left = Self.places(lines, within: 30_000) { line in !found.contains { $0.contains(line) } }
        for place in left { found += try await ask(lines.around(place, words: 120)) }

        var ads: [ClosedRange<Int>] = []
        for one in Self.joined(found, in: lines).map({ Self.edges($0, in: lines) })
        where Self.isEvident(one, in: lines) {
            if try await isPaidFor(one) { ads.append(one) }
        }
        return try await withGapsFilled(ads).map(times).filter { $0.endMs - $0.startMs >= Self.shortest }
    }

    // MARK: - Asking

    private static let search = """
        You find the advertisements in the transcript of a podcast. The transcript was made by a machine and has \
        mistakes. Each line has a number.
        An advertisement is a stretch where a sponsor pays to have the listener buy something: it names a company, \
        praises what it sells, and often gives an offer, a code or a web address. It begins where the sponsor is \
        first brought up and ends with the last word about it. Several can follow each other.
        Not advertisements: the hosts or guests talking about their subject, even when that is a product, a company \
        or advertising itself; old commercials the episode plays and discusses; the show asking people to subscribe \
        or write in; credits.
        Answer with one line for each advertisement: its first line number, a dash, its last line number, a colon, \
        and the company. For example:
        12-19: Acme
        Most transcripts have none. Then answer only: none
        """

    private static let judgement = """
        You check whether marked lines in a podcast's transcript are a sponsor's advertisement. The transcript was \
        made by a machine and has mistakes.
        It is an advertisement when a company pays the podcast to have its listeners buy something now. It is not \
        when the lines belong to what the episode is about: a product, a company or a commercial that is reported \
        on, quoted, played or discussed, or the show's own requests and credits.
        Answer with one word: advertisement or episode
        """

    private func ask(_ window: Range<Int>) async throws -> [ClosedRange<Int>] {
        let prompt = "\(about.text)\n\nTranscript:\n\(lines.numbered(window))"
        return Self.ranges(in: try await model.answer(Self.search, prompt, limit: 200), within: window)
    }

    private func isPaidFor(_ ad: ClosedRange<Int>) async throws -> Bool {
        let before = max(0, ad.lowerBound - 8)..<ad.lowerBound
        let after = ad.upperBound + 1..<min(lines.count, ad.upperBound + 9)
        let prompt = """
            \(about.text)

            Lines before:
            \(lines.numbered(before))

            Marked lines:
            \(lines.numbered(ad.lowerBound..<ad.upperBound + 1))

            Lines after:
            \(lines.numbered(after))
            """
        return try await model.answer(Self.judgement, prompt, limit: 10).lowercased().contains("advert")
    }

    /// Nobody goes back to the episode for a minute between two ads: what is there is mostly
    /// a third, which the model forgot to name.
    private func withGapsFilled(_ ads: [ClosedRange<Int>]) async throws -> [ClosedRange<Int>] {
        var filled: [ClosedRange<Int>] = []
        for ad in ads {
            guard let last = filled.last else {
                filled.append(ad)
                continue
            }
            if ad.lowerBound <= last.upperBound + 1 {
                filled[filled.count - 1] = last.lowerBound...max(last.upperBound, ad.upperBound)
            } else if lines[ad.lowerBound].startMs - lines[last.upperBound].endMs <= Self.gap,
                try await isPaidFor(last.upperBound + 1...ad.lowerBound - 1)
            {
                filled[filled.count - 1] = last.lowerBound...ad.upperBound
            } else {
                filled.append(ad)
            }
        }
        return filled
    }

    // MARK: - The rules

    // Made once and never changed.
    private nonisolated(unsafe) static let answered = #/(\d+)\s*[\-–—]\s*(\d+)\s*:/#

    /// The ranges an answer names, as far as they are in the lines it was asked about.
    static func ranges(in answer: String, within window: Range<Int>) -> [ClosedRange<Int>] {
        answer.matches(of: answered).compactMap { match in
            guard let first = Int(match.output.1), let last = Int(match.output.2) else { return nil }
            let from = max(window.lowerBound, first - 1)
            let to = min(window.upperBound - 1, last - 1)
            return from <= to ? from...to : nil
        }
    }

    /// Where there are cues, those within `gap` of each other together.
    static func places(
        _ lines: [SpokenLine], within gap: Int64, where counts: (Int) -> Bool = { _ in true }
    ) -> [ClosedRange<Int>] {
        var places: [ClosedRange<Int>] = []
        for index in lines.indices where counts(index) && AdCues.isIn(lines[index].text) {
            if let last = places.last, lines[index].startMs - lines[last.upperBound].endMs <= gap,
                // The model reads only so much at once.
                lines[last.lowerBound...index].reduce(0, { $0 + $1.words.count }) <= 1_500
            {
                places[places.count - 1] = last.lowerBound...index
            } else {
                places.append(index...index)
            }
        }
        return places
    }

    /// Ranges that overlap, or follow each other within 8 seconds, are one.
    static func joined(_ ranges: [ClosedRange<Int>], in lines: [SpokenLine]) -> [ClosedRange<Int>] {
        var joined: [ClosedRange<Int>] = []
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = joined.last, lines[range.lowerBound].startMs <= lines[last.upperBound].endMs + 8_000 {
                joined[joined.count - 1] = last.lowerBound...max(last.upperBound, range.upperBound)
            } else {
                joined.append(range)
            }
        }
        return joined
    }

    /// The model is a line or two off at the edges, and an ad's are easy to tell:
    /// what it says last is where to go, and one that was put in has silence before it.
    static func edges(_ ad: ClosedRange<Int>, in lines: [SpokenLine]) -> ClosedRange<Int> {
        var (first, last) = (ad.lowerBound, ad.upperBound)
        // Lines with a cue right before and after belong to it.
        while first > 0, AdCues.isIn(lines[first - 1].text), lines[first].startMs - lines[first - 1].endMs < 2_000 {
            first -= 1
        }
        while last + 1 < lines.count, AdCues.isIn(lines[last + 1].text),
            lines[last + 1].startMs - lines[last].endMs < 2_000
        {
            last += 1
        }
        // It ends within seconds of its last cue: "Thanks to Acme", and the episode goes on.
        if let cue = (first...last).last(where: { AdCues.isIn(lines[$0].text) }) {
            while last > cue, lines[last].endMs - lines[cue].endMs > 5_000 { last -= 1 }
            // After a silence somebody else speaks: "Hello, and welcome".
            if last > cue,
                let silence = (cue + 1...last).first(where: { lines[$0].startMs - lines[$0 - 1].endMs >= 1_500 })
            {
                last = silence - 1
            }
        }
        // It began after the last silence, when there was one just now.
        if let silence = (0...first).last(where: { $0 > 0 && lines[$0].startMs - lines[$0 - 1].endMs >= 2_000 }),
            lines[first].startMs - lines[silence].startMs <= 10_000
        {
            first = silence
        }
        // Nothing of the episode fits before one at the very start, or after one at the end.
        if lines[first].startMs <= 15_000 { first = 0 }
        if let end = lines.last?.endMs, end - lines[last].endMs <= 15_000 { last = lines.count - 1 }
        return first...last
    }

    /// Whether it says what an ad says.
    static func isEvident(_ ad: ClosedRange<Int>, in lines: [SpokenLine]) -> Bool {
        let said = lines[ad].map(\.text)
        if said.contains(where: AdCues.leadsSomewhere) { return true }
        return lines[ad.upperBound].endMs - lines[ad.lowerBound].startMs <= long && said.contains(where: AdCues.isIn)
    }

    /// From just before its first word to just before the episode's next one. Where music
    /// follows it, the music is the episode's.
    private func times(_ ad: ClosedRange<Int>) -> EpisodeDigest.Ad {
        let (first, last) = (lines[ad.lowerBound], lines[ad.upperBound])
        let start =
            ad.lowerBound == 0 ? 0 : min(first.startMs, max(lines[ad.lowerBound - 1].endMs, first.startMs - 200))
        guard ad.upperBound + 1 < lines.count else { return EpisodeDigest.Ad(startMs: start, endMs: audioMs) }
        let next = lines[ad.upperBound + 1].startMs
        return EpisodeDigest.Ad(
            startMs: start, endMs: next - last.endMs <= 3_000 ? max(last.endMs, next - 300) : last.endMs)
    }
}
