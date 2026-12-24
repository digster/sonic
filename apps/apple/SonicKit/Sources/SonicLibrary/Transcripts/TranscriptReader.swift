import Foundation
import SonicFeed
import SonicModel
import SonicSync

/// A paragraph of a transcript.
public struct TranscriptParagraph: Sendable, Equatable {
    /// Where it starts in the episode; nil in a transcript without times.
    public let startMs: Int64?
    public let speaker: String?
    public let text: String

    public init(startMs: Int64?, speaker: String?, text: String) {
        self.startMs = startMs
        self.speaker = speaker
        self.text = text
    }
}

/// Reads the transcripts that feeds name: which of an episode's files to take,
/// and what any of them says. The rules and their cases are shared with the
/// phone (fixtures/transcripts).
///
/// It works on Unicode scalars: CR LF is one `Character`, and a combining mark
/// would hide the sign before it.
public enum TranscriptReader {
    typealias Scalars = String.UnicodeScalarView

    /// The one of an episode's transcripts to read; nil when it has none.
    public static func choose(_ transcripts: [Transcript]) -> String? {
        var best: (rank: Int, url: String)?
        for transcript in transcripts {
            let rank = rank(transcript)
            if best.map({ rank < $0.rank }) ?? true { best = (rank, transcript.url) }
        }
        return best?.url
    }

    private static func rank(_ transcript: Transcript) -> Int {
        let type = transcript.type.map { String($0.prefix { $0 != ";" }).trimmingWhitespace.lowercased() }
        switch type {
        case "text/vtt": return 1
        case "application/srt", "application/x-subrip", "text/srt": return 2
        case "application/json": return 3
        case "text/html": return 4
        case "text/plain": return 5
        default: break
        }
        var path = Substring(transcript.url).prefix { $0 != "#" }.prefix { $0 != "?" }
        if let scheme = path.range(of: "://") { path = path[scheme.upperBound...] }
        guard let slash = path.lastIndex(of: "/") else { return 6 }
        let name = path[path.index(after: slash)...]
        guard let dot = name.lastIndex(of: ".") else { return 6 }
        switch name[name.index(after: dot)...].lowercased() {
        case "vtt": return 1
        case "srt": return 2
        case "json": return 3
        case "html", "htm": return 4
        case "txt": return 5
        default: return 6
        }
    }

    /// What `text` says, whatever kind of file it is; nil when it is no transcript.
    public static func read(_ text: String) -> [TranscriptParagraph]? {
        var content = Substring.UnicodeScalarView(text.unicodeScalars)
        if content.first == "\u{FEFF}" { content.removeFirst() }
        let start = String(Scalars(content).trimmingWhitespace)
        let first = start.unicodeScalars.first
        let lines = lines(content)
        // "[Music]" starts plain text too, so what does not parse is not JSON.
        let json = first == "{" || first == "[" ? try? StrictJSONParser.parse(start) : nil

        let pieces: [Piece]
        if start.utf8.starts(with: "WEBVTT".utf8) {
            pieces = cues(lines)
        } else if let json {
            pieces = segments(json)
        } else if lines.contains(where: { timing($0) != nil }) {
            pieces = cues(lines)
        } else if first == "<" {
            pieces = TranscriptHTML.pieces(start)
        } else {
            pieces = plain(lines)
        }
        let paragraphs = paragraphs(spoken(pieces))
        return paragraphs.isEmpty ? nil : paragraphs
    }

    /// A text with maybe a start and a speaker, before they are put together.
    struct Piece: Equatable {
        var startMs: Int64?
        var speaker: String?
        var text: String
    }

    // MARK: - Times and lines

    private nonisolated(unsafe) static let onlyTime =
        #/[\[(]?(?:([0-9]+):)?([0-9]{1,2}):([0-9]{2})(?:[.,]([0-9]{1,3}))?[\])]?/#
        .matchingSemantics(.unicodeScalar)
    private nonisolated(unsafe) static let timingLine =
        #/\s*(?:([0-9]+):)?([0-9]{1,2}):([0-9]{2})(?:[.,]([0-9]{1,3}))?\s*-->\s*(?:[0-9]+:)?[0-9]{1,2}:[0-9]{2}(?:[.,][0-9]{1,3})?(?:\s.*)?/#
        .matchingSemantics(.unicodeScalar)

