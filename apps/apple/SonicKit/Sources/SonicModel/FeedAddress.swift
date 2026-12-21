/// Typed or pasted feed addresses, read the way the phone reads them
/// (`LibraryRepository.normaliseFeedUrl` in the Android app,
/// `discovery.normalise_feed_address` in tools/). Following a show and
/// classifying what was pasted into search both go through it.
public enum FeedAddress {
    /// Podcast-app schemes that stand for a web feed: `feed://host/rss` means `https://host/rss`.
    private static let appSchemes = ["feed://", "itpc://", "pcast://", "podcast://"]

    /// `input` as a feed URL, or nil when it is not a web address.
    ///
    /// Surrounding white space is dropped; podcast-app schemes (`feed://`,
    /// `itpc://`…) become `https://`; `feed:https://…` loses its prefix; an
    /// address without a scheme gets `https://`. Only http and https remain.
    public static func normalise(_ input: String) -> String? {
        var url = input.trimmingWhitespace
        if url.isEmpty || url.containsWhitespace { return nil }
        if let scheme = appSchemes.first(where: { url.hasPrefixIgnoringASCIICase($0) }) {
            url = "https://" + url.dropFirst(scheme.count)
        }
        if url.hasPrefixIgnoringASCIICase("feed:") { url = String(url.dropFirst(5)) }  // feed:https://…
        guard let separator = url.range(of: "://") else { return "https://" + url }
        let scheme = url[..<separator.lowerBound].lowercased()
        return scheme == "http" || scheme == "https" ? url : nil
    }
}
