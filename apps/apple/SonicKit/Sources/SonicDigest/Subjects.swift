import Foundation
import SonicModel

/// Divides an episode where its subject changes, by its words alone.
///
/// Asked where chapters begin, the model names five within a minute and none for the next
/// ten. What it can do is name a part and say what is in it. So the parts are found here,
/// as TextTiling does (Hearst, 1997): where the words of the minutes before a line have the
/// least in common with those of the minutes after it, something else is being talked about.
enum Subjects {
    /// How many words on each side of a line are compared.
    private static let block = 180
    /// No part is shorter than this.
    private static let shortest: Int64 = 120_000

    /// Parts are divided until none is longer: five minutes in a short episode, twelve in a long one.
    static func longest(of talkMs: Int64) -> Int64 {
        max(300_000, min(720_000, talkMs / 8), talkMs / 20)
    }

    /// The parts of an episode, in order, with its `ads` left out. An ad always divides.
    static func parts(of lines: [SpokenLine], without ads: [EpisodeDigest.Ad]) -> [Range<Int>] {
        var stretches: [Range<Int>] = []
        for index in lines.indices where !ads.contains(where: { isIn(lines[index], $0) }) {
            if let last = stretches.last, last.upperBound == index {
                stretches[stretches.count - 1] = last.lowerBound..<index + 1
            } else {
                stretches.append(index..<index + 1)
            }
        }
        // The words of an ad say nothing of the talk around it.
        let talk = stretches.flatMap { Array($0) }
        let depths = depths(talk.map { lines[$0] })
        var depth = [Double](repeating: 0, count: lines.count)
        for (index, line) in talk.enumerated() { depth[line] = depths[index] }

        let talkMs = stretches.reduce(0) { $0 + length(of: $1, in: lines) }
        let longest = longest(of: talkMs)
        let parts = stretches.flatMap { divide($0, lines, depth, longest) }
        return joiningShort(parts, in: lines)
    }

    private static func isIn(_ line: SpokenLine, _ ad: EpisodeDigest.Ad) -> Bool {
        let middle = (line.startMs + line.endMs) / 2
        return ad.startMs <= middle && middle < ad.endMs
    }

    private static func length(of part: Range<Int>, in lines: [SpokenLine]) -> Int64 {
        lines[part.upperBound - 1].endMs - lines[part.lowerBound].startMs
    }

    /// Divides a part at its deepest place, and again, until no part is too long.
    private static func divide(
        _ part: Range<Int>, _ lines: [SpokenLine], _ depth: [Double], _ longest: Int64
    ) -> [Range<Int>] {
        let (start, end) = (lines[part.lowerBound].startMs, lines[part.upperBound - 1].endMs)
        guard end - start > longest else { return [part] }
        let inside = part.dropFirst().filter {
            lines[$0].startMs - start >= shortest && end - lines[$0].startMs >= shortest
        }
        guard let deepest = inside.max(by: { depth[$0] < depth[$1] }) else { return [part] }
        let cut = pause(near: deepest, in: part, lines)
        return divide(part.lowerBound..<cut, lines, depth, longest)
            + divide(cut..<part.upperBound, lines, depth, longest)
    }

    /// The line to begin with: words change some lines before or after people take a breath.
    private static func pause(near line: Int, in part: Range<Int>, _ lines: [SpokenLine]) -> Int {
        func worth(_ index: Int) -> Double {
            let silence = min(3_000, lines[index].startMs - lines[index - 1].endMs)
            return Double(silence) - Double(abs(lines[index].startMs - lines[line].startMs)) / 40
        }
        return part.dropFirst().filter { abs(lines[$0].startMs - lines[line].startMs) <= 20_000 }
            .max { worth($0) < worth($1) } ?? line
    }

    /// A few words between two ads are no chapter: they go with the part before, else after.
    private static func joiningShort(_ parts: [Range<Int>], in lines: [SpokenLine]) -> [Range<Int>] {
        parts.filter { length(of: $0, in: lines) >= 30_000 || parts.count == 1 }
    }

    /// How deep the likeness of what is before and after each line dips there.
    static func depths(_ lines: [SpokenLine]) -> [Double] {
        guard lines.count > 2 else { return lines.map { _ in 0 } }
        let words = lines.map { $0.words.filter { $0.count > 1 && !common.contains($0) }.map { String($0.prefix(6)) } }
        let weights = weights(of: words, lines)
        var likeness = [1.0]
        for index in 1..<lines.count {
            let before = bag(words, lines, from: index - 1, by: -1)
            let after = bag(words, lines, from: index, by: 1)
            likeness.append(cosine(before, after, weights))
        }
        return lines.indices.map { index in
            guard index > 0 else { return 0 }
            let here = lines[index].startMs
            var (left, right) = (likeness[index], likeness[index])
            var near = index
            while near > 0, here - lines[near].startMs <= 200_000 {
                left = max(left, likeness[near])
                near -= 1
            }
            near = index
            while near < lines.count, lines[near].startMs - here <= 200_000 {
                right = max(right, likeness[near])
                near += 1
            }
            return left + right - 2 * likeness[index]
        }
    }

    private static func bag(
        _ words: [[String]], _ lines: [SpokenLine], from start: Int, by step: Int
    ) -> [String: Double] {
        var bag: [String: Double] = [:]
        var (index, count) = (start, 0)
        while words.indices.contains(index), count < block {
            for word in words[index] { bag[word, default: 0] += 1 }
            count += lines[index].words.count
            index += step
        }
        return bag
    }

    /// A word that is everywhere tells no part from another.
    private static func weights(of words: [[String]], _ lines: [SpokenLine]) -> [String: Double] {
        var pieces: [Set<String>] = []
        var (piece, count) = (Set<String>(), 0)
        for (index, some) in words.enumerated() {
            piece.formUnion(some)
            count += lines[index].words.count
            if count >= 100 || index == words.count - 1 {
                pieces.append(piece)
                (piece, count) = ([], 0)
            }
        }
        var seen: [String: Double] = [:]
        for word in pieces.joined() { seen[word, default: 0] += 1 }
        return seen.mapValues { log(Double(pieces.count + 1) / ($0 + 0.5)) }
    }

    private static func cosine(
        _ one: [String: Double], _ other: [String: Double], _ weights: [String: Double]
    ) -> Double {
        func square(_ bag: [String: Double]) -> Double {
            bag.reduce(0) { $0 + pow($1.value * (weights[$1.key] ?? 0), 2) }
        }
        let shared = one.reduce(0) { sum, word in
            sum + word.value * (other[word.key] ?? 0) * pow(weights[word.key] ?? 0, 2)
        }
        let size = (square(one) * square(other)).squareRoot()
        return size > 0 ? shared / size : 0
    }

    /// English words that say nothing of a subject. In other languages their weight has to do.
    private static let common = Set(
        """
        a about after again all also am an and any are as at back be because been before being but by can could did \
        do does doing don down for from get go going gonna got had has have he her here him his how i if in into is \
        it its just know like ll lot make me mean more most much my no not now of off oh okay on one only or other \
        our out over people really re right said say see she so some something still than that the their them then \
        there these they thing things think this those through time to too up us ve very want was way we well were \
        what when where which who why will with would yeah yes you your
        """.split(separator: " ").map(String.init))
}
