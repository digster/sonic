import Foundation
import SonicModel

/// Show notes as styled text for the episode page (plan: "Show notes with
/// working links"), by the same rules as the phone's `ShowNotes`:
///
/// - HTML (the usual case) keeps paragraphs, line breaks, lists, bold and
///   italics; plain text keeps its line breaks.
/// - Links survive only for web and mail addresses: a feed is someone else's
///   text, and `javascript:` or `file:` links have no business in it.
/// - Bare web addresses in the text become links too.
///
/// - Timestamps such as 12:34 or 1:02:03 become `sonic-timestamp:` links
///   (`timestampLink`) that play the episode from that moment, unless they lie
///   past its end, read as a clock time ("10:30 am") or sit inside a longer
///   run of digits and colons.
///
/// The HTML is read here, not by WebKit (`NSAttributedString`'s HTML import),
/// which runs on the main thread only, is slow, and may fetch the images and
/// styles a feed points at. Nothing here touches the network.
public enum ShowNotes {
    /// The scheme of the links timestamps become; the page plays them.
    public static let timestampScheme = "sonic-timestamp"

    /// The notes as styled text. With `timestampsUpTo` (the episode's length,
    /// or `.max` when it is unknown), timestamps become links that play.
    public static func attributed(_ notes: String, timestampsUpTo limit: Int64? = nil) -> AttributedString {
        var builder: NotesBuilder
        if notes.firstMatch(of: htmlMarker) != nil {
            var reader = HTMLReader(notes.unicodeScalars)
            builder = reader.read()
        } else {
            builder = NotesBuilder(plain: notes)
        }
        var text = builder.finish()
        if let limit { linkTimestamps(in: &text, upTo: limit) }
        return text
    }

    /// The second a `sonic-timestamp:` link plays from; nil for any other link.
    public static func timestampSeconds(_ url: URL) -> Int64? {
        guard url.scheme == timestampScheme else { return nil }
        return Int64(url.absoluteString.dropFirst(timestampScheme.count + 1))
    }

    /// The timestamps in `text`: where each is, and the second it names.
    /// h:mm:ss or m:ss, ASCII digits only, not inside a longer run of digits
    /// and colons, not followed by am or pm, with seconds (and minutes after
    /// hours) under 60: the phone's rule.
    public static func timestamps(in text: String) -> [(range: Range<String.Index>, seconds: Int64)] {
        var found: [(Range<String.Index>, Int64)] = []
        let scalars = text.unicodeScalars
        for match in text.matches(of: timestamp) {
            let range = match.range
            if range.lowerBound > scalars.startIndex {
                let before = scalars[scalars.index(before: range.lowerBound)]
                if before == ":" || ("0"..."9").contains(before) { continue }
            }
            let after = scalars[range.upperBound...]
            if let next = after.first, next == ":" || ("0"..."9").contains(next) { continue }
            if after.starts(with: " ".unicodeScalars) ? isMeridiem(after.dropFirst()) : isMeridiem(after) { continue }

            let parts = text[range].split(separator: ":").compactMap { Int64($0) }
            let (hours, minutes, seconds) =
                parts.count == 3 ? (parts[0], parts[1], parts[2]) : (0, parts[0], parts[1])
            if seconds > 59 || (parts.count == 3 && minutes > 59) { continue }
            found.append((range, hours * 3600 + minutes * 60 + seconds))
        }
        return found
    }

    private nonisolated(unsafe) static let timestamp =
        #/(?:[0-9]{1,2}:)?[0-9]{1,2}:[0-9]{2}/#.matchingSemantics(.unicodeScalar)

    /// "am", "pm", "a.m." and so on, as a word of its own.
    private static func isMeridiem(_ text: Substring.UnicodeScalarView) -> Bool {
        var rest = text[...]
        guard let first = rest.first, "aApP".unicodeScalars.contains(first) else { return false }
        rest = rest.dropFirst()
        if rest.first == "." { rest = rest.dropFirst() }
        guard let m = rest.first, m == "m" || m == "M" else { return false }
        rest = rest.dropFirst()
        guard let next = rest.first else { return true }
        return !(next.properties.isAlphabetic || ("0"..."9").contains(next) || next == "_")
    }

    /// Links the timestamps of `text` that are not inside a link already and
    /// lie within `limit` seconds.
    static func linkTimestamps(in text: inout AttributedString, upTo limit: Int64) {
        let plain = String(text.characters)
        for (range, seconds) in timestamps(in: plain) where seconds <= limit {
            let offset = plain.distance(from: plain.startIndex, to: range.lowerBound)
            let length = plain.distance(from: range.lowerBound, to: range.upperBound)
            let lower = text.characters.index(text.startIndex, offsetBy: offset)
            let upper = text.characters.index(lower, offsetBy: length)
            guard text[lower..<upper].runs.allSatisfy({ $0.link == nil }),
                let url = URL(string: "\(timestampScheme):\(seconds)")
            else { continue }
            text[lower..<upper].link = url
        }
    }

