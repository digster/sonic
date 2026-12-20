/// Typed or pasted feed addresses, read the way the phone reads them
/// (`LibraryRepository.normaliseFeedUrl` in the Android app).
public enum FeedAddress {
    /// Podcast-app schemes that stand for a web feed: `feed://host/rss` means `https://host/rss`.
    private static let appSchemes = ["feed://", "itpc://", "pcast://", "podcast://"]

    /// `input` as a feed URL, or nil when it is not a web address.
    ///
    /// Surrounding white space is dropped; podcast-app schemes (`feed://`,
    /// `itpc://`…) become `https://`; `feed:https://…` loses its prefix; an
    /// address without a scheme gets `https://`. Only http and https remain.
    public static func normalise(_ input: String) -> String? {
        var url = String(input.unicodeScalars.trimmingWhitespace)
        if url.isEmpty || url.unicodeScalars.contains(where: \.properties.isWhitespace) { return nil }
        if let scheme = appSchemes.first(where: { url.hasPrefixIgnoringASCIICase($0) }) {
            url = "https://" + url.dropFirst(scheme.count)
        }
        if url.hasPrefixIgnoringASCIICase("feed:") { url = String(url.dropFirst(5)) }  // feed:https://…
        guard let separator = url.range(of: "://") else { return "https://" + url }
        let scheme = url[..<separator.lowerBound].lowercased()
        return scheme == "http" || scheme == "https" ? url : nil
    }
}

extension String {
    /// Whether the string starts with `prefix`, ignoring the case of ASCII letters.
    func hasPrefixIgnoringASCIICase(_ prefix: String) -> Bool {
        let head = utf8.prefix(prefix.utf8.count)
        guard head.count == prefix.utf8.count else { return false }
        return zip(head, prefix.utf8).allSatisfy { lowerASCII($0) == lowerASCII($1) }
    }

    private func lowerASCII(_ byte: UInt8) -> UInt8 {
        (0x41...0x5A).contains(byte) ? byte + 0x20 : byte
    }
}

extension String.UnicodeScalarView {
    /// The scalars without leading and trailing Unicode white space.
    var trimmingWhitespace: Substring.UnicodeScalarView {
        guard let start = firstIndex(where: { !$0.properties.isWhitespace }),
            let end = lastIndex(where: { !$0.properties.isWhitespace })
        else { return Substring.UnicodeScalarView() }
        return self[start...end]
    }
}
