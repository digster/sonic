/// An episode by its key: the show's id and the feed item's key (the
/// contract's `podcastId` and `episodeGuid`). The phone's `EpisodeRef`
/// (`:core:model`) is the same pair.
///
/// Equality and hashing compare the UTF-8 bytes, as the contract and the
/// database do: Swift's own `String ==` treats canonically equivalent keys as
/// one (LEARNINGS.md, "Porting the contracts to Swift").
public struct EpisodeRef: Hashable, Sendable, CustomStringConvertible {
    public let showID: String
    public let guid: String

    public init(showID: String, guid: String) {
        self.showID = showID
        self.guid = guid
    }

    public static func == (lhs: EpisodeRef, rhs: EpisodeRef) -> Bool {
        ExactString(lhs.showID) == ExactString(rhs.showID) && ExactString(lhs.guid) == ExactString(rhs.guid)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(ExactString(showID))
        hasher.combine(ExactString(guid))
    }

    /// `<show id>/<episode key>`, for logs.
    public var description: String { "\(showID)/\(guid)" }
}