    /// Some tag, entity or element: the text is HTML rather than plain.
    private nonisolated(unsafe) static let htmlMarker =
        #/<[a-zA-Z\/!][^>]*>|&[a-zA-Z#][a-zA-Z0-9]*;/#.matchingSemantics(.unicodeScalar)

    /// Whether a link from a feed may be followed: only web and mail addresses.
    public static func isWebOrMail(_ url: String) -> Bool {
        let lower = url.lowercased()
        return lower.hasPrefix("https://") || lower.hasPrefix("http://") || lower.hasPrefix("mailto:")
    }
}

// MARK: - Building the text

/// Styled runs of text, with HTML's white space rules applied as they arrive.
struct NotesBuilder {
    private struct Run {
        var text: String
        var bold: Bool
        var italic: Bool
        var link: URL?
    }

    private var runs: [Run] = []
    /// Line breaks owed before the next text: 1 for a `<br>`, 2 between blocks.
    private var pendingBreaks = 0
    /// Whether the output ends in a space or a line break (so another space is dropped).
    private var atBreak = true
    private var hasText = false

    init() {}

    /// Plain notes: their own line breaks kept, nothing else to read.
    init(plain: String) {
        runs = [Run(text: plain.replacingOccurrences(of: "\r\n", with: "\n"), bold: false, italic: false)]
        hasText = true
    }

    /// Text from the document. Outside `<pre>`, runs of white space read as one space.
    mutating func append(_ text: String, bold: Bool, italic: Bool, link: URL?, preformatted: Bool) {
        var out = ""
        for scalar in text.unicodeScalars {
            let isSpace = scalar == " " || scalar == "\t" || scalar == "\n" || scalar == "\r" || scalar == "\u{0C}"
            if isSpace && !preformatted {
                if !atBreak && pendingBreaks == 0 {
                    out.unicodeScalars.append(" ")
                    atBreak = true
                }
                continue
            }
            if pendingBreaks > 0 {
                if hasText || !out.isEmpty {
                    // A space just before a break would hang at the line's end.
                    if out.hasSuffix(" ") { out.removeLast() } else { trimTrailingSpace() }
                    out += String(repeating: "\n", count: pendingBreaks)
                }
                pendingBreaks = 0
            }
            out.unicodeScalars.append(scalar)
            atBreak = scalar == "\n" || scalar == " "
        }
        guard !out.isEmpty else { return }
        hasText = true
        if let last = runs.last, last.bold == bold, last.italic == italic, last.link == link {
            runs[runs.count - 1].text += out
        } else {
            runs.append(Run(text: out, bold: bold, italic: italic, link: link))
        }
    }

    /// A `<br>`: one line break, kept even when several follow each other.
    mutating func lineBreak() {
        pendingBreaks += 1
        atBreak = true
    }

    /// The edge of a block (a paragraph, list item, heading…): a blank line, once.
    mutating func blockBreak(_ breaks: Int = 2) {
        pendingBreaks = max(pendingBreaks, breaks)
        atBreak = true
    }

    private mutating func trimTrailingSpace() {
        guard var last = runs.popLast() else { return }
        while last.text.hasSuffix(" ") { last.text.removeLast() }
        if !last.text.isEmpty { runs.append(last) }
    }

    /// The finished text: trimmed, styled, with bare web addresses linked.
    mutating func finish() -> AttributedString {
        trimTrailingSpace()
        var result = AttributedString()
        for run in runs {
            var piece = AttributedString(run.text)
            var intent: InlinePresentationIntent = []
            if run.bold { intent.insert(.stronglyEmphasized) }
            if run.italic { intent.insert(.emphasized) }
            if !intent.isEmpty { piece.inlinePresentationIntent = intent }
            if let link = run.link {
                piece.link = link
            } else {
                Self.linkBareAddresses(in: &piece)
            }
            result += piece
        }
        return result.trimmingNewlines()
    }

    private nonisolated(unsafe) static let bareURL = #/https?://[^\s<>"']+/#.matchingSemantics(.unicodeScalar)

