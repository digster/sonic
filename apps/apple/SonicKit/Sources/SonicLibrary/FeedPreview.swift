import SonicFeed
import SonicModel

/// A show as its feed describes it, read without following it: what a search
/// result's page shows before the person decides.
public struct FeedPreview: Sendable, Equatable {
    /// The id the show would have once followed: compare it with the library's.
    public let showID: String
    /// The address it would be followed at (the new one if the feed has moved).
    public let feedURL: String
    public let title: String?
    public let author: String?
    /// The show's description, HTML or plain text, as `ShowNotes` reads it.
    public let summary: String?
    public let imageURL: String?
    public let link: String?
    /// Every episode in the feed, newest first; undated ones last, in feed order.
    public let episodes: [PreviewEpisode]

    init(_ feed: Feed, feedURL: String) {
        showID = feed.id.value
        self.feedURL = feedURL
        title = feed.title
        author = feed.author
        summary = feed.description
        imageURL = feed.imageURL
        link = feed.link
        episodes = feed.items.enumerated()
            .sorted { a, b in
                switch (a.element.publishedAt, b.element.publishedAt) {
                case (let x?, let y?) where x != y: x > y
                case (.some, nil): true
                case (nil, .some): false
                default: a.offset < b.offset
                }
            }
            .map { PreviewEpisode($0.element) }
    }
}

/// One episode of a previewed show.
public struct PreviewEpisode: Sendable, Hashable, Identifiable {
    /// The feed item's key (the contract's episode guid).
    public let id: String
    public let title: String?
    public let publishedAt: Instant?
    public let durationSec: Int64?
    /// The audio's address.
    public let enclosureURL: String?

    init(_ item: FeedItem) {
        id = item.key
        title = item.title
        publishedAt = item.publishedAt
        durationSec = item.durationSec
        enclosureURL = item.enclosure?.url
    }
}

/// What reading a feed for a preview gave.
public enum PreviewResult: Sendable, Equatable {
    case preview(FeedPreview)
    /// The reason, written to be shown.
    case failed(String)
}
