import Foundation
import SonicModel
import SonicTestSupport
import Testing

/// Every case in fixtures/clips; the phone runs the same ones.
@Suite("Clips")
struct ClipTests {
    struct Proposed: Decodable, CustomTestStringConvertible {
        let name: String
        let momentSec: Int64
        let durationSec: Int64?
        let startSec: Int64
        let endSec: Int64
        var testDescription: String { name }
    }

    struct Moved: Decodable, CustomTestStringConvertible {
        let name: String
        let startSec: Int64
        let endSec: Int64
        let durationSec: Int64?
        let edge: String
        let toSec: Int64
        let newStartSec: Int64
        let newEndSec: Int64
        var testDescription: String { name }
    }

    struct Name: Decodable, CustomTestStringConvertible {
        let name: String
        let title: String?
        let startSec: Int64
        let file: String
        var testDescription: String { name }
    }

    private struct File: Decodable {
        let proposed: [Proposed]
        let moved: [Moved]
        let names: [Name]
    }

    // A file that cannot be read gives no cases, which `hasCases` reports.
    private static let file = try? JSONDecoder().decode(
        File.self, from: Data(RepoRoot.bytes("fixtures/clips/cases.json")))

    @Test("the shared cases are there")
    func hasCases() {
        #expect(Self.file.map { !$0.proposed.isEmpty && !$0.moved.isEmpty && !$0.names.isEmpty } ?? false)
    }

    @Test("every proposed clip", arguments: file?.proposed ?? [])
    func proposed(_ given: Proposed) {
        let clip = Clip(before: given.momentSec, durationSec: given.durationSec)
        #expect(clip == Clip(startSec: given.startSec, endSec: given.endSec))
    }

    @Test("every moved end", arguments: file?.moved ?? [])
    func moved(_ given: Moved) {
        let clip = Clip(startSec: given.startSec, endSec: given.endSec)
        let moved =
            given.edge == "start"
            ? clip.starting(at: given.toSec, durationSec: given.durationSec)
            : clip.ending(at: given.toSec, durationSec: given.durationSec)
        #expect(moved == Clip(startSec: given.newStartSec, endSec: given.newEndSec))
    }

    @Test("every file name", arguments: file?.names ?? [])
    func name(_ given: Name) {
        #expect(Clip(startSec: given.startSec, endSec: given.startSec + 30).fileName(title: given.title) == given.file)
    }
}