    /// Links web addresses written out in the text, without the punctuation that
    /// usually ends the sentence around them.
    private static func linkBareAddresses(in piece: inout AttributedString) {
        let text = String(piece.characters)
        for match in text.matches(of: bareURL) {
            var address = String(match.output)
            while let last = address.unicodeScalars.last, ".,;:!?)]".unicodeScalars.contains(last) {
                address.unicodeScalars.removeLast()
            }
            guard let url = URL(string: address) else { continue }
            // The piece's characters are the text's, so character offsets carry over.
            let offset = text.distance(from: text.startIndex, to: match.range.lowerBound)
            let lower = piece.characters.index(piece.startIndex, offsetBy: offset)
            let upper = piece.characters.index(lower, offsetBy: address.count)
            piece[lower..<upper].link = url
        }
    }
}

extension AttributedString {
    /// Without leading and trailing white space and line breaks.
    fileprivate func trimmingNewlines() -> AttributedString {
        let characters = self.characters
        guard let first = characters.firstIndex(where: { !$0.isWhitespace }),
            let last = characters.lastIndex(where: { !$0.isWhitespace })
        else { return AttributedString() }
        return AttributedString(self[first...last])
    }
}

// MARK: - Reading HTML

/// A forgiving HTML reader for show notes: real notes are rarely well-formed,
/// so it never fails. Unknown tags are dropped and their text kept; the content
/// of scripts, styles and embedded objects is dropped with them.
struct HTMLReader {
    private let scalars: [Unicode.Scalar]
    private var position = 0
    private var builder = NotesBuilder()

    private var boldDepth = 0
    private var italicDepth = 0
    private var preDepth = 0
    /// Open links, innermost last; nil for a link whose address was not kept.
    private var links: [URL?] = []
    /// Open lists, innermost last: nil for `ul`, the next number for `ol`.
    private var lists: [Int?] = []

    /// Elements whose content is never text to show.
    private static let skipped: Set<String> = [
        "script", "style", "head", "title", "iframe", "object", "embed", "svg", "noscript", "template",
        "select", "button", "audio", "video", "canvas", "math",
    ]
    /// Elements that start and end a block of text.
    private static let blocks: Set<String> = [
        "p", "div", "section", "article", "header", "footer", "aside", "nav", "main", "figure", "figcaption",
        "blockquote", "pre", "table", "tr", "ul", "ol", "dl", "dt", "dd", "hr", "address", "details", "summary",
        "h1", "h2", "h3", "h4", "h5", "h6",
    ]
    private static let headings: Set<String> = ["h1", "h2", "h3", "h4", "h5", "h6"]

    init(_ text: String.UnicodeScalarView) {
        scalars = Array(text)
    }

    mutating func read() -> NotesBuilder {
        var text = ""
        while position < scalars.count {
            let scalar = scalars[position]
            if scalar == "<", let tag = readTag() {
                flush(&text)
                handle(tag)
            } else if scalar == "&" {
                text += readEntity()
            } else {
                text.unicodeScalars.append(scalar)
                position += 1
            }
        }
        flush(&text)
        return builder
    }

    private mutating func flush(_ text: inout String) {
        guard !text.isEmpty else { return }
        builder.append(
            text, bold: boldDepth > 0, italic: italicDepth > 0, link: links.last ?? nil, preformatted: preDepth > 0)
        text = ""
    }

    // MARK: Tags

    private struct Tag {
        var name: String
        var closing: Bool
        var selfClosing: Bool
        var href: String?
    }

    /// Reads a tag at `<`, or returns nil (leaving `<` as text) when none starts here.
    /// Comments, doctypes and processing instructions are consumed and give an empty tag.
    private mutating func readTag() -> Tag? {
        let start = position
        guard start + 1 < scalars.count else { return nil }
        let next = scalars[start + 1]
        if next == "!" || next == "?" {
            position = start + 2
            if matches("--") {
                position += 2
                skip(past: "-->")
            } else {
                skip(past: ">")
            }
            return Tag(name: "", closing: false, selfClosing: true)
        }
        let closing = next == "/"
        var index = start + (closing ? 2 : 1)
        guard index < scalars.count, scalars[index].properties.isAlphabetic, scalars[index].isASCII else { return nil }
        var name = ""
        while index < scalars.count, scalars[index].isASCII,
            scalars[index].properties.isAlphabetic || ("0"..."9").contains(scalars[index])
        {
            name.unicodeScalars.append(scalars[index])
            index += 1
        }
        // The rest of the tag: attributes, up to a `>` outside quotes.
        var attributes = ""
        var quote: Unicode.Scalar?
        while index < scalars.count {
            let scalar = scalars[index]
            if let open = quote {
                if scalar == open { quote = nil }
            } else if scalar == "\"" || scalar == "'" {
                quote = scalar
            } else if scalar == ">" {
                break
            }
            attributes.unicodeScalars.append(scalar)
            index += 1
        }
        position = min(index + 1, scalars.count)
        let lowered = name.lowercased()
        return Tag(
            name: lowered, closing: closing, selfClosing: attributes.hasSuffix("/"),
            href: lowered == "a" && !closing ? Self.attribute("href", in: attributes) : nil)
    }

