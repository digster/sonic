import Foundation

/// The address to ask the network for what a publisher put at a plain `http://` one
/// (`SecureAddress` on the phone). macOS and Android refuse such a request, and hosts
/// that once were plain nearly always answer over https by now: in December 2026
/// three of 37 surveyed shows still gave some audio this way, and all of it can be had
/// over https. What is stored and synced stays as the feed has it.
public enum SecureAddress {
    /// `address` over https. One with a port of its own stays as it is: what listens
    /// there speaks plain http, and would not understand.
    public static func of(_ address: String) -> String {
        let plain = "http://"
        guard address.prefix(plain.count).lowercased() == plain else { return address }
        let rest = address.dropFirst(plain.count)
        let end = rest.firstIndex { "/?#".contains($0) } ?? rest.endIndex
        var host = rest[..<end]
        if host.hasSuffix(":80") { host = host.dropLast(3) }
        if let colon = host.lastIndex(of: ":"), case let port = host[host.index(after: colon)...],
            !port.isEmpty, port.allSatisfy(\.isWholeNumber)
        {
            return address
        }
        return "https://" + host + rest[end...]
    }
}

extension URL {
    /// Where to ask for what a publisher put at `address` (`SecureAddress`); nil when it is none.
    public init?(toFetch address: String) {
        self.init(string: SecureAddress.of(address))
    }
}
