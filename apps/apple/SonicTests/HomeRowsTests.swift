import SonicLibrary
import Testing

@testable import Sonic

/// Home's rows. SwiftUI's `List` tells rows apart by id across sections, so an
/// episode listed twice (in progress, and new from its show) must not give two
/// rows the same id: the list then drew one row's content in the other's place.
@MainActor
@Suite("Home rows")
struct HomeRowsTests {
    private func episode(_ show: String, _ guid: String, _ published: Int64) -> Episode {
        Episode(showID: show, guid: guid, firstSeenAt: 0, publishedAt: published)
    }

    @Test("an episode in Continue listening and in an open group gets two different rows")
    func uniqueAcrossSections() {
        let started = episode("a", "2", 20)
        let groups = ShowGroups.group([episode("a", "3", 30), started, episode("b", "1", 10)])

        let rows = HomeRows(continuing: [started], groups: groups, open: ["a"])

        let ids = (rows.continuing + rows.new).map(\.id)
        #expect(Set(ids).count == ids.count, "\(ids)")
        #expect(rows.continuing.map(\.id) == ["continue|a|2"])
        #expect(rows.new.map(\.id) == ["group|a", "episode|a|3", "episode|a|2", "all|a", "group|b"])
    }

    @Test("an open group lists at most ten episodes, then All episodes")
    func groupLimit() {
        let many = (0..<14).map { episode("a", "\($0)", Int64(100 - $0)) }
        let rows = HomeRows(continuing: [], groups: ShowGroups.group(many), open: ["a"])
        #expect(rows.new.count == 1 + ShowGroups.episodeLimit + 1)
        #expect(rows.new.last?.id == "all|a")
        #expect(HomeRows(continuing: [], groups: ShowGroups.group(many), open: []).new.map(\.id) == ["group|a"])
    }
}
