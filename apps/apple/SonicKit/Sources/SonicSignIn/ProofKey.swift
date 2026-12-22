import CryptoKit
import Foundation

/// The proof that ties a sign-in's two halves together (PKCE, RFC 7636): the
/// service sees the challenge when the browser opens, and the verifier only when
/// the code is traded for a token.
package struct ProofKey: Sendable {
    package let verifier: String
    /// The verifier's SHA-256, for `code_challenge_method=S256`.
    package let challenge: String

    package init() {
        verifier = Self.randomToken()
        challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
    }

    /// 256 random bits, as 43 URL-safe characters: a verifier's shortest form,
    /// and as good for a sign-in's `state`.
    package static func randomToken() -> String {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) }).base64URL
    }
}

/// `application/x-www-form-urlencoded`, for sign-in pages and token requests.
package enum FormEncoding {
    /// The fields in order, everything but unreserved characters escaped.
    package static func encode(_ fields: [(String, String)]) -> String {
        var allowed = CharacterSet(charactersIn: "-._~")
        allowed.insert(charactersIn: "a"..."z")
        allowed.insert(charactersIn: "A"..."Z")
        allowed.insert(charactersIn: "0"..."9")
        return fields.map { name, value in
            "\(name)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")"
        }.joined(separator: "&")
    }
}

extension Data {
    /// Base64 with the URL alphabet and no padding (RFC 7636).
    fileprivate var base64URL: String {
        base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
    }
}
