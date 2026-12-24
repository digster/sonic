import Foundation

/// One message of Google Cast's protocol: JSON text with who sends it, to whom, and
/// about what. On the wire it is a protocol buffer behind its length:
///
///     length (4 bytes, big-endian)
///     1 version (0)   2 source   3 destination   4 namespace   5 payload type (0, text)   6 the text
///
/// Six fields that have not changed in ten years, so they are written out here
/// rather than bring in a library for them.
struct CastMessage: Equatable, Sendable {
    var source: String
    var destination: String
    var namespace: String
    var payload: String

    /// The message as it goes over the network, its length first.
    var frame: Data {
        var body = Data([0x08, 0x00])  // version 0
        for (tag, text) in [(UInt8(0x12), source), (0x1A, destination), (0x22, namespace)] {
            body.append(tag)
            Self.append(text, to: &body)
        }
        body.append(contentsOf: [0x28, 0x00])  // text
        body.append(0x32)
        Self.append(payload, to: &body)
        let length = UInt32(body.count)
        return Data([24, 16, 8, 0].map { UInt8(truncatingIfNeeded: length >> $0) }) + body
    }

    private static func append(_ text: String, to data: inout Data) {
        var length = text.utf8.count
        while length >= 0x80 {
            data.append(UInt8(length & 0x7F) | 0x80)
            length >>= 7
        }
        data.append(UInt8(length))
        data.append(contentsOf: text.utf8)
    }
}

/// Puts messages back together from the pieces they arrive in.
struct CastMessageReader {
    /// What does not hold to the protocol; the connection is of no more use then.
    struct Malformed: Error {}

    /// A speaker's longest are a few kilobytes. More than this is something else.
    static let maxLength = 1 << 20

    private var buffer: [UInt8] = []

    /// Takes in what has arrived and returns the messages it completes. Those whose
    /// payload is not text (device authentication, which Sonic does not ask for) are left out.
    mutating func read(_ data: Data) throws(Malformed) -> [CastMessage] {
        buffer.append(contentsOf: data)
        var messages: [CastMessage] = []
        while buffer.count >= 4 {
            let length = buffer[..<4].reduce(0) { $0 << 8 | Int($1) }
            guard length <= Self.maxLength else { throw Malformed() }
            guard buffer.count >= 4 + length else { break }
            if let message = try Self.message(buffer[4..<(4 + length)]) { messages.append(message) }
            buffer.removeFirst(4 + length)
        }
        return messages
    }

    private static func message(_ bytes: ArraySlice<UInt8>) throws(Malformed) -> CastMessage? {
        var rest = bytes
        var texts: [Int: String] = [:]
        while !rest.isEmpty {
            let key = try number(&rest)
            switch key & 7 {
            case 0: _ = try number(&rest)
            case 1: try skip(8, in: &rest)
            case 5: try skip(4, in: &rest)
            case 2:
                let length = try number(&rest)
                guard length <= rest.count else { throw Malformed() }
                texts[key >> 3] = String(decoding: rest.prefix(length), as: UTF8.self)
                rest = rest.dropFirst(length)
            default: throw Malformed()
            }
        }
        guard let payload = texts[6] else { return nil }
        return CastMessage(
            source: texts[2] ?? "", destination: texts[3] ?? "", namespace: texts[4] ?? "", payload: payload)
    }

    /// A "varint": seven bits a byte, the lowest first.
    private static func number(_ bytes: inout ArraySlice<UInt8>) throws(Malformed) -> Int {
        var value = 0
        var shift = 0
        while let byte = bytes.popFirst() {
            guard shift < 56 else { throw Malformed() }
            value |= Int(byte & 0x7F) << shift
            if byte < 0x80 { return value }
            shift += 7
        }
        throw Malformed()
    }

    private static func skip(_ count: Int, in bytes: inout ArraySlice<UInt8>) throws(Malformed) {
        guard bytes.count >= count else { throw Malformed() }
        bytes = bytes.dropFirst(count)
    }
}
