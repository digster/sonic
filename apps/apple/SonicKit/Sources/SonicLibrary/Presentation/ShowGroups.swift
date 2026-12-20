import SonicModel

/// What Home needs to know about an episode to group it, so the grouping is
/// tested with plain values as well as used with SwiftData's `Episode`.
public protocol GroupableEpisode {
    var showID: String { get }
    var publishedAt: Int64? { get }
    var state: EpisodeState { get }
}

extension Episode: GroupableEpisode {}

/// One followed show's recent episodes, as Home lists them under "New from your
/// shows": a single row for the show that opens to show its episodes.
public struct ShowGroup<Row: GroupableEpisode> {
    public let showID: String
    /// The show's episodes from Home's window, newest first. Never empty.
    public let episodes: [Row]

    /// Episodes not started yet; ones in progress or played are not counted.
    public var unplayed: Int { episodes.count { $0.state == .unplayed } }

    /// When the newest episode came out, if its feed dates it.
    public var latestAt: Int64? { episodes.first?.publishedAt }
}

/// Home's grouping rules, shared with the phone (`ui/home/ShowGroups.kt`).
public enum ShowGroups {
    /// At most this many episodes show in an open group. A daily show has about
    /// 30 in Home's window; the group's "All episodes" row leads to the rest.
    public static let episodeLimit = 10

    /// How far back Home's "New from your shows" looks, in days.
    public static let recentDays: Int64 = 30

    /// Recent episodes, newest first, as one group per show. Groups come in the
    /// order of each show's newest episode and keep their episodes in the order given.
    public static func group<Row: GroupableEpisode>(_ rows: [Row]) -> [ShowGroup<Row>] {
        // Show ids compare exactly, as every key in the contract does.
        var order: [ExactString] = []
        var byShow: [ExactString: [Row]] = [:]
        for row in rows {
            let key = ExactString(row.showID)
            if byShow[key] == nil { order.append(key) }
            byShow[key, default: []].append(row)
        }
        return order.map { ShowGroup(showID: $0.value, episodes: byShow[$0]!) }
    }
}
