import Foundation
import SonicFeed
import SonicModel
import SwiftData

/// Who is behind a show or in an episode, how to support it, and what the show recommends.
public struct Credits: Sendable, Equatable, Codable {
    public var people: [Person] = []
    public var funding: [Funding] = []
    public var recommended: [Recommendation] = []

    public static let none = Credits()

    /// An episode's own people and links take the place of its show's (the namespace's rule).
    public func or(of show: Credits) -> Credits {
        var credits = self
        if people.isEmpty { credits.people = show.people }
        if funding.isEmpty { credits.funding = show.funding }
        return credits
    }
}

extension FeedCredits: AssignsChanges {
    /// What the feed says of a show itself.
    public static func ofShow(_ showID: String) -> FetchDescriptor<FeedCredits> {
        withKey(showID: showID, guid: "")
    }

    /// Of one of its episodes, and of the show, which stands in for what the episode lacks.
    public static func ofEpisode(_ ref: EpisodeRef) -> FetchDescriptor<FeedCredits> {
        let (showID, guid) = (ref.showID, ref.guid)
        return FetchDescriptor(
            predicate: #Predicate { $0.showID == showID && ($0.episodeGuid == guid || $0.episodeGuid == "") })
    }

    private static func withKey(showID: String, guid: String) -> FetchDescriptor<FeedCredits> {
        FetchDescriptor(predicate: #Predicate { $0.showID == showID && $0.episodeGuid == guid })
    }

    /// The credits, decoded.
    public var credits: Credits { (try? JSONDecoder().decode(Credits.self, from: json)) ?? .none }
}

extension [FeedCredits] {
    /// An episode's credits, from the rows `ofEpisode` finds.
    public func credits(of ref: EpisodeRef) -> Credits {
        func of(_ guid: String) -> Credits { first { $0.episodeGuid.exactlyEquals(guid) }?.credits ?? .none }
        return of(ref.guid).or(of: of(""))
    }
}

extension LibraryStore {
    /// Keeps what a feed says of the show and of each episode in it. Call it inside `saving`.
    func storeCredits(of showID: String, from feed: Feed) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys  // the same credits are the same bytes, and no change
        var wanted: [ExactString: Data] = [:]
        func want(_ credits: Credits, _ guid: String) throws {
            if credits != .none { wanted[ExactString(guid)] = try encoder.encode(credits) }
        }
        try want(Credits(people: feed.people, funding: feed.funding, recommended: feed.podroll), "")
        for item in feed.items { try want(Credits(people: item.people, funding: item.funding), item.key) }
        let inFeed = Set(feed.items.map { ExactString($0.key) }).union([ExactString("")])
        for row in try credits(of: showID) {
            // An episode that has left the feed keeps what it had, as its row does.
            let key = ExactString(row.episodeGuid)
            if let json = wanted.removeValue(forKey: key) {
                row.assign(\.json, json)
            } else if inFeed.contains(key) {
                modelContext.delete(row)
            }
        }
        for (guid, json) in wanted {
            modelContext.insert(FeedCredits(showID: showID, episodeGuid: guid.value, json: json))
        }
    }

    /// Lets a show's credits go. Call it inside `saving`.
    func removeCredits(of showID: String) throws {
        for row in try credits(of: showID) { modelContext.delete(row) }
    }

    private func credits(of showID: String) throws -> [FeedCredits] {
        try modelContext.fetch(FetchDescriptor<FeedCredits>(predicate: #Predicate { $0.showID == showID }))
    }
}
