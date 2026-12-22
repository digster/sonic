import SonicModel

public struct Enclosure: Sendable, Hashable {
    public let url: String
    public let type: String?
    public let length: Int64?
}

public struct Transcript: Sendable, Hashable {
    public let url: String
    public let type: String?
    public let language: String?
    public let rel: String?

    public init(url: String, type: String?, language: String?, rel: String?) {
        self.url = url
        self.type = type
        self.language = language
        self.rel = rel
    }
}

public struct FeedItem: Sendable, Hashable {
    /// The Drive contract's episodeGuid: the trimmed guid, else the enclosure URL.
    public let key: String
    public let guid: String?
    public let title: String?
    public let publishedAt: Instant?
    public let enclosure: Enclosure?
    public let durationSec: Int64?
    public let season: Int64?
    public let episode: Int64?
    public let episodeType: String?
    public let explicit: Bool?
    public let link: String?
    public let imageURL: String?
    public let description: String?
    public let chaptersURL: String?
    public let transcripts: [Transcript]
}

public struct SkippedItem: Sendable, Hashable {
    /// Position (from 0) among the channel's items.
    public let index: Int
    /// Why the item was left out.
    public let reason: Reason

    public enum Reason: String, Sendable {
        case noKey = "no-key"
        case duplicateKey = "duplicate-key"
    }
}

public struct Feed: Sendable, Hashable {
    public let id: PodcastID
    public let podcastGuid: String?
    public let title: String?
    public let author: String?
    public let description: String?
    public let link: String?
    public let imageURL: String?
    public let language: String?
    public let explicit: Bool?
    public let type: String?
    public let newFeedURL: String?
    public let items: [FeedItem]
    public let skipped: [SkippedItem]
}

/// Reads a podcast feed by the rules of fixtures/feeds/README.md. A port of
/// `tools/src/sonic_tools/feeds/reader.py`; the corpus in fixtures/feeds holds
/// the reference, this reader and the Android one to the same output.
///
/// Elements are matched by namespace URI (compared lowercased, without scheme
/// or trailing slashes), only direct children count, and the first match wins.
public enum FeedReader {
    private static let rss: Set<String> = [""]
    private static let itunes: Set<String> = ["www.itunes.com/dtds/podcast-1.0.dtd"]
    private static let podcast: Set<String> = [
        "podcastindex.org/namespace/1.0",
        "github.com/podcastindex-org/podcast-namespace/blob/main/docs/1.0.md",
    ]
    private static let content: Set<String> = ["purl.org/rss/1.0/modules/content"]
    private static let feedTypes = ["episodic", "serial"]
    private static let episodeTypes = ["full", "trailer", "bonus"]

    /// Reads `data` as a feed. `feedURL` is the address the owner follows; it gives
    /// the show's id when the feed has no `podcast:guid`.
    public static func read(_ data: [UInt8], feedURL: String) throws(FeedReadError) -> Feed {
        let root = try FeedXML.parse(data)
        guard root.isA(rss, "rss") else { throw FeedReadError(.notRSS, "the root element is \(root.name), not rss") }
        guard let channel = root.child(rss, "channel") else { throw FeedReadError(.notRSS, "rss has no channel") }

        var items: [FeedItem] = []
        var skipped: [SkippedItem] = []
        var seen = Set<ExactString>()  // keys compare exactly, case included
        for (index, element) in channel.children(rss, "item").enumerated() {
            guard let key = itemKey(element) else {
                skipped.append(SkippedItem(index: index, reason: .noKey))
                continue
            }
            guard seen.insert(ExactString(key)).inserted else {
                skipped.append(SkippedItem(index: index, reason: .duplicateKey))
                continue
            }
            items.append(item(element, key: key))
        }
        let guid = FeedValues.trim(channel.child(podcast, "guid")?.text)
        return Feed(
            id: PodcastID.of(feedURL: feedURL, feedGuid: guid),
            podcastGuid: guid,
            title: channel.firstText(FeedValues.titleText, (rss, "title")),
            author: channel.firstText(FeedValues.titleText, (itunes, "author"), (rss, "author")),
            description: channel.firstText(FeedValues.trim, (rss, "description"), (itunes, "summary")),
            link: FeedValues.httpURL(channel.child(rss, "link")?.text),
            imageURL: channelImage(channel),
            language: FeedValues.line(channel.child(rss, "language")?.text),
            explicit: FeedValues.explicitFlag(channel.child(itunes, "explicit")?.text),
            type: FeedValues.keyword(channel.child(itunes, "type")?.text, allowed: feedTypes),
            newFeedURL: FeedValues.httpURL(channel.child(itunes, "new-feed-url")?.text),
            items: items,
            skipped: skipped)
    }

