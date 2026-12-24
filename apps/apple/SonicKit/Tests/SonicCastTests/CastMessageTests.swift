import Foundation
import Testing

@testable import SonicCast

@Suite("Cast messages")
struct CastMessageTests {
    private let ping = CastMessage(
        source: "sender-0", destination: "receiver-0", namespace: "urn:x-cast:com.google.cast.tp.heartbeat",
        payload: #"{"type":"PING"}"#)

    /// The bytes as Python's own protocol buffers library wrote them for the same message.
    @Test("a message is the protocol's bytes")
    func bytes() {
        let expected =
            "00000054" + "0800" + "1208" + "73656e6465722d30" + "1a0a" + "72656365697665722d30" + "2227"
            + "75726e3a782d636173743a636f6d2e676f6f676c652e636173742e74702e686561727462656174" + "2800" + "320f"
            + "7b2274797065223a2250494e47227d"
        #expect(ping.frame.map { String(format: "%02x", $0) }.joined() == expected)
    }

    @Test("messages are put together from pieces of any size", arguments: [1, 3, 50, 10_000])
    func pieces(_ size: Int) throws {
        // Longer than 127 bytes, whose length takes two bytes; and not only ASCII.
        let long = CastMessage(
            source: "web-1", destination: "*", namespace: "n", payload: String(repeating: "é🎧", count: 400))
        let stream = [UInt8](ping.frame + long.frame + ping.frame)
        var reader = CastMessageReader()
        var messages: [CastMessage] = []
        for start in stride(from: 0, to: stream.count, by: size) {
            messages += try reader.read(Data(stream[start..<min(start + size, stream.count)]))
        }
        #expect(messages == [ping, long, ping])
    }

    @Test("fields that are not known are passed over, and a message without text is left out")
    func unknown() throws {
        var reader = CastMessageReader()
        // Field 9 as each kind there is: a number, eight bytes, some bytes, four bytes. Then the text.
        let body: [UInt8] = [
            0x48, 0x96, 0x01, 0x49, 1, 2, 3, 4, 5, 6, 7, 8, 0x4A, 2, 9, 9, 0x4D, 1, 2, 3, 4, 0x32, 2, 0x7B, 0x7D,
        ]
        #expect(try reader.read(Data([0, 0, 0, UInt8(body.count)] + body)).map(\.payload) == ["{}"])
        // Device authentication carries bytes (field 7) and no text.
        #expect(try reader.read(Data([0, 0, 0, 3, 0x3A, 1, 0xFF])).isEmpty)
    }

    @Test(
        "what is no message ends it",
        arguments: [
            [0xFF, 0xFF, 0xFF, 0xFF], [0, 0, 0, 2, 0x32, 9], [0, 0, 0, 1, 0x80], [0, 0, 0, 1, 0x33],
            [0, 0, 0, 2, 0x31, 0],
        ] as [[UInt8]])
    func malformed(_ bytes: [UInt8]) {
        var reader = CastMessageReader()
        #expect(throws: CastMessageReader.Malformed.self) { try reader.read(Data(bytes)) }
    }
}
