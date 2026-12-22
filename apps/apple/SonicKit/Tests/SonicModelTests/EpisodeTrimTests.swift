import Foundation
import SonicModel
import SonicTestSupport
import Testing

/// Every case in fixtures/show-skips; the phone runs the same ones.
@Suite("Skipping a show's intro and outro")
struct EpisodeTrimTests {
    struct Case: Decodable, CustomTestStringConvertible {
        struct Start: Decodable {
            let left: Int64
            let start: Int64
        }
        let name: String
        let introSec: Int64?
        let outroSec: Int64?
        let durationSec: Int64?
        let introEnd: Int64
        let outroStart: Int64?
        let starts: [Start]

        var testDescription: String { name }
    }

    private struct File: Decodable { let cases: [Case] }

    static let cases: [Case] = {
        // A file that cannot be read gives no cases, which `hasCases` reports.
        guard let bytes = try? RepoRoot.bytes("fixtures/show-skips/cases.json"),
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
        let trim = EpisodeTrim(introSec: given.introSec, outroSec: given.outroSec)
        #expect(trim.introEnd(durationSec: given.durationSec) == given.introEnd)
        #expect(trim.outroStart(durationSec: given.durationSec) == given.outroStart)
        for place in given.starts {
            #expect(trim.start(leftAtSec: place.left, durationSec: given.durationSec) == place.start)
        }
    }
}
