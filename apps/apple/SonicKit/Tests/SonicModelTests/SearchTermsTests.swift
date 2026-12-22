import Foundation
import SonicModel
import SonicTestSupport
import Testing

/// Every case in fixtures/library-search; the phone runs the same ones.
@Suite("Searching the library")
struct SearchTermsTests {
    struct Case: Decodable, CustomTestStringConvertible {
        let name: String
        let query: String
        let fields: [String?]
        let matches: Bool

        var testDescription: String { name }
    }

    private struct File: Decodable { let cases: [Case] }

    static let cases: [Case] = {
        // A file that cannot be read gives no cases, which `hasCases` reports.
        guard let bytes = try? RepoRoot.bytes("fixtures/library-search/cases.json"),
            let file = try? JSONDecoder().decode(File.self, from: Data(bytes))
        else { return [] }
        return file.cases
    }()

    @Test("the shared cases are there")
    func hasCases() {
        #expect(!Self.cases.isEmpty)
    }

    @Test("every shared case", arguments: cases)
    func shared(_ given: Case) {
        // The rule takes its fields one by one; the cases have one or two.
        let terms = SearchTerms(given.query)
        let matches =
            given.fields.count == 1
            ? terms.matches(given.fields[0]) : terms.matches(given.fields[0], given.fields[1])
        #expect(given.fields.count <= 2)
        #expect(matches == given.matches)
    }

    @Test("only a query with no words is empty")
    func empty() {
        #expect(SearchTerms(" ’ - ").isEmpty)
        #expect(!SearchTerms("a").isEmpty)
    }
}