    private static func item(_ element: XMLNode, key: String) -> FeedItem {
        FeedItem(
            key: key,
            guid: FeedValues.trim(element.child(rss, "guid")?.text),
            title: element.firstText(FeedValues.titleText, (rss, "title"), (itunes, "title")),
            publishedAt: FeedValues.feedDate(element.child(rss, "pubDate")?.text),
            enclosure: enclosure(element),
            durationSec: FeedValues.durationSeconds(element.child(itunes, "duration")?.text),
            season: FeedValues.wholeNumber(element.child(itunes, "season")?.text),
            episode: FeedValues.wholeNumber(element.child(itunes, "episode")?.text),
            episodeType: FeedValues.keyword(element.child(itunes, "episodeType")?.text, allowed: episodeTypes),
            explicit: FeedValues.explicitFlag(element.child(itunes, "explicit")?.text),
            link: FeedValues.httpURL(element.child(rss, "link")?.text),
            imageURL: FeedValues.httpURL(element.child(itunes, "image")?.attributes["href"]),
            description: element.firstText(
                FeedValues.trim, (content, "encoded"), (rss, "description"), (itunes, "summary")),
            chaptersURL: FeedValues.httpURL(element.child(podcast, "chapters")?.attributes["url"]),
            transcripts: element.children(podcast, "transcript").compactMap { transcript in
                guard let url = FeedValues.httpURL(transcript.attributes["url"]) else { return nil }
                return Transcript(
                    url: url,
                    type: FeedValues.trim(transcript.attributes["type"]),
                    language: FeedValues.trim(transcript.attributes["language"]),
                    rel: FeedValues.trim(transcript.attributes["rel"]))
            })
    }

    /// The first enclosure only: if its URL is unusable, the episode has none.
    private static func enclosure(_ item: XMLNode) -> Enclosure? {
        guard let element = item.child(rss, "enclosure"), let url = FeedValues.httpURL(element.attributes["url"])
        else { return nil }
        return Enclosure(
            url: url,
            type: FeedValues.trim(element.attributes["type"]),
            length: FeedValues.wholeNumber(
                element.attributes["length"], maximum: FeedValues.maxSafeInteger, zero: false))
    }

    private static func itemKey(_ item: XMLNode) -> String? {
        FeedValues.trim(item.child(rss, "guid")?.text)
            ?? item.child(rss, "enclosure").flatMap { FeedValues.httpURL($0.attributes["url"]) }
    }

    private static func channelImage(_ channel: XMLNode) -> String? {
        FeedValues.httpURL(channel.child(itunes, "image")?.attributes["href"])
            ?? channel.child(rss, "image").flatMap { FeedValues.httpURL($0.child(rss, "url")?.text) }
    }
}

// MARK: - Element access

extension XMLNode {
    /// The form in which namespace URIs are compared.
    fileprivate static func namespaceKey(_ uri: String) -> String {
        var key = uri.lowercased()
        for scheme in ["http://", "https://"] where key.hasPrefix(scheme) {
            key.removeFirst(scheme.count)
            break
        }
        while key.hasSuffix("/") {
            key.removeLast()
        }
        return key
    }

    fileprivate func isA(_ namespaces: Set<String>, _ local: String) -> Bool {
        name.exactlyEquals(local) && namespaces.contains(Self.namespaceKey(namespace))
    }

    fileprivate func children(_ namespaces: Set<String>, _ local: String) -> [XMLNode] {
        elements.filter { $0.isA(namespaces, local) }
    }

    fileprivate func child(_ namespaces: Set<String>, _ local: String) -> XMLNode? {
        elements.first { $0.isA(namespaces, local) }
    }

    /// The first source whose cleaned text is not nil.
    fileprivate func firstText(_ clean: (String?) -> String?, _ sources: (Set<String>, String)...) -> String? {
        for (namespaces, local) in sources {
            if let value = clean(child(namespaces, local)?.text) { return value }
        }
        return nil
    }
}
