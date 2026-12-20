import Foundation

/// Steps 1 to 3 of fixtures/feeds/README.md ("Bytes and XML"): the reader
/// decodes a feed's bytes itself, strictly, before any XML parser sees them.
/// A port of `decode_feed` in the Python reference and `FeedXml.decode` in
/// the Android app.
///
/// XML parsers disagree on every one of these steps (libxml2, under
/// Foundation's `XMLParser`, decodes by the declaration and has its own idea
/// of which bytes are bad), so the parser is handed text whose encoding is no
/// longer in question.
enum FeedText {
    static func decode(_ data: [UInt8]) throws(FeedReadError) -> String {
        let text: String
        if data.starts(with: [0xEF, 0xBB, 0xBF]) {
            text = try decode(data[3...], as: .utf8)
        } else if data.starts(with: [0xFF, 0xFE]) {
            text = try decode(data[2...], as: .utf16(bigEndian: false))
        } else if data.starts(with: [0xFE, 0xFF]) {
            text = try decode(data[2...], as: .utf16(bigEndian: true))
        } else {
            text = try decode(data[...], as: declaredEncoding(data))
        }
        return clean(text)
    }

    /// Drops leading XML whitespace, turns CR LF and lone CR into LF, and removes
    /// the raw characters XML 1.0 forbids, so one stray control character pasted
    /// into show notes does not make a feed unreadable.
    static func clean(_ text: String) -> String {
        let scalars = text.unicodeScalars
        let start = scalars.firstIndex { !isXMLSpace($0) } ?? scalars.endIndex
        var out = String.UnicodeScalarView()
        var index = start
        while index < scalars.endIndex {
            let scalar = scalars[index]
            index = scalars.index(after: index)
            if scalar == "\r" {
                if index < scalars.endIndex, scalars[index] == "\n" { index = scalars.index(after: index) }
                out.append("\n")
            } else if !isForbidden(scalar) {
                out.append(scalar)
            }
        }
        return String(out)
    }

    /// XML whitespace: space, tab, CR and LF (not Unicode's wider set).
    static func isXMLSpace(_ scalar: Unicode.Scalar) -> Bool {
        scalar == " " || scalar == "\t" || scalar == "\r" || scalar == "\n"
    }

    /// Characters XML 1.0 forbids anywhere: C0 controls but tab, LF and CR; U+FFFE; U+FFFF.
    static func isForbidden(_ scalar: Unicode.Scalar) -> Bool {
        (scalar.value < 0x20 && scalar != "\t" && scalar != "\n" && scalar != "\r")
            || scalar.value == 0xFFFE || scalar.value == 0xFFFF
    }

    // MARK: - Encodings

    enum Encoding: Equatable {
        case utf8
        case utf16(bigEndian: Bool)
        case latin1
        case ascii
        case windows1252
        /// Any other IANA name the platform knows, decoded by Foundation.
        case foundation(String.Encoding, name: String)
    }

    // Looked for after leading XML whitespace; the name must start with a letter.
    private nonisolated(unsafe) static let declaration =
        #/<\?xml[ \t\r\n][^>]*?encoding[ \t\r\n]*=[ \t\r\n]*["']([A-Za-z][A-Za-z0-9._:\-]*)["']/#
        .matchingSemantics(.unicodeScalar)

    /// The XML declaration's encoding (read as Latin-1, enough for ASCII names), else UTF-8.
    static func declaredEncoding(_ data: [UInt8]) throws(FeedReadError) -> Encoding {
        let head = String(String.UnicodeScalarView(data.prefix(1024).map { Unicode.Scalar($0) }))
        let trimmed = String(head.unicodeScalars.drop(while: isXMLSpace))
        guard let match = trimmed.prefixMatch(of: declaration) else { return .utf8 }
        return try encoding(named: String(match.output.1))
    }

    /// An encoding by its IANA name or a common alias, case ignored. The Android
    /// app (Java's `Charset.forName`) and the reference (Python's codecs) know
    /// these names; anything else goes to CoreFoundation's IANA table.
    static func encoding(named name: String) throws(FeedReadError) -> Encoding {
        switch name.uppercased().replacingOccurrences(of: "_", with: "-") {
        case "UTF-8", "UTF8":
            return .utf8
        case "UTF-16", "UTF16", "UTF-16BE", "UTF16BE":
            // Without a byte-order mark, UTF-16 is big-endian (RFC 2781), as in Java.
            return .utf16(bigEndian: true)
        case "UTF-16LE", "UTF16LE":
            return .utf16(bigEndian: false)
        case "ISO-8859-1", "ISO8859-1", "ISO-8859-1:1987", "LATIN1", "L1", "IBM819", "CP819", "CSISOLATIN1",
            "ISO-IR-100", "8859-1":
            return .latin1
        case "US-ASCII", "ASCII", "ISO646-US", "US", "IBM367", "CP367", "CSASCII", "ANSI-X3.4-1968":
            return .ascii
        case "WINDOWS-1252", "CP1252":
            return .windows1252
        default:
            let cf = CFStringConvertIANACharSetNameToEncoding(name as CFString)
            guard cf != kCFStringEncodingInvalidId else {
                throw FeedReadError(.notXML, "unknown encoding \(name)")
            }
            return .foundation(String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf)), name: name)
        }
    }

    /// Strict decoding: bytes that are not valid in the encoding give `not-xml`.
    static func decode(_ bytes: ArraySlice<UInt8>, as encoding: Encoding) throws(FeedReadError) -> String {
        let decoded: String?
        switch encoding {
        case .utf8:
            decoded = String(validating: bytes, as: UTF8.self)
        case .utf16(let bigEndian):
            guard bytes.count % 2 == 0 else { throw FeedReadError(.notXML, "not valid UTF-16: odd length") }
            let units = stride(from: bytes.startIndex, to: bytes.endIndex, by: 2).map { index -> UInt16 in
                let (first, second) = (UInt16(bytes[index]), UInt16(bytes[index + 1]))
                return bigEndian ? first << 8 | second : second << 8 | first
            }
            decoded = String(validating: units, as: UTF16.self)  // lone surrogates fail
        case .latin1:
            decoded = String(String.UnicodeScalarView(bytes.map { Unicode.Scalar($0) }))
        case .ascii:
            decoded = bytes.allSatisfy { $0 < 0x80 } ? String(decoding: bytes, as: UTF8.self) : nil
        case .windows1252:
            decoded = windows1252(bytes)
        case .foundation(let foundation, _):
            decoded = String(bytes: bytes, encoding: foundation)
        }
        guard let decoded else { throw FeedReadError(.notXML, "not valid \(encoding)") }
        return decoded
    }

    /// windows-1252 as Java and Python decode it: five bytes (0x81, 0x8D, 0x8F,
    /// 0x90, 0x9D) are unassigned and fail, where Apple's converter would map them
    /// to C1 controls.
    private static func windows1252(_ bytes: ArraySlice<UInt8>) -> String? {
        var scalars = String.UnicodeScalarView()
        for byte in bytes {
            guard (0x80...0x9F).contains(byte) else {
                scalars.append(Unicode.Scalar(byte))
                continue
            }
            guard let mapped = windows1252High[Int(byte - 0x80)] else { return nil }
            scalars.append(Unicode.Scalar(mapped)!)
        }
        return String(scalars)
    }

    /// 0x80 to 0x9F of windows-1252; nil where the code page assigns nothing.
    private static let windows1252High: [UInt32?] = [
        0x20AC, nil, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021,
        0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, nil, 0x017D, nil,
        nil, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
        0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, nil, 0x017E, 0x0178,
    ]
}
