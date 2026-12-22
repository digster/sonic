import Foundation
import SonicModel
import SonicTestSupport
import Testing

/// Every case in fixtures/show-folders; the phone runs the same ones.
@Suite("Folders for shows")
struct ShowFolderTests {
    struct Case: Decodable, CustomTestStringConvertible {
        let name: String
        let existing: [String]
        let typed: String
        let folder: String?

        var testDescription: String { name }
    }

    private struct File: Decodable { let cases: [Case] }

    static let cases: [Case] = {
        // A file that cannot be read gives no cases, which `hasCases` reports.
        guard let bytes = try? RepoRoot.bytes("fixtures/show-folders/cases.json"),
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
        let folder = ShowFolder.named(given.typed, existing: given.existing)
        // By bytes: Swift's `==` takes a composed and a decomposed "é" for the same.
        #expect(folder.map(ExactString.init) == given.folder.map(ExactString.init))
    }
}
