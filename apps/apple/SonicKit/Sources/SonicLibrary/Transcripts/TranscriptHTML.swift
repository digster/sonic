import SonicModel

/// The pieces of an HTML transcript (fixtures/transcripts): the text of each
/// block, with the speaker (`cite`) and the time (`time`) that came before it. A
/// scan over the tags is enough for that, and says the same on both platforms,
/// which their own HTML readers would not.
enum TranscriptHTML {
    /// Tags whose content is no text of the transcript.
    private static let leftOut: Set<String> = ["script", "style", "head", "h1", "h2", "h3", "h4", "h5", "h6"]
    /// Tags that say nothing about where a text ends.
    private static let inline: Set<String> = [
        "a", "abbr", "b", "em", "font", "i", "mark", "q", "s", "small", "span", "strong", "sub", "sup", "u",
    ]

    static func pieces(_ html: String) -> [TranscriptReader.Piece] {
        // Every delimiter is ASCII, so bytes will do.
        let bytes = Array(html.utf8)
        var pieces: [TranscriptReader.Piece] = []
        var text: [UInt8] = []
        var speaker: String?
        var start: Int64?

        /// Ends the text so far, and says what it was.
        func take() -> String {
            defer { text = [] }
            return TranscriptReader.clean(String(decoding: text, as: UTF8.self))
        }
        func end() {
            let block = take()
            guard !block.isEmpty else { return }
            pieces.append(.init(startMs: start, speaker: speaker, text: block))
            speaker = nil
            start = nil
        }

        var at = 0
        while at < bytes.count {
            guard let open = bytes[at...].firstIndex(of: UInt8(ascii: "<")) else {
                text += bytes[at...]
                break
            }
            text += bytes[at..<open]
            if bytes[open...].starts(with: "<!--".utf8) {
                at = find("-->", in: bytes, from: open).map { $0 + 3 } ?? bytes.count
                continue
            }
            guard open + 1 < bytes.count, isTagStart(bytes[open + 1]) else {
                text.append(UInt8(ascii: "<"))  // a sign of less, not a tag
                at = open + 1
                continue
            }
            guard let close = bytes[open...].firstIndex(of: UInt8(ascii: ">")) else { break }
            at = close + 1
            let isClosing = bytes[open + 1] == UInt8(ascii: "/")
            let name = String(
                decoding: bytes[(isClosing ? open + 2 : open + 1)..<close].prefix(while: isLetterOrDigit)
                    .map(\.asciiLowercased), as: UTF8.self)
            if inline.contains(name) { continue }
            switch (name, isClosing) {
            case ("br", _):
                text.append(UInt8(ascii: " "))
            case ("cite", true):
                let name = take()
                speaker = name.isEmpty ? nil : name
            case ("time", true):
                start = TranscriptReader.time(take())
            case (_, false) where leftOut.contains(name):
                end()
                at = after(name, in: bytes, from: at)
            default:
                end()
            }
        }
        end()
        return pieces
    }

    private static func isTagStart(_ byte: UInt8) -> Bool {
        byte == UInt8(ascii: "/") || byte == UInt8(ascii: "!") || (0x61...0x7A).contains(byte.asciiLowercased)
    }

    private static func isLetterOrDigit(_ byte: UInt8) -> Bool {
        (0x61...0x7A).contains(byte.asciiLowercased) || (0x30...0x39).contains(byte)
    }

    /// Where `text` (in small ASCII letters) is next, whatever the case it is written in.
    private static func find(_ text: String, in bytes: [UInt8], from start: Int) -> Int? {
        let wanted = Array(text.utf8)
        guard start + wanted.count <= bytes.count else { return nil }
        return (start...(bytes.count - wanted.count)).first { at in
            wanted.indices.allSatisfy { bytes[at + $0].asciiLowercased == wanted[$0] }
        }
    }

    /// Where the element `name`, whose content starts at `start`, is over.
    private static func after(_ name: String, in bytes: [UInt8], from start: Int) -> Int {
        guard let end = find("</\(name)", in: bytes, from: start),
            let close = bytes[end...].firstIndex(of: UInt8(ascii: ">"))
        else { return bytes.count }
        return close + 1
    }
}
