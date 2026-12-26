import Foundation
import SonicModel
import SonicTestSupport
import Testing

/// Every case in fixtures/library-sort; the phone runs the same ones.
@Suite("Sorting the library")
struct LibrarySortTests {
    struct Item: Decodable {
        let id: String
        let name: String
        let addedAt: Int64?
        let usedAt: Int64?
        let updatedAt: Int64?
    }

    struct Case: Decodable, CustomTestStringConvertible {
        let name: String
        let order: String
        let reversed: Bool
        let items: [Item]
        let sorted: [String]

        var testDescription: String { name }
    }

    private struct File: Decodable { let cases: [Case] }

    static let cases: [Case] = {
        // A file that cannot be read gives no cases, which `hasCases` reports.
        guard let bytes = try? RepoRoot.bytes("fixtures/library-sort/cases.json"),
            let file = try? JSONDecoder().decode(File.self, from: Data(bytes))
        else { return [] }
        return file.cases
    }()

    @Test("the shared cases are there")
    func hasCases() {
        #expect(!Self.cases.isEmpty)
    }

    @Test("every shared case, however the items come", arguments: cases)
    func shared(_ given: Case) throws {
        let sort = LibrarySort(try #require(LibrarySort.Order(rawValue: given.order)), reversed: given.reversed)
        for items in [given.items, given.items.reversed()] {
            let sorted = sort.sorted(items) {
                LibrarySort.Key(
                    id: $0.id, name: $0.name, addedAt: $0.addedAt, usedAt: $0.usedAt, updatedAt: $0.updatedAt)
            }
            #expect(sorted.map(\.id) == given.sorted)
        }
    }

    @Test("it begins with recents, the latest first")
    func start() {
        #expect(LibrarySort() == LibrarySort(.recents, reversed: false))
        #expect(!LibrarySort().isAscending)
    }

    @Test("choosing the chosen order turns it round, and another starts its own way")
    func choosing() {
        let turned = LibrarySort().choosing(.recents)
        #expect(turned == LibrarySort(.recents, reversed: true))
        #expect(turned.isAscending)
        #expect(turned.choosing(.recents) == LibrarySort())
        #expect(turned.choosing(.alphabetical) == LibrarySort(.alphabetical))
        #expect(LibrarySort(.alphabetical).isAscending)
        #expect(!LibrarySort(.alphabetical, reversed: true).isAscending)
    }

    @Test("the setting keeps the order and the way round, and nothing it does not know")
    func kept() {
        for order in LibrarySort.Order.allCases {
            for reversed in [false, true] {
                let sort = LibrarySort(order, reversed: reversed)
                #expect(LibrarySort(rawValue: sort.rawValue) == sort)
            }
        }
        #expect(LibrarySort(rawValue: "added reversed") == LibrarySort(.added, reversed: true))
        #expect(LibrarySort(rawValue: "by colour") == nil)
        #expect(LibrarySort(rawValue: "") == nil)
    }
}
