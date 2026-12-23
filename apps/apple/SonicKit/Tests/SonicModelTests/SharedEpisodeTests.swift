import Foundation
import SonicModel
import SonicTestSupport
import Testing

/// Every case in fixtures/sharing; the phone runs the same ones.
@Suite("Sharing an episode")
struct SharedEpisodeTests {
    struct Case: Decodable, CustomTestStringConvertible {
        let name: String
        let title: String?
        let show: String?
        let page: String?
        let showPage: String?
        let positionSec: Int64?
        let text: String?
        let link: String?

        var testDescription: String { name }
    }

    private struct File: Decodable { let cases: [Case] }

    // A file that cannot be read gives no cases, which `hasCases` reports.
    static let cases: [Case] =
        (try? JSONDecoder().decode(File.self, from: Data(RepoRoot.bytes("fixtures/sharing/cases.json"))))?.cases ?? []

    @Test("the shared cases are there")
    func hasCases() {
        #expect(!Self.cases.isEmpty)
    }

    @Test("every shared case", arguments: cases)
    func shared(_ given: Case) {
        let shared = SharedEpisode(
            title: given.title, show: given.show, page: given.page, showPage: given.showPage,
            positionSec: given.positionSec)
        #expect(shared?.text == given.text)
        #expect(shared?.link == given.link)
    }
}