    private mutating func handle(_ tag: Tag) {
        let name = tag.name
        guard !name.isEmpty else { return }
        if !tag.closing && Self.skipped.contains(name) {
            if !tag.selfClosing { skip(past: "</\(name)", ignoringCase: true, thenPast: ">") }
            return
        }
        switch (name, tag.closing) {
        case ("br", _): builder.lineBreak()
        case ("b", false), ("strong", false): boldDepth += 1
        case ("b", true), ("strong", true): boldDepth = max(0, boldDepth - 1)
        case ("i", false), ("em", false), ("cite", false): italicDepth += 1
        case ("i", true), ("em", true), ("cite", true): italicDepth = max(0, italicDepth - 1)
        case ("a", false):
            let url = tag.href.flatMap { ShowNotes.isWebOrMail($0) ? URL(string: $0) : nil }
            if !tag.selfClosing { links.append(url) }
        case ("a", true): _ = links.popLast()
        case ("li", false):
            builder.blockBreak(1)
            let marker: String
            if let number = lists.last ?? nil {
                marker = "\(number). "
                lists[lists.count - 1] = number + 1
            } else {
                marker = "• "
            }
            builder.append(marker, bold: false, italic: false, link: nil, preformatted: true)
        case ("li", true): builder.blockBreak(1)
        default:
            guard Self.blocks.contains(name) else { return }  // other tags are dropped, their text kept
            handleBlock(name, closing: tag.closing)
        }
    }

    private mutating func handleBlock(_ name: String, closing: Bool) {
        // Items of a list sit on their own lines; the list itself is a block.
        builder.blockBreak(lists.isEmpty || name == "ul" || name == "ol" ? 2 : 1)
        switch (name, closing) {
        case ("ul", false): lists.append(nil)
        case ("ol", false): lists.append(1)
        case ("ul", true), ("ol", true): _ = lists.popLast()
        case ("pre", false): preDepth += 1
        case ("pre", true): preDepth = max(0, preDepth - 1)
        default:
            if Self.headings.contains(name) { boldDepth = max(0, boldDepth + (closing ? -1 : 1)) }
        }
    }

    // MARK: Entities and attributes

    /// Reads a character reference at `&`; an unknown one stays as written.
    private mutating func readEntity() -> String {
        let start = position
        var index = start + 1
        var name = ""
        while index < scalars.count, index - start <= 32, scalars[index] != ";" {
            let scalar = scalars[index]
            guard scalar.isASCII, scalar.properties.isAlphabetic || ("0"..."9").contains(scalar) || scalar == "#"
            else { break }
            name.unicodeScalars.append(scalar)
            index += 1
        }
        guard index < scalars.count, scalars[index] == ";", let decoded = HTMLEntities.decode(name) else {
            position = start + 1
            return "&"
        }
        position = index + 1
        return decoded
    }

    /// The value of attribute `name` in a tag's attribute text, entities decoded.
    static func attribute(_ name: String, in attributes: String) -> String? {
        let pattern = "(?:^|\\s)\(name)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s\"'>]+))"
        guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(attributes.startIndex..., in: attributes)
        guard let match = expression.firstMatch(in: attributes, range: range) else { return nil }
        for group in 1...3 {
            if let found = Range(match.range(at: group), in: attributes) {
                var reader = HTMLReader(String(attributes[found]).unicodeScalars)
                var value = ""
                while reader.position < reader.scalars.count {
                    if reader.scalars[reader.position] == "&" {
                        value += reader.readEntity()
                    } else {
                        value.unicodeScalars.append(reader.scalars[reader.position])
                        reader.position += 1
                    }
                }
                return String(value.unicodeScalars.trimmingWhitespace)
            }
        }
        return nil
    }

    // MARK: Scanning

    private func matches(_ text: String, ignoringCase: Bool = false) -> Bool {
        let wanted = Array(text.unicodeScalars)
        guard position + wanted.count <= scalars.count else { return false }
        for (offset, scalar) in wanted.enumerated() {
            let found = scalars[position + offset]
            if ignoringCase {
                guard String(found).lowercased() == String(scalar).lowercased() else { return false }
            } else if found != scalar {
                return false
            }
        }
        return true
    }

    /// Moves past the next `text` (and then past `then`, when given), or to the end.
    private mutating func skip(past text: String, ignoringCase: Bool = false, thenPast then: String? = nil) {
        while position < scalars.count, !matches(text, ignoringCase: ignoringCase) {
            position += 1
        }
        position = min(position + text.unicodeScalars.count, scalars.count)
        if let then { skip(past: then) }
    }
}
