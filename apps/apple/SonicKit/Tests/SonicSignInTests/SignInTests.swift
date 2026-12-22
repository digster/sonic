import CryptoKit
import Foundation
import Testing
import os

@testable import SonicSignIn

@Suite("Signing in through the browser")
struct SignInTests {
    private static let log = Logger(subsystem: "io.github.digster.sonic.tests", category: "sign-in")

    @Test(
        "requests to the loopback port are read strictly",
        arguments: [
            ("GET /?state=s&code=4%2Fx HTTP/1.1", LoopbackReceiver.Verdict.code("4/x")),
            ("GET /?code=c&state=s HTTP/1.1", .code("c")),
            ("GET /?state=s&error=access_denied HTTP/1.1", .refused("access_denied")),
            ("GET /?state=s HTTP/1.1", .refused("no code")),
            ("GET /?state=S&code=c HTTP/1.1", .notOurs), ("GET /?code=c HTTP/1.1", .notOurs),
            ("GET /other?state=s&code=c HTTP/1.1", .notOurs), ("POST /?state=s&code=c HTTP/1.1", .notOurs),
            ("GET /?state=s&code=c", .notOurs), ("", .notOurs),
        ])
    func verdicts(line: String, expected: LoopbackReceiver.Verdict) {
        #expect(LoopbackReceiver.verdict(on: line + "\r\nHost: 127.0.0.1\r\n\r\n", state: "s") == expected)
    }

    @Test(
        "a service with a path of its own is answered only there",
        arguments: [
            ("GET /callback?state=s&code=c HTTP/1.1", LoopbackReceiver.Verdict.code("c")),
            ("GET /?state=s&code=c HTTP/1.1", .notOurs), ("GET /callback/?state=s&code=c HTTP/1.1", .notOurs),
            ("GET /callbacks?state=s&code=c HTTP/1.1", .notOurs),
        ])
    func paths(line: String, expected: LoopbackReceiver.Verdict) {
        #expect(LoopbackReceiver.verdict(on: line + "\r\n\r\n", state: "s", path: "/callback") == expected)
    }

    @Test("the redirect address has the service's path, and the page names the service")
    func pathAndName() async throws {
        let service = SignInService(name: "Example", declined: "No.", path: "/callback", log: Self.log)
        let receiver = try await LoopbackReceiver.start(service, state: "s")
        defer { receiver.stop() }
        #expect(receiver.redirectURI.wholeMatch(of: #/http:\/\/127\.0\.0\.1:[0-9]+\/callback/#) != nil)
        let url = try #require(URL(string: receiver.redirectURI + "?state=s&code=c"))
        async let code = receiver.code(timeout: .seconds(10))
        let (page, _) = try await URLSession.shared.data(from: url)
        #expect(String(decoding: page, as: UTF8.self).contains("Example has answered."))
        #expect(try await code == "c")
    }

    @Test("form fields are escaped, so a + in a secret stays one")
    func forms() {
        #expect(FormEncoding.encode([("a", "x+y/z=&é"), ("b", "-._~")]) == "a=x%2By%2Fz%3D%26%C3%A9&b=-._~")
    }

    @Test("a proof key is fresh each time, and its challenge is the verifier's SHA-256")
    func proofKey() {
        let proof = ProofKey()
        #expect(proof.verifier.utf8.count == 43)
        #expect(proof.verifier != ProofKey().verifier)
        let hash = Data(SHA256.hash(data: Data(proof.verifier.utf8))).base64EncodedString()
        #expect(proof.challenge == hash.replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: ""))
    }
}