    private static func milliseconds(
        _ hours: Substring?, _ minutes: Substring, _ seconds: Substring, _ fraction: Substring?
    ) -> Int64? {
        var total: Int64 = 0
        if let hours {
            // An absurd number of hours is no time.
            guard let hours = Int64(hours), hours < 1000 else { return nil }
            total = hours
        }
        total = ((total * 60 + (Int64(minutes) ?? 0)) * 60 + (Int64(seconds) ?? 0)) * 1000
        let digits = String(fraction ?? "")
        return total + (Int64(digits + String(repeating: "0", count: 3 - digits.count)) ?? 0)
    }

    /// A time standing alone, such as `0:07` or `[00:10]`.
    static func time(_ text: String) -> Int64? {
        guard let match = text.trimmingWhitespace.wholeMatch(of: onlyTime) else { return nil }
        return milliseconds(match.1, match.2, match.3, match.4)
    }

    /// Where a cue starts, when `line` is its timing.
    private static func timing(_ line: String) -> (start: Int64?, Void)? {
        // Most lines are text: the arrow is quicker to look for than a match.
        guard line.utf8.contains(UInt8(ascii: ">")), let match = line.wholeMatch(of: timingLine) else { return nil }
        return (milliseconds(match.1, match.2, match.3, match.4), ())
    }

    private static func lines(_ text: Substring.UnicodeScalarView) -> [String] {
        var lines: [String] = []
        var line = Scalars()
        var last: Unicode.Scalar?
        for scalar in text {
            switch scalar {
            case "\n" where last == "\r": break
            case "\n", "\r":
                lines.append(String(line))
                line = Scalars()
            default: line.append(scalar)
            }
            last = scalar
        }
        lines.append(String(line))
        return lines
    }

    private static func isBlank(_ line: String) -> Bool { line.trimmingWhitespace.isEmpty }

    // MARK: - The kinds

    private static func cues(_ lines: [String]) -> [Piece] {
        var pieces: [Piece] = []
        var start: Int64?
        var text: [String] = []
        func end() {
            if let start, !text.isEmpty { pieces.append(cue(start, text.joined(separator: " "))) }
            start = nil
            text = []
        }
        for line in lines {
            if let timing = timing(line) {
                end()
                start = timing.start
            } else if isBlank(line) {
                end()
            } else if start != nil {
                text.append(line)
            }
        }
        end()
        return pieces
    }

    private nonisolated(unsafe) static let voice = #/<v(?:\.[^\s>]*)?\s+([^>]*)>/#.matchingSemantics(.unicodeScalar)
    private nonisolated(unsafe) static let tag = #/<[A-Za-z0-9\/][^>]*>/#.matchingSemantics(.unicodeScalar)

    private static func cue(_ start: Int64, _ text: String) -> Piece {
        guard text.utf8.contains(UInt8(ascii: "<")) else {
            return Piece(startMs: start, speaker: nil, text: clean(text))
        }
        let speaker = text.firstMatch(of: voice).map { clean(String($0.1)) }
        return Piece(startMs: start, speaker: speaker, text: clean(text.replacing(tag, with: "")))
    }

    private static func segments(_ root: JSONValue) -> [Piece] {
        let items = root.arrayValue ?? root.objectValue?.array("segments") ?? []
        return items.compactMap { item in
            guard let segment = item.objectValue, let text = segment.string("body") ?? segment.string("text") else {
                return nil
            }
            let start = (segment["startTime"]?.numberValue ?? segment["start"]?.numberValue)?.double
            return Piece(
                startMs: start.flatMap { $0 >= 0 && $0 < 3_600_000 ? Int64(($0 * 1000).rounded()) : nil },
                speaker: segment.string("speaker")?.collapsingWhitespace, text: text.collapsingWhitespace)
        }
    }

    private static func plain(_ lines: [String]) -> [Piece] {
        guard let first = lines.firstIndex(where: { !isBlank($0) }),
            let last = lines.lastIndex(where: { !isBlank($0) })
        else { return [] }
        let lines = lines[first...last]
        let isInBlocks = lines.contains(where: isBlank)
        var pieces: [Piece] = []
        var start: Int64?
        var text: [String] = []
        func end() {
            guard !text.isEmpty else { return }
            pieces.append(Piece(startMs: start, speaker: nil, text: clean(text.joined(separator: " "))))
            start = nil
            text = []
        }
        for line in lines {
            if let time = time(line) {
                end()
                start = time
            } else if isBlank(line) {
                end()
            } else {
                text.append(line)
                if !isInBlocks { end() }
            }
        }
        end()
        return pieces
    }

    // MARK: - Who speaks

    private static func spoken(_ pieces: [Piece]) -> [Piece] {
        var pieces = pieces
        var seen: [ExactString: Int] = [:]
        for index in pieces.indices {
            var name = pieces[index].speaker ?? ""
            if name.unicodeScalars.last == ":" { name.unicodeScalars.removeLast() }
            name = name.trimmingWhitespace
            pieces[index].speaker = name.isEmpty ? nil : name
            if name.isEmpty, let prefix = prefix(pieces[index].text) { seen[ExactString(prefix), default: 0] += 1 }
        }
        var speaker: String?
        for index in pieces.indices {
            if let named = pieces[index].speaker {
                speaker = named
            } else if let prefix = prefix(pieces[index].text), seen[ExactString(prefix), default: 0] > 1 {
                speaker = prefix
                let rest = pieces[index].text.unicodeScalars.dropFirst(prefix.unicodeScalars.count + 1)
                pieces[index].text = String(Scalars(rest)).trimmingWhitespace
            }
            pieces[index].speaker = speaker
        }
        return pieces.filter { !$0.text.isEmpty }
    }

    /// What may be a speaker's name at the start of `text`.
    private static func prefix(_ text: String) -> String? {
        let scalars = text.unicodeScalars
        // A name has at most 40 characters: no need to look for the colon any further.
        guard let colon = scalars.prefix(41).firstIndex(of: ":"), colon != scalars.startIndex else { return nil }
        let next = scalars.index(after: colon)
        guard next == scalars.endIndex || scalars[next] == " " else { return nil }
        let words = scalars[..<colon].split(separator: " ", omittingEmptySubsequences: false)
        guard words.count <= 4 else { return nil }
        for (index, word) in words.enumerated() {
            guard let first = word.first else { return nil }
            let isCapital = [.uppercaseLetter, .titlecaseLetter].contains(first.properties.generalCategory)
            guard isCapital || (index > 0 && ("0"..."9").contains(first)) else { return nil }
        }
        return String(scalars[..<colon])
    }

    // MARK: - Paragraphs

    /// What was said, sentence by sentence, put together for reading as captions are.
    package static func joined(_ sentences: [TranscriptParagraph]) -> [TranscriptParagraph] {
        paragraphs(sentences.map { Piece(startMs: $0.startMs, speaker: $0.speaker, text: $0.text) })
    }

    private static func paragraphs(_ pieces: [Piece]) -> [TranscriptParagraph] {
        var paragraphs: [TranscriptParagraph] = []
        var open: Piece?
        var text = Scalars()
        func close() {
            if let open {
                paragraphs.append(
                    TranscriptParagraph(startMs: open.startMs, speaker: open.speaker, text: String(text)))
            }
        }
        var length = 0
        for piece in pieces {
            if let first = open, first.startMs != nil, piece.startMs != nil,
                first.speaker.map(ExactString.init) == piece.speaker.map(ExactString.init),
                length < 600, !(length >= 200 && endsSentence(text))
            {
                if let next = piece.text.unicodeScalars.first, !",.!?;:…".unicodeScalars.contains(next) {
                    text.append(" ")
                    length += 1
                }
            } else {
                close()
                open = piece
                text = Scalars()
                length = 0
            }
            text.append(contentsOf: piece.text.unicodeScalars)
            length += piece.text.unicodeScalars.count
        }
        close()
        return paragraphs
    }

    private static func endsSentence(_ text: Scalars) -> Bool {
        let end = text.reversed().first { !"\"'”’»)]".unicodeScalars.contains($0) }
        return end.map { ".!?…".unicodeScalars.contains($0) } ?? false
    }

    // MARK: - Text

    private nonisolated(unsafe) static let reference =
        #/&(\#[xX][0-9A-Fa-f]{1,8}|\#[0-9]{1,8}|[a-z]+);/#.matchingSemantics(.unicodeScalar)
    private static let named = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}", "lsquo": "‘", "rsquo": "’",
        "ldquo": "“", "rdquo": "”", "ndash": "–", "mdash": "—", "hellip": "…",
    ]

    /// Character references read, white space collapsed.
    static func clean(_ text: String) -> String {
        guard text.utf8.contains(UInt8(ascii: "&")) else { return text.collapsingWhitespace }
        return text.replacing(reference) { match in
            let name = String(match.1)
            // `HTMLEntities` knows numeric references as they are meant here.
            return (name.hasPrefix("#") ? HTMLEntities.decode(name) : named[name]) ?? String(match.0)
        }.collapsingWhitespace
    }
}
